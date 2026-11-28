//! DNS 메시지 인코딩/디코딩 (RFC 1035) — 압축 포인터 루프 방어 포함
use std::fmt;
use std::net::{Ipv4Addr, Ipv6Addr};

pub const TYPE_A: u16 = 1;
pub const TYPE_CNAME: u16 = 5;
pub const TYPE_AAAA: u16 = 28;
pub const CLASS_IN: u16 = 1;

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum WireError {
    Truncated,
    BadLabel,
    PointerLoop,
    NameTooLong,
}
impl fmt::Display for WireError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(f, "{self:?}")
    }
}
impl std::error::Error for WireError {}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Header {
    pub id: u16,
    pub flags: u16,
    pub qd: u16,
    pub an: u16,
    pub ns: u16,
    pub ar: u16,
}
impl Header {
    pub fn is_response(&self) -> bool { self.flags & 0x8000 != 0 }
    pub fn truncated(&self) -> bool { self.flags & 0x0200 != 0 }
    pub fn rcode(&self) -> u8 { (self.flags & 0x000f) as u8 }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Question {
    pub name: String,
    pub qtype: u16,
    pub qclass: u16,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum RData {
    A(Ipv4Addr),
    Aaaa(Ipv6Addr),
    Cname(String),
    Other(u16, Vec<u8>),
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Record {
    pub name: String,
    pub ttl: u32,
    pub data: RData,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Message {
    pub header: Header,
    pub questions: Vec<Question>,
    pub answers: Vec<Record>,
}

// ---------- 인코딩 ----------
pub fn encode_name(out: &mut Vec<u8>, name: &str) -> Result<(), WireError> {
    let name = name.trim_end_matches('.');
    if name.len() > 253 {
        return Err(WireError::NameTooLong);
    }
    if !name.is_empty() {
        for label in name.split('.') {
            if label.is_empty() || label.len() > 63 {
                return Err(WireError::BadLabel);
            }
            out.push(label.len() as u8);
            out.extend_from_slice(label.as_bytes());
        }
    }
    out.push(0);
    Ok(())
}

/// 재귀 요청(RD=1) 질의 하나를 만든다.
pub fn build_query(id: u16, name: &str, qtype: u16) -> Result<Vec<u8>, WireError> {
    let mut v = Vec::with_capacity(32 + name.len());
    v.extend_from_slice(&id.to_be_bytes());
    v.extend_from_slice(&0x0100u16.to_be_bytes()); // RD
    v.extend_from_slice(&1u16.to_be_bytes()); // QDCOUNT
    v.extend_from_slice(&[0; 6]);
    encode_name(&mut v, name)?;
    v.extend_from_slice(&qtype.to_be_bytes());
    v.extend_from_slice(&CLASS_IN.to_be_bytes());
    Ok(v)
}

/// 테스트용 응답 생성기: 질문을 되돌려 주고 A/AAAA/CNAME 답을 붙인다.
pub fn build_response(id: u16, q: &Question, answers: &[Record], rcode: u8) -> Vec<u8> {
    let mut v = Vec::new();
    v.extend_from_slice(&id.to_be_bytes());
    v.extend_from_slice(&(0x8180u16 | rcode as u16).to_be_bytes()); // QR RD RA
    v.extend_from_slice(&1u16.to_be_bytes());
    v.extend_from_slice(&(answers.len() as u16).to_be_bytes());
    v.extend_from_slice(&[0; 4]);
    encode_name(&mut v, &q.name).unwrap();
    v.extend_from_slice(&q.qtype.to_be_bytes());
    v.extend_from_slice(&q.qclass.to_be_bytes());
    for r in answers {
        v.extend_from_slice(&[0xc0, 12]); // 이름은 질문 이름을 가리키는 압축 포인터
        let (t, rd): (u16, Vec<u8>) = match &r.data {
            RData::A(a) => (TYPE_A, a.octets().to_vec()),
            RData::Aaaa(a) => (TYPE_AAAA, a.octets().to_vec()),
            RData::Cname(n) => {
                let mut b = Vec::new();
                encode_name(&mut b, n).unwrap();
                (TYPE_CNAME, b)
            }
            RData::Other(t, b) => (*t, b.clone()),
        };
        v.extend_from_slice(&t.to_be_bytes());
        v.extend_from_slice(&CLASS_IN.to_be_bytes());
        v.extend_from_slice(&r.ttl.to_be_bytes());
        v.extend_from_slice(&(rd.len() as u16).to_be_bytes());
        v.extend_from_slice(&rd);
    }
    v
}

// ---------- 디코딩 ----------
struct Cursor<'a> {
    buf: &'a [u8],
    pos: usize,
}

impl<'a> Cursor<'a> {
    fn take(&mut self, n: usize) -> Result<&'a [u8], WireError> {
        let end = self.pos.checked_add(n).ok_or(WireError::Truncated)?;
        let s = self.buf.get(self.pos..end).ok_or(WireError::Truncated)?;
        self.pos = end;
        Ok(s)
    }
    fn u16(&mut self) -> Result<u16, WireError> {
        let b = self.take(2)?;
        Ok(u16::from_be_bytes([b[0], b[1]]))
    }
    fn u32(&mut self) -> Result<u32, WireError> {
        let b = self.take(4)?;
        Ok(u32::from_be_bytes([b[0], b[1], b[2], b[3]]))
    }

    /// 이름 읽기. 압축 포인터는 반드시 "뒤로"만 가게 하여 루프를 막는다.
    fn name(&mut self) -> Result<String, WireError> {
        let mut out = String::new();
        let mut pos = self.pos;
        let mut jumped = false;
        let mut hops = 0;
        loop {
            let len = *self.buf.get(pos).ok_or(WireError::Truncated)? as usize;
            match len & 0xc0 {
                0x00 if len == 0 => {
                    if !jumped {
                        self.pos = pos + 1;
                    }
                    return Ok(if out.is_empty() { ".".into() } else { out });
                }
                0x00 => {
                    let label = self.buf.get(pos + 1..pos + 1 + len).ok_or(WireError::Truncated)?;
                    if !out.is_empty() {
                        out.push('.');
                    }
                    out.push_str(&String::from_utf8_lossy(label));
                    if out.len() > 253 {
                        return Err(WireError::NameTooLong);
                    }
                    pos += 1 + len;
                }
                0xc0 => {
                    let lo = *self.buf.get(pos + 1).ok_or(WireError::Truncated)? as usize;
                    let target = ((len & 0x3f) << 8) | lo;
                    hops += 1;
                    if target >= pos || hops > 16 {
                        return Err(WireError::PointerLoop);
                    }
                    if !jumped {
                        self.pos = pos + 2;
                        jumped = true;
                    }
                    pos = target;
                }
                _ => return Err(WireError::BadLabel),
            }
        }
    }
}

pub fn parse(buf: &[u8]) -> Result<Message, WireError> {
    let mut c = Cursor { buf, pos: 0 };
    let header = Header { id: c.u16()?, flags: c.u16()?, qd: c.u16()?, an: c.u16()?, ns: c.u16()?, ar: c.u16()? };
    let mut questions = Vec::new();
    for _ in 0..header.qd.min(4) {
        questions.push(Question { name: c.name()?, qtype: c.u16()?, qclass: c.u16()? });
    }
    let mut answers = Vec::new();
    for _ in 0..header.an.min(64) {
        let name = c.name()?;
        let rtype = c.u16()?;
        let _class = c.u16()?;
        let ttl = c.u32()?;
        let rdlen = c.u16()? as usize;
        let rd_start = c.pos;
        let rd = c.take(rdlen)?;
        let data = match (rtype, rdlen) {
            (TYPE_A, 4) => RData::A(Ipv4Addr::new(rd[0], rd[1], rd[2], rd[3])),
            (TYPE_AAAA, 16) => RData::Aaaa(Ipv6Addr::from(<[u8; 16]>::try_from(rd).unwrap())),
            (TYPE_CNAME, _) => {
                let mut sub = Cursor { buf, pos: rd_start };
                RData::Cname(sub.name()?)
            }
            _ => RData::Other(rtype, rd.to_vec()),
        };
        answers.push(Record { name, ttl, data });
    }
    Ok(Message { header, questions, answers })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn query_layout() {
        let q = build_query(0xabcd, "www.example.com", TYPE_A).unwrap();
        assert_eq!(&q[..4], &[0xab, 0xcd, 0x01, 0x00]);
        assert_eq!(&q[12..17], &[3, b'w', b'w', b'w', 7]);
        assert_eq!(q.len(), 12 + 17 + 4);
    }

    #[test]
    fn response_round_trip_with_compression() {
        let q = Question { name: "example.com".into(), qtype: TYPE_A, qclass: CLASS_IN };
        let rr = Record { name: "example.com".into(), ttl: 300, data: RData::A(Ipv4Addr::new(192, 0, 2, 1)) };
        let m = parse(&build_response(7, &q, &[rr.clone()], 0)).unwrap();
        assert!(m.header.is_response());
        assert_eq!(m.questions[0], q);
        assert_eq!(m.answers, vec![rr]);
    }

    #[test]
    fn pointer_loop_is_rejected() {
        let mut b = vec![0, 1, 0x81, 0x80, 0, 1, 0, 0, 0, 0, 0, 0];
        b.extend_from_slice(&[0xc0, 12]); // 자기 자신을 가리킴
        assert_eq!(parse(&b), Err(WireError::PointerLoop));
    }

    #[test]
    fn truncated_is_rejected() {
        let q = build_query(1, "a.b", TYPE_A).unwrap();
        for n in 0..q.len() {
            assert!(parse(&q[..n]).is_err(), "len {n}");
        }
    }

    #[test]
    fn bad_names() {
        assert_eq!(build_query(1, "a..b", TYPE_A), Err(WireError::BadLabel));
        let long = "x".repeat(64);
        assert_eq!(build_query(1, &long, TYPE_A), Err(WireError::BadLabel));
    }
}
