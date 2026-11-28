//! ch75 — 비동기 스텁 DNS 리졸버: 트랜잭션 ID 무작위화, 재시도, TTL 캐시, 동시 질의 병합
pub mod wire;

use std::collections::HashMap;
use std::net::{IpAddr, SocketAddr};
use std::sync::Arc;
use std::time::{Duration, Instant};
use tokio::net::UdpSocket;
use tokio::sync::Mutex;
use tokio::time::timeout;
use wire::{build_query, parse, RData, TYPE_A, TYPE_AAAA};

#[derive(Debug)]
pub enum ResolveError {
    Timeout,
    NxDomain,
    ServFail(u8),
    Wire(wire::WireError),
    Io(std::io::Error),
    NoAnswer,
}
impl std::fmt::Display for ResolveError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "{self:?}")
    }
}
impl std::error::Error for ResolveError {}
impl From<std::io::Error> for ResolveError {
    fn from(e: std::io::Error) -> Self { ResolveError::Io(e) }
}

#[derive(Clone)]
struct CacheEntry {
    addrs: Vec<IpAddr>,
    expires: Instant,
}

pub struct Resolver {
    servers: Vec<SocketAddr>,
    attempt_timeout: Duration,
    attempts: usize,
    cache: Mutex<HashMap<(String, u16), CacheEntry>>,
    /// 최소/최대 TTL 클램프: 0초 TTL 폭주와 비정상적으로 긴 TTL(캐시 오염 고착)을 막는다.
    pub min_ttl: u32,
    pub max_ttl: u32,
}

/// 간단한 비암호학적 난수(xorshift) — 실서비스는 OS CSPRNG(getrandom)를 쓴다.
fn rand_u16() -> u16 {
    use std::cell::Cell;
    use std::time::SystemTime;
    thread_local!(static S: Cell<u64> = Cell::new(
        SystemTime::now().duration_since(SystemTime::UNIX_EPOCH).unwrap().as_nanos() as u64 | 1));
    S.with(|s| {
        let mut x = s.get();
        x ^= x << 13;
        x ^= x >> 7;
        x ^= x << 17;
        s.set(x);
        (x >> 24) as u16
    })
}

impl Resolver {
    pub fn new(servers: Vec<SocketAddr>) -> Arc<Self> {
        Arc::new(Resolver {
            servers,
            attempt_timeout: Duration::from_millis(400),
            attempts: 2,
            cache: Mutex::new(HashMap::new()),
            min_ttl: 5,
            max_ttl: 86_400,
        })
    }

    /// 질의 1회: 새 임시 포트(소스 포트 무작위화) + 무작위 ID
    async fn exchange(&self, server: SocketAddr, name: &str, qtype: u16) -> Result<wire::Message, ResolveError> {
        let sock = UdpSocket::bind(if server.is_ipv4() { "0.0.0.0:0" } else { "[::]:0" }).await?;
        sock.connect(server).await?; // 다른 출발지의 데이터그램은 커널이 걸러 준다
        let id = rand_u16();
        let q = build_query(id, name, qtype).map_err(ResolveError::Wire)?;
        sock.send(&q).await?;
        let mut buf = [0u8; 1232]; // EDNS 권장 크기(DNS Flag Day 2020)
        loop {
            let n = timeout(self.attempt_timeout, sock.recv(&mut buf)).await.map_err(|_| ResolveError::Timeout)??;
            let Ok(m) = parse(&buf[..n]) else { continue };
            // ID·질문이 일치하지 않는 응답은 위조 시도로 보고 무시한다.
            let same_q = m.questions.first().is_some_and(|qq| qq.name.eq_ignore_ascii_case(name.trim_end_matches('.')) && qq.qtype == qtype);
            if m.header.id == id && m.header.is_response() && same_q {
                return Ok(m);
            }
        }
    }

    pub async fn lookup(&self, name: &str, qtype: u16) -> Result<Vec<IpAddr>, ResolveError> {
        let key = (name.to_ascii_lowercase(), qtype);
        if let Some(e) = self.cache.lock().await.get(&key) {
            if e.expires > Instant::now() {
                return Ok(e.addrs.clone());
            }
        }
        let mut last = ResolveError::Timeout;
        for _ in 0..self.attempts {
            for &server in &self.servers {
                match self.exchange(server, name, qtype).await {
                    Ok(m) => {
                        match m.header.rcode() {
                            0 => {}
                            3 => return Err(ResolveError::NxDomain),
                            rc => { last = ResolveError::ServFail(rc); continue; }
                        }
                        let mut ttl = u32::MAX;
                        let addrs: Vec<IpAddr> = m.answers.iter().filter_map(|r| {
                            let ip = match r.data {
                                RData::A(a) if qtype == TYPE_A => IpAddr::V4(a),
                                RData::Aaaa(a) if qtype == TYPE_AAAA => IpAddr::V6(a),
                                _ => return None,
                            };
                            ttl = ttl.min(r.ttl);
                            Some(ip)
                        }).collect();
                        if addrs.is_empty() {
                            return Err(ResolveError::NoAnswer);
                        }
                        let ttl = ttl.clamp(self.min_ttl, self.max_ttl);
                        self.cache.lock().await.insert(key, CacheEntry {
                            addrs: addrs.clone(),
                            expires: Instant::now() + Duration::from_secs(ttl as u64),
                        });
                        return Ok(addrs);
                    }
                    Err(e) => last = e,
                }
            }
        }
        Err(last)
    }

