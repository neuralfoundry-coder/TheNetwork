//! ch79 — eBPF/XDP 프로그램과 사용자 공간이 공유하는 타입 + 판정 로직의 순수 Rust 시뮬레이터.
//! `no_std` 로 작성해 eBPF 쪽(code/ebpf/ch79-xdp-drop)에서도 같은 정의를 쓸 수 있게 한다.
//! macOS 에서도 `cargo test` 로 판정 로직을 검증할 수 있다는 것이 이 크레이트의 목적이다.
#![no_std]

#[cfg(test)]
extern crate std;

/// XDP 반환 코드 (linux/bpf.h 의 enum xdp_action 과 같은 값)
#[repr(u32)]
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum XdpAction {
    Aborted = 0,
    Drop = 1,
    Pass = 2,
    Tx = 3,
    Redirect = 4,
}

/// 커널→사용자 공간 이벤트(PerfEventArray/RingBuf 로 전달). C와 같은 배치여야 한다.
#[repr(C)]
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct PacketLog {
    pub src_ipv4: u32, // 네트워크 바이트 순서 그대로
    pub dst_port: u16,
    pub proto: u8,
    pub action: u8,
}

pub const ETH_HDR_LEN: usize = 14;
pub const ETH_P_IPV4: u16 = 0x0800;
pub const IPPROTO_TCP: u8 = 6;
pub const IPPROTO_UDP: u8 = 17;

/// eBPF 검증기가 요구하는 방식 그대로: 접근 전에 반드시 끝 경계를 확인한다.
#[inline(always)]
fn load<const N: usize>(data: &[u8], off: usize) -> Option<[u8; N]> {
    if off + N > data.len() {
        return None;
    }
    let mut out = [0u8; N];
    out.copy_from_slice(&data[off..off + N]);
    Some(out)
}

/// 판정 정책: 차단 목록(출발지 IPv4)과 차단 포트 목록
pub trait Policy {
    fn blocked_src(&self, ip_be: u32) -> bool;
    fn blocked_port(&self, port: u16) -> bool;
}

/// XDP 프로그램 본체와 같은 판정. (Drop/Pass, 로그) 반환
pub fn decide<P: Policy>(frame: &[u8], policy: &P) -> (XdpAction, Option<PacketLog>) {
    let Some(et) = load::<2>(frame, 12) else { return (XdpAction::Aborted, None) };
    if u16::from_be_bytes(et) != ETH_P_IPV4 {
        return (XdpAction::Pass, None); // IPv6/ARP 등은 통과 (교재 범위 밖)
    }
    let Some(vihl) = load::<1>(frame, ETH_HDR_LEN) else { return (XdpAction::Aborted, None) };
    let ihl = ((vihl[0] & 0x0f) as usize) * 4;
    if ihl < 20 {
        return (XdpAction::Drop, None); // 잘못된 IHL
    }
    let Some(proto) = load::<1>(frame, ETH_HDR_LEN + 9) else { return (XdpAction::Aborted, None) };
    let Some(src) = load::<4>(frame, ETH_HDR_LEN + 12) else { return (XdpAction::Aborted, None) };
    let src = u32::from_ne_bytes(src);
    let proto = proto[0];
    let mut port = 0u16;
    if proto == IPPROTO_TCP || proto == IPPROTO_UDP {
        let Some(dp) = load::<2>(frame, ETH_HDR_LEN + ihl + 2) else { return (XdpAction::Aborted, None) };
        port = u16::from_be_bytes(dp);
    }
    let drop = policy.blocked_src(src) || (port != 0 && policy.blocked_port(port));
    let action = if drop { XdpAction::Drop } else { XdpAction::Pass };
    let log = drop.then_some(PacketLog { src_ipv4: src, dst_port: port, proto, action: action as u8 });
    (action, log)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::collections::HashSet;
    use std::vec::Vec;

    struct Sets {
        ips: HashSet<u32>,
        ports: HashSet<u16>,
    }
    impl Policy for Sets {
        fn blocked_src(&self, ip: u32) -> bool { self.ips.contains(&ip) }
        fn blocked_port(&self, p: u16) -> bool { self.ports.contains(&p) }
    }

    fn frame(src: [u8; 4], proto: u8, dport: u16) -> Vec<u8> {
        let mut f = Vec::new();
        f.extend_from_slice(&[0xff; 12]);
        f.extend_from_slice(&ETH_P_IPV4.to_be_bytes());
        let mut ip = [0u8; 20];
        ip[0] = 0x45;
        ip[9] = proto;
        ip[12..16].copy_from_slice(&src);
        ip[16..20].copy_from_slice(&[10, 0, 0, 1]);
        f.extend_from_slice(&ip);
        f.extend_from_slice(&40000u16.to_be_bytes());
        f.extend_from_slice(&dport.to_be_bytes());
        f.extend_from_slice(&[0; 16]);
        f
    }

    fn policy() -> Sets {
        Sets {
            ips: [u32::from_ne_bytes([203, 0, 113, 66])].into(),
            ports: [23u16].into(),
        }
    }

    #[test]
    fn drops_blocked_source() {
        let (a, log) = decide(&frame([203, 0, 113, 66], IPPROTO_TCP, 443), &policy());
        assert_eq!(a, XdpAction::Drop);
        assert_eq!(log.unwrap().dst_port, 443);
    }

    #[test]
    fn drops_blocked_port_passes_others() {
        assert_eq!(decide(&frame([198, 51, 100, 1], IPPROTO_TCP, 23), &policy()).0, XdpAction::Drop);
        assert_eq!(decide(&frame([198, 51, 100, 1], IPPROTO_UDP, 53), &policy()).0, XdpAction::Pass);
    }

    #[test]
    fn truncated_frames_never_panic() {
        let f = frame([1, 2, 3, 4], IPPROTO_TCP, 80);
        for n in 0..f.len() {
            let _ = decide(&f[..n], &policy()); // 어떤 길이에서도 패닉 없음
        }
        assert_eq!(decide(&f[..20], &policy()).0, XdpAction::Aborted);
    }

    #[test]
    fn non_ipv4_passes() {
        let mut f = frame([1, 2, 3, 4], IPPROTO_TCP, 80);
        f[12..14].copy_from_slice(&0x86ddu16.to_be_bytes());
        assert_eq!(decide(&f, &policy()).0, XdpAction::Pass);
    }

    #[test]
    fn log_layout_is_stable() {
        assert_eq!(core::mem::size_of::<PacketLog>(), 8);
    }
}
