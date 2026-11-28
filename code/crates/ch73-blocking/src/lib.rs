//! ch73 — std::net 블로킹 소켓: 스레드 풀 라인 서버와 UDP 핑
//! 외부 크레이트 없이 표준 라이브러리만 사용한다.
use std::io::{self, BufRead, BufReader, Read, Write};
use std::net::{SocketAddr, TcpListener, TcpStream, UdpSocket};
use std::sync::mpsc::{self, Receiver, Sender};
use std::sync::{Arc, Mutex};
use std::thread::{self, JoinHandle};
use std::time::{Duration, Instant};

/// 한 줄 최대 길이. 이보다 길면 연결을 끊는다(메모리 고갈 방지).
pub const MAX_LINE: usize = 4096;
/// 읽기·쓰기 타임아웃. 느린 클라이언트(slowloris)가 스레드를 점유하지 못하게 한다.
pub const IO_TIMEOUT: Duration = Duration::from_secs(10);

// ---------- 1. 고정 크기 스레드 풀 ----------
type Job = Box<dyn FnOnce() + Send + 'static>;

pub struct ThreadPool {
    workers: Vec<JoinHandle<()>>,
    tx: Option<Sender<Job>>,
}

impl ThreadPool {
    pub fn new(size: usize) -> Self {
        assert!(size > 0);
        let (tx, rx) = mpsc::channel::<Job>();
        let rx: Arc<Mutex<Receiver<Job>>> = Arc::new(Mutex::new(rx));
        let workers = (0..size)
            .map(|id| {
                let rx = Arc::clone(&rx);
                thread::Builder::new()
                    .name(format!("worker-{id}"))
                    .spawn(move || loop {
                        // 잠금은 recv 동안만 잡고, 작업 실행 전에 놓는다.
                        let job = rx.lock().unwrap().recv();
                        match job {
                            Ok(job) => job(),
                            Err(_) => break, // 송신측이 닫힘 → 종료
                        }
                    })
                    .expect("spawn worker")
            })
            .collect();
        ThreadPool { workers, tx: Some(tx) }
    }

    pub fn execute<F: FnOnce() + Send + 'static>(&self, f: F) {
        self.tx.as_ref().unwrap().send(Box::new(f)).expect("pool closed");
    }
}

impl Drop for ThreadPool {
    fn drop(&mut self) {
        drop(self.tx.take()); // 채널을 닫아 워커 루프를 끝낸다
        for w in self.workers.drain(..) {
            let _ = w.join();
        }
    }
}

// ---------- 2. 라인 프로토콜 처리 ----------
/// 명령: `PING` → `PONG`, `ECHO <text>` → `<text>`, `QUIT` → 연결 종료
pub fn respond(line: &str) -> Option<String> {
    let line = line.trim_end_matches(['\r', '\n']);
    let (cmd, rest) = line.split_once(' ').unwrap_or((line, ""));
    match cmd.to_ascii_uppercase().as_str() {
        "PING" => Some("PONG".into()),
        "ECHO" => Some(rest.to_string()),
        "QUIT" => None,
        _ => Some(format!("ERR unknown command: {cmd}")),
    }
}

pub fn handle_client(stream: TcpStream) -> io::Result<()> {
    stream.set_read_timeout(Some(IO_TIMEOUT))?;
    stream.set_write_timeout(Some(IO_TIMEOUT))?;
    stream.set_nodelay(true)?;
    let mut writer = stream.try_clone()?;
    // take()로 한 번에 읽을 수 있는 양을 제한한다.
    let mut reader = BufReader::new(stream);
    let mut line = String::new();
    loop {
        line.clear();
        let n = (&mut reader).take(MAX_LINE as u64 + 1).read_line(&mut line)?;
        if n == 0 {
            return Ok(()); // EOF: 상대가 FIN을 보냄
        }
        if n > MAX_LINE {
            writer.write_all(b"ERR line too long\n")?;
            return Ok(());
        }
        match respond(&line) {
            Some(reply) => {
                writer.write_all(reply.as_bytes())?;
                writer.write_all(b"\n")?;
            }
            None => {
                writer.write_all(b"BYE\n")?;
                return Ok(());
            }
        }
    }
}

/// `max_conns` 개 연결 이후 반환하는 서버(테스트용). None이면 무한.
pub fn serve(listener: TcpListener, workers: usize, max_conns: Option<usize>) -> io::Result<()> {
    let pool = ThreadPool::new(workers);
    for (i, conn) in listener.incoming().enumerate() {
        match conn {
            Ok(stream) => pool.execute(move || {
                let peer = stream.peer_addr().ok();
                if let Err(e) = handle_client(stream) {
                    eprintln!("{peer:?}: {e}");
                }
            }),
            Err(e) => eprintln!("accept error: {e}"),
        }
        if max_conns.is_some_and(|m| i + 1 >= m) {
            break;
        }
    }
    Ok(()) // pool drop → 진행 중 작업이 끝날 때까지 기다림
}

