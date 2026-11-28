//! ch76 — TLS 종단 프록시: rustls로 TLS를 풀고 SNI에 따라 평문 백엔드로 라우팅한다.
//! 패스스루(복호화 없음) 모드는 sni::parse_sni 로 ClientHello만 엿본다.
pub mod sni;

use rustls::crypto::ring as provider;
use rustls::pki_types::{CertificateDer, PrivateKeyDer};
use rustls::server::ResolvesServerCertUsingSni;
use rustls::sign::CertifiedKey;
use rustls::ServerConfig;
use std::collections::HashMap;
use std::io;
use std::sync::Arc;
use std::time::Duration;
use tokio::io::{copy_bidirectional, AsyncWriteExt};
use tokio::net::{TcpListener, TcpStream};
use tokio::time::timeout;
use tokio_rustls::TlsAcceptor;

pub const HANDSHAKE_TIMEOUT: Duration = Duration::from_secs(5);

/// 호스트 이름 → (인증서 체인, 개인키, 백엔드 주소)
pub struct Site {
    pub host: String,
    pub chain: Vec<CertificateDer<'static>>,
    pub key: PrivateKeyDer<'static>,
    pub backend: String,
}

pub struct Router {
    pub acceptor: TlsAcceptor,
    pub routes: HashMap<String, String>,
}

pub fn build_router(sites: Vec<Site>) -> Result<Router, rustls::Error> {
    let mut resolver = ResolvesServerCertUsingSni::new();
    let mut routes = HashMap::new();
    for s in sites {
        let signer = provider::sign::any_supported_type(&s.key)?;
        resolver.add(&s.host, CertifiedKey::new(s.chain, signer))?;
        routes.insert(s.host.to_ascii_lowercase(), s.backend);
    }
    let mut cfg = ServerConfig::builder_with_provider(Arc::new(provider::default_provider()))
        .with_protocol_versions(&[&rustls::version::TLS13, &rustls::version::TLS12])?
        .with_no_client_auth()
        .with_cert_resolver(Arc::new(resolver));
    cfg.alpn_protocols = vec![b"http/1.1".to_vec()];
    Ok(Router { acceptor: TlsAcceptor::from(Arc::new(cfg)), routes })
}

pub async fn serve(listener: TcpListener, router: Arc<Router>) -> io::Result<()> {
    loop {
        let (tcp, peer) = listener.accept().await?;
        let router = router.clone();
        tokio::spawn(async move {
            if let Err(e) = handle(tcp, &router).await {
                eprintln!("{peer}: {e}");
            }
        });
    }
}

async fn handle(tcp: TcpStream, router: &Router) -> io::Result<()> {
    tcp.set_nodelay(true)?;
    // 핸드셰이크 타임아웃: TLS를 시작만 하고 멈추는 클라이언트를 끊는다.
    let mut tls = timeout(HANDSHAKE_TIMEOUT, router.acceptor.accept(tcp))
        .await
        .map_err(|_| io::Error::new(io::ErrorKind::TimedOut, "handshake timeout"))??;
    let (_, conn) = tls.get_ref();
    let sni = conn.server_name().map(str::to_ascii_lowercase);
    let version = conn.protocol_version();
    let Some(backend) = sni.as_deref().and_then(|h| router.routes.get(h)) else {
        // 인증서 리졸버가 이미 모르는 SNI를 거절하지만, 이중 방어로 한 번 더 확인한다.
        tls.shutdown().await.ok();
        return Err(io::Error::new(io::ErrorKind::PermissionDenied, "unknown SNI"));
    };
    eprintln!("sni={sni:?} {version:?} -> {backend}");
    let mut up = timeout(Duration::from_secs(5), TcpStream::connect(backend))
        .await
        .map_err(|_| io::Error::new(io::ErrorKind::TimedOut, "backend timeout"))??;
    copy_bidirectional(&mut tls, &mut up).await?;
    Ok(())
}

