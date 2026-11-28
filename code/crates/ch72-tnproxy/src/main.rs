//! tnproxy — 동시 연결 제한·타임아웃·유휴 차단·라운드로빈을 갖춘 TCP 프록시
//! 사용법: tnproxy <listen_addr> <upstream1>[,<upstream2>...]
use std::{
    env,
    sync::{
        atomic::{AtomicUsize, Ordering},
        Arc,
    },
    time::{Duration, Instant},
};
use tokio::{
    io::{AsyncRead, AsyncReadExt, AsyncWrite, AsyncWriteExt},
    net::{TcpListener, TcpStream},
    sync::Semaphore,
    time::timeout,
};

#[derive(Debug, Clone)]
pub struct Config {
    pub upstreams: Vec<String>,
    pub max_conn: usize,
    pub connect_timeout: Duration,
    /// 양방향 모두 이 시간 동안 조용하면 끊는다
    pub idle_timeout: Duration,
    /// 연결당 총 전송 상한(바이트). 데이터 유출·남용을 제한한다.
    pub max_bytes: u64,
}

impl Default for Config {
    fn default() -> Self {
        Config {
            upstreams: vec!["127.0.0.1:80".into()],
            max_conn: 1024,
            connect_timeout: Duration::from_secs(5),
            idle_timeout: Duration::from_secs(30),
            max_bytes: 1 << 30,
        }
    }
}

#[tokio::main]
async fn main() -> std::io::Result<()> {
    let mut args = env::args().skip(1);
    let listen = args.next().unwrap_or_else(|| "127.0.0.1:8080".into());
    let ups = args.next().unwrap_or_else(|| "127.0.0.1:80".into());
    let cfg = Config { upstreams: ups.split(',').map(str::to_string).collect(), ..Default::default() };
    let listener = TcpListener::bind(&listen).await?;
    eprintln!("tnproxy {listen} -> {:?}", cfg.upstreams);
    serve(listener, Arc::new(cfg)).await
}

pub async fn serve(listener: TcpListener, cfg: Arc<Config>) -> std::io::Result<()> {
    let slots = Arc::new(Semaphore::new(cfg.max_conn));
    let next = Arc::new(AtomicUsize::new(0));
    loop {
        let (client, peer) = listener.accept().await?;
        let Ok(permit) = slots.clone().try_acquire_owned() else {
            eprintln!("event=reject peer={peer} reason=max_conn");
            continue; // client 드롭 → FIN
        };
        let cfg = cfg.clone();
        let i = next.fetch_add(1, Ordering::Relaxed);
        tokio::spawn(async move {
            let _permit = permit;
            let started = Instant::now();
            match relay(client, &cfg, i).await {
                Ok((up, down, who)) => eprintln!(
                    "event=close peer={peer} upstream={who} up={up} down={down} ms={}",
                    started.elapsed().as_millis()
                ),
                Err(e) => eprintln!("event=error peer={peer} err=\"{e}\""),
            }
        });
    }
}

/// 업스트림을 라운드로빈으로 고르되, 연결 실패 시 다음 후보로 넘어간다.
async fn connect_any(cfg: &Config, start: usize) -> std::io::Result<(TcpStream, String)> {
    let n = cfg.upstreams.len();
    let mut last = std::io::Error::new(std::io::ErrorKind::NotFound, "no upstream");
    for k in 0..n {
        let addr = &cfg.upstreams[(start + k) % n];
        match timeout(cfg.connect_timeout, TcpStream::connect(addr)).await {
            Ok(Ok(s)) => return Ok((s, addr.clone())),
            Ok(Err(e)) => last = e,
            Err(_) => last = std::io::Error::new(std::io::ErrorKind::TimedOut, "connect timeout"),
        }
    }
    Err(last)
}

async fn relay(client: TcpStream, cfg: &Config, i: usize) -> std::io::Result<(u64, u64, String)> {
    client.set_nodelay(true)?;
    let (server, who) = connect_any(cfg, i).await?;
    server.set_nodelay(true)?;
    let (cr, cw) = client.into_split();
    let (sr, sw) = server.into_split();
    // 두 방향을 동시에 돌리고, 한쪽이 끝나면 상대 방향에 FIN을 전달한다(half-close).
    let (up, down) = tokio::try_join!(
        pump(cr, sw, cfg.idle_timeout, cfg.max_bytes),
        pump(sr, cw, cfg.idle_timeout, cfg.max_bytes),
    )?;
    Ok((up, down, who))
}

