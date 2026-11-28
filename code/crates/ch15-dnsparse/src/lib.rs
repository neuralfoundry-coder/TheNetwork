//! 최소 DNS 질의 생성과 응답 헤더·질문 파싱 (RFC 1035 §4)
pub fn build_query(id: u16, name: &str, qtype: u16) -> Vec<u8> {
    let mut m = Vec::with_capacity(32);
    m.extend_from_slice(&id.to_be_bytes());
    m.extend_from_slice(&0x0100u16.to_be_bytes()); // RD=1
    m.extend_from_slice(&[0, 1, 0, 0, 0, 0, 0, 0]); // QD=1, AN=NS=AR=0
    for label in name.trim_end_matches('.').split('.') {
        m.push(label.len() as u8);
        m.extend_from_slice(label.as_bytes());
    }
    m.push(0);
    m.extend_from_slice(&qtype.to_be_bytes());
    m.extend_from_slice(&1u16.to_be_bytes()); // IN
    m
}

#[derive(Debug, PartialEq)]
pub struct Header {
    pub id: u16,
    pub qr: bool,
    pub aa: bool,
    pub tc: bool,
    pub rcode: u8,
    pub qdcount: u16,
    pub ancount: u16,
}

pub fn parse_header(m: &[u8]) -> Option<Header> {
    if m.len() < 12 {
        return None;
    }
    let f = u16::from_be_bytes([m[2], m[3]]);
    Some(Header {
        id: u16::from_be_bytes([m[0], m[1]]),
        qr: f & 0x8000 != 0,
        aa: f & 0x0400 != 0,
        tc: f & 0x0200 != 0,
        rcode: (f & 0x000f) as u8,
        qdcount: u16::from_be_bytes([m[4], m[5]]),
        ancount: u16::from_be_bytes([m[6], m[7]]),
    })
}

/// 오프셋에서 이름을 읽는다. 압축 포인터(0xC0)를 따르되 루프를 막는다.
pub fn read_name(m: &[u8], mut off: usize) -> Option<(String, usize)> {
    let mut out = Vec::new();
    let mut end = None;
    for _ in 0..64 {
        let len = *m.get(off)? as usize;
        if len == 0 {
            return Some((out.join("."), end.unwrap_or(off + 1)));
        }
        if len & 0xc0 == 0xc0 {
            let ptr = ((len & 0x3f) << 8) | *m.get(off + 1)? as usize;
            end.get_or_insert(off + 2);
            off = ptr;
            continue;
        }
        let label = m.get(off + 1..off + 1 + len)?;
        out.push(String::from_utf8_lossy(label).into_owned());
        off += 1 + len;
    }
    None // 포인터 루프 또는 비정상 이름
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn query_roundtrip() {
        let q = build_query(0xbeef, "www.example.co.kr", 1);
        let h = parse_header(&q).unwrap();
        assert_eq!((h.id, h.qr, h.qdcount), (0xbeef, false, 1));
        let (name, next) = read_name(&q, 12).unwrap();
        assert_eq!(name, "www.example.co.kr");
        assert_eq!(next + 4, q.len());
    }
    #[test]
    fn pointer_loop_rejected() {
        let mut m = vec![0u8; 12];
        m.extend_from_slice(&[0xc0, 12]); // 자기 자신을 가리킴
        assert!(read_name(&m, 12).is_none());
    }
}
