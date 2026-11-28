//! tnproxy — 동시 연결 제한과 타임아웃을 갖춘 최소 TCP 프록시
//! 사용법: tnproxy <listen_addr> <upstream_addr>
use std::{env, sync::Arc, time::Duration};
use tokio::{
    io::copy_bidirectional,
    net::{TcpListener, TcpStream},
    sync::Semaphore,
    time::timeout,
};

const MAX_CONN: usize = 1024;
const CONNECT_TIMEOUT: Duration = Duration::from_secs(5);

#[tokio::main]
async fn main() -> std::io::Result<()> {
    let mut args = env::args().skip(1);
    let listen = args.next().unwrap_or_else(|| "127.0.0.1:8080".into());
    let upstream = args.next().unwrap_or_else(|| "127.0.0.1:80".into());
    let listener = TcpListener::bind(&listen).await?;
    eprintln!("tnproxy {listen} -> {upstream}");
    serve(listener, Arc::new(upstream)).await
}

pub async fn serve(listener: TcpListener, upstream: Arc<String>) -> std::io::Result<()> {
    let slots = Arc::new(Semaphore::new(MAX_CONN));
    loop {
        let (client, peer) = listener.accept().await?;
        let Ok(permit) = slots.clone().try_acquire_owned() else {
            eprintln!("reject {peer}: too many connections");
            continue; // client 드롭 → RST/FIN
        };
        let upstream = upstream.clone();
        tokio::spawn(async move {
            let _permit = permit;
            if let Err(e) = relay(client, &upstream).await {
                eprintln!("{peer}: {e}");
            }
        });
    }
}

async fn relay(mut client: TcpStream, upstream: &str) -> std::io::Result<()> {
    client.set_nodelay(true)?;
    let mut server = timeout(CONNECT_TIMEOUT, TcpStream::connect(upstream))
        .await
        .map_err(|_| std::io::Error::new(std::io::ErrorKind::TimedOut, "connect timeout"))??;
    server.set_nodelay(true)?;
    let (up, down) = copy_bidirectional(&mut client, &mut server).await?;
    eprintln!("closed: {up}B up / {down}B down");
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use tokio::io::{AsyncReadExt, AsyncWriteExt};

    #[tokio::test]
    async fn relays_bytes_both_ways() {
        // 에코 업스트림
        let echo = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let echo_addr = echo.local_addr().unwrap();
        tokio::spawn(async move {
            let (mut s, _) = echo.accept().await.unwrap();
            let (mut r, mut w) = s.split();
            tokio::io::copy(&mut r, &mut w).await.unwrap();
        });
        let proxy = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let proxy_addr = proxy.local_addr().unwrap();
        tokio::spawn(serve(proxy, Arc::new(echo_addr.to_string())));

        let mut c = TcpStream::connect(proxy_addr).await.unwrap();
        c.write_all(b"hello network").await.unwrap();
        let mut buf = [0u8; 13];
        c.read_exact(&mut buf).await.unwrap();
        assert_eq!(&buf, b"hello network");
    }
}
