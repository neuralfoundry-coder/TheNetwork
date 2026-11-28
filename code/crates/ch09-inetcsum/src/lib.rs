//! 인터넷 체크섬(RFC 1071)과 ICMP Echo 메시지 구성·검증
/// 16비트 1의 보수 합의 1의 보수
pub fn checksum(data: &[u8]) -> u16 {
    let mut sum: u32 = 0;
    let mut chunks = data.chunks_exact(2);
    for c in &mut chunks {
        sum += u16::from_be_bytes([c[0], c[1]]) as u32;
    }
    if let [last] = chunks.remainder() {
        sum += (*last as u32) << 8; // 홀수 길이는 0으로 패딩
    }
    while sum >> 16 != 0 {
        sum = (sum & 0xffff) + (sum >> 16); // 캐리 되돌려 더하기
    }
    !(sum as u16)
}

/// ICMP Echo Request(Type 8) 메시지를 만든다.
pub fn echo_request(id: u16, seq: u16, payload: &[u8]) -> Vec<u8> {
    let mut m = vec![8, 0, 0, 0];
    m.extend_from_slice(&id.to_be_bytes());
    m.extend_from_slice(&seq.to_be_bytes());
    m.extend_from_slice(payload);
    let c = checksum(&m);
    m[2..4].copy_from_slice(&c.to_be_bytes());
    m
}

/// 수신 메시지 검증: 체크섬 필드를 포함해 다시 계산하면 0이어야 한다.
pub fn verify(msg: &[u8]) -> bool {
    checksum(msg) == 0
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn rfc1071_example() {
        // RFC 1071 §3 예제 바이트
        let d = [0x00, 0x01, 0xf2, 0x03, 0xf4, 0xf5, 0xf6, 0xf7];
        assert_eq!(checksum(&d), !0xddf2u16);
    }
    #[test]
    fn echo_roundtrip() {
        let m = echo_request(0x1234, 1, b"TheNetwork");
        assert!(verify(&m));
        let mut bad = m.clone();
        bad[9] ^= 0x01;
        assert!(!verify(&bad));
    }
}