/// 한 방향 복사: 읽기마다 유휴 타임아웃, 누적 바이트 상한
async fn pump<R, W>(mut r: R, mut w: W, idle: Duration, cap: u64) -> std::io::Result<u64>
where
    R: AsyncRead + Unpin,
    W: AsyncWrite + Unpin,
{
    let mut buf = vec![0u8; 16 * 1024];
    let mut total = 0u64;
    loop {
        let n = match timeout(idle, r.read(&mut buf)).await {
            Ok(r) => r?,
            Err(_) => return Err(std::io::Error::new(std::io::ErrorKind::TimedOut, "idle timeout")),
        };
        if n == 0 {
            w.shutdown().await?; // 상대에게 FIN
            return Ok(total);
        }
        total += n as u64;
        if total > cap {
            return Err(std::io::Error::other("byte cap exceeded"));
        }
        w.write_all(&buf[..n]).await?;
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    async fn echo_server(tag: &'static [u8]) -> String {
        let l = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let a = l.local_addr().unwrap().to_string();
        tokio::spawn(async move {
            loop {
                let (mut s, _) = l.accept().await.unwrap();
                tokio::spawn(async move {
                    s.write_all(tag).await.unwrap();
                    let (mut r, mut w) = s.split();
                    let _ = tokio::io::copy(&mut r, &mut w).await;
                });
            }
        });
        a
    }

    async fn start(cfg: Config) -> std::net::SocketAddr {
        let proxy = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = proxy.local_addr().unwrap();
        tokio::spawn(serve(proxy, Arc::new(cfg)));
        addr
    }

    #[tokio::test]
    async fn relays_bytes_both_ways() {
        let up = echo_server(b"").await;
        let addr = start(Config { upstreams: vec![up], ..Default::default() }).await;
        let mut c = TcpStream::connect(addr).await.unwrap();
        c.write_all(b"hello network").await.unwrap();
        let mut buf = [0u8; 13];
        c.read_exact(&mut buf).await.unwrap();
        assert_eq!(&buf, b"hello network");
        c.shutdown().await.unwrap(); // half-close 후에도 EOF가 되돌아와야 한다
        assert_eq!(c.read(&mut buf).await.unwrap(), 0);
    }

    #[tokio::test]
    async fn round_robin_and_failover() {
        let dead = {
            let l = TcpListener::bind("127.0.0.1:0").await.unwrap();
            l.local_addr().unwrap().to_string() // 즉시 드롭 → 연결 거부
        };
        let a = echo_server(b"A").await;
        let b = echo_server(b"B").await;
        let addr = start(Config { upstreams: vec![a, dead, b], ..Default::default() }).await;
        let mut seen = Vec::new();
        for _ in 0..3 {
            let mut c = TcpStream::connect(addr).await.unwrap();
            let mut t = [0u8; 1];
            c.read_exact(&mut t).await.unwrap();
            seen.push(t[0]);
        }
        // 0→A, 1→dead→B(우회), 2→B
        assert_eq!(seen, b"ABB");
    }

    #[tokio::test]
    async fn idle_connection_is_closed() {
        let up = echo_server(b"").await;
        let addr = start(Config { upstreams: vec![up], idle_timeout: Duration::from_millis(100), ..Default::default() }).await;
        let mut c = TcpStream::connect(addr).await.unwrap();
        let mut buf = [0u8; 1];
        let r = timeout(Duration::from_secs(2), c.read(&mut buf)).await.expect("proxy must close idle conn");
        assert!(matches!(r, Ok(0) | Err(_)));
    }

    #[tokio::test]
    async fn byte_cap_enforced() {
        let up = echo_server(b"").await;
        let addr = start(Config { upstreams: vec![up], max_bytes: 1000, ..Default::default() }).await;
        let mut c = TcpStream::connect(addr).await.unwrap();
        let _ = c.write_all(&[0u8; 5000]).await;
        let mut got = Vec::new();
        let _ = timeout(Duration::from_secs(2), c.read_to_end(&mut got)).await.unwrap();
        assert!(got.len() <= 1000);
    }

    #[tokio::test]
    async fn connection_limit_rejects_extra() {
        let up = echo_server(b"").await;
        let addr = start(Config { upstreams: vec![up], max_conn: 1, ..Default::default() }).await;
        let mut first = TcpStream::connect(addr).await.unwrap();
        first.write_all(b"x").await.unwrap();
        let mut b = [0u8; 1];
        first.read_exact(&mut b).await.unwrap(); // 첫 연결이 자리를 잡을 때까지
        let mut second = TcpStream::connect(addr).await.unwrap();
        let r = timeout(Duration::from_secs(2), second.read(&mut b)).await.unwrap();
        assert!(matches!(r, Ok(0) | Err(_)), "두 번째 연결은 즉시 닫힌다");
    }
}
