//! ch74 — 패킷 파싱(etherparse)과 pcap 파일 읽기/쓰기
//! pcap 형식은 단순하므로 직접 구현하고, 프레임 해석은 etherparse에 맡긴다.
use etherparse::{NetSlice, SlicedPacket, TransportSlice};
use std::collections::HashMap;
use std::fmt;
use std::io::{self, Read, Write};
use std::net::IpAddr;

// ---------- 1. pcap 파일 형식 ----------
pub const MAGIC_US: u32 = 0xa1b2_c3d4; // 마이크로초 타임스탬프
pub const MAGIC_NS: u32 = 0xa1b2_3c4d; // 나노초 타임스탬프
pub const LINKTYPE_ETHERNET: u32 = 1;

#[derive(Debug, Clone, Copy, PartialEq)]
pub struct PcapHeader {
    pub swapped: bool, // 파일 바이트 순서가 호스트와 반대인가
    pub nanos: bool,
    pub snaplen: u32,
    pub linktype: u32,
}

#[derive(Debug, Clone, PartialEq)]
pub struct PcapRecord {
    pub ts_sec: u32,
    pub ts_frac: u32, // us 또는 ns
    pub orig_len: u32,
    pub data: Vec<u8>,
}

#[derive(Debug)]
pub enum PcapError {
    Io(io::Error),
    BadMagic(u32),
    TooLarge(u32),
}
impl fmt::Display for PcapError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            PcapError::Io(e) => write!(f, "io: {e}"),
            PcapError::BadMagic(m) => write!(f, "not a pcap file (magic {m:#010x})"),
            PcapError::TooLarge(n) => write!(f, "record too large: {n} bytes"),
        }
    }
}
impl std::error::Error for PcapError {}
impl From<io::Error> for PcapError {
    fn from(e: io::Error) -> Self {
        PcapError::Io(e)
    }
}

/// 신뢰할 수 없는 입력에서 한 레코드에 허용할 최대 크기.
pub const MAX_RECORD: u32 = 256 * 1024;

pub struct PcapReader<R: Read> {
    inner: R,
    pub header: PcapHeader,
}

impl<R: Read> PcapReader<R> {
    pub fn new(mut inner: R) -> Result<Self, PcapError> {
        let mut g = [0u8; 24];
        inner.read_exact(&mut g)?;
        let magic_le = u32::from_le_bytes(g[0..4].try_into().unwrap());
        let (le, nanos) = match magic_le {
            MAGIC_US => (true, false),
            MAGIC_NS => (true, true),
            m if m.swap_bytes() == MAGIC_US => (false, false),
            m if m.swap_bytes() == MAGIC_NS => (false, true),
            m => return Err(PcapError::BadMagic(m)),
        };
        let rd = |b: &[u8]| {
            let a: [u8; 4] = b.try_into().unwrap();
            if le { u32::from_le_bytes(a) } else { u32::from_be_bytes(a) }
        };
        let header = PcapHeader {
            swapped: le != cfg!(target_endian = "little"),
            nanos,
            snaplen: rd(&g[16..20]),
            linktype: rd(&g[20..24]) & 0x0fff_ffff,
        };
        Ok(PcapReader { inner, header })
    }

    fn u32_at(&self, b: &[u8]) -> u32 {
        let a: [u8; 4] = b.try_into().unwrap();
        let v = u32::from_ne_bytes(a);
        if self.header.swapped { v.swap_bytes() } else { v }
    }

    /// 다음 레코드. 파일 끝이면 Ok(None).
    pub fn next_record(&mut self) -> Result<Option<PcapRecord>, PcapError> {
        let mut h = [0u8; 16];
        match self.inner.read_exact(&mut h) {
            Ok(()) => {}
            Err(e) if e.kind() == io::ErrorKind::UnexpectedEof => return Ok(None),
            Err(e) => return Err(e.into()),
        }
        let incl = self.u32_at(&h[8..12]);
        if incl > MAX_RECORD {
            return Err(PcapError::TooLarge(incl));
        }
        let mut data = vec![0u8; incl as usize];
        self.inner.read_exact(&mut data)?;
        Ok(Some(PcapRecord {
            ts_sec: self.u32_at(&h[0..4]),
            ts_frac: self.u32_at(&h[4..8]),
            orig_len: self.u32_at(&h[12..16]),
            data,
        }))
    }
}

impl<R: Read> Iterator for PcapReader<R> {
    type Item = Result<PcapRecord, PcapError>;
    fn next(&mut self) -> Option<Self::Item> {
        self.next_record().transpose()
    }
}

