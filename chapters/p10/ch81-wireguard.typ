#import "/style/theme.typ": *

= WireGuard: Noise 핸드셰이크를 직접 조립하기

#intro[
  - WireGuard가 IPsec·OpenVPN과 다른 점: 고정된 암호 묶음, 4천 줄 남짓한 커널 코드, "조용한" 프로토콜
  - Noise 프로토콜 프레임워크와 IK 패턴, `psk2` 수정자의 의미
  - 개시 메시지(148바이트)와 응답 메시지(92바이트)의 바이트 배치와 키 스케줄
  - BLAKE2s·HMAC·HKDF·X25519·ChaCha20-Poly1305를 조립해 핸드셰이크를 구현한다
  - mac1/mac2 쿠키, TAI64N 타임스탬프, 재생 방지 윈도로 DoS·재생 공격 막기
  - 암호키 라우팅(cryptokey routing), 타이머와 재키잉, boringtun으로 보는 실제 구현
]

== WireGuard는 왜 다른가

24장에서 IPsec과 SSL VPN을 다루면서 "협상"이 얼마나 복잡한지 보았다. IKEv2는 암호 묶음(cipher suite), DH 그룹, 인증 방식, 수명, NAT-T 사용 여부를 주고받으며 합의한다. 협상 가능한 선택지가 많을수록 구현이 커지고, 구현이 커질수록 버그와 다운그레이드 공격의 여지가 생긴다. OpenSSL에 의존하는 OpenVPN은 TLS의 모든 복잡성을 그대로 가져온다.

2015년 Jason A. Donenfeld가 발표하고 2020년 리눅스 5.6에 들어간 WireGuard는 정반대 철학을 택했다.

/ 암호 민첩성(crypto agility) 포기: 암호 알고리즘은 고정이다. 키 교환 X25519, 대칭 암호 ChaCha20-Poly1305, 해시 BLAKE2s, 키 유도 HKDF. 협상이 없으니 다운그레이드도 없다. 알고리즘이 깨지면 프로토콜 _버전_ 을 올린다.
/ 작은 코드: 리눅스 커널 구현은 약 4천 줄이다. IPsec 스택(xfrm + strongSwan)이나 OpenVPN은 수십만 줄이다. 감사(audit)와 형식 검증이 현실적으로 가능하다. 실제로 WireGuard 핸드셰이크는 Tamarin, CryptoVerif 같은 도구로 형식 검증되었다.
/ 조용함(stealth): 인증되지 않은 패킷에는 _아무 응답도 하지 않는다._ 포트 스캔으로는 WireGuard가 떠 있는지조차 알 수 없다. 이 성질은 이 장에서 구현할 mac1 검사에서 나온다.
/ 상태 없는 겉모습: 사용자는 "인터페이스 + 피어 공개키 + 허용 IP" 만 설정한다. 세션 수립, 재키잉, 키 폐기는 타이머가 알아서 한다. 터널이 "연결됨/끊김" 상태를 가지지 않는 것처럼 보인다.

#table(
  columns: (auto, 1fr, 1fr, 1fr),
  [항목], [IPsec(IKEv2)], [OpenVPN], [WireGuard],
  [협상], [암호 묶음·그룹 협상], [TLS 협상], [없음(고정)],
  [계층], [L3(커널 xfrm)], [L3/L2(사용자 공간 tun/tap)], [L3(커널 또는 사용자 공간)],
  [전송], [ESP(IP 50), UDP 4500], [UDP/TCP], [UDP만],
  [인증], [인증서·PSK·EAP], [인증서], [정적 공개키(+선택 PSK)],
  [코드 규모], [수십만 줄], [수십만 줄(+OpenSSL)], [약 4천 줄(커널)],
  [로밍], [MOBIKE 필요], [재연결], [기본 지원(엔드포인트 자동 갱신)],
)

이 장에서는 WireGuard의 심장인 핸드셰이크를 _암호 기본 요소만으로_ 직접 조립한다. 목표는 "WireGuard를 대체할 구현"이 아니라, 백서의 수식 한 줄 한 줄이 코드에서 무엇이 되는지 손으로 확인하는 것이다.

#note("교육용 구현이라는 점")[
  `ch81-wgnoise` 는 WireGuard 백서(NDSS 2017)의 5.4절을 따라 작성했지만, _공식 테스트 벡터나 실제 WireGuard 피어와의 상호운용성으로 검증하지 않았다._ 쿠키 응답(mac2), 타이머, 재키잉, 세션 테이블, 상수 시간 비교 같은 요소도 빠져 있다. 실서비스에는 커널 WireGuard, wireguard-go, 또는 Cloudflare의 boringtun을 쓴다. 이 장 끝에서 boringtun의 API를 살펴본다.
]

== Noise 프로토콜 프레임워크

WireGuard의 핸드셰이크는 Trevor Perrin이 설계한 Noise 프로토콜 프레임워크의 한 인스턴스다. Noise는 "DH 기반 핸드셰이크를 짜는 문법"이다. 몇 가지 토큰으로 패턴을 기술하면, 그 패턴에서 키 스케줄과 보안 성질이 기계적으로 결정된다. Signal 메신저, WhatsApp, Lightning Network, libp2p도 Noise를 쓴다.

=== 토큰과 패턴

Noise 패턴은 메시지별 토큰 나열이다. 주요 토큰은 다음과 같다.

#table(
  columns: (auto, 1fr),
  [토큰], [의미],
  [`e`], [보내는 쪽이 새 임시(ephemeral) 키 쌍을 만들고 공개키를 평문으로 보낸다],
  [`s`], [보내는 쪽의 정적(static) 공개키를 _현재 키로 암호화해서_ 보낸다],
  [`ee`], [양쪽 임시 키끼리 DH],
  [`es`], [개시자 임시 키 × 응답자 정적 키 DH],
  [`se`], [개시자 정적 키 × 응답자 임시 키 DH],
  [`ss`], [양쪽 정적 키끼리 DH],
  [`psk`], [사전 공유 대칭키를 체이닝 키에 섞는다],
)