/// 패스스루 모드: TLS를 풀지 않고 SNI만 보고 TCP를 그대로 넘긴다.
pub async fn passthrough(mut client: TcpStream, routes: &HashMap<String, String>) -> io::Result<()> {
    let mut buf = vec![0u8; 4096];
    let host = loop {
        // peek: 소켓 버퍼에서 지우지 않고 엿본다 → 백엔드에 원본 그대로 전달 가능
        let n = timeout(HANDSHAKE_TIMEOUT, client.peek(&mut buf)).await
            .map_err(|_| io::Error::new(io::ErrorKind::TimedOut, "clienthello timeout"))??;
        match sni::parse_sni(&buf[..n]) {
            Ok(h) => break h,
            Err(sni::SniError::Incomplete) if n < buf.len() => {
                if n == 0 { return Ok(()); }
                tokio::time::sleep(Duration::from_millis(5)).await;
            }
            Err(e) => return Err(io::Error::new(io::ErrorKind::InvalidData, format!("{e:?}"))),
        }
    };
    let backend = routes.get(&host).ok_or_else(|| io::Error::new(io::ErrorKind::PermissionDenied, "unknown SNI"))?;
    let mut up = TcpStream::connect(backend).await?;
    copy_bidirectional(&mut client, &mut up).await?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use rustls::pki_types::{PrivatePkcs8KeyDer, ServerName};
    use rustls::{ClientConfig, RootCertStore};
    use tokio::io::{AsyncReadExt, AsyncWriteExt};
    use tokio_rustls::TlsConnector;

    fn self_signed(host: &str) -> (CertificateDer<'static>, PrivateKeyDer<'static>) {
        let ck = rcgen::generate_simple_self_signed(vec![host.to_string()]).unwrap();
        let key = PrivateKeyDer::Pkcs8(PrivatePkcs8KeyDer::from(ck.key_pair.serialize_der()));
        (ck.cert.der().clone(), key)
    }

    /// 접속하면 자기 이름을 먼저 보내고 나머지는 에코하는 평문 백엔드
    async fn backend(tag: &'static str) -> String {
        let l = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = l.local_addr().unwrap().to_string();
        tokio::spawn(async move {
            loop {
                let (mut s, _) = l.accept().await.unwrap();
                tokio::spawn(async move {
                    s.write_all(tag.as_bytes()).await.unwrap();
                    let (mut r, mut w) = s.split();
                    let _ = tokio::io::copy(&mut r, &mut w).await;
                });
            }
        });
        addr
    }

    fn client(roots: &[CertificateDer<'static>]) -> TlsConnector {
        let mut store = RootCertStore::empty();
        for c in roots { store.add(c.clone()).unwrap(); }
        let cfg = ClientConfig::builder_with_provider(Arc::new(provider::default_provider()))
            .with_safe_default_protocol_versions().unwrap()
            .with_root_certificates(store)
            .with_no_client_auth();
        TlsConnector::from(Arc::new(cfg))
    }

    async fn setup() -> (std::net::SocketAddr, TlsConnector) {
        let (ca, ka) = self_signed("a.test");
        let (cb, kb) = self_signed("b.test");
        let sites = vec![
            Site { host: "a.test".into(), chain: vec![ca.clone()], key: ka, backend: backend("A:").await },
            Site { host: "b.test".into(), chain: vec![cb.clone()], key: kb, backend: backend("B:").await },
        ];
        let router = Arc::new(build_router(sites).unwrap());
        let l = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = l.local_addr().unwrap();
        tokio::spawn(serve(l, router));
        (addr, client(&[ca, cb]))
    }

    async fn talk(addr: std::net::SocketAddr, conn: &TlsConnector, host: &'static str) -> io::Result<String> {
        let tcp = TcpStream::connect(addr).await?;
        let mut tls = conn.connect(ServerName::try_from(host).unwrap(), tcp).await?;
        tls.write_all(b"ping").await?;
        let mut buf = [0u8; 6];
        tls.read_exact(&mut buf).await?;
        Ok(String::from_utf8_lossy(&buf).into())
    }

    #[tokio::test]
    async fn routes_by_sni() {
        let (addr, conn) = setup().await;
        assert_eq!(talk(addr, &conn, "a.test").await.unwrap(), "A:ping");
        assert_eq!(talk(addr, &conn, "b.test").await.unwrap(), "B:ping");
    }

    #[tokio::test]
    async fn unknown_sni_fails_handshake() {
        let (addr, conn) = setup().await;
        assert!(talk(addr, &conn, "evil.test").await.is_err());
    }

    /// 실제 rustls 클라이언트가 만든 ClientHello를 붙잡아 SNI 파서를 검증한다.
    #[tokio::test]
    async fn sni_parser_on_real_client_hello() {
        let l = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = l.local_addr().unwrap();
        let conn = client(&[]);
        tokio::spawn(async move {
            let tcp = TcpStream::connect(addr).await.unwrap();
            let _ = conn.connect(ServerName::try_from("Shop.Example.test").unwrap(), tcp).await;
        });
        let (mut s, _) = l.accept().await.unwrap();
        let mut buf = vec![0u8; 8192];
        let mut n = 0;
        let host = loop {
            n += s.read(&mut buf[n..]).await.unwrap();
            match sni::parse_sni(&buf[..n]) {
                Err(sni::SniError::Incomplete) => continue,
                r => break r,
            }
        };
        assert_eq!(host.unwrap(), "shop.example.test");
        assert_eq!(sni::parse_sni(b"GET / HTTP/1.1\r\n"), Err(sni::SniError::NotTls));
        assert_eq!(sni::parse_sni(&buf[..3]), Err(sni::SniError::Incomplete));
    }

    #[tokio::test]
    async fn passthrough_routes_without_decrypting() {
        let (ca, ka) = self_signed("a.test");
        let router = Arc::new(build_router(vec![Site {
            host: "a.test".into(), chain: vec![ca.clone()], key: ka, backend: backend("A:").await,
        }]).unwrap());
        // 백엔드 = TLS 종단 서버, 앞단 = 패스스루
        let tls_l = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let tls_addr = tls_l.local_addr().unwrap().to_string();
        tokio::spawn(serve(tls_l, router));
        let routes: HashMap<_, _> = [("a.test".to_string(), tls_addr)].into();
        let front = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let faddr = front.local_addr().unwrap();
        tokio::spawn(async move {
            let (s, _) = front.accept().await.unwrap();
            passthrough(s, &routes).await.unwrap();
        });
        assert_eq!(talk(faddr, &client(&[ca]), "a.test").await.unwrap(), "A:ping");
    }
}
