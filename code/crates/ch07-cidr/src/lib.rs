//! CIDR 계산기: 네트워크/브로드캐스트/호스트 범위와 서브넷 분할
use std::net::Ipv4Addr;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Cidr {
    pub addr: u32,
    pub len: u8,
}

impl Cidr {
    /// "172.16.45.130/27" 형식을 파싱한다.
    pub fn parse(s: &str) -> Option<Cidr> {
        let (a, l) = s.split_once('/')?;
        let ip: Ipv4Addr = a.parse().ok()?;
        let len: u8 = l.parse().ok()?;
        (len <= 32).then_some(Cidr { addr: u32::from(ip), len })
    }
    pub fn mask(&self) -> u32 {
        if self.len == 0 { 0 } else { u32::MAX << (32 - self.len) }
    }
    pub fn network(&self) -> Ipv4Addr { Ipv4Addr::from(self.addr & self.mask()) }
    pub fn broadcast(&self) -> Ipv4Addr { Ipv4Addr::from(self.addr | !self.mask()) }
    /// 사용 가능한 호스트 수 (/31은 RFC 3021 점대점, /32는 호스트 경로)
    pub fn usable_hosts(&self) -> u64 {
        match self.len {
            32 => 1,
            31 => 2,
            l => (1u64 << (32 - l)) - 2,
        }
    }
    pub fn contains(&self, ip: Ipv4Addr) -> bool {
        (u32::from(ip) & self.mask()) == (self.addr & self.mask())
    }
    /// 접두사를 new_len 길이의 서브넷들로 분할한다.
    pub fn subnets(&self, new_len: u8) -> Vec<Cidr> {
        assert!(new_len >= self.len && new_len <= 32);
        let base = self.addr & self.mask();
        let step = 1u64 << (32 - new_len);
        let count = 1u64 << (new_len - self.len);
        (0..count)
            .map(|i| Cidr { addr: (base as u64 + i * step) as u32, len: new_len })
            .collect()
    }
}

/// 최장 접두사 일치: 테이블에서 ip와 일치하는 가장 긴 접두사의 인덱스
pub fn longest_match(table: &[Cidr], ip: Ipv4Addr) -> Option<usize> {
    table
        .iter()
        .enumerate()
        .filter(|(_, c)| c.contains(ip))
        .max_by_key(|(_, c)| c.len)
        .map(|(i, _)| i)
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn slash27() {
        let c = Cidr::parse("172.16.45.130/27").unwrap();
        assert_eq!(c.network(), Ipv4Addr::new(172, 16, 45, 128));
        assert_eq!(c.broadcast(), Ipv4Addr::new(172, 16, 45, 159));
        assert_eq!(c.usable_hosts(), 30);
    }
    #[test]
    fn split_and_lpm() {
        let c = Cidr::parse("10.40.8.0/22").unwrap();
        assert_eq!(c.subnets(24).len(), 4);
        let t = [
            Cidr::parse("0.0.0.0/0").unwrap(),
            Cidr::parse("10.0.0.0/8").unwrap(),
            Cidr::parse("10.1.2.0/24").unwrap(),
        ];
        assert_eq!(longest_match(&t, Ipv4Addr::new(10, 1, 2, 77)), Some(2));
        assert_eq!(longest_match(&t, Ipv4Addr::new(8, 8, 8, 8)), Some(0));
    }
}