패턴 이름의 두 글자는 각각 개시자와 응답자의 정적 키 처리 방식을 뜻한다. 첫 글자 `I` 는 "개시자의 정적 키를 첫 메시지에 _즉시(Immediately)_ 보낸다", 두 번째 글자 `K` 는 "응답자의 정적 키를 개시자가 미리 _안다(Known)_" 는 뜻이다. VPN 클라이언트는 서버 공개키를 설정 파일로 받으므로 `K` 가 자연스럽고, 서버는 누가 접속했는지 첫 메시지에서 알아야 하므로 `I` 가 자연스럽다.

IK 패턴은 이렇게 적는다.

```
IK:
  <- s                 (사전 지식: 개시자는 응답자 s를 안다)
  ...
  -> e, es, s, ss      (메시지 1)
  <- e, ee, se         (메시지 2)
```

여기에 `psk2` 수정자가 붙으면 "두 번째 메시지 끝에 psk 토큰을 넣는다"는 뜻이 된다. 최종 이름이 `Noise_IKpsk2_25519_ChaChaPoly_BLAKE2s` 이며, 이 문자열이 코드의 `CONSTRUCTION` 상수로 그대로 들어간다. 프로토콜 이름이 해시의 초깃값이 되므로, 이름이 한 글자만 달라도 모든 키가 달라진다. 서로 다른 프로토콜 간의 키 혼용을 원천적으로 막는 장치다.

=== 두 개의 누적값: 체이닝 키 C와 핸드셰이크 해시 H

Noise 핸드셰이크는 진행하면서 두 값을 갱신한다.

/ 체이닝 키 C: 지금까지의 DH 결과를 모두 섞은 비밀 값이다. DH를 할 때마다 `C, k = KDF(C, DH결과)` 로 갱신하고, 함께 나온 `k` 로 다음 페이로드를 암호화한다.
/ 핸드셰이크 해시 H: 지금까지 _보내고 받은 모든 바이트_ 의 해시다. 비밀이 아니다. 모든 AEAD 암호화에 연관 데이터(AD)로 들어가서, 상대가 중간 메시지를 바꿔치기하면 다음 복호화가 실패하게 만든다. 이것이 "대본(transcript) 바인딩"이다.

#fig("/figures/p10/ch81-keychain.svg", [체이닝 키 C는 DH 결과를 차례로 흡수하고, H는 대본 전체를 묶어 AEAD의 연관 데이터로 쓰인다.])

== 암호 기본 요소

이제 코드로 들어간다. 의존성은 다음과 같다.

#raw(read("/code/crates/ch81-wgnoise/Cargo.toml"), lang: "toml", block: true)

`x25519-dalek` 2.0은 `static_secrets` 기능을 켜야 재사용 가능한 `StaticSecret` 을 쓸 수 있다(기본 `EphemeralSecret` 은 DH 한 번에 소모된다). 최신판 3.0이 있지만 API 안정성을 위해 2.0을 썼다. `rand_core` 의 `getrandom` 기능은 OS 난수 생성기(`OsRng`)를 쓰기 위한 것이다.

=== HASH, HMAC, KDF

```rust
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
```

`hash` 는 여러 조각을 이어 붙인 것의 BLAKE2s-256 해시다. 백서의 `HASH(a ‖ b)` 표기를 `hash(&[a, b])` 로 옮겼다. 연결 연산을 위해 임시 버퍼를 만들지 않고 조각을 차례로 `update` 한다.

HMAC은 `hmac` 크레이트의 `SimpleHmac` 을 썼다. 일반 `Hmac<D>` 는 내부 블록 크기 정보가 필요한 "코어" 해시 타입을 요구하는데, BLAKE2s의 가변 출력 타입과 맞물리지 않아 `SimpleHmac` 을 쓰는 것이 관례다. WireGuard는 BLAKE2s 자체의 키 모드가 아니라 _표준 HMAC 구성_ 을 쓴다는 점에 주의하자. 반대로 mac1은 BLAKE2s 키 모드를 쓴다. 둘을 헷갈리면 상호운용이 깨진다.

```rust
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
```

이것이 HKDF(RFC 5869)의 단순화된 판이다. 1단계(extract): `t0 = HMAC(C, input)`. 2단계(expand): `t1 = HMAC(t0, 0x01)`, `t2 = HMAC(t0, t1 ‖ 0x02)`, `t3 = HMAC(t0, t2 ‖ 0x03)`. 백서의 `KDF1`, `KDF2`, `KDF3` 은 각각 앞의 1, 2, 3개 출력을 쓴다. Rust의 const 제네릭 덕분에 `kdf::<2>(...)` 가 `[[u8;32]; 2]` 를 돌려주고, 호출 쪽에서 `let [c2, k] = kdf::<2>(...)` 처럼 배열 패턴으로 바로 분해할 수 있다. 출력 개수를 잘못 쓰면 컴파일 에러가 나므로 실수가 줄어든다.

테스트 `kdf_outputs_differ` 는 세 출력이 서로 다르고, `KDF1` 의 출력이 `KDF3` 의 첫 출력과 같다는 성질(접두 일관성)을 확인한다.

=== AEAD와 논스

```rust
fn nonce(counter: u64) -> Nonce {
    let mut n = [0u8; 12];
    n[4..].copy_from_slice(&counter.to_le_bytes());
    n.into()
}
```

ChaCha20-Poly1305의 논스는 96비트다. WireGuard는 앞 32비트를 0으로, 뒤 64비트를 리틀 엔디언 카운터로 채운다. AEAD의 철칙은 _같은 키로 같은 논스를 두 번 쓰지 않는 것_ 이다. 핸드셰이크 중에는 키가 매번 새로 유도되므로 카운터 0만 쓰고, 전송 단계에서는 패킷마다 카운터를 1씩 올린다. 64비트 카운터는 초당 10억 패킷을 보내도 584년이 걸려야 넘치지만, WireGuard는 그보다 훨씬 앞서 `REJECT_AFTER_MESSAGES`(2^64 − 2^13 − 1)와 시간 기반 재키잉으로 키를 교체한다.