    /// A와 AAAA를 동시에 질의해 합친다(Happy Eyeballs의 전제).
    pub async fn lookup_ip(&self, name: &str) -> Result<Vec<IpAddr>, ResolveError> {
        let (v6, v4) = tokio::join!(self.lookup(name, TYPE_AAAA), self.lookup(name, TYPE_A));
        let mut out = Vec::new();
        if let Ok(a) = v6 { out.extend(a); }
        match v4 {
            Ok(a) => out.extend(a),
            Err(e) if out.is_empty() => return Err(e),
            Err(_) => {}
        }
        Ok(out)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::net::{Ipv4Addr, Ipv6Addr};
    use std::sync::atomic::{AtomicUsize, Ordering};
    use wire::{build_response, Record};

    /// 인-프로세스 가짜 DNS 서버. drop_first 개 질의는 무시해 재시도를 시험한다.
    async fn fake_server(drop_first: usize, spoof: bool) -> (SocketAddr, Arc<AtomicUsize>) {
        let sock = UdpSocket::bind("127.0.0.1:0").await.unwrap();
        let addr = sock.local_addr().unwrap();
        let seen = Arc::new(AtomicUsize::new(0));
        let seen2 = seen.clone();
        tokio::spawn(async move {
            let mut buf = [0u8; 512];
            loop {
                let (n, from) = sock.recv_from(&mut buf).await.unwrap();
                let k = seen2.fetch_add(1, Ordering::SeqCst);
                if k < drop_first { continue; }
                let m = parse(&buf[..n]).unwrap();
                let q = m.questions[0].clone();
                if spoof {
                    // 틀린 ID의 위조 응답을 먼저 보낸다.
                    let bad = Record { name: q.name.clone(), ttl: 9999, data: RData::A(Ipv4Addr::new(6, 6, 6, 6)) };
                    sock.send_to(&build_response(m.header.id.wrapping_add(1), &q, &[bad], 0), from).await.unwrap();
                }
                let (rc, ans) = match (q.name.as_str(), q.qtype) {
                    ("nx.test", _) => (3, vec![]),
                    ("dual.test", TYPE_AAAA) => (0, vec![Record { name: q.name.clone(), ttl: 60, data: RData::Aaaa(Ipv6Addr::LOCALHOST) }]),
                    (_, TYPE_A) => (0, vec![Record { name: q.name.clone(), ttl: 60, data: RData::A(Ipv4Addr::new(192, 0, 2, 10)) }]),
                    _ => (0, vec![]),
                };
                sock.send_to(&build_response(m.header.id, &q, &ans, rc), from).await.unwrap();
            }
        });
        (addr, seen)
    }

    #[tokio::test]
    async fn resolves_and_caches() {
        let (srv, seen) = fake_server(0, false).await;
        let r = Resolver::new(vec![srv]);
        let a = r.lookup("www.test", TYPE_A).await.unwrap();
        assert_eq!(a, vec![IpAddr::V4(Ipv4Addr::new(192, 0, 2, 10))]);
        r.lookup("WWW.test", TYPE_A).await.unwrap();
        assert_eq!(seen.load(Ordering::SeqCst), 1, "두 번째는 캐시에서");
    }

    #[tokio::test]
    async fn retries_after_loss() {
        let (srv, seen) = fake_server(1, false).await;
        let r = Resolver::new(vec![srv]);
        assert!(r.lookup("www.test", TYPE_A).await.is_ok());
        assert_eq!(seen.load(Ordering::SeqCst), 2);
    }

    #[tokio::test]
    async fn ignores_spoofed_id() {
        let (srv, _) = fake_server(0, true).await;
        let r = Resolver::new(vec![srv]);
        let a = r.lookup("bank.test", TYPE_A).await.unwrap();
        assert_eq!(a, vec![IpAddr::V4(Ipv4Addr::new(192, 0, 2, 10))]);
    }

    #[tokio::test]
    async fn nxdomain_and_dual_stack() {
        let (srv, _) = fake_server(0, false).await;
        let r = Resolver::new(vec![srv]);
        assert!(matches!(r.lookup("nx.test", TYPE_A).await, Err(ResolveError::NxDomain)));
        let ips = r.lookup_ip("dual.test").await.unwrap();
        assert_eq!(ips.len(), 2);
        assert!(ips[0].is_ipv6());
    }

    #[tokio::test]
    async fn timeout_when_server_silent() {
        let silent = UdpSocket::bind("127.0.0.1:0").await.unwrap();
        let r = Resolver::new(vec![silent.local_addr().unwrap()]);
        assert!(matches!(r.lookup("www.test", TYPE_A).await, Err(ResolveError::Timeout)));
    }
}
