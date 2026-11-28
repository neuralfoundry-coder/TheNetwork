//! ch77 — quinn으로 만드는 QUIC 에코 서버/클라이언트
//! 스트림 다중화, 데이터그램, 0-RTT 없이 1-RTT 핸드셰이크, 연결 종료 코드까지
use bytes::Bytes;
use quinn::crypto::rustls::QuicClientConfig;
use quinn::{ClientConfig, Connection, Endpoint, ServerConfig, TransportConfig, VarInt};
use rustls::pki_types::{CertificateDer, PrivateKeyDer, PrivatePkcs8KeyDer};
use std::net::SocketAddr;
use std::sync::Arc;
use std::time::Duration;

pub const ALPN: &[u8] = b"tn-echo/1";
/// 한 스트림에서 읽을 최대 바이트 — 무제한 read_to_end는 메모리 공격면이다.
pub const MAX_MSG: usize = 64 * 1024;

pub type BoxErr = Box<dyn std::error::Error + Send + Sync>;

/// 자체 서명 인증서로 서버 설정을 만든다. 실서비스는 공인/사설 CA 인증서를 쓴다.
pub fn server_config(host: &str) -> Result<(ServerConfig, CertificateDer<'static>), BoxErr> {
    let ck = rcgen::generate_simple_self_signed(vec![host.to_string()])?;
    let cert = ck.cert.der().clone();
    let key = PrivateKeyDer::Pkcs8(PrivatePkcs8KeyDer::from(ck.key_pair.serialize_der()));

    let mut tls = rustls::ServerConfig::builder_with_provider(Arc::new(rustls::crypto::ring::default_provider()))
        .with_protocol_versions(&[&rustls::version::TLS13])? // QUIC은 TLS 1.3 전용
        .with_no_client_auth()
        .with_single_cert(vec![cert.clone()], key)?;
    tls.alpn_protocols = vec![ALPN.to_vec()];
    let crypto = quinn::crypto::rustls::QuicServerConfig::try_from(tls)?;
    let mut cfg = ServerConfig::with_crypto(Arc::new(crypto));

    let mut t = TransportConfig::default();
    t.max_concurrent_bidi_streams(VarInt::from_u32(64)); // 연결당 동시 스트림 상한
    t.max_concurrent_uni_streams(VarInt::from_u32(0));
    t.max_idle_timeout(Some(Duration::from_secs(10).try_into()?));
    t.datagram_receive_buffer_size(Some(64 * 1024));
    cfg.transport_config(Arc::new(t));
    Ok((cfg, cert))
}

pub fn client_config(trusted: CertificateDer<'static>) -> Result<ClientConfig, BoxErr> {
    let mut roots = rustls::RootCertStore::empty();
    roots.add(trusted)?;
    let mut tls = rustls::ClientConfig::builder_with_provider(Arc::new(rustls::crypto::ring::default_provider()))
        .with_protocol_versions(&[&rustls::version::TLS13])?
        .with_root_certificates(roots)
        .with_no_client_auth();
    tls.alpn_protocols = vec![ALPN.to_vec()];
    Ok(ClientConfig::new(Arc::new(QuicClientConfig::try_from(tls)?)))
}

/// 서버: 연결마다 태스크, 스트림마다 태스크
pub async fn run_server(endpoint: Endpoint) {
    while let Some(incoming) = endpoint.accept().await {
        // 주소 검증(Retry)을 강제하려면 incoming.retry() 를 쓴다(증폭 공격 완화).
        tokio::spawn(async move {
            match incoming.await {
                Ok(conn) => {
                    if let Err(e) = handle_conn(conn).await {
                        eprintln!("conn: {e}");
                    }
                }
                Err(e) => eprintln!("handshake failed: {e}"),
            }
        });
    }
}

