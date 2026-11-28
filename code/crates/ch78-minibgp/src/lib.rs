//! ch78 — 미니 BGP 스피커: 코덱 + FSM + tokio 세션 + 간단한 Adj-RIB-In
pub mod fsm;
pub mod msg;

use fsm::{Action, Event, Fsm, State};
use msg::{decode, encode, frame_len, Message, Prefix, Update};
use std::collections::BTreeMap;
use std::net::Ipv4Addr;
use std::time::Duration;
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::net::TcpStream;
use tokio::sync::mpsc;
use tokio::time::{sleep_until, Instant};

/// 피어에게서 받은 경로 (프리픽스 → AS 경로, 넥스트홉)
pub type Rib = BTreeMap<String, (Vec<u32>, Ipv4Addr)>;

pub struct Config {
    pub asn: u32,
    pub bgp_id: Ipv4Addr,
    pub peer_as: u32,
    pub hold_time: u16,
    /// 이 길이보다 긴(구체적인) 프리픽스는 거부 — 경로 누출·하이재킹 완화의 기본 필터
    pub max_prefix_len: u8,
    /// 수신 프리픽스 개수 상한(maximum-prefix)
    pub max_prefixes: usize,
    pub announce: Vec<Prefix>,
}

#[derive(Debug, PartialEq, Eq)]
pub enum SessionEvent {
    Established(u32),
    Route(String, Vec<u32>),
    Withdraw(String),
    Rejected(String),
    Closed(String),
}

fn apply_update(cfg: &Config, rib: &mut Rib, u: Update, ev: &mpsc::UnboundedSender<SessionEvent>) -> Result<(), (u8, u8)> {
    for p in u.withdrawn {
        if rib.remove(&p.to_string()).is_some() {
            let _ = ev.send(SessionEvent::Withdraw(p.to_string()));
        }
    }
    for p in u.nlri {
        let key = p.to_string();
        // AS 경로 첫 AS가 피어 AS가 아니면 거부, 자기 AS가 있으면 루프
        if u.as_path.first() != Some(&cfg.peer_as) || u.as_path.contains(&cfg.asn) || p.len > cfg.max_prefix_len {
            let _ = ev.send(SessionEvent::Rejected(key));
            continue;
        }
        rib.insert(key.clone(), (u.as_path.clone(), u.next_hop.unwrap()));
        let _ = ev.send(SessionEvent::Route(key, u.as_path.clone()));
        if rib.len() > cfg.max_prefixes {
            return Err((6, 1)); // Cease / Maximum Number of Prefixes Reached
        }
    }
    Ok(())
}

