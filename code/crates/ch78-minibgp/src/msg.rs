//! BGP-4 메시지 코덱 (RFC 4271) + 4바이트 AS(RFC 6793) 능력
use std::net::Ipv4Addr;

pub const MARKER: [u8; 16] = [0xff; 16];
pub const HEADER_LEN: usize = 19;
pub const MAX_LEN: usize = 4096;
pub const AS_TRANS: u16 = 23456;

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Prefix {
    pub addr: Ipv4Addr,
    pub len: u8,
}
impl std::fmt::Display for Prefix {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "{}/{}", self.addr, self.len)
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Open {
    pub version: u8,
    pub asn: u32, // 4바이트 AS 능력으로 협상
    pub hold_time: u16,
    pub bgp_id: Ipv4Addr,
}

#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct Update {
    pub withdrawn: Vec<Prefix>,
    pub origin: Option<u8>, // 0 IGP, 1 EGP, 2 INCOMPLETE
    pub as_path: Vec<u32>,  // AS_SEQUENCE 하나로 단순화
    pub next_hop: Option<Ipv4Addr>,
    pub nlri: Vec<Prefix>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Message {
    Open(Open),
    Update(Update),
    Notification { code: u8, subcode: u8, data: Vec<u8> },
    Keepalive,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum DecodeError {
    /// 헤더 오류(code 1) / OPEN 오류(2) / UPDATE 오류(3): NOTIFICATION으로 그대로 돌려줄 수 있다.
    Header(u8),
    Open(u8),
    Update(u8),
}
impl DecodeError {
    pub fn notification(&self) -> Message {
        let (code, subcode) = match *self {
            DecodeError::Header(s) => (1, s),
            DecodeError::Open(s) => (2, s),
            DecodeError::Update(s) => (3, s),
        };
        Message::Notification { code, subcode, data: vec![] }
    }
}

// ---------- 인코딩 ----------
fn put_prefix(out: &mut Vec<u8>, p: &Prefix) {
    out.push(p.len);
    let n = (p.len as usize).div_ceil(8);
    out.extend_from_slice(&p.addr.octets()[..n]);
}

fn attr(out: &mut Vec<u8>, flags: u8, ty: u8, val: &[u8]) {
    if val.len() > 255 {
        out.extend_from_slice(&[flags | 0x10, ty]); // Extended Length
        out.extend_from_slice(&(val.len() as u16).to_be_bytes());
    } else {
        out.extend_from_slice(&[flags, ty, val.len() as u8]);
    }
    out.extend_from_slice(val);
}

pub fn encode(m: &Message) -> Vec<u8> {
    let (ty, body) = match m {
        Message::Open(o) => {
            let mut b = vec![o.version];
            let my_as16 = if o.asn > 0xffff { AS_TRANS } else { o.asn as u16 };
            b.extend_from_slice(&my_as16.to_be_bytes());
            b.extend_from_slice(&o.hold_time.to_be_bytes());
            b.extend_from_slice(&o.bgp_id.octets());
            // 선택 파라미터: Capability(2) { 4-octet AS (65), len 4, asn }
            let cap = [2u8, 6, 65, 4];
            b.push(8);
            b.extend_from_slice(&cap);
            b.extend_from_slice(&o.asn.to_be_bytes());
            (1u8, b)
        }
        Message::Update(u) => {
            let mut w = Vec::new();
            for p in &u.withdrawn { put_prefix(&mut w, p); }
            let mut a = Vec::new();
            if let Some(o) = u.origin { attr(&mut a, 0x40, 1, &[o]); }
            if !u.nlri.is_empty() || !u.as_path.is_empty() {
                let mut seg = vec![2u8, u.as_path.len() as u8]; // AS_SEQUENCE
                for asn in &u.as_path { seg.extend_from_slice(&asn.to_be_bytes()); }
                attr(&mut a, 0x40, 2, &seg);
            }
            if let Some(nh) = u.next_hop { attr(&mut a, 0x40, 3, &nh.octets()); }
            let mut b = Vec::new();
            b.extend_from_slice(&(w.len() as u16).to_be_bytes());
            b.extend_from_slice(&w);
            b.extend_from_slice(&(a.len() as u16).to_be_bytes());
            b.extend_from_slice(&a);
            for p in &u.nlri { put_prefix(&mut b, p); }
            (2u8, b)
        }
        Message::Notification { code, subcode, data } => {
            let mut b = vec![*code, *subcode];
            b.extend_from_slice(data);
            (3u8, b)
        }
        Message::Keepalive => (4u8, vec![]),
    };
    let mut out = Vec::with_capacity(HEADER_LEN + body.len());
    out.extend_from_slice(&MARKER);
    out.extend_from_slice(&((HEADER_LEN + body.len()) as u16).to_be_bytes());
    out.push(ty);
    out.extend_from_slice(&body);
    out
}

// ---------- 디코딩 ----------
/// 스트림 버퍼 앞에서 메시지 하나의 전체 길이를 알아낸다. 부족하면 Ok(None).
pub fn frame_len(buf: &[u8]) -> Result<Option<usize>, DecodeError> {
    if buf.len() < HEADER_LEN {
        return Ok(None);
    }
    if buf[..16] != MARKER {
        return Err(DecodeError::Header(1)); // Connection Not Synchronized
    }
    let len = u16::from_be_bytes([buf[16], buf[17]]) as usize;
    if !(HEADER_LEN..=MAX_LEN).contains(&len) {
        return Err(DecodeError::Header(2)); // Bad Message Length
    }
    Ok(if buf.len() >= len { Some(len) } else { None })
}

fn get_prefixes(mut b: &[u8], err: DecodeError) -> Result<Vec<Prefix>, DecodeError> {
    let mut v = Vec::new();
    while let Some((&len, rest)) = b.split_first() {
        if len > 32 { return Err(err); }
        let n = (len as usize).div_ceil(8);
        if rest.len() < n { return Err(err); }
        let mut o = [0u8; 4];
        o[..n].copy_from_slice(&rest[..n]);
        // 프리픽스 길이 밖의 호스트 비트는 0으로 정규화
        let mask = if len == 0 { 0 } else { u32::MAX << (32 - len) };
        let addr = Ipv4Addr::from(u32::from_be_bytes(o) & mask);
        v.push(Prefix { addr, len });
        b = &rest[n..];
    }
    Ok(v)
}

/// 완전한 메시지 하나(헤더 포함)를 해석한다.
pub fn decode(buf: &[u8]) -> Result<Message, DecodeError> {
    let len = frame_len(buf)?.ok_or(DecodeError::Header(2))?;
    let body = &buf[HEADER_LEN..len];
    match buf[18] {
        1 => {
            if body.len() < 10 { return Err(DecodeError::Header(2)); }
            let version = body[0];
            if version != 4 { return Err(DecodeError::Open(1)); }
            let mut asn = u16::from_be_bytes([body[1], body[2]]) as u32;
            let hold_time = u16::from_be_bytes([body[3], body[4]]);
            if hold_time == 1 || hold_time == 2 { return Err(DecodeError::Open(6)); }
            let bgp_id = Ipv4Addr::new(body[5], body[6], body[7], body[8]);
            let opt_len = body[9] as usize;
            let mut opts = body.get(10..10 + opt_len).ok_or(DecodeError::Open(0))?;
            while opts.len() >= 2 {
                let (pty, plen) = (opts[0], opts[1] as usize);
                let pval = opts.get(2..2 + plen).ok_or(DecodeError::Open(0))?;
                if pty == 2 {
                    let mut caps = pval;
                    while caps.len() >= 2 {
                        let (code, clen) = (caps[0], caps[1] as usize);
                        let cval = caps.get(2..2 + clen).ok_or(DecodeError::Open(0))?;
                        if code == 65 && clen == 4 {
                            asn = u32::from_be_bytes(cval.try_into().unwrap());
                        }
                        caps = &caps[2 + clen..];
                    }
                }
                opts = &opts[2 + plen..];
            }
            Ok(Message::Open(Open { version, asn, hold_time, bgp_id }))
        }
        2 => {
            let e = DecodeError::Update(1); // Malformed Attribute List
            let wl = u16::from_be_bytes(body.get(0..2).ok_or(e.clone())?.try_into().unwrap()) as usize;
            let withdrawn = get_prefixes(body.get(2..2 + wl).ok_or(e.clone())?, DecodeError::Update(10))?;
            let rest = &body[2 + wl..];
            let al = u16::from_be_bytes(rest.get(0..2).ok_or(e.clone())?.try_into().unwrap()) as usize;
            let mut attrs = rest.get(2..2 + al).ok_or(e.clone())?;
            let nlri = get_prefixes(&rest[2 + al..], DecodeError::Update(10))?;
            let mut u = Update { withdrawn, nlri, ..Default::default() };
            while !attrs.is_empty() {
                if attrs.len() < 3 { return Err(e); }
                let (flags, ty) = (attrs[0], attrs[1]);
                let (alen, hdr) = if flags & 0x10 != 0 {
                    (u16::from_be_bytes(attrs.get(2..4).ok_or(e.clone())?.try_into().unwrap()) as usize, 4)
                } else {
                    (attrs[2] as usize, 3)
                };
                let v = attrs.get(hdr..hdr + alen).ok_or(DecodeError::Update(5))?;
                match ty {
                    1 => u.origin = Some(*v.first().ok_or(DecodeError::Update(5))?),
                    2 => {
                        let mut s = v;
                        while s.len() >= 2 {
                            let n = s[1] as usize;
                            let asns = s.get(2..2 + 4 * n).ok_or(DecodeError::Update(11))?;
                            u.as_path.extend(asns.chunks(4).map(|c| u32::from_be_bytes(c.try_into().unwrap())));
                            s = &s[2 + 4 * n..];
                        }
                    }
                    3 => {
                        let o: [u8; 4] = v.try_into().map_err(|_| DecodeError::Update(5))?;
                        u.next_hop = Some(Ipv4Addr::from(o));
                    }
                    _ => {} // 모르는 선택적 속성은 무시(전이 속성 처리는 생략)
                }
                attrs = &attrs[hdr + alen..];
            }
            if !u.nlri.is_empty() && (u.origin.is_none() || u.next_hop.is_none()) {
                return Err(DecodeError::Update(3)); // Missing Well-known Attribute
            }
            Ok(Message::Update(u))
        }
        3 => {
            if body.len() < 2 { return Err(DecodeError::Header(2)); }
            Ok(Message::Notification { code: body[0], subcode: body[1], data: body[2..].to_vec() })
        }
        4 if body.is_empty() => Ok(Message::Keepalive),
        4 => Err(DecodeError::Header(2)),
        _ => Err(DecodeError::Header(3)), // Bad Message Type
    }
}
