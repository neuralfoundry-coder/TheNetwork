//! TLS ClientHello에서 SNI만 뽑는 최소 파서 (복호화 없이 라우팅하는 "패스스루" 모드용)
//! RFC 8446 §4.1.2, RFC 6066 §3

#[derive(Debug, PartialEq, Eq)]
pub enum SniError {
    /// 더 읽어야 판단 가능
    Incomplete,
    NotTls,
    NotClientHello,
    Malformed,
    NoSni,
}

struct R<'a>(&'a [u8]);
impl<'a> R<'a> {
    fn take(&mut self, n: usize) -> Result<&'a [u8], SniError> {
        if self.0.len() < n {
            return Err(SniError::Malformed);
        }
        let (a, b) = self.0.split_at(n);
        self.0 = b;
        Ok(a)
    }
    fn u8(&mut self) -> Result<usize, SniError> { Ok(self.take(1)?[0] as usize) }
    fn u16(&mut self) -> Result<usize, SniError> {
        let b = self.take(2)?;
        Ok(u16::from_be_bytes([b[0], b[1]]) as usize)
    }
    fn vec8(&mut self) -> Result<&'a [u8], SniError> { let n = self.u8()?; self.take(n) }
    fn vec16(&mut self) -> Result<&'a [u8], SniError> { let n = self.u16()?; self.take(n) }
}

/// 버퍼 앞부분(첫 TLS 레코드)에서 SNI 호스트 이름을 꺼낸다.
pub fn parse_sni(buf: &[u8]) -> Result<String, SniError> {
    if buf.len() < 5 {
        return Err(SniError::Incomplete);
    }
    if buf[0] != 0x16 || buf[1] != 0x03 {
        return Err(SniError::NotTls); // handshake 레코드, 버전 3.x
    }
    let rec_len = u16::from_be_bytes([buf[3], buf[4]]) as usize;
    if rec_len > 16384 + 256 {
        return Err(SniError::Malformed);
    }
    let Some(rec) = buf.get(5..5 + rec_len) else { return Err(SniError::Incomplete) };
    let mut r = R(rec);
    if r.u8()? != 0x01 {
        return Err(SniError::NotClientHello);
    }
    let hs_len = { let b = r.take(3)?; ((b[0] as usize) << 16) | ((b[1] as usize) << 8) | b[2] as usize };
    // 단순화를 위해 ClientHello가 레코드 하나에 다 들어 있다고 가정(실제로 거의 그렇다;
    // 단, 포스트 양자 키 공유로 ClientHello가 커지면 여러 레코드로 쪼개질 수 있다).
    let mut r = R(r.take(hs_len).map_err(|_| SniError::Incomplete)?);
    r.take(2)?; // legacy_version
    r.take(32)?; // random
    r.vec8()?; // session_id
    r.vec16()?; // cipher_suites
    r.vec8()?; // compression_methods
    let mut exts = R(r.vec16()?);
    while !exts.0.is_empty() {
        let ty = exts.u16()?;
        let body = exts.vec16()?;
        if ty == 0x0000 {
            let mut list = R(R(body).vec16()?);
            while !list.0.is_empty() {
                let kind = list.u8()?;
                let name = list.vec16()?;
                if kind == 0 {
                    let s = std::str::from_utf8(name).map_err(|_| SniError::Malformed)?;
                    if s.is_empty() || s.len() > 253 || !s.bytes().all(|c| c.is_ascii_alphanumeric() || c == b'-' || c == b'.') {
                        return Err(SniError::Malformed);
                    }
                    return Ok(s.to_ascii_lowercase());
                }
            }
        }
    }
    Err(SniError::NoSni)
}