`aead_seal` 과 `aead_open` 은 `chacha20poly1305` 크레이트의 `Payload { msg, aad }` 로 연관 데이터를 함께 넘긴다. 핸드셰이크에서는 `aad` 에 `H` 를, 전송 데이터에서는 빈 슬라이스를 넣는다.

=== X25519 DH

```rust
fn dh(sk: &StaticSecret, pk: &[u8; 32]) -> [u8; 32] {
    sk.diffie_hellman(&PublicKey::from(*pk)).to_bytes()
}
```

X25519는 Curve25519 위의 DH다. 공개키와 비밀키가 모두 32바이트이고, 상수 시간 구현이 쉬우며, 모든 32바이트 문자열이 유효한 공개키로 처리된다(점 검증이 필요 없다). 단 "작은 부분군" 공개키(예: 전부 0)를 받으면 DH 결과가 0이 된다. 실제 WireGuard는 DH 결과가 0이면 핸드셰이크를 거부한다. 이 교육용 구현에는 그 검사가 빠져 있다 — 연습문제 3.

== 메시지 1: Handshake Initiation

#fig("/figures/p10/ch81-handshake.svg", [Noise_IKpsk2 핸드셰이크: 두 메시지(1-RTT)로 상호 인증과 전송 키 합의가 끝난다.])

=== 바이트 배치

#table(
  columns: (auto, auto, 1fr),
  [오프셋], [길이], [필드],
  [0], [1], [type = 1],
  [1], [3], [reserved = 0],
  [4], [4], [sender index (LE)],
  [8], [32], [unencrypted_ephemeral (E_i 공개키)],
  [40], [48], [encrypted_static (S_i 공개키 32 + 태그 16)],
  [88], [28], [encrypted_timestamp (TAI64N 12 + 태그 16)],
  [116], [16], [mac1],
  [132], [16], [mac2],
  [합], [148], [],
)

sender index는 개시자가 고른 32비트 임의 값으로, 이후 응답자가 이 세션을 가리킬 때 쓴다. IP 주소나 포트 대신 인덱스로 세션을 찾기 때문에 클라이언트의 IP가 바뀌어도(Wi-Fi → LTE) 세션이 유지된다. 이것이 WireGuard 로밍의 기반이다.

=== 키 스케줄을 코드로

```rust
let (mut c, mut h) = initial_chain(peer_pub);
let e = StaticSecret::random_from_rng(OsRng);
let e_pub = PublicKey::from(&e).to_bytes();
[c] = kdf::<1>(&c, &e_pub);                 // e
h = hash(&[&h, &e_pub]);
let [c2, k] = kdf::<2>(&c, &dh(&e, peer_pub)); // es
c = c2;
let enc_static = aead_seal(&k, 0, &me.public, &h); // s
h = hash(&[&h, &enc_static]);
let [c3, k] = kdf::<2>(&c, &dh(&me.secret, peer_pub)); // ss
c = c3;
let enc_ts = aead_seal(&k, 0, &ts, &h);     // {timestamp}
h = hash(&[&h, &enc_ts]);
```

`initial_chain` 은 `C = HASH(CONSTRUCTION)`, `H = HASH(HASH(C ‖ IDENTIFIER) ‖ S_r^pub)` 를 만든다. 응답자 공개키가 초기 H에 들어가므로, 엉뚱한 서버 공개키로 시작한 핸드셰이크는 첫 AEAD부터 실패한다.

한 줄씩 보면 Noise 토큰과 정확히 대응한다.

+ `e`: 임시 키를 만들고 공개키를 C와 H에 섞는다. 임시 공개키는 평문으로 전송된다.
+ `es`: 개시자 임시 비밀키 × 응답자 정적 공개키. 이 시점에 응답자만 계산할 수 있는 키 `k` 가 생긴다.
+ `s`: 그 `k` 로 개시자의 _정적 공개키_ 를 암호화한다. 수동적 도청자는 누가 접속하는지 알 수 없다(신원 은닉). 단, 응답자의 정적 비밀키가 나중에 유출되면 과거 개시자 신원이 드러난다 — IK 패턴의 알려진 한계다.
+ `ss`: 정적 × 정적 DH. 이 키로 암호화된 타임스탬프를 복호화할 수 있다는 것은 "상대가 S_i 비밀키를 가지고 있다"는 증명이 된다. 첫 메시지만으로 응답자는 개시자를 인증한다.
+ `{timestamp}`: TAI64N 시각을 암호화해 넣는다. 재생 방지용이다(뒤에서 설명).

Rust 문법 하나: `[c] = kdf::<1>(...)` 은 Rust 1.59부터 가능한 _구조 분해 대입_ 이다. 이미 선언된 `mut c` 에 배열의 유일한 원소를 대입한다. 반면 `let [c2, k] = ...; c = c2;` 처럼 쓴 곳은 `k` 를 새로 선언해야 해서 `let` 을 썼다.

`create_initiation` 은 끝에 mac1을 계산해 붙이고 mac2는 0으로 채운 뒤, 다음 단계에 필요한 `(C, H, E_i 비밀키, sender)` 를 `InitiatorState` 로 돌려준다. `psk` 인자는 받지만 쓰지 않는다. IKpsk2 의 psk는 _두 번째_ 메시지에서 섞이기 때문이다.

== mac1과 mac2: DH 전에 거르기

```rust
fn mac1_key(receiver_pub: &[u8; 32]) -> [u8; 32] { hash(&[LABEL_MAC1, receiver_pub]) }
...
let m1 = mac16(&mac1_key(peer_pub), &msg);   // msg = 앞 116바이트
```