/// 연결된 TCP 위에서 세션 하나를 돈다. 종료 사유를 돌려준다.
pub async fn run_session(mut sock: TcpStream, cfg: Config, ev: mpsc::UnboundedSender<SessionEvent>) -> Rib {
    let mut fsm = Fsm::new(cfg.asn, cfg.bgp_id, cfg.hold_time, cfg.peer_as);
    let mut rib = Rib::new();
    let mut buf = Vec::with_capacity(8192);
    let mut tmp = [0u8; 4096];
    let far = Instant::now() + Duration::from_secs(86_400);
    let (mut hold_at, mut ka_at) = (far, far);
    let mut pending = fsm.handle(Event::TcpConnected);

    loop {
        // 1. FSM이 낸 액션 실행
        for a in pending.drain(..) {
            match a {
                Action::Send(m) => {
                    if sock.write_all(&encode(&m)).await.is_err() {
                        let _ = ev.send(SessionEvent::Closed("write".into()));
                        return rib;
                    }
                }
                Action::ArmTimers { hold } => {
                    let h = Duration::from_secs(hold.max(1) as u64);
                    hold_at = Instant::now() + h;
                    ka_at = if hold == 0 { far } else { Instant::now() + h / 3 };
                }
                Action::Established { peer_as } => {
                    let _ = ev.send(SessionEvent::Established(peer_as));
                    if !cfg.announce.is_empty() {
                        let u = Update {
                            origin: Some(0),
                            as_path: vec![cfg.asn],
                            next_hop: Some(cfg.bgp_id),
                            nlri: cfg.announce.clone(),
                            ..Default::default()
                        };
                        let _ = sock.write_all(&encode(&Message::Update(u))).await;
                    }
                }
                Action::Disconnect => {
                    let _ = ev.send(SessionEvent::Closed(format!("{:?}", fsm.state)));
                    return rib;
                }
            }
        }
        // 2. 완성된 메시지가 버퍼에 있으면 처리
        match frame_len(&buf) {
            Err(e) => { pending = vec![Action::Send(e.notification()), Action::Disconnect]; continue; }
            Ok(Some(n)) => {
                let frame: Vec<u8> = buf.drain(..n).collect();
                pending = match decode(&frame) {
                    Ok(Message::Update(u)) if fsm.state == State::Established => {
                        let mut acts = fsm.handle(Event::Recv(Message::Update(Update::default())));
                        if let Err((c, s)) = apply_update(&cfg, &mut rib, u, &ev) {
                            acts = vec![Action::Send(Message::Notification { code: c, subcode: s, data: vec![] }), Action::Disconnect];
                        }
                        acts
                    }
                    Ok(m) => fsm.handle(Event::Recv(m)),
                    Err(e) => vec![Action::Send(e.notification()), Action::Disconnect],
                };
                continue;
            }
            Ok(None) => {}
        }
        // 3. 소켓 읽기 또는 타이머
        tokio::select! {
            r = sock.read(&mut tmp) => match r {
                Ok(0) | Err(_) => { let _ = ev.send(SessionEvent::Closed("eof".into())); return rib; }
                Ok(n) => buf.extend_from_slice(&tmp[..n]),
            },
            _ = sleep_until(hold_at) => pending = fsm.handle(Event::HoldTimerExpired),
            _ = sleep_until(ka_at) => {
                ka_at = Instant::now() + Duration::from_secs(fsm.hold.max(3) as u64 / 3);
                pending = fsm.handle(Event::KeepaliveTimerExpired);
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::fsm::*;
    use super::msg::*;
    use super::*;
    use tokio::net::TcpListener;

    fn p(s: &str) -> Prefix {
        let (a, l) = s.split_once('/').unwrap();
        Prefix { addr: a.parse().unwrap(), len: l.parse().unwrap() }
    }

    #[test]
    fn open_round_trip_4byte_as() {
        let o = Open { version: 4, asn: 4_200_000_001, hold_time: 90, bgp_id: Ipv4Addr::new(10, 0, 0, 1) };
        let b = encode(&Message::Open(o.clone()));
        assert_eq!(&b[19..22], &[4, 0x5b, 0xa0]); // AS_TRANS 23456
        assert_eq!(decode(&b).unwrap(), Message::Open(o));
    }

    #[test]
    fn update_round_trip() {
        let u = Update {
            withdrawn: vec![p("198.51.100.0/24")],
            origin: Some(0),
            as_path: vec![65001, 65010],
            next_hop: Some(Ipv4Addr::new(192, 0, 2, 1)),
            nlri: vec![p("203.0.113.0/24"), p("10.0.0.0/8"), p("0.0.0.0/0")],
        };
        assert_eq!(decode(&encode(&Message::Update(u.clone()))).unwrap(), Message::Update(u));
    }

    #[test]
    fn keepalive_is_19_bytes() {
        let k = encode(&Message::Keepalive);
        assert_eq!(k.len(), 19);
        assert_eq!(decode(&k).unwrap(), Message::Keepalive);
    }

    #[test]
    fn malformed_inputs() {
        let mut k = encode(&Message::Keepalive);
        k[0] = 0;
        assert_eq!(decode(&k), Err(DecodeError::Header(1)));
        let mut k = encode(&Message::Keepalive);
        k[18] = 9;
        assert_eq!(decode(&k), Err(DecodeError::Header(3)));
        // NLRI가 있는데 NEXT_HOP이 없음
        let u = Update { origin: Some(0), as_path: vec![1], nlri: vec![p("10.0.0.0/8")], ..Default::default() };
        assert_eq!(decode(&encode(&Message::Update(u))), Err(DecodeError::Update(3)));
        // 프리픽스 길이 33
        let mut b = encode(&Message::Update(Update::default()));
        b.extend_from_slice(&[33, 1, 2, 3, 4, 5]);
        let len = b.len() as u16;
        b[16..18].copy_from_slice(&len.to_be_bytes());
        assert_eq!(decode(&b), Err(DecodeError::Update(10)));
    }

    #[test]
    fn fsm_happy_path_and_bad_as() {
        let mut f = Fsm::new(65000, Ipv4Addr::new(1, 1, 1, 1), 90, 65001);
        assert!(matches!(f.handle(Event::TcpConnected)[0], Action::Send(Message::Open(_))));
        let peer = Open { version: 4, asn: 65001, hold_time: 30, bgp_id: Ipv4Addr::new(2, 2, 2, 2) };
        f.handle(Event::Recv(Message::Open(peer.clone())));
        assert_eq!((f.state, f.hold), (State::OpenConfirm, 30));
        f.handle(Event::Recv(Message::Keepalive));
        assert_eq!(f.state, State::Established);

        let mut g = Fsm::new(65000, Ipv4Addr::new(1, 1, 1, 1), 90, 65099);
        g.handle(Event::TcpConnected);
        let a = g.handle(Event::Recv(Message::Open(peer)));
        assert_eq!(a[0], Action::Send(Message::Notification { code: 2, subcode: 2, data: vec![] }));
        assert_eq!(g.state, State::Idle);
    }

    fn cfg(asn: u32, id: [u8; 4], peer_as: u32, announce: &[&str]) -> Config {
        Config {
            asn, bgp_id: Ipv4Addr::from(id), peer_as, hold_time: 9,
            max_prefix_len: 24, max_prefixes: 100,
            announce: announce.iter().map(|s| p(s)).collect(),
        }
    }

    #[tokio::test]
    async fn two_speakers_exchange_routes() {
        let l = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = l.local_addr().unwrap();
        let (tx_a, mut rx_a) = mpsc::unbounded_channel();
        let (tx_b, mut rx_b) = mpsc::unbounded_channel();
        let a = tokio::spawn(async move {
            let (s, _) = l.accept().await.unwrap();
            run_session(s, cfg(65000, [10, 0, 0, 1], 65001, &["192.0.2.0/24"]), tx_a).await
        });
        let b = tokio::spawn(async move {
            let s = TcpStream::connect(addr).await.unwrap();
            // B는 정상 경로 하나와, 필터에 걸릴 /28 하나를 광고한다
            run_session(s, cfg(65001, [10, 0, 0, 2], 65000, &["203.0.113.0/24", "198.51.100.16/28"]), tx_b).await
        });
        assert_eq!(rx_a.recv().await.unwrap(), SessionEvent::Established(65001));
        assert_eq!(rx_b.recv().await.unwrap(), SessionEvent::Established(65000));
        assert_eq!(rx_a.recv().await.unwrap(), SessionEvent::Route("203.0.113.0/24".into(), vec![65001]));
        assert_eq!(rx_a.recv().await.unwrap(), SessionEvent::Rejected("198.51.100.16/28".into()));
        assert_eq!(rx_b.recv().await.unwrap(), SessionEvent::Route("192.0.2.0/24".into(), vec![65000]));
        a.abort();
        b.abort();
    }

    #[tokio::test]
    async fn wrong_peer_as_gets_notification() {
        let l = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = l.local_addr().unwrap();
        let (tx, mut rx) = mpsc::unbounded_channel();
        tokio::spawn(async move {
            let (s, _) = l.accept().await.unwrap();
            run_session(s, cfg(65000, [10, 0, 0, 1], 65001, &[]), tx).await
        });
        // 가짜 피어: AS 64999로 OPEN
        let mut s = TcpStream::connect(addr).await.unwrap();
        let o = Open { version: 4, asn: 64999, hold_time: 90, bgp_id: Ipv4Addr::new(9, 9, 9, 9) };
        s.write_all(&encode(&Message::Open(o))).await.unwrap();
        let mut buf = vec![0u8; 512];
        let mut got = Vec::new();
        loop {
            let n = s.read(&mut buf).await.unwrap();
            if n == 0 { break; }
            got.extend_from_slice(&buf[..n]);
        }
        let first = frame_len(&got).unwrap().unwrap();
        let notif = &got[first..];
        assert_eq!(decode(notif).unwrap(), Message::Notification { code: 2, subcode: 2, data: vec![] });
        assert!(matches!(rx.recv().await.unwrap(), SessionEvent::Closed(_)));
    }

    #[tokio::test(start_paused = true)]
    async fn hold_timer_expires_on_silent_peer() {
        let l = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = l.local_addr().unwrap();
        let (tx, mut rx) = mpsc::unbounded_channel();
        let _peer = tokio::spawn(async move {
            let s = TcpStream::connect(addr).await.unwrap();
            tokio::time::sleep(Duration::from_secs(1000)).await;
            drop(s);
        });
        let (s, _) = l.accept().await.unwrap();
        tokio::spawn(run_session(s, cfg(65000, [10, 0, 0, 1], 65001, &[]), tx));
        assert_eq!(rx.recv().await.unwrap(), SessionEvent::Closed("Idle".into()));
    }
}