// ---------- 3. 타임아웃 있는 connect ----------
pub fn connect_with_timeout(addr: &SocketAddr, t: Duration) -> io::Result<TcpStream> {
    TcpStream::connect_timeout(addr, t)
}

// ---------- 4. UDP 핑/퐁 ----------
pub fn udp_echo_once(sock: &UdpSocket) -> io::Result<SocketAddr> {
    let mut buf = [0u8; 1500];
    let (n, from) = sock.recv_from(&mut buf)?;
    sock.send_to(&buf[..n], from)?;
    Ok(from)
}

/// seq 번호를 담은 데이터그램을 보내고 RTT를 잰다. 손실 시 타임아웃 에러.
pub fn udp_ping(sock: &UdpSocket, target: SocketAddr, seq: u32) -> io::Result<Duration> {
    sock.set_read_timeout(Some(Duration::from_millis(500)))?;
    let start = Instant::now();
    sock.send_to(&seq.to_be_bytes(), target)?;
    let mut buf = [0u8; 16];
    loop {
        let (n, from) = sock.recv_from(&mut buf)?;
        // 다른 출발지나 늦게 온 이전 seq 응답은 버린다.
        if from == target && n == 4 && buf[..4] == seq.to_be_bytes() {
            return Ok(start.elapsed());
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;


    fn start_server(conns: usize) -> (SocketAddr, JoinHandle<()>) {
        let l = TcpListener::bind("127.0.0.1:0").unwrap();
        let addr = l.local_addr().unwrap();
        let h = thread::spawn(move || serve(l, 4, Some(conns)).unwrap());
        (addr, h)
    }

    #[test]
    fn protocol_commands() {
        assert_eq!(respond("PING\r\n").unwrap(), "PONG");
        assert_eq!(respond("echo hi there\n").unwrap(), "hi there");
        assert!(respond("QUIT").is_none());
        assert!(respond("FOO").unwrap().starts_with("ERR"));
    }

    #[test]
    fn line_server_round_trip() {
        let (addr, h) = start_server(1);
        let s = connect_with_timeout(&addr, Duration::from_secs(1)).unwrap();
        let mut w = s.try_clone().unwrap();
        let mut r = BufReader::new(s);
        w.write_all(b"PING\nECHO hello\nQUIT\n").unwrap();
        let mut out = String::new();
        r.read_to_string(&mut out).unwrap();
        assert_eq!(out, "PONG\nhello\nBYE\n");
        h.join().unwrap();
    }

    #[test]
    fn many_concurrent_clients() {
        let (addr, h) = start_server(16);
        let clients: Vec<_> = (0..16)
            .map(|i| {
                thread::spawn(move || {
                    let mut s = TcpStream::connect(addr).unwrap();
                    writeln!(s, "ECHO c{i}").unwrap();
                    writeln!(s, "QUIT").unwrap();
                    let mut out = String::new();
                    s.read_to_string(&mut out).unwrap();
                    assert_eq!(out, format!("c{i}\nBYE\n"));
                })
            })
            .collect();
        for c in clients {
            c.join().unwrap();
        }
        h.join().unwrap();
    }

    #[test]
    fn rejects_overlong_line() {
        let (addr, h) = start_server(1);
        let mut s = TcpStream::connect(addr).unwrap();
        let big = vec![b'A'; MAX_LINE + 10];
        let _ = s.write_all(&big);
        let mut out = String::new();
        let _ = BufReader::new(&s).read_line(&mut out);
        assert_eq!(out, "ERR line too long\n");
        h.join().unwrap();
    }

    #[test]
    fn udp_ping_pong() {
        let server = UdpSocket::bind("127.0.0.1:0").unwrap();
        let saddr = server.local_addr().unwrap();
        let h = thread::spawn(move || udp_echo_once(&server).unwrap());
        let client = UdpSocket::bind("127.0.0.1:0").unwrap();
        let rtt = udp_ping(&client, saddr, 7).unwrap();
        assert!(rtt < Duration::from_millis(500));
        assert_eq!(h.join().unwrap(), client.local_addr().unwrap());
    }

    #[test]
    fn udp_timeout_when_no_reply() {
        let silent = UdpSocket::bind("127.0.0.1:0").unwrap();
        let client = UdpSocket::bind("127.0.0.1:0").unwrap();
        let err = udp_ping(&client, silent.local_addr().unwrap(), 1).unwrap_err();
        assert!(matches!(err.kind(), io::ErrorKind::WouldBlock | io::ErrorKind::TimedOut));
    }
}