mac1은 `MAC(HASH("mac1----" ‖ S_r^pub), 메시지[0..116])` 이다. MAC은 BLAKE2s의 키 모드로 16바이트 출력을 낸다(`Blake2sMac<U16>`). 키가 _응답자의 공개키_ 에서 나온다는 점이 핵심이다. 공개키는 비밀이 아니지만, 아무에게나 알려진 것도 아니다. 서버 공개키를 모르는 포트 스캐너나 인터넷 전체를 훑는 봇은 올바른 mac1을 만들 수 없다.

응답자의 처리 순서를 보자.

```rust
if msg.len() != INIT_LEN { return Err(WgError::BadLength); }
if msg[0] != 1 { return Err(WgError::BadType); }
if mac16(&mac1_key(&me.public), &msg[..116]) != msg[116..132] { return Err(WgError::BadMac1); }
```

길이, 타입, mac1 — 가장 싼 검사부터 한다. X25519 DH 한 번은 BLAKE2s 해시보다 수십 배 비싸다. mac1이 틀린 패킷에 DH를 하지 않으므로, 공격자가 무작위 패킷을 쏟아부어도 CPU를 태우지 못한다. 그리고 mac1이 틀리면 _응답을 보내지 않는다._ 이것이 앞에서 말한 "조용함"의 실체다. 테스트 `tampered_or_unknown_rejected` 는 세 경우를 확인한다. 메시지 한 비트를 뒤집으면 `BadMac1`, 공개키를 모르는 제3자를 대상으로 만든 메시지도 `BadMac1`, mac1은 맞지만 등록되지 않은 피어면 `UnknownPeer`.

#note("상수 시간 비교")[
  코드의 `!=` 비교는 첫 불일치 바이트에서 멈춘다. 이론적으로 응답 시간 차이로 올바른 MAC을 한 바이트씩 추측하는 타이밍 공격이 가능하다. mac1은 응답을 보내지 않으므로 위험이 낮지만, 실서비스에서는 `subtle::ConstantTimeEq` 로 비교한다.
]

=== mac2와 쿠키

mac1만으로는 _공개키를 아는_ 공격자의 홍수를 막지 못한다. 공개키는 설정 파일로 여러 사람에게 배포되므로 유출될 수 있다. 서버가 과부하 상태가 되면 WireGuard는 mac2를 요구한다.

+ 과부하인 응답자는 핸드셰이크 대신 _쿠키 응답(type 3)_ 을 보낸다. 쿠키는 `MAC(R_secret, 출발지 IP ‖ 포트)` 이고, `R_secret` 은 2분마다 바뀌는 서버의 비밀 값이다. 쿠키 자체는 XChaCha20-Poly1305로 암호화되어 해당 개시자만 읽을 수 있다.
+ 개시자는 다음 개시 메시지에 `mac2 = MAC(쿠키, 메시지[0..132])` 를 넣는다.
+ 응답자는 mac2를 검증해 "이 출발지 IP가 진짜로 패킷을 받을 수 있다"(출발지 위조가 아님)를 확인한 뒤 출발지별 속도 제한을 건다.

TCP SYN 쿠키, DTLS의 HelloVerifyRequest, QUIC의 Retry(77장)와 같은 발상이다. "상태를 만들기 전에 주소를 검증하라." 이 교육용 구현은 mac2를 0으로 채우기만 한다.

== 응답자의 처리와 메시지 2

=== 개시 메시지 소비

응답자는 개시자와 _똑같은 순서로_ C와 H를 계산한다. 차이는 DH의 피연산자가 반대라는 것뿐이다. `es` 를 개시자는 `DH(E_i^priv, S_r^pub)` 로, 응답자는 `DH(S_r^priv, E_i^pub)` 로 계산하며 결과는 같다.

```rust
let s_pub: [u8; 32] = aead_open(&k, 0, &msg[40..88], &h)?...;
h = hash(&[&h, &msg[40..88]]);
let (psk, last_ts) = lookup(&s_pub).ok_or(WgError::UnknownPeer)?;
```

정적 공개키를 복호화하면 _누가_ 접속했는지 알게 된다. `lookup` 클로저는 이 공개키로 피어 테이블을 조회해 psk와 그 피어의 마지막 타임스탬프를 돌려준다. 테이블에 없으면 즉시 거부하고 다음 DH(`ss`)를 하지 않는다. 함수 시그니처를 클로저로 받은 이유는 피어 저장소(`HashMap`, 데이터베이스, 설정 파일)를 이 모듈이 몰라도 되게 하기 위해서다.

=== TAI64N 타임스탬프와 재생 공격

```rust
if ts <= last_ts { return Err(WgError::StaleTimestamp); }
```

공격자가 지난주에 캡처한 개시 메시지를 다시 보내면 어떻게 될까. mac1도 맞고, 암호문도 유효하다. 응답자는 이것을 정상 요청으로 보고 새 세션을 만들 것이다. 공격자는 세션 키를 모르므로 데이터를 보낼 수는 없지만, 응답자의 기존 세션을 이 가짜 세션으로 _덮어쓰게_ 만들어 통신을 방해할 수 있다.

WireGuard는 개시 메시지에 TAI64N 타임스탬프(8바이트 TAI 초 + 4바이트 나노초, 빅 엔디언)를 넣고, 응답자는 피어별로 _본 적 있는 가장 큰 타임스탬프_ 를 기억한다. 새 메시지의 타임스탬프가 그보다 크지 않으면 거부한다. 빅 엔디언이므로 바이트 배열 사전식 비교(`<=`)가 시간 비교와 같다. 코드에서 `[u8; 12]` 를 바로 비교할 수 있는 이유다.

