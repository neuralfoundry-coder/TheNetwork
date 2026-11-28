//! ch81 — WireGuard 핸드셰이크(Noise_IKpsk2)를 암호 기본 요소로 직접 조립한다.
//! 교육용 구현: 쿠키(mac2)·타이머·재키잉 등은 생략. 실서비스는 커널 WireGuard나 boringtun을 쓴다.
use blake2::digest::consts::U16;
use blake2::digest::Mac;
use blake2::{Blake2s256, Blake2sMac, Digest};
use chacha20poly1305::aead::{Aead, KeyInit, Payload};
use chacha20poly1305::{ChaCha20Poly1305, Key, Nonce};
use hmac::SimpleHmac;
use rand_core::OsRng;
use x25519_dalek::{PublicKey, StaticSecret};

pub const CONSTRUCTION: &[u8] = b"Noise_IKpsk2_25519_ChaChaPoly_BLAKE2s";
pub const IDENTIFIER: &[u8] = b"WireGuard v1 zx2c4 Jason@zx2c4.com";
pub const LABEL_MAC1: &[u8] = b"mac1----";
pub const INIT_LEN: usize = 148;
pub const RESP_LEN: usize = 92;

#[derive(Debug, PartialEq, Eq)]
pub enum WgError {
    BadLength,
    BadType,
    BadMac1,
    Decrypt,
    UnknownPeer,
    Replay,
    StaleTimestamp,
}

// ---------- 1. 기본 함수 (백서 §5.4) ----------
pub fn hash(parts: &[&[u8]]) -> [u8; 32] {
    let mut h = Blake2s256::new();
    for p in parts { h.update(p); }
    h.finalize().into()
}

fn hmac(key: &[u8], input: &[u8]) -> [u8; 32] {
    let mut m = <SimpleHmac<Blake2s256> as Mac>::new_from_slice(key).unwrap();
    m.update(input);
    m.finalize().into_bytes().into()
}

/// HKDF 변형: KDF_n(key, input) → n개의 32바이트 키
pub fn kdf<const N: usize>(key: &[u8; 32], input: &[u8]) -> [[u8; 32]; N] {
    let t0 = hmac(key, input);
    let mut out = [[0u8; 32]; N];
    let mut prev: Vec<u8> = Vec::new();
    for (i, o) in out.iter_mut().enumerate() {
        prev.push(i as u8 + 1);
        *o = hmac(&t0, &prev);
        prev = o.to_vec();
    }
    out
}

fn mac16(key: &[u8], input: &[u8]) -> [u8; 16] {
    let mut m = <Blake2sMac<U16> as Mac>::new_from_slice(key).unwrap();
    m.update(input);
    m.finalize().into_bytes().into()
}

fn nonce(counter: u64) -> Nonce {
    let mut n = [0u8; 12];
    n[4..].copy_from_slice(&counter.to_le_bytes()); // 32비트 0 || 64비트 LE 카운터
    n.into()
}

fn aead_seal(key: &[u8; 32], counter: u64, pt: &[u8], ad: &[u8]) -> Vec<u8> {
    ChaCha20Poly1305::new(Key::from_slice(key)).encrypt(&nonce(counter), Payload { msg: pt, aad: ad }).unwrap()
}

fn aead_open(key: &[u8; 32], counter: u64, ct: &[u8], ad: &[u8]) -> Result<Vec<u8>, WgError> {
    ChaCha20Poly1305::new(Key::from_slice(key)).decrypt(&nonce(counter), Payload { msg: ct, aad: ad }).map_err(|_| WgError::Decrypt)
}

fn dh(sk: &StaticSecret, pk: &[u8; 32]) -> [u8; 32] {
    sk.diffie_hellman(&PublicKey::from(*pk)).to_bytes()
}

// ---------- 2. 신원 ----------
pub struct Identity {
    pub secret: StaticSecret,
    pub public: [u8; 32],
}
impl Identity {
    pub fn generate() -> Self {
        let secret = StaticSecret::random_from_rng(OsRng);
        let public = PublicKey::from(&secret).to_bytes();
        Identity { secret, public }
    }
}

/// 수신자 공개키로 mac1 을 계산·검증한다 — 공개키를 모르는 스캐너의 패킷은 DH 계산 전에 버려진다.
fn mac1_key(receiver_pub: &[u8; 32]) -> [u8; 32] { hash(&[LABEL_MAC1, receiver_pub]) }

fn initial_chain(responder_pub: &[u8; 32]) -> ([u8; 32], [u8; 32]) {
    let c = hash(&[CONSTRUCTION]);
    let h = hash(&[&c, IDENTIFIER]);
    (c, hash(&[&h, responder_pub]))
}

