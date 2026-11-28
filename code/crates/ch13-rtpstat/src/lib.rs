//! RTP 헤더 파싱과 RFC 3550 손실·지터 통계
#[derive(Debug, PartialEq)]
pub struct RtpHeader {
    pub marker: bool,
    pub payload_type: u8,
    pub seq: u16,
    pub timestamp: u32,
    pub ssrc: u32,
}

pub fn parse(p: &[u8]) -> Option<RtpHeader> {
    if p.len() < 12 || p[0] >> 6 != 2 {
        return None; // 버전 2가 아니면 RTP가 아니다
    }
    let cc = (p[0] & 0x0f) as usize;
    if p.len() < 12 + 4 * cc {
        return None;
    }
    Some(RtpHeader {
        marker: p[1] & 0x80 != 0,
        payload_type: p[1] & 0x7f,
        seq: u16::from_be_bytes([p[2], p[3]]),
        timestamp: u32::from_be_bytes([p[4], p[5], p[6], p[7]]),
        ssrc: u32::from_be_bytes([p[8], p[9], p[10], p[11]]),
    })
}

/// 수신 통계 (RFC 3550 부록 A.3, A.8 단순화)
#[derive(Default)]
pub struct Stats {
    base_seq: Option<u16>,
    max_seq: u16,
    received: u32,
    last_transit: Option<i64>,
    pub jitter: f64, // 타임스탬프 단위
}

impl Stats {
    /// arrival: 도착 시각을 RTP 클록 단위로 환산한 값
    pub fn update(&mut self, h: &RtpHeader, arrival: i64) {
        if self.base_seq.is_none() {
            self.base_seq = Some(h.seq);
            self.max_seq = h.seq;
        } else if h.seq.wrapping_sub(self.max_seq) < 0x8000 {
            self.max_seq = h.seq;
        }
        self.received += 1;
        let transit = arrival - h.timestamp as i64;
        if let Some(prev) = self.last_transit {
            let d = (transit - prev).abs() as f64;
            self.jitter += (d - self.jitter) / 16.0;
        }
        self.last_transit = Some(transit);
    }
    pub fn expected(&self) -> u32 {
        match self.base_seq {
            Some(b) => self.max_seq.wrapping_sub(b) as u32 + 1,
            None => 0,
        }
    }
    pub fn lost(&self) -> i64 {
        self.expected() as i64 - self.received as i64
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    fn pkt(seq: u16, ts: u32) -> Vec<u8> {
        let mut p = vec![0x80, 0x00];
        p.extend_from_slice(&seq.to_be_bytes());
        p.extend_from_slice(&ts.to_be_bytes());
        p.extend_from_slice(&0x3a9f21c0u32.to_be_bytes());
        p
    }
    #[test]
    fn loss_and_jitter() {
        let mut s = Stats::default();
        // 8 kHz 음성, 20 ms = 160 틱. seq 3 손실, 도착은 흔들림
        let arrivals = [(1u16, 0u32, 1000i64), (2, 160, 1170), (4, 480, 1475), (5, 640, 1650)];
        for (seq, ts, at) in arrivals {
            s.update(&parse(&pkt(seq, ts)).unwrap(), at);
        }
        assert_eq!(s.expected(), 5);
        assert_eq!(s.lost(), 1);
        assert!(s.jitter > 0.0 && s.jitter < 10.0);
    }
    #[test]
    fn reject_non_rtp() {
        assert!(parse(&[0x40; 12]).is_none());
    }
}
