//! BGP 유한 상태 기계(RFC 4271 §8)의 단순화 판. 입출력과 분리된 순수 로직이라 테스트가 쉽다.
use crate::msg::{Message, Open};
use std::net::Ipv4Addr;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum State { Idle, Connect, OpenSent, OpenConfirm, Established }

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Event {
    TcpConnected,
    Recv(Message),
    HoldTimerExpired,
    KeepaliveTimerExpired,
    Stop,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Action {
    Send(Message),
    /// 협상된 hold time(초)으로 타이머를 재설정
    ArmTimers { hold: u16 },
    Disconnect,
    Established { peer_as: u32 },
}

pub struct Fsm {
    pub state: State,
    pub local: Open,
    pub expected_peer_as: u32,
    pub hold: u16,
}

impl Fsm {
    pub fn new(asn: u32, bgp_id: Ipv4Addr, hold_time: u16, expected_peer_as: u32) -> Self {
        Fsm {
            state: State::Idle,
            local: Open { version: 4, asn, hold_time, bgp_id },
            expected_peer_as,
            hold: hold_time,
        }
    }

    fn fail(&mut self, code: u8, subcode: u8) -> Vec<Action> {
        self.state = State::Idle;
        vec![Action::Send(Message::Notification { code, subcode, data: vec![] }), Action::Disconnect]
    }

    pub fn handle(&mut self, ev: Event) -> Vec<Action> {
        use State::*;
        match (self.state, ev) {
            (_, Event::Stop) => self.fail(6, 2), // Cease / Administrative Shutdown
            (Idle | Connect, Event::TcpConnected) => {
                self.state = OpenSent;
                vec![Action::Send(Message::Open(self.local.clone())), Action::ArmTimers { hold: 240 }]
            }
            (OpenSent, Event::Recv(Message::Open(o))) => {
                if o.asn != self.expected_peer_as {
                    return self.fail(2, 2); // Bad Peer AS
                }
                if o.bgp_id == self.local.bgp_id || o.bgp_id.is_unspecified() {
                    return self.fail(2, 3); // Bad BGP Identifier
                }
                self.hold = self.local.hold_time.min(o.hold_time);
                self.state = OpenConfirm;
                vec![Action::Send(Message::Keepalive), Action::ArmTimers { hold: self.hold }]
            }
            (OpenConfirm, Event::Recv(Message::Keepalive)) => {
                self.state = Established;
                vec![Action::ArmTimers { hold: self.hold }, Action::Established { peer_as: self.expected_peer_as }]
            }
            (Established, Event::Recv(Message::Keepalive | Message::Update(_))) => {
                vec![Action::ArmTimers { hold: self.hold }]
            }
            (OpenConfirm | Established, Event::KeepaliveTimerExpired) => vec![Action::Send(Message::Keepalive)],
            (_, Event::Recv(Message::Notification { .. })) => {
                self.state = Idle;
                vec![Action::Disconnect]
            }
            (s, Event::HoldTimerExpired) if s != Idle => self.fail(4, 0),
            (Idle, _) => vec![],
            // 그 밖의 모든 조합은 FSM 오류
            _ => self.fail(5, 0),
        }
    }
}