/// TAI64N 타임스탬프(12바이트). 재생 공격 방지를 위해 단조 증가해야 한다.
pub fn tai64n(secs: u64, nanos: u32) -> [u8; 12] {
    let mut t = [0u8; 12];
    t[..8].copy_from_slice(&(0x4000_0000_0000_000a_u64 + secs).to_be_bytes());
    t[8..].copy_from_slice(&nanos.to_be_bytes());
    t
}

// ---------- 3. 세션(전송 키) ----------
pub struct Session {
    pub local_index: u32,
    pub remote_index: u32,
    send_key: [u8; 32],
    recv_key: [u8; 32],
    send_counter: u64,
    replay: ReplayWindow,
}

/// 64개 비트맵 슬라이딩 윈도(RFC 6479 축소판)
#[derive(Default)]
pub struct ReplayWindow { top: u64, bits: u64, any: bool }
impl ReplayWindow {
    pub fn check_and_set(&mut self, n: u64) -> bool {
        if !self.any { self.any = true; self.top = n; self.bits = 1; return true; }
        if n > self.top {
            let shift = n - self.top;
            self.bits = if shift >= 64 { 0 } else { self.bits << shift };
            self.bits |= 1;
            self.top = n;
            true
        } else {
            let off = self.top - n;
            if off >= 64 || self.bits & (1 << off) != 0 { return false; }
            self.bits |= 1 << off;
            true
        }
    }
}

impl Session {
    /// 전송 데이터 메시지(type 4): type|reserved|receiver|counter|AEAD(payload)
    pub fn seal(&mut self, payload: &[u8]) -> Vec<u8> {
        let c = self.send_counter;
        self.send_counter += 1;
        let mut out = vec![4, 0, 0, 0];
        out.extend_from_slice(&self.remote_index.to_le_bytes());
        out.extend_from_slice(&c.to_le_bytes());
        out.extend_from_slice(&aead_seal(&self.send_key, c, payload, &[]));
        out
    }

    pub fn open(&mut self, msg: &[u8]) -> Result<Vec<u8>, WgError> {
        if msg.len() < 32 { return Err(WgError::BadLength); }
        if msg[0] != 4 { return Err(WgError::BadType); }
        if u32::from_le_bytes(msg[4..8].try_into().unwrap()) != self.local_index { return Err(WgError::UnknownPeer); }
        let c = u64::from_le_bytes(msg[8..16].try_into().unwrap());
        let pt = aead_open(&self.recv_key, c, &msg[16..], &[])?; // 인증 먼저, 재생 검사 나중
        if !self.replay.check_and_set(c) { return Err(WgError::Replay); }
        Ok(pt)
    }
}

// ---------- 4. 핸드셰이크 ----------
pub struct InitiatorState {
    c: [u8; 32],
    h: [u8; 32],
    e: StaticSecret,
    sender: u32,
}

/// 개시자 → 응답자: Handshake Initiation (148 바이트)
pub fn create_initiation(me: &Identity, peer_pub: &[u8; 32], psk: &[u8; 32], sender: u32, ts: [u8; 12]) -> (Vec<u8>, InitiatorState) {
    let _ = psk; // psk 는 응답 단계에서 섞인다(IKpsk2 의 "2")
    let (mut c, mut h) = initial_chain(peer_pub);
    let e = StaticSecret::random_from_rng(OsRng);
    let e_pub = PublicKey::from(&e).to_bytes();
    [c] = kdf::<1>(&c, &e_pub);
    h = hash(&[&h, &e_pub]);
    let [c2, k] = kdf::<2>(&c, &dh(&e, peer_pub)); // es
    c = c2;
    let enc_static = aead_seal(&k, 0, &me.public, &h);
    h = hash(&[&h, &enc_static]);
    let [c3, k] = kdf::<2>(&c, &dh(&me.secret, peer_pub)); // ss
    c = c3;
    let enc_ts = aead_seal(&k, 0, &ts, &h);
    h = hash(&[&h, &enc_ts]);

    let mut msg = vec![1, 0, 0, 0];
    msg.extend_from_slice(&sender.to_le_bytes());
    msg.extend_from_slice(&e_pub);
    msg.extend_from_slice(&enc_static); // 32 + 16
    msg.extend_from_slice(&enc_ts); // 12 + 16
    let m1 = mac16(&mac1_key(peer_pub), &msg);
    msg.extend_from_slice(&m1);
    msg.extend_from_slice(&[0u8; 16]); // mac2: 쿠키가 없으면 0
    debug_assert_eq!(msg.len(), INIT_LEN);
    (msg, InitiatorState { c, h, e, sender })
}

