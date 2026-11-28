//! 이더넷 II / 802.1Q 프레임 파서와 FCS(CRC-32) 계산기.

/// IEEE 802.3 CRC-32 (반사 다항식 0xEDB88320).
pub fn crc32(data: &[u8]) -> u32 {
    let mut crc: u32 = 0xFFFF_FFFF;
    for &b in data {
        crc ^= b as u32;
        for _ in 0..8 {
            let mask = (crc & 1).wrapping_neg();
            crc = (crc >> 1) ^ (0xEDB8_8320 & mask);
        }
    }
    !crc
}

#[derive(Debug, PartialEq, Eq)]
pub struct Frame<'a> {
    pub dst: [u8; 6],
    pub src: [u8; 6],
    /// 802.1Q 태그가 있으면 (PCP, DEI, VID)
    pub vlan: Option<(u8, bool, u16)>,
    pub ethertype: u16,
    pub payload: &'a [u8],
}

#[derive(Debug, PartialEq, Eq)]
pub enum Error {
    TooShort,
    BadFcs { expected: u32, got: u32 },
    LengthField(u16),
}

/// FCS를 포함한 프레임(프리앰블·SFD 제외)을 파싱한다.
pub fn parse(buf: &[u8]) -> Result<Frame<'_>, Error> {
    if buf.len() < 64 {
        return Err(Error::TooShort); // 최소 프레임 64바이트
    }
    let (body, fcs) = buf.split_at(buf.len() - 4);
    let got = u32::from_le_bytes(fcs.try_into().unwrap());
    let expected = crc32(body);
    if got != expected {
        return Err(Error::BadFcs { expected, got });
    }
    let mut dst = [0; 6];
    let mut src = [0; 6];
    dst.copy_from_slice(&body[0..6]);
    src.copy_from_slice(&body[6..12]);
    let mut off = 12;
    let mut tpid = u16::from_be_bytes([body[off], body[off + 1]]);
    let mut vlan = None;
    if tpid == 0x8100 {
        let tci = u16::from_be_bytes([body[14], body[15]]);
        vlan = Some(((tci >> 13) as u8, tci & 0x1000 != 0, tci & 0x0FFF));
        off = 16;
        tpid = u16::from_be_bytes([body[off], body[off + 1]]);
    }
    if tpid < 0x0600 {
        return Err(Error::LengthField(tpid)); // 802.3 길이 필드(LLC)
    }
    Ok(Frame { dst, src, vlan, ethertype: tpid, payload: &body[off + 2..] })
}

/// 헤더+페이로드로 프레임을 만들고 패딩과 FCS를 붙인다.
pub fn build(dst: [u8; 6], src: [u8; 6], vlan: Option<u16>, ethertype: u16, payload: &[u8]) -> Vec<u8> {
    let mut f = Vec::with_capacity(1522);
    f.extend_from_slice(&dst);
    f.extend_from_slice(&src);
    if let Some(vid) = vlan {
        f.extend_from_slice(&0x8100u16.to_be_bytes());
        f.extend_from_slice(&(vid & 0x0FFF).to_be_bytes());
    }
    f.extend_from_slice(&ethertype.to_be_bytes());
    f.extend_from_slice(payload);
    while f.len() < 60 {
        f.push(0); // 최소 길이 패딩
    }
    let fcs = crc32(&f);
    f.extend_from_slice(&fcs.to_le_bytes());
    f
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn crc_check_value() {
        assert_eq!(crc32(b"123456789"), 0xCBF4_3926);
    }

    #[test]
    fn roundtrip_tagged() {
        let f = build([0xff; 6], [2, 0, 0, 0, 0, 1], Some(100), 0x0800, b"hello");
        assert_eq!(f.len(), 64);
        let p = parse(&f).unwrap();
        assert_eq!(p.vlan, Some((0, false, 100)));
        assert_eq!(p.ethertype, 0x0800);
        assert_eq!(&p.payload[..5], b"hello");
    }

    #[test]
    fn detects_bit_error() {
        let mut f = build([0xff; 6], [2; 6], None, 0x86DD, &[0u8; 46]);
        f[20] ^= 0x01;
        assert!(matches!(parse(&f), Err(Error::BadFcs { .. })));
    }

    #[test]
    fn rejects_runt() {
        assert_eq!(parse(&[0u8; 40]), Err(Error::TooShort));
    }
}