/// 리틀 엔디언, 마이크로초 pcap 쓰기(테스트 데이터 생성용).
pub struct PcapWriter<W: Write> {
    inner: W,
}
impl<W: Write> PcapWriter<W> {
    pub fn new(mut inner: W, snaplen: u32) -> io::Result<Self> {
        inner.write_all(&MAGIC_US.to_le_bytes())?;
        inner.write_all(&2u16.to_le_bytes())?; // version major
        inner.write_all(&4u16.to_le_bytes())?; // version minor
        inner.write_all(&0i32.to_le_bytes())?; // thiszone
        inner.write_all(&0u32.to_le_bytes())?; // sigfigs
        inner.write_all(&snaplen.to_le_bytes())?;
        inner.write_all(&LINKTYPE_ETHERNET.to_le_bytes())?;
        Ok(PcapWriter { inner })
    }
    pub fn write(&mut self, ts_sec: u32, ts_usec: u32, frame: &[u8]) -> io::Result<()> {
        for v in [ts_sec, ts_usec, frame.len() as u32, frame.len() as u32] {
            self.inner.write_all(&v.to_le_bytes())?;
        }
        self.inner.write_all(frame)
    }
    pub fn into_inner(self) -> W {
        self.inner
    }
}

// ---------- 2. 프레임 요약 ----------
#[derive(Debug, Clone, PartialEq, Eq, Hash)]
pub enum Proto {
    Tcp { flags: TcpFlags },
    Udp,
    Icmp,
    Other(u8),
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Default)]
pub struct TcpFlags {
    pub syn: bool,
    pub ack: bool,
    pub fin: bool,
    pub rst: bool,
}

#[derive(Debug, Clone, PartialEq)]
pub struct Summary {
    pub src: IpAddr,
    pub dst: IpAddr,
    pub sport: u16,
    pub dport: u16,
    pub proto: Proto,
    pub payload_len: usize,
    pub vlan: Option<u16>,
}

impl fmt::Display for Summary {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        let p = match &self.proto {
            Proto::Tcp { flags } => {
                let mut s = String::from("TCP[");
                for (on, c) in [(flags.syn, 'S'), (flags.ack, '.'), (flags.fin, 'F'), (flags.rst, 'R')] {
                    if on {
                        s.push(c);
                    }
                }
                s + "]"
            }
            Proto::Udp => "UDP".into(),
            Proto::Icmp => "ICMP".into(),
            Proto::Other(n) => format!("proto={n}"),
        };
        write!(f, "{}:{} > {}:{} {p} len={}", self.src, self.sport, self.dst, self.dport, self.payload_len)
    }
}

/// 이더넷 프레임을 L3/L4 요약으로. 해석 불가면 Err(설명).
pub fn summarize(frame: &[u8]) -> Result<Summary, String> {
    let pkt = SlicedPacket::from_ethernet(frame).map_err(|e| e.to_string())?;
    let vlan = pkt.vlan_ids().first().map(|id| id.value());
    let (src, dst, ipproto): (IpAddr, IpAddr, u8) = match &pkt.net {
        Some(NetSlice::Ipv4(v4)) => {
            let h = v4.header();
            (h.source_addr().into(), h.destination_addr().into(), h.protocol().0)
        }
        Some(NetSlice::Ipv6(v6)) => {
            let h = v6.header();
            (h.source_addr().into(), h.destination_addr().into(), h.next_header().0)
        }
        _ => return Err("not an IP packet".into()),
    };
    let (sport, dport, proto, payload_len) = match &pkt.transport {
        Some(TransportSlice::Tcp(t)) => (
            t.source_port(),
            t.destination_port(),
            Proto::Tcp { flags: TcpFlags { syn: t.syn(), ack: t.ack(), fin: t.fin(), rst: t.rst() } },
            t.payload().len(),
        ),
        Some(TransportSlice::Udp(u)) => (u.source_port(), u.destination_port(), Proto::Udp, u.payload().len()),
        Some(TransportSlice::Icmpv4(i)) => (0, 0, Proto::Icmp, i.payload().len()),
        Some(TransportSlice::Icmpv6(i)) => (0, 0, Proto::Icmp, i.payload().len()),
        _ => (0, 0, Proto::Other(ipproto), 0),
    };
    Ok(Summary { src, dst, sport, dport, proto, payload_len, vlan })
}

// ---------- 3. 플로 통계 ----------
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, PartialOrd, Ord)]
pub struct FlowKey {
    pub a: (IpAddr, u16),
    pub b: (IpAddr, u16),
    pub proto: u8,
}

impl FlowKey {
    /// 방향과 무관한 키: 작은 끝점을 a로 둔다.
    pub fn from_summary(s: &Summary) -> Self {
        let p = match s.proto {
            Proto::Tcp { .. } => 6,
            Proto::Udp => 17,
            Proto::Icmp => 1,
            Proto::Other(n) => n,
        };
        let x = (s.src, s.sport);
        let y = (s.dst, s.dport);
        if x <= y { FlowKey { a: x, b: y, proto: p } } else { FlowKey { a: y, b: x, proto: p } }
    }
}

#[derive(Debug, Default, Clone, Copy, PartialEq)]
pub struct FlowStat {
    pub packets: u64,
    pub bytes: u64,
}