/// 응답자: 초기화 메시지를 검증하고 응답(92 바이트)과 세션을 만든다.
/// `known_peer` 는 (공개키, psk, 마지막 타임스탬프)를 돌려주는 조회 함수.
pub fn consume_initiation_and_respond(
    me: &Identity,
    msg: &[u8],
    lookup: impl Fn(&[u8; 32]) -> Option<([u8; 32], [u8; 12])>,
    my_index: u32,
) -> Result<(Vec<u8>, Session, [u8; 32], [u8; 12]), WgError> {
    if msg.len() != INIT_LEN { return Err(WgError::BadLength); }
    if msg[0] != 1 { return Err(WgError::BadType); }
    // 1) 가장 싼 검사부터: mac1
    if mac16(&mac1_key(&me.public), &msg[..116]) != msg[116..132] { return Err(WgError::BadMac1); }
    let sender = u32::from_le_bytes(msg[4..8].try_into().unwrap());
    let e_pub: [u8; 32] = msg[8..40].try_into().unwrap();
    let (mut c, mut h) = initial_chain(&me.public);
    [c] = kdf::<1>(&c, &e_pub);
    h = hash(&[&h, &e_pub]);
    let [c2, k] = kdf::<2>(&c, &dh(&me.secret, &e_pub));
    c = c2;
    let s_pub: [u8; 32] = aead_open(&k, 0, &msg[40..88], &h)?.try_into().map_err(|_| WgError::Decrypt)?;
    h = hash(&[&h, &msg[40..88]]);
    let (psk, last_ts) = lookup(&s_pub).ok_or(WgError::UnknownPeer)?;
    let [c3, k] = kdf::<2>(&c, &dh(&me.secret, &s_pub));
    c = c3;
    let ts: [u8; 12] = aead_open(&k, 0, &msg[88..116], &h)?.try_into().map_err(|_| WgError::Decrypt)?;
    if ts <= last_ts { return Err(WgError::StaleTimestamp); } // 재생된 초기화 거부
    h = hash(&[&h, &msg[88..116]]);

    // 응답 작성
    let e = StaticSecret::random_from_rng(OsRng);
    let er_pub = PublicKey::from(&e).to_bytes();
    [c] = kdf::<1>(&c, &er_pub);
    h = hash(&[&h, &er_pub]);
    [c] = kdf::<1>(&c, &dh(&e, &e_pub)); // ee
    [c] = kdf::<1>(&c, &dh(&e, &s_pub)); // se
    let [c4, t, k] = kdf::<3>(&c, &psk); // psk
    c = c4;
    h = hash(&[&h, &t]);
    let empty = aead_seal(&k, 0, &[], &h);

    let mut out = vec![2, 0, 0, 0];
    out.extend_from_slice(&my_index.to_le_bytes());
    out.extend_from_slice(&sender.to_le_bytes());
    out.extend_from_slice(&er_pub);
    out.extend_from_slice(&empty);
    let m1 = mac16(&mac1_key(&s_pub), &out);
    out.extend_from_slice(&m1);
    out.extend_from_slice(&[0u8; 16]);
    let [recv, send] = kdf::<2>(&c, &[]); // 응답자는 개시자와 반대
    let sess = Session { local_index: my_index, remote_index: sender, send_key: send, recv_key: recv, send_counter: 0, replay: ReplayWindow::default() };
    Ok((out, sess, s_pub, ts))
}

pub fn consume_response(me: &Identity, st: InitiatorState, psk: &[u8; 32], msg: &[u8]) -> Result<Session, WgError> {
    if msg.len() != RESP_LEN { return Err(WgError::BadLength); }
    if msg[0] != 2 { return Err(WgError::BadType); }
    if mac16(&mac1_key(&me.public), &msg[..60]) != msg[60..76] { return Err(WgError::BadMac1); }
    if u32::from_le_bytes(msg[8..12].try_into().unwrap()) != st.sender { return Err(WgError::UnknownPeer); }
    let remote = u32::from_le_bytes(msg[4..8].try_into().unwrap());
    let er_pub: [u8; 32] = msg[12..44].try_into().unwrap();
    let (mut c, mut h) = (st.c, st.h);
    [c] = kdf::<1>(&c, &er_pub);
    h = hash(&[&h, &er_pub]);
    [c] = kdf::<1>(&c, &dh(&st.e, &er_pub)); // ee
    [c] = kdf::<1>(&c, &dh(&me.secret, &er_pub)); // se
    let [c4, t, k] = kdf::<3>(&c, psk);
    c = c4;
    h = hash(&[&h, &t]);
    aead_open(&k, 0, &msg[44..60], &h)?; // 빈 평문 인증 = 응답자가 키를 안다는 증명
    let [send, recv] = kdf::<2>(&c, &[]);
    Ok(Session { local_index: st.sender, remote_index: remote, send_key: send, recv_key: recv, send_counter: 0, replay: ReplayWindow::default() })
}

