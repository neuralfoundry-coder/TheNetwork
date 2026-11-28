//! 세션별 요청 리듬(간격 변동성·팬아웃)으로 "기계 속도" 세션을 점수화하는 방어용 탐지기.
use std::collections::{HashMap, HashSet};

#[derive(Debug, Clone)]
pub struct Event { pub session: String, pub ts_ms: u64, pub target: String }

#[derive(Debug, Clone, PartialEq)]
pub struct Verdict { pub session: String, pub n: usize, pub median_gap_ms: u64, pub cv: f64, pub fanout: usize, pub score: u32 }

pub struct Config { pub min_events: usize, pub fast_gap_ms: u64, pub low_cv: f64, pub fanout: usize }
impl Default for Config { fn default() -> Self { Self { min_events: 20, fast_gap_ms: 300, low_cv: 0.35, fanout: 30 } } }

pub fn analyze(events: &[Event], cfg: &Config) -> Vec<Verdict> {
    let mut by: HashMap<&str, Vec<&Event>> = HashMap::new();
    for e in events { by.entry(&e.session).or_default().push(e); }
    let mut out = Vec::new();
    for (s, mut evs) in by {
        if evs.len() < cfg.min_events { continue; }
        evs.sort_by_key(|e| e.ts_ms);
        let mut gaps: Vec<u64> = evs.windows(2).map(|w| w[1].ts_ms - w[0].ts_ms).collect();
        let mean = gaps.iter().sum::<u64>() as f64 / gaps.len() as f64;
        let var = gaps.iter().map(|&g| (g as f64 - mean).powi(2)).sum::<f64>() / gaps.len() as f64;
        let cv = if mean > 0.0 { var.sqrt() / mean } else { 0.0 };
        gaps.sort_unstable();
        let median = gaps[gaps.len() / 2];
        let fanout = evs.iter().map(|e| e.target.as_str()).collect::<HashSet<_>>().len();
        let mut score = 0;
        if median <= cfg.fast_gap_ms { score += 1; }
        if cv <= cfg.low_cv { score += 1; }
        if fanout >= cfg.fanout { score += 1; }
        out.push(Verdict { session: s.to_string(), n: evs.len(), median_gap_ms: median, cv, fanout, score });
    }
    out.sort_by(|a, b| b.score.cmp(&a.score).then(a.session.cmp(&b.session)));
    out
}

#[cfg(test)]
mod tests {
    use super::*;
    fn ev(s: &str, t: u64, tg: &str) -> Event { Event { session: s.into(), ts_ms: t, target: tg.into() } }

    #[test]
    fn machine_session_scores_high() {
        let mut v = Vec::new();
        for i in 0..60 { v.push(ev("bot", i * 120, &format!("svc{i}"))); }
        // 사람: 불규칙 간격, 같은 몇 개 대상
        let mut t = 0;
        for i in 0..30 { t += 400 + (i * 7919 % 5000) as u64; v.push(ev("human", t, &format!("svc{}", i % 3))); }
        let r = analyze(&v, &Config::default());
        assert_eq!(r[0].session, "bot");
        assert_eq!(r[0].score, 3);
        let h = r.iter().find(|x| x.session == "human").unwrap();
        assert_eq!(h.score, 0);
    }

    #[test]
    fn short_sessions_ignored() {
        let v: Vec<_> = (0..5).map(|i| ev("s", i * 10, "a")).collect();
        assert!(analyze(&v, &Config::default()).is_empty());
    }
}
