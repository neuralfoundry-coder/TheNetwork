//! ch80 — 미니 IDS: 슬라이딩 윈도 기반 포트 스캔·SYN 플러드·수평 스캔 탐지
//! 입력은 "패킷 요약"(ch74) 이며, 라이브 캡처/pcap/플로 로그 어디서 와도 된다.
use ch74_pktparse::{summarize, Proto, Summary};
use std::collections::{HashMap, HashSet, VecDeque};
use std::net::IpAddr;
use std::time::Duration;

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Alert {
    /// 한 출발지가 한 목적지의 많은 포트를 짧은 시간에 두드림 (수직 스캔)
    VerticalScan { src: IpAddr, dst: IpAddr, ports: usize },
    /// 한 출발지가 많은 호스트의 같은 포트를 두드림 (수평 스캔·웜 전파)
    HorizontalScan { src: IpAddr, port: u16, hosts: usize },
    /// 한 목적지에 SYN이 몰리는데 완료(ACK)가 거의 없음
    SynFlood { dst: IpAddr, syns: usize },
}

#[derive(Debug, Clone)]
pub struct Config {
    pub window: Duration,
    pub vertical_ports: usize,
    pub horizontal_hosts: usize,
    pub syn_flood: usize,
    /// 오탐 억제: 이 출발지는 탐지하지 않는다(취약점 스캐너, 모니터링 서버)
    pub allowlist: HashSet<IpAddr>,
    /// 같은 경보를 다시 내기까지의 시간(경보 폭주 방지)
    pub cooldown: Duration,
    /// 추적할 최대 출발지 수 — 상태 테이블 고갈 공격 방어
    pub max_sources: usize,
}

impl Default for Config {
    fn default() -> Self {
        Config {
            window: Duration::from_secs(10),
            vertical_ports: 20,
            horizontal_hosts: 20,
            syn_flood: 200,
            allowlist: HashSet::new(),
            cooldown: Duration::from_secs(60),
            max_sources: 100_000,
        }
    }
}

/// 시각(ts)과 함께 들어온 연결 시도
#[derive(Debug, Clone, Copy)]
struct Probe {
    ts: Duration,
    dst: IpAddr,
    port: u16,
}

#[derive(Default)]
struct SrcState {
    probes: VecDeque<Probe>,
}

pub struct Detector {
    cfg: Config,
    by_src: HashMap<IpAddr, SrcState>,
    syn_by_dst: HashMap<IpAddr, VecDeque<Duration>>,
    last_alert: HashMap<String, Duration>,
    pub dropped_sources: u64,
}

impl Detector {
    pub fn new(cfg: Config) -> Self {
        Detector { cfg, by_src: HashMap::new(), syn_by_dst: HashMap::new(), last_alert: HashMap::new(), dropped_sources: 0 }
    }

    fn rate_limited(&mut self, key: String, now: Duration) -> bool {
        match self.last_alert.get(&key) {
            Some(&t) if now.saturating_sub(t) < self.cfg.cooldown => true,
            _ => {
                self.last_alert.insert(key, now);
                false
            }
        }
    }

    /// 연결 시도 한 건(SYN, 또는 UDP 첫 패킷)을 넣는다.
    pub fn observe(&mut self, ts: Duration, src: IpAddr, dst: IpAddr, port: u16) -> Vec<Alert> {
        let mut alerts = Vec::new();
        // SYN 플러드는 출발지 위조가 흔하므로 목적지 기준으로 센다(허용 목록 무시)
        let q = self.syn_by_dst.entry(dst).or_default();
        q.push_back(ts);
        while q.front().is_some_and(|&t| ts.saturating_sub(t) > self.cfg.window) {
            q.pop_front();
        }
        let syns = q.len();
        if syns >= self.cfg.syn_flood && !self.rate_limited(format!("flood:{dst}"), ts) {
            alerts.push(Alert::SynFlood { dst, syns });
        }

        if self.cfg.allowlist.contains(&src) {
            return alerts;
        }
        if !self.by_src.contains_key(&src) && self.by_src.len() >= self.cfg.max_sources {
            self.dropped_sources += 1; // 표 가득: 새 출발지는 세지 않고 지표만 올린다
            return alerts;
        }
        let st = self.by_src.entry(src).or_default();
        st.probes.push_back(Probe { ts, dst, port });
        let window = self.cfg.window;
        while st.probes.front().is_some_and(|p| ts.saturating_sub(p.ts) > window) {
            st.probes.pop_front();
        }
        let ports: HashSet<u16> = st.probes.iter().filter(|p| p.dst == dst).map(|p| p.port).collect();
        let hosts: HashSet<IpAddr> = st.probes.iter().filter(|p| p.port == port).map(|p| p.dst).collect();
        let (np, nh) = (ports.len(), hosts.len());
        if np >= self.cfg.vertical_ports && !self.rate_limited(format!("v:{src}:{dst}"), ts) {
            alerts.push(Alert::VerticalScan { src, dst, ports: np });
        }
        if nh >= self.cfg.horizontal_hosts && !self.rate_limited(format!("h:{src}:{port}"), ts) {
            alerts.push(Alert::HorizontalScan { src, port, hosts: nh });
        }
        alerts
    }

    /// 패킷 요약을 받아 "연결 시도"만 골라 넣는다: TCP SYN(ACK 없음) 또는 UDP
    pub fn observe_summary(&mut self, ts: Duration, s: &Summary) -> Vec<Alert> {
        match s.proto {
            Proto::Tcp { flags } if flags.syn && !flags.ack => self.observe(ts, s.src, s.dst, s.dport),
            Proto::Udp => self.observe(ts, s.src, s.dst, s.dport),
            _ => vec![],
        }
    }

