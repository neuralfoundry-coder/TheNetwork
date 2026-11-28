//! 비콘(주기적 C2 통신) 의심 점수 계산기 (std 전용)
//! 입력: 한 (출발지, 목적지) 쌍의 연결 시각(초) 목록

#[derive(Debug, Clone, PartialEq)]
pub struct BeaconScore {
    pub connections: usize,
    pub median_interval: f64,
    /// 간격의 MAD / 중앙값 — 작을수록 규칙적
    pub dispersion: f64,
    /// 0.0(무작위) ~ 1.0(완벽한 주기)
    pub score: f64,
}

fn median(v: &mut [f64]) -> f64 {
    v.sort_by(|a, b| a.partial_cmp(b).unwrap());
    let n = v.len();
    if n % 2 == 1 { v[n / 2] } else { (v[n / 2 - 1] + v[n / 2]) / 2.0 }
}

/// `min_conn` 미만이면 판단 보류(None).
/// 지터(jitter)에 강하도록 표준편차 대신 중앙값 절대 편차(MAD)를 쓴다.
pub fn score(timestamps: &[f64], min_conn: usize) -> Option<BeaconScore> {
    if timestamps.len() < min_conn.max(3) {
        return None;
    }
    let mut ts = timestamps.to_vec();
    ts.sort_by(|a, b| a.partial_cmp(b).unwrap());
    let mut iv: Vec<f64> = ts.windows(2).map(|w| w[1] - w[0]).filter(|d| *d > 0.0).collect();
    if iv.len() < 2 {
        return None;
    }
    let med = median(&mut iv);
    let mut dev: Vec<f64> = iv.iter().map(|d| (d - med).abs()).collect();
    let mad = median(&mut dev);
    let dispersion = if med > 0.0 { mad / med } else { f64::INFINITY };
    // 규칙성(분산 작음)과 표본 수(많을수록 확신)를 결합
    let regularity = (1.0 - dispersion).clamp(0.0, 1.0);
    let volume = (iv.len() as f64 / 50.0).min(1.0);
    Some(BeaconScore {
        connections: ts.len(),
        median_interval: med,
        dispersion,
        score: regularity * (0.5 + 0.5 * volume),
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    /// 결정적 의사난수(LCG) — 외부 크레이트 없이 테스트 데이터 생성
    fn lcg(seed: &mut u64) -> f64 {
        *seed = seed.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407);
        ((*seed >> 33) as f64) / (u32::MAX as f64 / 2.0)
    }

    #[test]
    fn regular_beacon_with_jitter_scores_high() {
        let mut s = 7u64;
        let mut t = 0.0;
        let ts: Vec<f64> = (0..100).map(|_| { t += 60.0 + (lcg(&mut s) - 0.5) * 6.0; t }).collect();
        let r = score(&ts, 10).unwrap();
        assert!((r.median_interval - 60.0).abs() < 3.0);
        assert!(r.score > 0.9, "{r:?}");
    }

    #[test]
    fn human_browsing_scores_low() {
        let mut s = 42u64;
        let mut t = 0.0;
        let ts: Vec<f64> = (0..100).map(|_| { t += 1.0 + lcg(&mut s).powi(3) * 600.0; t }).collect();
        let r = score(&ts, 10).unwrap();
        assert!(r.score < 0.5, "{r:?}");
    }

    #[test]
    fn too_few_samples() {
        assert!(score(&[0.0, 60.0, 120.0], 10).is_none());
    }

    #[test]
    fn unsorted_input_is_handled() {
        let ts = [300.0, 0.0, 120.0, 60.0, 240.0, 180.0];
        let r = score(&ts, 3).unwrap();
        assert_eq!(r.median_interval, 60.0);
        assert_eq!(r.dispersion, 0.0);
    }
}
