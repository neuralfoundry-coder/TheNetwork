//! 토큰 버킷과 출발지 IP별 레이트 리미터 (std 전용)
use std::collections::HashMap;
use std::net::IpAddr;

/// 초당 `rate` 개 토큰이 채워지고 최대 `burst` 개까지 쌓이는 버킷.
/// 시간은 호출자가 넘긴다(테스트 가능성, 단조 시계 사용 권장).
#[derive(Debug, Clone)]
pub struct TokenBucket {
    rate: f64,
    burst: f64,
    tokens: f64,
    last: f64, // 초 단위 시각
}

impl TokenBucket {
    pub fn new(rate: f64, burst: f64, now: f64) -> Self {
        Self { rate, burst, tokens: burst, last: now }
    }

    /// 비용 `cost` 만큼 소비할 수 있으면 true.
    pub fn allow(&mut self, now: f64, cost: f64) -> bool {
        let elapsed = (now - self.last).max(0.0);
        self.tokens = (self.tokens + elapsed * self.rate).min(self.burst);
        self.last = now;
        if self.tokens >= cost {
            self.tokens -= cost;
            true
        } else {
            false
        }
    }
}

/// 출발지별 버킷. 메모리 고갈을 막기 위해 추적 개수에 상한을 둔다.
pub struct PerIpLimiter {
    rate: f64,
    burst: f64,
    max_entries: usize,
    idle_secs: f64,
    buckets: HashMap<IpAddr, TokenBucket>,
}

#[derive(Debug, PartialEq, Eq)]
pub enum Verdict {
    Allow,
    Drop,
    /// 테이블이 가득 차 새 출발지를 추적하지 못함 — 보수적으로 차단
    TableFull,
}

impl PerIpLimiter {
    pub fn new(rate: f64, burst: f64, max_entries: usize, idle_secs: f64) -> Self {
        Self { rate, burst, max_entries, idle_secs, buckets: HashMap::new() }
    }

    pub fn check(&mut self, ip: IpAddr, now: f64) -> Verdict {
        if !self.buckets.contains_key(&ip) && self.buckets.len() >= self.max_entries {
            self.evict_idle(now);
            if self.buckets.len() >= self.max_entries {
                return Verdict::TableFull;
            }
        }
        let (rate, burst) = (self.rate, self.burst);
        let b = self.buckets.entry(ip).or_insert_with(|| TokenBucket::new(rate, burst, now));
        if b.allow(now, 1.0) { Verdict::Allow } else { Verdict::Drop }
    }

    /// `idle_secs` 이상 갱신되지 않은 엔트리 제거
    pub fn evict_idle(&mut self, now: f64) {
        let idle = self.idle_secs;
        self.buckets.retain(|_, b| now - b.last < idle);
    }

    pub fn tracked(&self) -> usize {
        self.buckets.len()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn ip(s: &str) -> IpAddr { s.parse().unwrap() }

    #[test]
    fn burst_then_refill() {
        let mut b = TokenBucket::new(10.0, 5.0, 0.0);
        for _ in 0..5 { assert!(b.allow(0.0, 1.0)); }
        assert!(!b.allow(0.0, 1.0));      // 버스트 소진
        assert!(b.allow(0.1, 1.0));       // 0.1초 → 토큰 1개 충전
        assert!(!b.allow(0.1, 1.0));
    }

    #[test]
    fn tokens_capped_at_burst() {
        let mut b = TokenBucket::new(100.0, 3.0, 0.0);
        let ok = (0..10).filter(|_| b.allow(100.0, 1.0)).count();
        assert_eq!(ok, 3);
    }

    #[test]
    fn per_ip_isolation() {
        let mut l = PerIpLimiter::new(1.0, 2.0, 100, 60.0);
        assert_eq!(l.check(ip("192.0.2.1"), 0.0), Verdict::Allow);
        assert_eq!(l.check(ip("192.0.2.1"), 0.0), Verdict::Allow);
        assert_eq!(l.check(ip("192.0.2.1"), 0.0), Verdict::Drop);
        // 다른 출발지는 영향 없음
        assert_eq!(l.check(ip("198.51.100.7"), 0.0), Verdict::Allow);
    }

    #[test]
    fn table_full_and_eviction() {
        let mut l = PerIpLimiter::new(1.0, 1.0, 2, 10.0);
        assert_eq!(l.check(ip("10.0.0.1"), 0.0), Verdict::Allow);
        assert_eq!(l.check(ip("10.0.0.2"), 0.0), Verdict::Allow);
        assert_eq!(l.check(ip("10.0.0.3"), 1.0), Verdict::TableFull);
        // 10초 이상 지나면 유휴 엔트리 정리 후 수용
        assert_eq!(l.check(ip("10.0.0.3"), 20.0), Verdict::Allow);
        assert_eq!(l.tracked(), 1);
    }
}