async fn handle_conn(conn: Connection) -> Result<(), BoxErr> {
    eprintln!("{} connected, rtt={:?}", conn.remote_address(), conn.rtt());
    // 데이터그램 에코는 별도 태스크
    let dg = conn.clone();
    tokio::spawn(async move {
        while let Ok(d) = dg.read_datagram().await {
            let _ = dg.send_datagram(d);
        }
    });
    loop {
        let (mut send, mut recv) = match conn.accept_bi().await {
            Ok(s) => s,
            Err(quinn::ConnectionError::ApplicationClosed(_)) => return Ok(()),
            Err(e) => return Err(e.into()),
        };
        tokio::spawn(async move {
            let msg = recv.read_to_end(MAX_MSG).await?;
            let mut reply = b"echo:".to_vec();
            reply.extend_from_slice(&msg);
            send.write_all(&reply).await?;
            send.finish()?;
            Ok::<_, BoxErr>(())
        });
    }
}

/// 서버를 띄우고 (주소, 신뢰할 인증서) 반환
pub fn spawn_server(bind: SocketAddr) -> Result<(SocketAddr, CertificateDer<'static>, Endpoint), BoxErr> {
    let (cfg, cert) = server_config("localhost")?;
    let ep = Endpoint::server(cfg, bind)?;
    let addr = ep.local_addr()?;
    tokio::spawn(run_server(ep.clone()));
    Ok((addr, cert, ep))
}

pub async fn connect(server: SocketAddr, cert: CertificateDer<'static>) -> Result<(Endpoint, Connection), BoxErr> {
    let mut ep = Endpoint::client("127.0.0.1:0".parse()?)?;
    ep.set_default_client_config(client_config(cert)?);
    let conn = ep.connect(server, "localhost")?.await?;
    Ok((ep, conn))
}

pub async fn echo(conn: &Connection, msg: &[u8]) -> Result<Vec<u8>, BoxErr> {
    let (mut send, mut recv) = conn.open_bi().await?;
    send.write_all(msg).await?;
    send.finish()?; // FIN: 이 스트림 송신 끝
    Ok(recv.read_to_end(MAX_MSG + 16).await?)
}

pub async fn echo_datagram(conn: &Connection, msg: &'static [u8]) -> Result<Bytes, BoxErr> {
    conn.send_datagram(Bytes::from_static(msg))?;
    Ok(tokio::time::timeout(Duration::from_secs(2), conn.read_datagram()).await??)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[tokio::test]
    async fn stream_echo() {
        let (addr, cert, _srv) = spawn_server("127.0.0.1:0".parse().unwrap()).unwrap();
        let (_ep, conn) = connect(addr, cert).await.unwrap();
        assert_eq!(echo(&conn, b"hello quic").await.unwrap(), b"echo:hello quic");
        conn.close(VarInt::from_u32(0), b"bye");
    }

    #[tokio::test]
    async fn many_streams_one_connection() {
        let (addr, cert, _srv) = spawn_server("127.0.0.1:0".parse().unwrap()).unwrap();
        let (_ep, conn) = connect(addr, cert).await.unwrap();
        let tasks: Vec<_> = (0..32).map(|i| {
            let c = conn.clone();
            tokio::spawn(async move { echo(&c, format!("m{i}").as_bytes()).await.unwrap() })
        }).collect();
        for (i, t) in tasks.into_iter().enumerate() {
            assert_eq!(t.await.unwrap(), format!("echo:m{i}").into_bytes());
        }
        assert_eq!(conn.handshake_data().unwrap()
            .downcast::<quinn::crypto::rustls::HandshakeData>().unwrap()
            .protocol.unwrap(), ALPN);
    }

    #[tokio::test]
    async fn datagram_echo() {
        let (addr, cert, _srv) = spawn_server("127.0.0.1:0".parse().unwrap()).unwrap();
        let (_ep, conn) = connect(addr, cert).await.unwrap();
        assert!(conn.max_datagram_size().is_some());
        assert_eq!(&echo_datagram(&conn, b"dg").await.unwrap()[..], b"dg");
    }

    #[tokio::test]
    async fn untrusted_cert_is_rejected() {
        let (addr, _cert, _srv) = spawn_server("127.0.0.1:0".parse().unwrap()).unwrap();
        let (_, other) = server_config("localhost").unwrap();
        assert!(connect(addr, other).await.is_err());
    }
}