    pub fn observe_frame(&mut self, ts: Duration, frame: &[u8]) -> Vec<Alert> {
        summarize(frame).map(|s| self.observe_summary(ts, &s)).unwrap_or_default()
    }

    /// 오래된 출발지 상태를 비운다(주기적으로 호출)
    pub fn gc(&mut self, now: Duration) {
        let w = self.cfg.window;
        self.by_src.retain(|_, st| st.probes.back().is_some_and(|p| now.saturating_sub(p.ts) <= w));
        self.syn_by_dst.retain(|_, q| q.back().is_some_and(|&t| now.saturating_sub(t) <= w));
    }

    pub fn tracked_sources(&self) -> usize {
        self.by_src.len()
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use etherparse::PacketBuilder;
    use std::net::{Ipv4Addr, TcpListener, TcpStream};

    fn ip(a: u8, b: u8, c: u8, d: u8) -> IpAddr { IpAddr::V4(Ipv4Addr::new(a, b, c, d)) }
    fn ms(n: u64) -> Duration { Duration::from_millis(n) }

    #[test]
    fn vertical_scan_detected_once() {
        let mut d = Detector::new(Config::default());
        let mut alerts = vec![];
        for p in 1..=100u16 {
            alerts.extend(d.observe(ms(p as u64 * 10), ip(198, 51, 100, 9), ip(10, 0, 0, 5), p));
        }
        assert_eq!(alerts, vec![Alert::VerticalScan { src: ip(198, 51, 100, 9), dst: ip(10, 0, 0, 5), ports: 20 }]);
    }

    #[test]
    fn slow_scan_evades_window() {
        // 창(10초)보다 느린 스캔은 놓친다 — 탐지 한계를 테스트로 문서화
        let mut d = Detector::new(Config::default());
        let n: usize = (1..=100u16).map(|p| d.observe(Duration::from_secs(p as u64), ip(1, 1, 1, 1), ip(10, 0, 0, 5), p).len()).sum();
        assert_eq!(n, 0);
    }

    #[test]
    fn horizontal_scan_and_allowlist() {
        let mut cfg = Config::default();
        cfg.allowlist.insert(ip(10, 9, 9, 9));
        let mut d = Detector::new(cfg);
        let mut a = vec![];
        let mut b = vec![];
        for h in 1..=30u8 {
            a.extend(d.observe(ms(h as u64), ip(203, 0, 113, 7), ip(10, 0, 1, h), 445));
            b.extend(d.observe(ms(h as u64), ip(10, 9, 9, 9), ip(10, 0, 2, h), 445));
        }
        assert!(matches!(a[0], Alert::HorizontalScan { port: 445, hosts: 20, .. }));
        assert!(b.is_empty(), "허용 목록 스캐너는 무시");
    }

    #[test]
    fn syn_flood_with_spoofed_sources() {
        let mut d = Detector::new(Config { max_sources: 50, ..Default::default() });
        let mut alerts = vec![];
        for i in 0..300u32 {
            let src = IpAddr::V4(Ipv4Addr::from(0x0a00_0000 + i));
            alerts.extend(d.observe(ms(i as u64), src, ip(10, 0, 0, 80), 80));
        }
        assert!(alerts.iter().any(|a| matches!(a, Alert::SynFlood { syns: 200, .. })));
        assert_eq!(d.tracked_sources(), 50);
        assert_eq!(d.dropped_sources, 250);
        d.gc(Duration::from_secs(60));
        assert_eq!(d.tracked_sources(), 0);
    }

    #[test]
    fn works_on_frames_and_ignores_synack() {
        let mut d = Detector::new(Config { vertical_ports: 5, ..Default::default() });
        let mut n = 0;
        for p in 1..=10u16 {
            let syn = PacketBuilder::ethernet2([1; 6], [2; 6]).ipv4([192, 0, 2, 1], [10, 0, 0, 1], 64).tcp(5555, p, 1, 1024).syn();
            let mut f = vec![];
            syn.write(&mut f, &[]).unwrap();
            n += d.observe_frame(ms(p as u64), &f).len();
            let synack = PacketBuilder::ethernet2([1; 6], [2; 6]).ipv4([10, 0, 0, 1], [192, 0, 2, 1], 64).tcp(p, 5555, 1, 1024).syn().ack(2);
            let mut f = vec![];
            synack.write(&mut f, &[]).unwrap();
            n += d.observe_frame(ms(p as u64), &f).len();
        }
        assert_eq!(n, 1);
    }

    /// 자기 자신(127.0.0.1)만 대상으로 한 연결 시도로 탐지기를 점검한다.
    #[test]
    fn self_test_against_localhost_only() {
        let open = TcpListener::bind("127.0.0.1:0").unwrap();
        let open_port = open.local_addr().unwrap().port();
        let mut d = Detector::new(Config { vertical_ports: 8, ..Default::default() });
        let mut alerts = vec![];
        let lo = ip(127, 0, 0, 1);
        let start = std::time::Instant::now();
        for off in 0..10u16 {
            let port = open_port.wrapping_add(off);
            let _ = TcpStream::connect_timeout(&(Ipv4Addr::LOCALHOST, port).into(), ms(200));
            alerts.extend(d.observe(start.elapsed(), lo, lo, port));
        }
        assert!(matches!(alerts[0], Alert::VerticalScan { ports: 8, .. }));
    }
}