시계가 정확할 필요는 없다. 단조 증가하기만 하면 된다. 다만 클라이언트 시계가 _뒤로_ 크게 가면(예: 배터리가 빠졌다 들어온 임베디드 장비) 서버가 재시작될 때까지 접속이 거부될 수 있다. 실서비스 구현은 타임스탬프 해상도를 일부러 낮춰 정보 유출(정확한 시각)을 줄이기도 한다. 테스트 `replayed_initiation_rejected_by_timestamp` 가 같은 시각의 재생을 거부하는지 확인한다.

=== 응답 메시지 작성

```rust
let e = StaticSecret::random_from_rng(OsRng);
let er_pub = PublicKey::from(&e).to_bytes();
[c] = kdf::<1>(&c, &er_pub);           // e
h = hash(&[&h, &er_pub]);
[c] = kdf::<1>(&c, &dh(&e, &e_pub));   // ee
[c] = kdf::<1>(&c, &dh(&e, &s_pub));   // se
let [c4, t, k] = kdf::<3>(&c, &psk);   // psk
c = c4;
h = hash(&[&h, &t]);
let empty = aead_seal(&k, 0, &[], &h); // {}
```

+ `ee`: 임시 × 임시. 순방향 비밀성(forward secrecy)의 원천이다. 두 정적 비밀키가 나중에 모두 유출되어도, 이미 폐기된 임시 비밀키 없이는 이 세션의 키를 복원할 수 없다.
+ `se`: 개시자 정적 × 응답자 임시. 응답자 쪽에서 "개시자가 정말 S_i 비밀키를 가졌는가"를 한 번 더 키에 묶는다(KCI 저항).
+ `psk`: `KDF3` 의 세 출력 중 가운데 `t` 는 H에, 마지막 `k` 는 빈 페이로드 암호화에 쓴다. psk를 설정하지 않으면 32바이트 0을 쓴다.
+ `{}`: 빈 평문을 암호화하면 16바이트 태그만 남는다. 이 태그가 검증된다는 것은 "응답자가 지금까지의 모든 DH와 psk를 알고 있다"는 증명이다.

응답 메시지 배치는 type(1) + reserved(3) + sender(4) + receiver(4) + 임시 공개키(32) + empty(16) + mac1(16) + mac2(16) = 92바이트다. mac1의 키는 이번엔 _개시자의_ 공개키에서 유도한다.

=== psk가 주는 양자 내성

`psk2` 는 왜 굳이 마지막에 대칭키를 섞을까. 미래에 대형 양자컴퓨터가 등장하면 Shor 알고리즘으로 X25519가 깨진다. 공격자가 오늘 트래픽을 녹화해 두었다가 나중에 복호화하는 "harvest now, decrypt later" 위협이다. psk를 섞어 두면 DH가 모두 깨져도 psk를 모르는 한 세션 키를 계산할 수 없다. psk는 대칭키이므로 Grover 알고리즘에 의해 보안 강도가 절반(256→128비트)으로 줄 뿐이다. 다만 psk를 _어떻게 안전하게 배포하느냐_ 는 별도의 문제다. 최근에는 ML-KEM(Kyber)으로 psk를 주기적으로 협상하는 Rosenpass 같은 보조 프로토콜이 쓰인다. 테스트 `psk_mismatch_fails_at_response` 는 양쪽 psk가 다르면 개시자가 응답의 빈 태그를 복호화하지 못하고 `Decrypt` 로 실패하는 것을 확인한다.

== 전송 키와 데이터 메시지

```rust
let [send, recv] = kdf::<2>(&c, &[]);   // 개시자
let [recv, send] = kdf::<2>(&c, &[]);   // 응답자: 순서가 반대
```

핸드셰이크가 끝나면 양쪽은 같은 C에서 두 개의 키를 유도한다. 개시자의 송신 키가 응답자의 수신 키가 되도록 순서를 뒤집는다. 방향마다 다른 키를 쓰므로 양쪽이 같은 카운터 값을 써도 논스 재사용이 아니다. 그리고 C, H, 임시 비밀키는 이 시점에 _폐기_ 한다(Rust에서는 `InitiatorState` 가 소비되며 드롭된다. 실서비스는 `zeroize` 로 메모리를 지운다).

=== 데이터 메시지

```rust
pub fn seal(&mut self, payload: &[u8]) -> Vec<u8> {
    let c = self.send_counter;
    self.send_counter += 1;
    let mut out = vec![4, 0, 0, 0];
    out.extend_from_slice(&self.remote_index.to_le_bytes());
    out.extend_from_slice(&c.to_le_bytes());
    out.extend_from_slice(&aead_seal(&self.send_key, c, payload, &[]));
    out
}
```

데이터 메시지(type 4)는 16바이트 헤더(type, reserved, receiver index, 카운터) + 암호화된 IP 패킷 + 16바이트 태그다. 오버헤드는 32바이트이고, 바깥 IP/UDP 헤더(IPv4 20 + UDP 8)를 더하면 60바이트다. 그래서 WireGuard 인터페이스의 기본 MTU는 1500 − 80 = 1420이다(IPv6 바깥 헤더 40바이트를 가정한 보수적 값). 실제 WireGuard는 평문을 16바이트 배수로 패딩해 길이 정보 유출을 줄이는데, 이 구현은 생략했다.

=== 수신과 재생 방지 윈도

```rust
let pt = aead_open(&self.recv_key, c, &msg[16..], &[])?; // 인증 먼저
if !self.replay.check_and_set(c) { return Err(WgError::Replay); }
```

순서가 중요하다. 재생 검사를 _복호화 성공 뒤에_ 한다. 반대로 하면 공격자가 위조한 패킷(임의 카운터, 잘못된 태그)으로 윈도를 앞으로 밀어 버려, 정상 패킷이 "너무 오래됨"으로 거부될 수 있다. 인증되지 않은 입력으로 상태를 바꾸지 말라는 원칙이다.

UDP는 순서를 보장하지 않으므로 "카운터는 엄격히 증가해야 한다"고 하면 정상 패킷이 순서가 바뀌어 도착할 때 버려진다. 그래서 RFC 6479 방식의 비트맵 슬라이딩 윈도를 쓴다.

