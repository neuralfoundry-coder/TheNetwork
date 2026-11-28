//! ch82 — 네트워크 성능 측정 도구 상자: 처리량, 지연 분포(백분위), 소켓 버퍼, Nagle, 배치 쓰기
use socket2::{Domain, Protocol, Socket, Type};
use std::io::{self, Read, Write};
use std::net::{SocketAddr, TcpListener, TcpStream};
use std::thread;
use std::time::{Duration, Instant};

// ---------- 1. 지연 히스토그램 ----------
/// 로그 버킷 히스토그램: 1µs~약 1시간을 상대오차 ~3% 로 기록 (HdrHistogram 의 축소판)
pub struct Histogram {
    buckets: Vec<u64>,
    count: u64,
    max_ns: u64,
}
const SUB: u64 = 32; // 2의 거듭제곱 구간당 하위 버킷 수

impl Default for Histogram {
    fn default() -> Self { Histogram { buckets: vec![0; 64 * SUB as usize], count: 0, max_ns: 0 } }
}

impl Histogram {
    fn index(ns: u64) -> usize {
        let v = ns.max(1);
        let exp = 63 - v.leading_zeros() as u64; // floor(log2 v)
        let sub = if exp >= 5 { (v >> (exp - 5)) & (SUB - 1) } else { (v << (5 - exp)) & (SUB - 1) };
        (exp * SUB + sub) as usize
    }
    fn lower_bound(idx: usize) -> u64 {
        let (exp, sub) = (idx as u64 / SUB, idx as u64 % SUB);
        if exp >= 5 { (SUB + sub) << (exp - 5) } else { (SUB + sub) >> (5 - exp) }
    }
    pub fn record(&mut self, d: Duration) {
        let ns = d.as_nanos().min(u64::MAX as u128) as u64;
        self.buckets[Self::index(ns)] += 1;
        self.count += 1;
        self.max_ns = self.max_ns.max(ns);
    }
    pub fn count(&self) -> u64 { self.count }
    /// q ∈ [0,1] 백분위 (버킷 하한값)
    pub fn quantile(&self, q: f64) -> Duration {
        if self.count == 0 { return Duration::ZERO; }
        let target = ((q * self.count as f64).ceil() as u64).clamp(1, self.count);
        let mut seen = 0;
        for (i, &c) in self.buckets.iter().enumerate() {
            seen += c;
            if seen >= target { return Duration::from_nanos(Self::lower_bound(i)); }
        }
        Duration::from_nanos(self.max_ns)
    }
    pub fn max(&self) -> Duration { Duration::from_nanos(self.max_ns) }
}

// ---------- 2. 소켓 옵션 ----------
#[derive(Debug, Clone, Copy)]
pub struct Tuning {
    pub nodelay: bool,
    pub sndbuf: Option<usize>,
    pub rcvbuf: Option<usize>,
}
impl Default for Tuning {
    fn default() -> Self { Tuning { nodelay: true, sndbuf: None, rcvbuf: None } }
}

pub fn connect_tuned(addr: SocketAddr, t: Tuning) -> io::Result<TcpStream> {
    let s = Socket::new(Domain::for_address(addr), Type::STREAM, Some(Protocol::TCP))?;
    // 버퍼 크기는 connect 전에 설정해야 윈도 스케일 협상(SYN)에 반영된다
    if let Some(n) = t.sndbuf { s.set_send_buffer_size(n)?; }
    if let Some(n) = t.rcvbuf { s.set_recv_buffer_size(n)?; }
    s.set_tcp_nodelay(t.nodelay)?;
    s.connect(&addr.into())?;
    Ok(s.into())
}

pub fn effective_buffers(s: &TcpStream) -> io::Result<(usize, usize)> {
    let r = socket2::SockRef::from(s);
    Ok((r.send_buffer_size()?, r.recv_buffer_size()?))
}

// ---------- 3. 처리량 ----------
#[derive(Debug, Clone, Copy)]
pub struct Throughput { pub bytes: u64, pub elapsed: Duration }
impl Throughput {
    pub fn gbps(&self) -> f64 { self.bytes as f64 * 8.0 / self.elapsed.as_secs_f64() / 1e9 }
}

/// 루프백 싱크 서버를 띄우고 total 바이트를 chunk 크기 write 로 보낸다.
pub fn measure_throughput(total: u64, chunk: usize, t: Tuning) -> io::Result<Throughput> {
    let l = TcpListener::bind("127.0.0.1:0")?;
    let addr = l.local_addr()?;
    let sink = thread::spawn(move || -> io::Result<u64> {
        let (mut s, _) = l.accept()?;
        let mut buf = vec![0u8; 256 * 1024];
        let mut n = 0u64;
        loop {
            match s.read(&mut buf)? { 0 => return Ok(n), k => n += k as u64 }
        }
    });
    let mut c = connect_tuned(addr, t)?;
    let data = vec![0xabu8; chunk];
    let start = Instant::now();
    let mut sent = 0u64;
    while sent < total {
        let k = (total - sent).min(chunk as u64) as usize;
        c.write_all(&data[..k])?;
        sent += k as u64;
    }
    c.shutdown(std::net::Shutdown::Write)?;
    let got = sink.join().unwrap()?;
    Ok(Throughput { bytes: got, elapsed: start.elapsed() })
}

