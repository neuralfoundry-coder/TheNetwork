//! 비콘(주기적 콜백) 탐지기 — 방어용 예제.
//! 한 (출발지, 목적지) 쌍의 연결 시각 목록을 받아 간격의 규칙성을 점수화한다.

/// 탐지 결과.
#[derive(Debug, Clone, PartialEq)]
pub struct BeaconScore {
    /// 간격 중앙값(초)
    pub median_interval: f64,
    /// 변동계수(표준편차/평균). 작을수록 규칙적.
    pub cv: f64,
    /// 중앙값 절대편차 / 중앙값. 지터에 강건한 규칙성 척도.
    pub mad_ratio: f64,
    /// 0.0~1.0 종합 점수
    pub score: f64,
}

fn median(v: &mut [f64]) -> f64 {
    v.sort_by(|a, b| a.partial_cmp(b).unwrap());
    let n = v.len();
    if n % 2 == 1 { v[n / 2] } else { (v[n / 2 - 1] + v[n / 2]) / 2.0 }
}

/// `timestamps`(초, 임의 순서)로 비콘 점수를 계산한다. 이벤트가 `min_events` 미만이면 None.
pub fn score(timestamps: &[f64], min_events: usize) -> Option<BeaconScore> {
    if timestamps.len() < min_events.max(3) {
        return None;
    }
    let mut ts = timestamps.to_vec();
    ts.sort_by(|a, b| a.partial_cmp(b).unwrap());
    let mut iv: Vec<f64> = ts.windows(2).map(|w| w[1] - w[0]).filter(|d| *d > 0.0).collect();
    if iv.len() < 2 {
        return None;
    }
    let n = iv.len() as f64;
    let mean = iv.iter().sum::<f64>() / n;
    let var = iv.iter().map(|x| (x - mean).powi(2)).sum::<f64>() / n;
    let cv = var.sqrt() / mean;
    let med = median(&mut iv);
    let mut dev: Vec<f64> = iv.iter().map(|x| (x - med).abs()).collect();
    let mad_ratio = median(&mut dev) / med;
    // 두 척도를 0~1로 사상해 평균. 이상치(가끔 누락된 비콘)에 대해서는 MAD가 버텨 준다.
    let s_cv = (1.0 - cv).clamp(0.0, 1.0);
    let s_mad = (1.0 - mad_ratio * 5.0).clamp(0.0, 1.0);
    Some(BeaconScore { median_interval: med, cv, mad_ratio, score: (s_cv + s_mad) / 2.0 })
}

#[cfg(test)]
mod tests {
    use super::*;

    // 간단한 결정적 의사난수(LCG)로 지터 생성
    fn lcg(seed: &mut u64) -> f64 {
        *seed = seed.wrapping_mul(6364136223846793005).wrapping_add(1);
        ((*seed >> 33) as f64) / ((1u64 << 31) as f64)
    }

    #[test]
    fn perfect_beacon_scores_high() {
        let ts: Vec<f64> = (0..50).map(|i| i as f64 * 60.0).collect();
        let s = score(&ts, 10).unwrap();
        assert!((s.median_interval - 60.0).abs() < 1e-9);
        assert!(s.score > 0.99);
    }

    #[test]
    fn jittered_beacon_still_detected() {
        let mut seed = 7;
        let ts: Vec<f64> = (0..100).map(|i| i as f64 * 300.0 + lcg(&mut seed) * 30.0).collect();
        let s = score(&ts, 10).unwrap();
        assert!(s.score > 0.7, "{s:?}");
    }

    #[test]
    fn missed_beacons_tolerated_by_mad() {
        let mut ts: Vec<f64> = (0..60).map(|i| i as f64 * 60.0).collect();
        ts.retain(|t| (*t as i64) % 600 != 0 || *t == 0.0); // 10번에 한 번 누락
        let s = score(&ts, 10).unwrap();
        assert!(s.mad_ratio < 0.01);
    }

    #[test]
    fn human_browsing_scores_low() {
        let mut seed = 42;
        let mut t = 0.0;
        let ts: Vec<f64> = (0..100).map(|_| { t += -(1.0 - lcg(&mut seed)).ln() * 40.0; t }).collect();
        let s = score(&ts, 10).unwrap();
        assert!(s.score < 0.4, "{s:?}");
    }

    #[test]
    fn too_few_events() {
        assert!(score(&[1.0, 2.0], 10).is_none());
        assert!(score(&[1.0; 20], 10).is_none());
    }
}