```rust
pub fn check_and_set(&mut self, n: u64) -> bool {
    if n > self.top {               // 새 최댓값: 윈도를 민다
        let shift = n - self.top;
        self.bits = if shift >= 64 { 0 } else { self.bits << shift };
        self.bits |= 1; self.top = n; true
    } else {                        // 과거 값: 윈도 안이고 처음 본 것만
        let off = self.top - n;
        if off >= 64 || self.bits & (1 << off) != 0 { return false; }
        self.bits |= 1 << off; true
    }
}
```

`top` 은 본 적 있는 가장 큰 카운터, `bits` 의 i번째 비트는 `top − i` 를 봤는지를 뜻한다. 64칸 윈도이므로 63칸 뒤까지는 순서가 뒤집혀도 받아들이고, 64칸 이상 늦은 패킷은 버린다. 테스트 `replay_window_edges` 가 경계(100을 본 뒤 37은 허용, 36은 거부)를 정확히 짚는다. 실제 WireGuard는 2048비트 윈도를 쓴다. 고속 링크에서 멀티코어 처리로 순서가 크게 뒤섞이기 때문이다. `shift >= 64` 분기는 Rust에서 특히 중요하다. `u64 << 64` 는 디버그 빌드에서 패닉, 릴리스에서 정의되지 않은 값이 된다.

== 테스트 전체 그림

#table(
  columns: (auto, 1fr),
  [테스트], [확인하는 성질],
  [`kdf_outputs_differ`], [KDF 출력의 독립성과 접두 일관성],
  [`full_handshake_and_transport`], [148/92바이트 메시지, 양방향 데이터 암복호화],
  [`replayed_transport_packet_rejected`], [순서 뒤바뀜 허용, 같은 패킷 재생 거부],
  [`tampered_or_unknown_rejected`], [변조 → BadMac1, 미등록 피어 → UnknownPeer, 다른 서버 대상 → BadMac1],
  [`replayed_initiation_rejected_by_timestamp`], [같은 TAI64N 개시 재생 거부],
  [`psk_mismatch_fails_at_response`], [psk 불일치 시 응답 단계에서 실패],
  [`replay_window_edges`], [64칸 윈도의 경계],
)

```sh
$ cargo test -p ch81-wgnoise
test result: ok. 7 passed; 0 failed
```

`full_handshake_and_transport` 가 통과한다는 것은 _양쪽이 독립적으로 계산한 C가 비트 단위로 같다_ 는 뜻이다. 한 단계라도 순서가 틀리거나(예: H 갱신을 AEAD 전에 함), DH 피연산자를 잘못 쓰면 응답자의 첫 `aead_open` 이 실패한다. 다만 양쪽이 _같은 실수_ 를 하면 이 테스트는 통과한다. 그래서 상호운용성 검증에는 공식 구현과 주고받는 테스트, 또는 공식 테스트 벡터가 필요하다. 그것이 이 구현과 실서비스 구현의 결정적 차이다.

전체 코드는 다음과 같다.

#raw(read("/code/crates/ch81-wgnoise/src/lib.rs"), lang: "rust", block: true)

== 핸드셰이크 바깥: 암호키 라우팅과 타이머

핸드셰이크는 WireGuard의 절반이다. 나머지 절반은 "어떤 패킷을 어느 피어로 보낼지"와 "언제 핸드셰이크를 다시 할지"다.

=== 암호키 라우팅(cryptokey routing)

WireGuard 설정의 핵심은 피어마다 붙는 `AllowedIPs` 다.

```ini
[Interface]
PrivateKey = <서버 비밀키>
ListenPort = 51820
Address = 10.8.0.1/24

[Peer]          # 노트북
PublicKey = <노트북 공개키>
AllowedIPs = 10.8.0.2/32

[Peer]          # 지사 라우터
PublicKey = <지사 공개키>
AllowedIPs = 10.8.0.3/32, 192.168.50.0/24
Endpoint = 203.0.113.20:51820
PersistentKeepalive = 25
```

`AllowedIPs` 는 두 방향으로 쓰인다.

/ 송신: wg0 인터페이스로 나가는 패킷의 _목적지_ IP를 모든 피어의 AllowedIPs에서 최장 접두사 일치로 찾는다. 192.168.50.7로 가는 패킷은 지사 라우터의 키로 암호화된다. 일치하는 피어가 없으면 버리고 ICMP 도달 불가를 돌려준다.
/ 수신: 피어 A의 키로 복호화된 패킷의 _출발지_ IP가 A의 AllowedIPs 안에 있어야 받아들인다. 노트북의 키를 가진 사람이 출발지를 192.168.50.7로 위조해 보내도 버려진다.

즉, "이 공개키를 가진 자는 이 IP 대역을 대표한다"는 바인딩이 라우팅 테이블이자 방화벽 규칙이 된다. IPsec의 SPD(보안 정책 데이터베이스)를 훨씬 단순하게 만든 형태다. 수신 검사 덕분에 WireGuard 인터페이스 뒤의 방화벽 규칙은 출발지 IP를 믿어도 된다.

=== 엔드포인트 로밍

피어의 `Endpoint`(바깥 IP:포트)는 고정이 아니다. 인증된 패킷이 새 주소에서 오면 WireGuard는 그 피어의 엔드포인트를 새 주소로 바꾼다. 클라이언트가 Wi-Fi에서 LTE로 옮겨도, NAT 매핑이 바뀌어도 다음 패킷부터 자연스럽게 따라간다. 인증된 패킷에만 반응하므로 위조로 엔드포인트를 가로챌 수는 없다(재생된 패킷은 윈도가 막는다).

=== 타이머

WireGuard 백서 6절은 몇 개의 상수로 모든 상태 전이를 정의한다.