// ---------- 4. 요청-응답 지연 ----------
/// 작은 요청(req 바이트)을 보내고 같은 크기 응답을 기다리는 왕복을 n 번 잰다.
pub fn measure_rtt(n: usize, req: usize, t: Tuning) -> io::Result<Histogram> {
    let l = TcpListener::bind("127.0.0.1:0")?;
    let addr = l.local_addr()?;
    let srv = thread::spawn(move || -> io::Result<()> {
        let (mut s, _) = l.accept()?;
        s.set_nodelay(true)?;
        let mut buf = vec![0u8; req];
        loop {
            if s.read_exact(&mut buf).is_err() { return Ok(()); }
            s.write_all(&buf)?;
        }
    });
    let mut c = connect_tuned(addr, t)?;
    let mut h = Histogram::default();
    let msg = vec![1u8; req];
    let mut buf = vec![0u8; req];
    for i in 0..n {
        let st = Instant::now();
        // 요청을 두 조각으로 쪼개 쓰면 Nagle+지연 ACK 상호작용이 드러난다
        let half = req / 2;
        c.write_all(&msg[..half])?;
        c.write_all(&msg[half..])?;
        c.read_exact(&mut buf)?;
        if i >= n / 10 { h.record(st.elapsed()); } // 앞 10% 는 워밍업으로 버린다
    }
    drop(c);
    srv.join().unwrap()?;
    Ok(h)
}

// ---------- 5. 비동기 동시 연결 부하 ----------
pub async fn concurrent_echo_load(conns: usize, msgs: usize) -> io::Result<(Duration, Histogram)> {
    use tokio::io::{AsyncReadExt, AsyncWriteExt};
    let l = tokio::net::TcpListener::bind("127.0.0.1:0").await?;
    let addr = l.local_addr()?;
    tokio::spawn(async move {
        loop {
            let Ok((mut s, _)) = l.accept().await else { return };
            tokio::spawn(async move {
                let (mut r, mut w) = s.split();
                let _ = tokio::io::copy(&mut r, &mut w).await;
            });
        }
    });
    let start = Instant::now();
    let tasks: Vec<_> = (0..conns).map(|_| tokio::spawn(async move {
        let mut s = tokio::net::TcpStream::connect(addr).await?;
        s.set_nodelay(true)?;
        let mut lat = Vec::with_capacity(msgs);
        let mut buf = [0u8; 64];
        for _ in 0..msgs {
            let t = Instant::now();
            s.write_all(&[7u8; 64]).await?;
            s.read_exact(&mut buf).await?;
            lat.push(t.elapsed());
        }
        Ok::<_, io::Error>(lat)
    })).collect();
    let mut h = Histogram::default();
    for t in tasks {
        for d in t.await.unwrap()? { h.record(d); }
    }
    Ok((start.elapsed(), h))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn histogram_quantiles_are_close() {
        let mut h = Histogram::default();
        for us in 1..=1000u64 { h.record(Duration::from_micros(us)); }
        let p50 = h.quantile(0.50).as_micros() as f64;
        let p99 = h.quantile(0.99).as_micros() as f64;
        assert!((p50 - 500.0).abs() / 500.0 < 0.05, "p50={p50}");
        assert!((p99 - 990.0).abs() / 990.0 < 0.05, "p99={p99}");
        assert_eq!(h.max(), Duration::from_micros(1000));
        assert_eq!(h.count(), 1000);
    }

    #[test]
    fn histogram_index_monotonic() {
        let mut prev = 0;
        for ns in (1..2_000_000u64).step_by(997) {
            let i = Histogram::index(ns);
            assert!(i >= prev);
            assert!(Histogram::lower_bound(i) <= ns);
            prev = i;
        }
    }

    #[test]
    fn throughput_delivers_all_bytes() {
        let t = measure_throughput(8 << 20, 64 * 1024, Tuning::default()).unwrap();
        assert_eq!(t.bytes, 8 << 20);
        assert!(t.gbps() > 0.0);
    }

    #[test]
    fn buffer_sizes_are_applied() {
        let l = TcpListener::bind("127.0.0.1:0").unwrap();
        let c = connect_tuned(l.local_addr().unwrap(), Tuning { nodelay: true, sndbuf: Some(256 * 1024), rcvbuf: Some(256 * 1024) }).unwrap();
        let (snd, rcv) = effective_buffers(&c).unwrap();
        // 커널은 요청값을 조정한다(리눅스는 2배, macOS 는 그대로/상한)
        assert!(snd >= 128 * 1024 && rcv >= 128 * 1024, "{snd} {rcv}");
        assert!(c.nodelay().unwrap());
    }

    #[test]
    fn rtt_measurement_runs() {
        let h = measure_rtt(200, 100, Tuning::default()).unwrap();
        assert_eq!(h.count(), 180);
        assert!(h.quantile(0.5) <= h.quantile(0.99));
    }

    #[tokio::test]
    async fn concurrent_load_runs() {
        let (elapsed, h) = concurrent_echo_load(50, 20).await.unwrap();
        assert_eq!(h.count(), 1000);
        assert!(elapsed > Duration::ZERO);
    }
}