#[cfg(test)]
mod tests {
    use super::*;

    struct Pair { a: Identity, b: Identity, psk: [u8; 32] }
    fn pair() -> Pair { Pair { a: Identity::generate(), b: Identity::generate(), psk: [7u8; 32] } }

    fn handshake(p: &Pair) -> (Session, Session) {
        let (init, st) = create_initiation(&p.a, &p.b.public, &p.psk, 11, tai64n(100, 0));
        assert_eq!(init.len(), INIT_LEN);
        let a_pub = p.a.public;
        let psk = p.psk;
        let (resp, sb, who, _) = consume_initiation_and_respond(&p.b, &init, |k| (k == &a_pub).then_some((psk, [0; 12])), 22).unwrap();
        assert_eq!(who, p.a.public);
        assert_eq!(resp.len(), RESP_LEN);
        let sa = consume_response(&p.a, st, &p.psk, &resp).unwrap();
        (sa, sb)
    }

    #[test]
    fn kdf_outputs_differ() {
        let [a, b, c] = kdf::<3>(&[0; 32], b"x");
        assert!(a != b && b != c);
        assert_eq!(kdf::<1>(&[0; 32], b"x")[0], a);
    }

    #[test]
    fn full_handshake_and_transport() {
        let p = pair();
        let (mut a, mut b) = handshake(&p);
        let pkt = a.seal(b"ICMP echo request");
        assert_eq!(b.open(&pkt).unwrap(), b"ICMP echo request");
        let back = b.seal(b"reply");
        assert_eq!(a.open(&back).unwrap(), b"reply");
    }

    #[test]
    fn replayed_transport_packet_rejected() {
        let p = pair();
        let (mut a, mut b) = handshake(&p);
        let p1 = a.seal(b"1");
        let p2 = a.seal(b"2");
        assert!(b.open(&p2).is_ok());
        assert!(b.open(&p1).is_ok(), "순서 뒤바뀜은 허용");
        assert_eq!(b.open(&p1), Err(WgError::Replay));
    }

    #[test]
    fn tampered_or_unknown_rejected() {
        let p = pair();
        let (mut init, _) = create_initiation(&p.a, &p.b.public, &p.psk, 1, tai64n(1, 0));
        init[50] ^= 1;
        assert_eq!(consume_initiation_and_respond(&p.b, &init, |_| Some((p.psk, [0; 12])), 2).err(), Some(WgError::BadMac1));
        let (init, _) = create_initiation(&p.a, &p.b.public, &p.psk, 1, tai64n(1, 0));
        assert_eq!(consume_initiation_and_respond(&p.b, &init, |_| None, 2).err(), Some(WgError::UnknownPeer));
        // 공개키를 모르는 제3자는 mac1 조차 맞출 수 없다
        let stranger = Identity::generate();
        let (init, _) = create_initiation(&p.a, &stranger.public, &p.psk, 1, tai64n(1, 0));
        assert_eq!(consume_initiation_and_respond(&p.b, &init, |_| Some((p.psk, [0; 12])), 2).err(), Some(WgError::BadMac1));
    }

    #[test]
    fn replayed_initiation_rejected_by_timestamp() {
        let p = pair();
        let (init, _) = create_initiation(&p.a, &p.b.public, &p.psk, 1, tai64n(50, 0));
        let r = consume_initiation_and_respond(&p.b, &init, |_| Some((p.psk, tai64n(50, 0))), 2);
        assert_eq!(r.err(), Some(WgError::StaleTimestamp));
    }

    #[test]
    fn psk_mismatch_fails_at_response() {
        let p = pair();
        let (init, st) = create_initiation(&p.a, &p.b.public, &p.psk, 1, tai64n(1, 0));
        let (resp, ..) = consume_initiation_and_respond(&p.b, &init, |_| Some(([9u8; 32], [0; 12])), 2).unwrap();
        assert_eq!(consume_response(&p.a, st, &p.psk, &resp).err(), Some(WgError::Decrypt));
    }

    #[test]
    fn replay_window_edges() {
        let mut w = ReplayWindow::default();
        assert!(w.check_and_set(100));
        assert!(w.check_and_set(37)); // 63 뒤: 아직 창 안
        assert!(!w.check_and_set(36)); // 64 뒤: 창 밖
        assert!(w.check_and_set(500));
        assert!(!w.check_and_set(100));
    }
}