#table(
  columns: (auto, auto, 1fr),
  [상수], [값], [의미],
  [`REKEY_AFTER_TIME`], [120초], [세션이 이보다 오래되면 송신 시 새 핸드셰이크 시작],
  [`REJECT_AFTER_TIME`], [180초], [이보다 오래된 세션 키로는 송수신 거부],
  [`REKEY_ATTEMPT_TIME`], [90초], [핸드셰이크 재시도를 포기하는 시간],
  [`REKEY_TIMEOUT`], [5초], [응답이 없으면 개시 메시지 재전송(지터 포함)],
  [`KEEPALIVE_TIMEOUT`], [10초], [데이터를 받고 보낼 것이 없으면 빈 패킷 전송],
  [`REKEY_AFTER_MESSAGES`], [2^60], [이 개수를 보내면 재키잉],
)

이 타이머들이 "연결" 개념 없이도 세션을 유지한다. 보낼 데이터가 생기면 필요할 때 핸드셰이크를 하고, 2분마다 키를 바꾸며(순방향 비밀성의 시간 단위가 2분이 된다), 3분 지난 키는 강제로 버린다. 트래픽이 없으면 아무 패킷도 오가지 않는다 — 다시 "조용함"이다. NAT 뒤의 피어는 매핑이 사라지지 않도록 `PersistentKeepalive = 25` 로 25초마다 빈 데이터 메시지를 보낸다.

키 교체 중 패킷 손실을 막기 위해 구현체는 세션 슬롯을 세 개(현재, 이전, 다음) 둔다. 새 핸드셰이크가 끝나도 이전 키로 암호화되어 오는 중인 패킷을 받을 수 있게 하는 것이다. 응답자는 새 세션을 개시자가 _첫 데이터 메시지_ 를 보낼 때까지 "다음" 슬롯에 두었다가 확정한다. 이것이 개시자가 응답을 받은 직후 보낼 데이터가 없어도 빈 keepalive를 보내는 이유다.

== boringtun: 사용자 공간 WireGuard

커널 WireGuard는 리눅스에서만 쓸 수 있다. macOS, iOS, 안드로이드, 윈도, 커널 모듈을 올릴 수 없는 컨테이너 환경에서는 사용자 공간 구현이 필요하다. Cloudflare가 WARP 클라이언트를 위해 Rust로 만든 boringtun(현재 0.7)이 대표적이다.

=== `Tunn` API 개요

boringtun의 핵심은 소켓을 _직접 다루지 않는_ 상태 기계 `noise::Tunn` 이다. 이 장의 구현과 같은 "sans-I/O" 설계로, 바이트를 넣으면 바이트와 지시가 나온다.

```rust
use boringtun::noise::{Tunn, TunnResult};

let mut tunn = Tunn::new(my_secret, peer_public, Some(psk), Some(25), index, None);
let mut out = vec![0u8; 65536];

// 1) tun 장치에서 읽은 평문 IP 패킷 → 암호화
match tunn.encapsulate(&ip_packet, &mut out) {
    TunnResult::WriteToNetwork(b) => udp.send_to(b, peer_endpoint)?,
    TunnResult::Done => {}            // 핸드셰이크 대기 중 등
    TunnResult::Err(e) => log(e),
    _ => {}
}
// 2) UDP에서 받은 데이터그램 → 복호화
match tunn.decapsulate(Some(src_ip), &datagram, &mut out) {
    TunnResult::WriteToNetwork(b) => udp.send_to(b, src)?, // 핸드셰이크 응답 등
    TunnResult::WriteToTunnelV4(b, _) | TunnResult::WriteToTunnelV6(b, _) => tun.write(b)?,
    _ => {}
}
// 3) 주기적으로(약 100ms~1s) 타이머 구동
if let TunnResult::WriteToNetwork(b) = tunn.update_timers(&mut out) { udp.send_to(b, ep)?; }
```

`encapsulate` 는 세션이 없으면 패킷을 내부 큐에 넣고 개시 메시지를 대신 내보낸다. `decapsulate` 는 메시지 type을 보고 핸드셰이크 응답, 쿠키 응답, 데이터를 처리하며, `WriteToNetwork` 가 나오면 같은 함수를 빈 입력으로 반복 호출해 큐에 쌓였던 패킷을 마저 꺼내야 한다. `update_timers` 가 위 표의 타이머를 모두 처리한다. 위 생성자는 boringtun 0.7.1 기준 시그니처 `Tunn::new(static_private: StaticSecret, peer_static_public: PublicKey, preshared_key: Option<[u8; 32]>, persistent_keepalive: Option<u16>, index: u32, rate_limiter: Option<Arc<RateLimiter>>) -> Self` 를 따른다(0.5 이하에서는 `Result` 를 돌려주는 등 버전마다 바뀌어 왔다). 키 타입은 `boringtun::x25519` 에서 다시 내보낸 것을 쓴다. docs.rs 문서와 대조했으며 이 책에서 컴파일하지는 않았다.

여기에 tun 장치 열기(macOS는 utun, 리눅스는 `/dev/net/tun`), UDP 소켓, AllowedIPs 최장 접두사 테이블, 피어 목록을 붙이면 완전한 VPN이 된다. boringtun 저장소의 `boringtun-cli` 가 그 전체 조립체이며, `wg` 명령의 UAPI(유닉스 소켓 설정 프로토콜)도 구현해 기존 `wg-quick` 과 함께 쓸 수 있다.

=== 커널 대 사용자 공간 성능

사용자 공간 구현은 패킷마다 tun 읽기, UDP 쓰기 두 번의 시스템 콜과 커널–사용자 공간 복사가 든다. 그래서 초기에는 커널 구현보다 처리량이 크게 낮았다. 최근 wireguard-go와 boringtun은 82장에서 다룰 기법들 — `sendmmsg`/`recvmmsg` 배치, UDP GSO/GRO, tun 장치의 오프로드(`IFF_VNET_HDR`) — 로 커널 구현에 근접하거나 일부 환경에서 앞선다. Tailscale이 2023년에 발표한 측정에서 wireguard-go가 10Gbit/s를 넘긴 것이 그 예다.

