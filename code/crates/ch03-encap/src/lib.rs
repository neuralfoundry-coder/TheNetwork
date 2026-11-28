//! 캡슐화 데모: 애플리케이션 데이터 → UDP → IPv4 → 이더넷 프레임.
//! 각 계층은 자기 헤더만 붙이고 벗긴다(계층 독립성).

/// 인터넷 체크섬(RFC 1071): 16비트 1의 보수 합.
pub fn checksum(data: &[u8]) -> u16 {
    let mut sum: u32 = 0;
    for c in data.chunks(2) {
        let w = if c.len() == 2 { u16::from_be_bytes([c[0], c[1]]) } else { (c[0] as u16) << 8 };
        sum += w as u32;
    }
    while sum >> 16 != 0 {
        sum = (sum & 0xffff) + (sum >> 16);
    }
    !(sum as u16)
}

/// 4계층: UDP 헤더 8바이트 (체크섬은 0 = 미사용, IPv4에서 허용)
pub fn udp_encap(src: u16, dst: u16, payload: &[u8]) -> Vec<u8> {
    let len = (8 + payload.len()) as u16;
    let mut v = Vec::with_capacity(len as usize);
    v.extend_from_slice(&src.to_be_bytes());
    v.extend_from_slice(&dst.to_be_bytes());
    v.extend_from_slice(&len.to_be_bytes());
    v.extend_from_slice(&0u16.to_be_bytes());
    v.extend_from_slice(payload);
    v
}

/// 3계층: IPv4 헤더 20바이트 (옵션 없음, 프로토콜 17 = UDP)
pub fn ipv4_encap(src: [u8; 4], dst: [u8; 4], ttl: u8, segment: &[u8]) -> Vec<u8> {
    let total = (20 + segment.len()) as u16;
    let mut h = vec![0x45, 0x00];
    h.extend_from_slice(&total.to_be_bytes());
    h.extend_from_slice(&[0x00, 0x01, 0x40, 0x00]); // ID=1, DF
    h.extend_from_slice(&[ttl, 17, 0, 0]);
    h.extend_from_slice(&src);
    h.extend_from_slice(&dst);
    let c = checksum(&h);
    h[10..12].copy_from_slice(&c.to_be_bytes());
    h.extend_from_slice(segment);
    h
}

/// 2계층: 이더넷 II 헤더 14바이트 (EtherType 0x0800 = IPv4). FCS는 NIC가 붙인다.
pub fn eth_encap(dst: [u8; 6], src: [u8; 6], packet: &[u8]) -> Vec<u8> {
    let mut f = Vec::with_capacity(14 + packet.len());
    f.extend_from_slice(&dst);
    f.extend_from_slice(&src);
    f.extend_from_slice(&0x0800u16.to_be_bytes());
    f.extend_from_slice(packet);
    f
}

/// 역캡슐화: 프레임에서 애플리케이션 데이터를 꺼낸다.
pub fn decap(frame: &[u8]) -> Option<&[u8]> {
    if frame.len() < 14 || frame[12..14] != [0x08, 0x00] { return None; }
    let ip = &frame[14..];
    let ihl = ((ip.first()? & 0x0f) as usize) * 4;
    if ip.len() < ihl || checksum(&ip[..ihl]) != 0 || ip[9] != 17 { return None; }
    let udp = &ip[ihl..];
    let ulen = u16::from_be_bytes([*udp.get(4)?, *udp.get(5)?]) as usize;
    udp.get(8..ulen)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn roundtrip_and_overhead() {
        let msg = b"hello";
        let f = eth_encap([0xff; 6], [2, 0, 0, 0, 0, 1],
            &ipv4_encap([10, 0, 0, 1], [10, 0, 0, 2], 64, &udp_encap(5000, 53, msg)));
        assert_eq!(f.len(), 14 + 20 + 8 + msg.len());
        assert_eq!(decap(&f), Some(&msg[..]));
    }

    #[test]
    fn corrupted_header_rejected() {
        let mut f = eth_encap([0xff; 6], [2; 6],
            &ipv4_encap([10, 0, 0, 1], [10, 0, 0, 2], 64, &udp_encap(1, 2, b"x")));
        f[14 + 8] ^= 0xff; // TTL 비트 손상
        assert_eq!(decap(&f), None);
    }

    #[test]
    fn rfc1071_example() {
        // RFC 1071 예제 바이트열의 합 0xddf2 → 보수 0x220d
        assert_eq!(checksum(&[0x00, 0x01, 0xf2, 0x03, 0xf4, 0xf5, 0xf6, 0xf7]), 0x220d);
    }
}