#[derive(Debug, Default)]
pub struct Stats {
    pub flows: HashMap<FlowKey, FlowStat>,
    pub errors: u64,
}

pub fn analyze<R: Read>(reader: PcapReader<R>) -> Result<Stats, PcapError> {
    let mut st = Stats::default();
    for rec in reader {
        let rec = rec?;
        match summarize(&rec.data) {
            Ok(s) => {
                let e = st.flows.entry(FlowKey::from_summary(&s)).or_default();
                e.packets += 1;
                e.bytes += rec.orig_len as u64;
            }
            Err(_) => st.errors += 1,
        }
    }
    Ok(st)
}

#[cfg(test)]
mod tests {
    use super::*;
    use etherparse::PacketBuilder;
    use std::io::Cursor;

    const A: [u8; 4] = [10, 0, 0, 1];
    const B: [u8; 4] = [10, 0, 0, 2];

    fn tcp(src: [u8; 4], dst: [u8; 4], sp: u16, dp: u16, syn: bool, payload: &[u8]) -> Vec<u8> {
        let b = PacketBuilder::ethernet2([2, 0, 0, 0, 0, 1], [2, 0, 0, 0, 0, 2])
            .ipv4(src, dst, 64)
            .tcp(sp, dp, 1000, 65535);
        let b = if syn { b.syn() } else { b.ack(1) };
        let mut v = Vec::with_capacity(b.size(payload.len()));
        b.write(&mut v, payload).unwrap();
        v
    }

    fn udp(sp: u16, dp: u16, payload: &[u8]) -> Vec<u8> {
        let b = PacketBuilder::ethernet2([2; 6], [4; 6]).ipv4(A, B, 64).udp(sp, dp);
        let mut v = Vec::new();
        b.write(&mut v, payload).unwrap();
        v
    }

    #[test]
    fn summarizes_tcp_syn() {
        let s = summarize(&tcp(A, B, 40000, 443, true, b"")).unwrap();
        assert_eq!(s.dport, 443);
        assert_eq!(s.proto, Proto::Tcp { flags: TcpFlags { syn: true, ..Default::default() } });
        assert_eq!(s.to_string(), "10.0.0.1:40000 > 10.0.0.2:443 TCP[S] len=0");
    }

    #[test]
    fn summarizes_udp_payload() {
        let s = summarize(&udp(5353, 53, b"abcd")).unwrap();
        assert_eq!((s.proto.clone(), s.payload_len), (Proto::Udp, 4));
    }

    #[test]
    fn rejects_truncated_frame() {
        let f = tcp(A, B, 1, 2, true, b"");
        assert!(summarize(&f[..20]).is_err());
    }

    #[test]
    fn pcap_round_trip_and_flows() {
        let mut w = PcapWriter::new(Vec::new(), 65535).unwrap();
        w.write(1, 0, &tcp(A, B, 40000, 80, true, b"")).unwrap();
        w.write(1, 10, &tcp(B, A, 80, 40000, false, b"hello")).unwrap();
        w.write(2, 0, &udp(5353, 53, b"q")).unwrap();
        w.write(2, 5, &[0u8; 10]).unwrap(); // 깨진 프레임
        let bytes = w.into_inner();

        let r = PcapReader::new(Cursor::new(bytes)).unwrap();
        assert_eq!(r.header.linktype, LINKTYPE_ETHERNET);
        let st = analyze(r).unwrap();
        assert_eq!(st.flows.len(), 2, "TCP 양방향은 한 플로");
        assert_eq!(st.errors, 1);
        let tcp_flow = st.flows.iter().find(|(k, _)| k.proto == 6).unwrap().1;
        assert_eq!(tcp_flow.packets, 2);
    }

    #[test]
    fn big_endian_header_is_detected() {
        let mut g = Vec::new();
        g.extend_from_slice(&MAGIC_US.to_be_bytes());
        g.extend_from_slice(&[0, 2, 0, 4]);
        g.extend_from_slice(&[0; 8]);
        g.extend_from_slice(&65535u32.to_be_bytes());
        g.extend_from_slice(&1u32.to_be_bytes());
        let r = PcapReader::new(Cursor::new(g)).unwrap();
        assert_eq!(r.header.snaplen, 65535);
        assert_eq!(r.header.linktype, 1);
    }

    #[test]
    fn rejects_bad_magic_and_huge_record() {
        assert!(matches!(PcapReader::new(Cursor::new(vec![0u8; 24])), Err(PcapError::BadMagic(_))));
        let mut bytes = PcapWriter::new(Vec::new(), 65535).unwrap().into_inner();
        for v in [0u32, 0, MAX_RECORD + 1, MAX_RECORD + 1] {
            bytes.extend_from_slice(&v.to_le_bytes());
        }
        let mut r = PcapReader::new(Cursor::new(bytes)).unwrap();
        assert!(matches!(r.next_record(), Err(PcapError::TooLarge(_))));
    }
}