#practice("지사–본사 사이트 간 터널과 원격 근무")[
  한 중견 제조사는 공장 세 곳과 본사를 IPsec으로 묶어 쓰다가, 장비 교체 주기에 맞춰 리눅스 기반 소형 라우터와 WireGuard로 옮겼다. 설정은 피어마다 공개키 한 줄과 AllowedIPs 한 줄로 줄었고, 공장 회선이 LTE 백업으로 넘어갈 때도 엔드포인트 로밍 덕분에 터널이 끊기지 않았다. 원격 근무자는 공식 클라이언트(macOS·윈도는 사용자 공간 구현)를 쓴다. 운영상 바뀐 점은 두 가지였다. (1) 키 관리가 곧 접근 관리가 되었다. 퇴사자의 공개키를 서버 설정에서 지우는 절차를 인사 시스템과 연동해야 했다. (2) WireGuard 자체는 사용자 인증(MFA)이 없으므로, 터널 뒤에 IdP 연동 게이트웨이를 두거나 Tailscale·Netbird처럼 키 배포를 IdP 로그인과 묶는 제어 평면을 도입했다. 제로 트러스트 논의와 연결되는 지점이다.
]

#security("WireGuard 운영에서 놓치기 쉬운 것")[
  + _정적 비밀키 = 신원_ 이다. 키 파일 권한을 600으로, 가능하면 TPM·Secure Enclave에 둔다. 키가 유출되면 해당 피어를 즉시 설정에서 제거해야 하며, 인증서 폐기 목록 같은 중앙 장치가 없다.
  + AllowedIPs에 `0.0.0.0/0` 을 주는 것은 "모든 트래픽을 이 피어로"라는 뜻이다. 서버 쪽에서 클라이언트 피어에 넓은 대역을 주면, 그 클라이언트가 임의 출발지로 패킷을 주입할 수 있다. 서버 쪽 AllowedIPs는 /32로 좁게 준다.
  + 터널 안 트래픽도 방화벽을 거치게 하라. WireGuard는 인증된 피어끼리의 L3 통로일 뿐, 피어가 내부망 어디에 접근할지는 별도의 정책(nftables, 보안 그룹)이 정한다.
  + 응답 없는 UDP 포트라도 트래픽 패턴(148바이트 → 92바이트 교환, 주기적 32바이트 keepalive)으로 WireGuard 사용 여부는 식별된다. 검열 회피가 목적이라면 WireGuard만으로는 부족하다.
  + 교육용 구현(이 장의 코드)을 실서비스에 쓰지 않는다. 상수 시간 비교, 키 메모리 소거, 0 DH 결과 거부, 쿠키, 타이머가 모두 빠져 있다.
]

== 요약

- WireGuard는 협상을 없애고 암호 알고리즘을 고정해 코드를 작게, 검증 가능하게 만들었다. 인증되지 않은 패킷에는 응답하지 않는다.
- 핸드셰이크는 Noise `IKpsk2` 패턴이다. 개시자는 응답자 공개키를 미리 알고(K), 자기 공개키를 첫 메시지에 암호화해 보낸다(I). 두 메시지(1-RTT)로 상호 인증, 순방향 비밀성, 개시자 신원 은닉이 이루어진다.
- 체이닝 키 C는 DH 결과(es, ss, ee, se)와 psk를 차례로 흡수하고, 해시 H는 대본 전체를 AEAD 연관 데이터로 묶는다. HASH, HMAC, KDF, AEAD, DH 다섯 함수만으로 전체 키 스케줄을 구현할 수 있다.
- mac1은 응답자 공개키를 모르는 스캐너를 DH 전에 걸러 내고, mac2·쿠키는 과부하 시 출발지 주소를 검증한다. TAI64N 타임스탬프는 개시 메시지 재생을, 슬라이딩 비트맵 윈도는 데이터 패킷 재생을 막는다. 재생 검사는 인증 _후에_ 한다.
- 암호키 라우팅은 공개키와 IP 대역을 묶어 라우팅과 출발지 검증을 동시에 한다. 타이머(2분 재키잉, 3분 거부)가 세션 수명을 관리한다.
- 실서비스에는 커널 WireGuard, wireguard-go, boringtun의 `Tunn` 같은 검증된 구현을 쓴다.

#exercises(
  [`full_handshake_and_transport` 에서 개시자가 응답자 공개키 대신 _다른_ 공개키로 `create_initiation` 을 하면 응답자 쪽에서 어느 단계에서 어떤 에러가 나는지 예측하고 테스트로 확인하라.],
  [`Session::seal` 이 평문을 16바이트 배수로 0 패딩하도록 수정하고, 수신 쪽에서 IP 헤더의 전체 길이 필드로 패딩을 제거하라. 패딩이 어떤 정보 유출을 줄이는지 설명하라.],
  [DH 결과가 모두 0인지 검사해 거부하는 코드를 추가하고, 공개키 `[0u8; 32]` 를 보낸 개시 메시지가 거부되는 테스트를 작성하라. 비교는 `subtle` 크레이트로 상수 시간에 하라.],
  [쿠키 응답(type 3)을 구현하라: 응답자는 `MAC(R_secret, 출발지 주소)` 를 XChaCha20-Poly1305로 암호화해 보내고, 개시자는 다음 개시 메시지의 mac2를 채운다. 2분마다 `R_secret` 을 교체하라.],
  [재생 방지 윈도를 2048비트(`[u64; 32]`)로 확장하고, 기존 테스트와 함께 "1000칸 뒤 패킷 허용, 2048칸 뒤 거부" 테스트를 추가하라.],
  [boringtun을 dev-dependency로 추가해, 이 장의 개시 메시지를 boringtun `Tunn` 응답자에 넣었을 때 응답이 나오는지 시험하라. 실패한다면 어느 단계가 다른지 추적하라(상호운용성 검증의 첫걸음).],
)
