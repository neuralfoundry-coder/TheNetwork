#import "/style/theme.typ": *

= 미니 BGP 스피커

#intro[
  - BGP-4 메시지(OPEN, UPDATE, NOTIFICATION, KEEPALIVE)의 바이트 구조를 코덱으로 구현
  - 4바이트 AS 번호 능력(RFC 6793)과 AS_TRANS
  - RFC 4271 유한 상태 기계를 입출력 없는 순수 로직으로 설계
  - Hold/Keepalive 타이머, 세션 오류와 NOTIFICATION 코드
  - 수신 경로 필터: AS 경로 검사, 프리픽스 길이 제한, maximum-prefix
  - 경로 하이재킹·누출과 RPKI/ROV — 방어적 관점의 BGP
  - 인-프로세스 피어와 가상 시간으로 테스트하기
]

인터넷은 약 7만 5천 개의 자율 시스템(AS)이 서로 경로를 알려 주며 이어 붙인 망이다. 그 접착제가 BGP(Border Gateway Protocol)다. 5부에서 BGP의 경로 선택과 정책을 운영자의 시각으로 살펴봤다면, 이 장에서는 프로토콜을 *직접 말하는* 프로그램을 만든다. 만들 `ch78-minibgp` 는 실제 라우터와 피어링할 수준은 아니지만, 메시지 인코딩·디코딩, 세션 상태 기계, 타이머, 기본적인 수신 필터를 갖춘 작은 BGP 스피커다. 두 스피커를 같은 프로세스 안에서 TCP로 연결해 서로 경로를 교환하게 하고, 잘못된 피어와 침묵하는 피어를 흉내 내어 오류 처리까지 검증한다.

BGP를 직접 구현해 보면 운영 현장의 많은 사고가 왜 일어나는지 체감하게 된다. 길이 필드 하나를 믿고 읽었다가 세션이 끊기는 일, 상대가 보낸 경로를 아무 검사 없이 받아들였다가 전 세계 트래픽을 빨아들이는 일, Hold 타이머 설정 차이로 세션이 진동하는 일이 모두 코드 몇 줄의 선택에서 비롯된다.

== BGP 한눈에 보기

=== TCP 위의 상태 있는 프로토콜

BGP는 TCP 179번 포트 위에서 동작한다. 라우팅 프로토콜치고는 특이하게, 이웃 발견도 신뢰성 보장도 스스로 하지 않는다. OSPF나 IS-IS가 멀티캐스트 Hello로 이웃을 찾고 자체적으로 재전송하는 것과 달리, BGP는 운영자가 피어 주소를 명시적으로 설정하고 신뢰성은 TCP에 맡긴다. 덕분에 프로토콜이 단순해졌지만, TCP 바이트 스트림 위에서 메시지 경계를 스스로 찾아야 한다는 과제가 생긴다.

BGP 세션은 증분(incremental) 방식이다. 세션이 수립되면 각자 가진 전체 경로를 한 번 보내고, 이후에는 바뀐 부분만 UPDATE로 보낸다. 주기적인 전체 갱신이 없으므로, 세션이 살아 있는지는 KEEPALIVE로만 확인한다. 세션이 끊기면 그 피어에게서 배운 모든 경로를 지워야 한다. 풀 테이블(IPv4 약 100만 개 프리픽스)을 받는 세션 하나가 끊기면 라우터가 그만큼의 경로를 철회하고 재계산해야 하므로, 세션 안정성이 곧 망 안정성이다.

=== eBGP와 iBGP

다른 AS와의 세션을 eBGP, 같은 AS 안의 세션을 iBGP라 한다. eBGP로 경로를 보낼 때는 AS_PATH 앞에 자기 AS를 붙이고 NEXT_HOP을 자기 주소로 바꾼다. 받는 쪽은 AS_PATH에 자기 AS가 있으면 루프로 보고 버린다. 이 단순한 규칙이 AS 간 루프 방지의 전부다. 예제 스피커는 eBGP만 다룬다.

== 메시지 형식

모든 BGP 메시지는 19바이트 공통 헤더로 시작한다. 16바이트 마커(모두 `0xFF`), 2바이트 전체 길이, 1바이트 타입이다. 길이는 헤더를 포함해 19 이상 4096 이하여야 한다(확장 메시지 능력 RFC 8654를 쓰면 65535까지). 마커는 원래 인증용 필드였으나 지금은 의미가 없고, 동기가 어긋났는지 확인하는 용도로만 남았다.

#fig("/figures/p10/ch78-bgp-header.svg", [BGP 공통 헤더와 OPEN 메시지 본문, 4옥텟 AS 능력의 배치])

=== OPEN

세션 수립 직후 양쪽이 한 번씩 보낸다. 버전(4), 2바이트 AS 번호, Hold Time(초), BGP Identifier(보통 라우터의 루프백 IPv4 주소), 선택 파라미터 길이와 선택 파라미터가 이어진다. 선택 파라미터 중 현재 사실상 유일하게 쓰이는 것은 타입 2 *Capabilities* 이며(RFC 5492), 그 안에 멀티프로토콜(IPv6, VPN 등), Route Refresh, 4옥텟 AS, Graceful Restart, ADD-PATH 같은 능력이 나열된다.

2바이트 AS 공간(65,535개)이 고갈되면서 4바이트 AS가 도입됐다. 하위 호환을 위해 OPEN의 My AS 필드는 여전히 2바이트이고, AS 번호가 65535를 넘으면 여기에 예약값 `AS_TRANS`(23456)를 넣는다. 진짜 AS 번호는 능력 코드 65의 4바이트 값으로 전달된다. 인터넷 라우팅 테이블에서 AS 23456이 보인다면 4바이트 AS를 이해하지 못하는 낡은 장비가 경로 어딘가에 있다는 신호다.

=== UPDATE

경로 정보를 담는 핵심 메시지다. 구조는 세 부분으로 나뉜다.

#table(
  columns: (auto, auto, 1fr),
  [필드], [크기], [설명],
  [Withdrawn Routes Length], [2B], [철회 경로 목록의 바이트 길이],
  [Withdrawn Routes], [가변], [철회할 프리픽스들 (길이 1B + 필요한 만큼의 주소 바이트)],
  [Total Path Attribute Length], [2B], [경로 속성 목록의 바이트 길이],
  [Path Attributes], [가변], [속성들: 플래그 1B, 타입 1B, 길이 1B(확장 시 2B), 값],
  [NLRI], [나머지], [광고할 프리픽스들 (속성이 모두에게 공통 적용)],
)

프리픽스 인코딩은 공간을 아끼려고 길이 바이트 뒤에 *필요한 바이트만* 붙인다. `10.0.0.0/8` 은 `08 0a` 두 바이트, `203.0.113.0/24` 는 `18 cb 00 71` 네 바이트, 기본 경로 `0.0.0.0/0` 은 `00` 한 바이트다.

경로 속성 플래그의 상위 4비트는 Optional, Transitive, Partial, Extended Length다. 필수 잘 알려진(well-known mandatory) 속성은 ORIGIN(1), AS_PATH(2), NEXT_HOP(3) 세 가지로, NLRI가 있는 UPDATE에는 반드시 들어 있어야 한다. 이 밖에 MED(4), LOCAL_PREF(5), COMMUNITIES(8), 대형 커뮤니티(32) 등이 정책에 쓰인다. 4바이트 AS 협상이 끝난 세션에서는 AS_PATH의 각 AS가 4바이트로 인코딩된다. 예제는 4바이트 AS를 항상 가정한다.

=== NOTIFICATION과 KEEPALIVE

NOTIFICATION은 오류 코드 1바이트, 부코드 1바이트, 진단 데이터로 이루어지며, *보낸 직후 연결을 닫는다*. BGP에서 오류는 곧 세션 종료다. 주요 코드는 다음과 같다.

#table(
  columns: (auto, auto, 1fr),
  [코드], [이름], [대표 부코드],
  [1], [Message Header Error], [1 Connection Not Synchronized, 2 Bad Message Length, 3 Bad Message Type],
  [2], [OPEN Message Error], [1 Unsupported Version, 2 Bad Peer AS, 3 Bad BGP Identifier, 6 Unacceptable Hold Time],
  [3], [UPDATE Message Error], [1 Malformed Attribute List, 3 Missing Well-known Attribute, 5 Attribute Length Error, 10 Invalid Network Field, 11 Malformed AS_PATH],
  [4], [Hold Timer Expired], [—],
  [5], [Finite State Machine Error], [—],
  [6], [Cease], [1 Maximum Number of Prefixes Reached, 2 Administrative Shutdown, …],
)

KEEPALIVE는 본문이 없는 19바이트 헤더뿐인 메시지다. Hold Time의 1/3 간격으로 보내는 것이 관례다.

== 코덱 구현 (msg.rs)

#raw(read("/code/crates/ch78-minibgp/src/msg.rs"), lang: "rust", block: true)

=== 타입 설계

```rust
pub enum Message {
    Open(Open),
    Update(Update),
    Notification { code: u8, subcode: u8, data: Vec<u8> },
    Keepalive,
}
```

와이어 형식을 그대로 옮기지 않고, 프로그램이 다루기 좋은 형태로 추상화했다. `Open::asn` 은 협상 결과인 4바이트 AS를 담는다. 인코더가 알아서 2바이트 필드와 능력으로 나눠 쓰고, 디코더가 다시 합친다. `Update` 는 AS_PATH를 AS_SEQUENCE 하나로 단순화했다. 실제 BGP에는 경로 집성 시 쓰이는 AS_SET 세그먼트가 있으나, RFC 9774가 AS_SET 사용을 폐기(deprecate)했으므로 교육용으로는 충분하다.

디코딩 오류 `DecodeError` 는 RFC의 오류 코드 체계를 그대로 따른다. `Header(2)` 는 코드 1/부코드 2, 즉 Bad Message Length다. 이렇게 하면 `notification()` 메서드 하나로 받은 오류를 바로 NOTIFICATION으로 돌려보낼 수 있다. "파서의 오류 타입이 곧 프로토콜 오류 응답"이 되도록 설계하면 오류 처리 코드가 흩어지지 않는다.

=== 인코딩

```rust
fn put_prefix(out: &mut Vec<u8>, p: &Prefix) {
    out.push(p.len);
    let n = (p.len as usize).div_ceil(8);
    out.extend_from_slice(&p.addr.octets()[..n]);
}
```

프리픽스 길이를 8로 나눠 올림한 바이트만 쓴다. `div_ceil` 은 Rust 1.73에서 안정화된 정수 메서드다.

속성을 쓰는 `attr` 은 값이 255바이트를 넘으면 Extended Length 플래그(`0x10`)를 켜고 길이를 2바이트로 쓴다. 긴 AS_PATH나 커뮤니티 목록에서 실제로 필요하다. 플래그 `0x40` 은 Transitive 비트로, ORIGIN·AS_PATH·NEXT_HOP 같은 잘 알려진 속성은 Optional=0, Transitive=1이어야 한다.

헤더는 본문을 다 만든 뒤에 길이를 계산해 앞에 붙인다. 메시지 길이가 4096을 넘지 않는지는 호출자의 책임으로 남겼는데, 실서비스라면 UPDATE에 담을 NLRI 개수를 길이에 맞춰 나눠 담는 로직이 필요하다. 연습문제로 남긴다.

=== 프레이밍: frame_len

```rust
pub fn frame_len(buf: &[u8]) -> Result<Option<usize>, DecodeError> {
    if buf.len() < HEADER_LEN { return Ok(None); }
    if buf[..16] != MARKER { return Err(DecodeError::Header(1)); }
    let len = u16::from_be_bytes([buf[16], buf[17]]) as usize;
    if !(HEADER_LEN..=MAX_LEN).contains(&len) { return Err(DecodeError::Header(2)); }
    Ok(if buf.len() >= len { Some(len) } else { None })
}
```

TCP는 메시지 경계를 보존하지 않는다. 한 번의 `read` 에 메시지 반 개가 올 수도, 세 개 반이 올 수도 있다. `frame_len` 은 수신 버퍼 앞부분을 보고 "완성된 메시지가 있으면 길이, 아직이면 `None`, 헤더가 틀렸으면 오류"를 돌려준다. 결과가 세 갈래인 `Result<Option<_>>` 는 스트림 프레이머의 전형적인 반환형이다.

여기서 길이를 *먼저* 검증하는 것이 중요하다. 길이가 19 미만이면 무한 루프(길이 0짜리 메시지를 계속 꺼냄)가, 4096을 넘으면 메모리 낭비가 생긴다. 공격자가 TCP 세션을 가로챌 수 있다면 길이 필드 하나로 라우터를 멈출 수 있다는 뜻이다.

=== 디코딩: 신뢰할 수 없는 입력 다루기

`decode` 는 슬라이스를 읽을 때 인덱싱(`body[3]`) 대신 `get(..)` 과 `ok_or` 를 적극적으로 쓴다. 범위를 벗어나면 패닉 대신 RFC에 맞는 오류를 돌려준다. 라우팅 데몬에서 패닉은 세션 하나가 아니라 *모든* 세션을 끊는다. 실제로 여러 BGP 구현이 조작된 속성 하나로 프로세스가 죽는 취약점을 겪었다.

`get_prefixes` 는 두 가지 검사를 한다.

```rust
if len > 32 { return Err(err); }
...
let mask = if len == 0 { 0 } else { u32::MAX << (32 - len) };
let addr = Ipv4Addr::from(u32::from_be_bytes(o) & mask);
```

프리픽스 길이가 32를 넘으면 Invalid Network Field(3/10)다. 또한 프리픽스 길이 밖의 호스트 비트를 0으로 정규화한다. `10.1.2.3/8` 같은 비정규 값을 그대로 두면 같은 프리픽스가 RIB에 두 개의 키로 들어갈 수 있다. `len == 0` 을 따로 처리한 것은 `u32::MAX << 32` 가 Rust에서 오버플로 패닉(디버그)이기 때문이다. 시프트 양이 비트 폭과 같아지는 경계는 C에서도 정의되지 않은 동작이므로 습관적으로 확인하자.

OPEN 파싱에서는 Hold Time 1과 2를 거부한다. RFC 4271은 Hold Time을 0(Keepalive 없음) 또는 3초 이상으로만 허용한다. 선택 파라미터를 돌면서 능력 65를 만나면 AS를 4바이트 값으로 덮어쓴다.

UPDATE의 마지막 검사가 의미상 가장 중요하다.

```rust
if !u.nlri.is_empty() && (u.origin.is_none() || u.next_hop.is_none()) {
    return Err(DecodeError::Update(3)); // Missing Well-known Attribute
}
```

NLRI를 광고하면서 NEXT_HOP이 없으면 라우터는 패킷을 어디로 보낼지 모른다. 철회만 담은 UPDATE는 속성이 없어도 정상이다. 테스트 `malformed_inputs` 가 정확히 이 경우를 검증한다.

#note("오류 처리의 진화: RFC 7606")[
  원래 RFC 4271은 UPDATE 오류가 있으면 NOTIFICATION을 보내고 세션을 끊으라고 했다. 하지만 경로 하나의 잘못된 선택적 속성 때문에 풀 테이블 세션이 끊기는 일이 반복되자, RFC 7606은 오류의 종류에 따라 "속성 무시", "해당 경로를 철회로 간주(treat-as-withdraw)", "세션 리셋"으로 나누도록 바꿨다. 예제는 단순하게 원래 방식을 따르지만, 운영 장비를 평가할 때는 RFC 7606 지원 여부를 반드시 확인하자.
]

== 유한 상태 기계 (fsm.rs)

RFC 4271 §8은 BGP 세션을 Idle, Connect, Active, OpenSent, OpenConfirm, Established 여섯 상태와 28가지 이벤트로 정의한다. 예제는 TCP 연결 수립을 바깥에 맡기고, 핵심 경로만 남겨 다섯 상태로 줄였다.

#fig("/figures/p10/ch78-bgp-fsm.svg", [단순화한 BGP FSM. 실선은 정상 전이, 점선은 NOTIFICATION과 함께 Idle로 돌아가는 오류 전이다.])

#raw(read("/code/crates/ch78-minibgp/src/fsm.rs"), lang: "rust", block: true)

=== 입출력 없는 상태 기계

```rust
pub fn handle(&mut self, ev: Event) -> Vec<Action>
```

FSM의 유일한 인터페이스다. 이벤트를 넣으면 해야 할 일(`Action`)의 목록이 나온다. FSM은 소켓도 타이머도 모른다. "OPEN을 보내라", "타이머를 90초로 재설정하라", "연결을 끊어라"를 *요청* 할 뿐이다. 77장에서 본 quinn-proto와 같은 설계로, 흔히 "sans-I/O" 패턴이라 부른다.

이 설계의 이점은 테스트에서 바로 드러난다. `fsm_happy_path_and_bad_as` 는 네트워크 없이 이벤트를 차례로 넣고 상태와 액션을 확인한다. 타이머 만료도 `Event::HoldTimerExpired` 를 넣기만 하면 된다. 진짜 시간을 기다릴 필요가 없다.

=== 전이 규칙

`match (self.state, ev)` 로 상태와 이벤트 쌍을 한꺼번에 매칭한다. Rust의 패턴 매칭은 상태 기계를 표처럼 읽히게 해 준다.

- `Stop` 은 어느 상태에서든 Cease/Administrative Shutdown(6/2)으로 끝낸다. 운영자가 `neighbor shutdown` 을 입력했을 때다.
- OpenSent에서 OPEN을 받으면 피어 AS가 설정값과 같은지, BGP Identifier가 자기 것과 다르고 0이 아닌지 검사한다. 통과하면 *양쪽 Hold Time 중 작은 값* 을 협상 결과로 삼고, KEEPALIVE를 보낸 뒤 OpenConfirm으로 간다.
- OpenConfirm에서 KEEPALIVE를 받으면 Established가 된다. 이때 `Action::Established` 를 내어 세션 계층이 초기 경로 광고를 하게 한다.
- Established에서 KEEPALIVE나 UPDATE를 받으면 Hold 타이머를 재설정한다. UPDATE도 살아 있다는 증거이기 때문이다.
- NOTIFICATION을 받으면 조용히 끊는다. NOTIFICATION에 NOTIFICATION으로 답하지 않는다.
- Hold 타이머가 만료되면 4/0을 보내고 끊는다.
- 그 밖의 모든 조합, 예를 들어 Established에서 OPEN을 받는 것은 FSM 오류(5/0)다.

마지막 와일드카드 팔(`_ => self.fail(5, 0)`)이 중요하다. 예상하지 못한 입력을 조용히 무시하지 않고 명시적 오류로 처리한다. 상태 기계 구현에서 "나머지는 무시"는 버그가 숨는 가장 흔한 장소다.

OpenSent에서 Hold 타이머를 240초로 거는 것도 RFC 권고를 따른 것이다. OPEN을 기다리는 동안은 큰 값(4분)을 쓰고, 협상이 끝나면 협상값으로 바꾼다.

=== Hold와 Keepalive 타이머

Hold Time은 "이 시간 동안 아무 메시지도 받지 못하면 상대가 죽은 것으로 간주한다"는 값이다. 흔한 기본값은 180초(Keepalive 60초)이며, 많은 사업자가 90/30으로 줄여 쓴다. 장애 감지를 더 빨리 하고 싶다고 Hold Time을 3초로 줄이면 CPU 부하가 큰 순간 KEEPALIVE가 늦어져 세션이 진동(flap)한다. 빠른 감지는 BFD(Bidirectional Forwarding Detection)에 맡기고 BGP 타이머는 보수적으로 두는 것이 정석이다.

== 세션 계층 (lib.rs)

#raw(read("/code/crates/ch78-minibgp/src/lib.rs"), lang: "rust", block: true)

=== 설정

```rust
pub struct Config {
    pub asn: u32, pub bgp_id: Ipv4Addr, pub peer_as: u32, pub hold_time: u16,
    pub max_prefix_len: u8,
    pub max_prefixes: usize,
    pub announce: Vec<Prefix>,
}
```

`max_prefix_len` 과 `max_prefixes` 는 수신 필터다. 인터넷에서는 IPv4 /24보다 긴 프리픽스를 받지 않는 것이 관례다. 너무 구체적인 프리픽스는 테이블을 부풀리고, 하이재킹에서 "더 구체적인 경로가 이긴다"는 규칙을 악용하는 수단이 되기 때문이다. `max_prefixes` 는 피어가 보낼 수 있는 경로 수 상한이다.

=== 이벤트 루프

`run_session` 은 세 단계를 반복한다.

1. *액션 실행*: FSM이 낸 `Send`, `ArmTimers`, `Established`, `Disconnect` 를 차례로 처리한다. `Established` 를 받으면 설정된 프리픽스들을 하나의 UPDATE로 광고한다. AS_PATH는 자기 AS 하나, NEXT_HOP은 자기 BGP ID다.
2. *버퍼 처리*: 수신 버퍼에 완성된 메시지가 있으면 꺼내 디코딩하고 FSM에 넣는다. 디코딩 오류는 해당 NOTIFICATION을 보내고 끊는 액션이 된다.
3. *대기*: `tokio::select!` 로 소켓 읽기, Hold 타이머, Keepalive 타이머 중 먼저 오는 것을 기다린다.

```rust
tokio::select! {
    r = sock.read(&mut tmp) => match r { ... },
    _ = sleep_until(hold_at) => pending = fsm.handle(Event::HoldTimerExpired),
    _ = sleep_until(ka_at) => { ...; pending = fsm.handle(Event::KeepaliveTimerExpired); }
}
```

타이머를 별도 태스크가 아니라 마감 시각(`Instant`) 변수로 관리한다는 점에 주목하자. `ArmTimers` 액션이 오면 마감 시각만 바꾸면 되고, 취소나 재설정을 위한 채널이 필요 없다. 한 태스크가 한 세션의 모든 상태를 소유하므로 잠금도 없다. 2단계 처리 후 `continue` 로 1단계로 돌아가는 구조는, 한 번의 `read` 로 여러 메시지가 들어왔을 때 모두 처리한 뒤에야 다시 소켓을 기다리게 한다.

=== 수신 경로 필터: apply_update

```rust
if u.as_path.first() != Some(&cfg.peer_as)
    || u.as_path.contains(&cfg.asn)
    || p.len > cfg.max_prefix_len
{
    let _ = ev.send(SessionEvent::Rejected(key));
    continue;
}
```

세 가지 검사다.

- *첫 AS 검사*: eBGP 피어가 보낸 경로의 AS_PATH 맨 앞은 그 피어의 AS여야 한다. 다르면 피어가 경로를 위조했거나 설정이 잘못된 것이다. 대부분의 라우터가 `enforce-first-as` 로 기본 활성화한다.
- *루프 검사*: 자기 AS가 경로에 있으면 루프다.
- *프리픽스 길이*: /24보다 긴 경로는 거부.

검사를 통과한 경로는 RIB(`BTreeMap`)에 넣는다. 그리고 RIB 크기가 `max_prefixes` 를 넘으면 Cease/Maximum Number of Prefixes Reached(6/1)로 세션을 끊는다. 고객이 실수로 풀 테이블을 다시 광고하는 사고에서 상류 사업자를 지키는 마지막 안전판이다.

`SessionEvent` 채널은 관찰용이다. 실서비스라면 이 자리에 경로 선택(best path)과 FIB 설치가 온다. 테스트는 이 채널로 세션의 행동을 관찰한다.

== 테스트

```sh
$ cd code && cargo test -p ch78-minibgp
running 8 tests
test tests::keepalive_is_19_bytes ... ok
test tests::open_round_trip_4byte_as ... ok
test tests::update_round_trip ... ok
test tests::malformed_inputs ... ok
test tests::fsm_happy_path_and_bad_as ... ok
test tests::two_speakers_exchange_routes ... ok
test tests::wrong_peer_as_gets_notification ... ok
test tests::hold_timer_expires_on_silent_peer ... ok
```

=== 코덱 테스트

`open_round_trip_4byte_as` 는 AS 4,200,000,001(사설 4바이트 AS 범위)로 OPEN을 만들고, My AS 필드가 `0x5ba0`(23456)인지 바이트 단위로 확인한 뒤, 디코딩 결과가 원래 값과 같은지 본다. 인코딩→디코딩 왕복(round-trip) 테스트는 코덱 검증의 기본이며, 그 안에 와이어 형식의 특정 바이트를 단언하는 줄을 한두 개 넣으면 "양쪽이 똑같이 틀린" 버그도 잡는다.

`update_round_trip` 은 철회, 세 속성, 기본 경로 `0.0.0.0/0` 을 포함한 세 개의 NLRI를 왕복시킨다. 길이 0 프리픽스는 경계 조건의 전형이다.

`malformed_inputs` 는 마커 훼손(1/1), 알 수 없는 타입(1/3), NEXT_HOP 누락(3/3), 길이 33인 프리픽스(3/10)를 각각 만들어 정확한 오류가 나오는지 확인한다. 마지막 경우는 정상 메시지 뒤에 바이트를 덧붙이고 헤더의 길이 필드를 고쳐 쓰는 방식으로 만든다. 공격자가 실제로 하는 일과 같다.

=== 두 스피커의 경로 교환

`two_speakers_exchange_routes` 가 이 장의 하이라이트다. 같은 프로세스에서 A(AS 65000)는 리슨하고 B(AS 65001)는 접속한다. A는 `192.0.2.0/24` 를, B는 `203.0.113.0/24` 와 `198.51.100.16/28` 을 광고한다. 테스트는 각 측의 이벤트 채널에서 다음 순서를 기대한다.

1. 양쪽 모두 `Established`
2. A가 B의 `/24` 를 AS 경로 `[65001]` 로 수락
3. A가 B의 `/28` 을 거부(프리픽스 길이 필터)
4. B가 A의 `/24` 를 수락

외부 라우터 없이 TCP 루프백만으로 OPEN 교환, 능력 협상, KEEPALIVE 확인, UPDATE 처리, 필터링까지 전 과정이 검증된다. 같은 코드로 FRRouting이나 BIRD와 실제 피어링을 시험해 볼 수도 있다(연습문제 참고).

=== 잘못된 피어

`wrong_peer_as_gets_notification` 은 직접 손으로 OPEN을 만들어 보내는 가짜 피어를 쓴다. AS 64999로 OPEN을 보내면, 예제 스피커는 먼저 자기 OPEN을 보낸 상태이므로 수신 버퍼에는 "스피커의 OPEN" 다음에 "NOTIFICATION 2/2"가 온다. 테스트는 `frame_len` 으로 첫 메시지를 건너뛰고 두 번째가 Bad Peer AS인지 확인한 뒤, 연결이 닫혔는지(`read` 가 0 반환)도 본다.

=== 가상 시간으로 Hold 타이머 시험

```rust
#[tokio::test(start_paused = true)]
async fn hold_timer_expires_on_silent_peer() { ... }
```

침묵하는 피어를 상대로 Hold 타이머 만료를 시험하려면 OpenSent의 240초를 기다려야 한다. `start_paused = true` 는 tokio의 시계를 멈춘 채로 테스트를 시작한다. 멈춘 시계에서 런타임은 할 일이 없어지면 다음 타이머 시각으로 시간을 *즉시 건너뛴다*. 그래서 240초 타이머가 실제로는 수 밀리초 만에 만료된다. 피어 태스크가 `sleep(1000초)` 로 연결을 붙잡고 있어도 문제없다. 시간이 건너뛰더라도 240초가 1000초보다 먼저 오기 때문이다.

이 기능은 `tokio` 의 `test-util` 기능이 필요하므로 `Cargo.toml` 의 `[dev-dependencies]` 에만 넣었다. 운영 바이너리에는 들어가지 않는다. 타이머가 있는 네트워크 코드에서 가상 시간 테스트는 "느리고 불안정한 테스트"를 "빠르고 결정적인 테스트"로 바꿔 준다. 단, 가상 시간과 실제 소켓을 섞을 때는 소켓 이벤트가 시간 전진과 경합할 수 있으니, 이 테스트처럼 소켓이 조용한 상황에서만 쓰는 것이 안전하다.

== BGP 보안: 하이재킹과 누출

=== 사고의 유형

BGP는 기본적으로 *상대가 말하는 것을 믿는* 프로토콜이다. 이 신뢰가 깨지는 방식은 크게 두 가지다.

/ 프리픽스 하이재킹: 자기 것이 아닌 프리픽스를 광고하는 것. 2008년 파키스탄 텔레콤이 유튜브 프리픽스보다 구체적인 /24를 광고해 전 세계 유튜브 접속이 끊긴 사건이 유명하다. 2018년에는 아마존 Route 53 DNS 프리픽스가 하이재킹돼 암호화폐 지갑 사이트 사용자가 가짜 DNS 응답을 받았다.
/ 경로 누출(route leak): 정당하게 받은 경로를 정책상 보내면 안 되는 곳으로 다시 보내는 것(RFC 7908). 고객이 한 상류 사업자에게 받은 풀 테이블을 다른 상류 사업자에게 재광고하면, 작은 고객망이 대형 사업자 간 트래픽의 경유지가 되어 마비된다. 2019년 미국의 한 소규모 사업자를 통해 Cloudflare 등의 경로가 누출된 사건이 대표적이다.

=== RPKI와 경로 출처 검증(ROV)

RPKI(Resource Public Key Infrastructure)는 IP 주소 블록 소유자가 "이 프리픽스는 AS X가 최대 /Y 길이까지 광고할 수 있다"는 *ROA*(Route Origin Authorization)에 서명해 공개하는 체계다. 지역 인터넷 레지스트리(RIR, 아시아·태평양은 APNIC, 국내는 KISA가 NIR로 운영)가 신뢰 앵커가 된다. 라우터는 RPKI 검증기(Routinator, rpki-client, FORT 등)에서 RTR 프로토콜(RFC 8210)로 검증된 ROA 목록을 받아, 수신 경로마다 다음 셋 중 하나로 판정한다.

#table(
  columns: (auto, 1fr, auto),
  [판정], [조건], [권장 처리],
  [Valid], [프리픽스를 덮는 ROA가 있고 출처 AS와 최대 길이가 일치], [수락],
  [Invalid], [덮는 ROA는 있으나 출처 AS가 다르거나 길이가 maxLength 초과], [거부],
  [NotFound], [덮는 ROA가 없음], [수락(현재 관행)],
)

출처 AS는 AS_PATH의 *마지막* AS다. 예제의 `apply_update` 에 ROV를 넣는다면 `u.as_path.last()` 와 ROA 표를 비교하면 된다. 연습문제로 남긴다. 주의할 점은, ROV는 출처만 검증한다는 것이다. 공격자가 AS_PATH 끝에 정당한 출처 AS를 붙여 "정당한 AS를 경유하는 척" 하면 ROV는 통과한다. 경로 전체를 검증하려는 시도로 BGPsec(RFC 8205)이 있으나 보급이 거의 없고, 현재는 고객–공급자 관계를 RPKI에 등록하는 ASPA(Autonomous System Provider Authorization)가 누출과 경로 위조를 막는 현실적 대안으로 표준화·배포되고 있다.

=== 운영자가 지켜야 할 기본: MANRS

MANRS(Mutually Agreed Norms for Routing Security)는 사업자가 지켜야 할 네 가지 행동 강령을 정리했다. 필터링(고객이 보내는 경로를 IRR·RPKI 기반으로 제한), 출발지 주소 위조 방지(BCP 38), 운영 연락처 공개, 경로 정보의 전역 검증(IRR·RPKI 등록)이다. 예제의 `max_prefix_len`, `max_prefixes`, 첫 AS 검사는 이 중 첫 번째 항목의 가장 작은 조각이다.

#practice("국내 사업자와 RPKI")[
  국내에서도 주요 통신사와 클라우드 사업자가 ROA를 등록하고 ROV 기반 Invalid 경로 차단을 도입해 왔다. KISA는 NIR로서 국내 주소 블록의 RPKI 인증서 발급과 ROA 등록 서비스를 제공한다. 기관 망 담당자가 지금 바로 할 수 있는 일은 두 가지다. (1) 기관이 보유한 공인 IP 블록에 ROA가 등록돼 있는지, maxLength가 실제 광고 길이와 일치하는지 확인한다. maxLength를 불필요하게 길게(/24 소유인데 /32까지) 두면 공격자가 더 구체적인 경로로 하이재킹하면서도 출처 AS만 위조해 Valid 판정을 받을 수 있다. (2) 기관이 직접 BGP를 운영한다면 상류 사업자에게 max-prefix와 프리픽스 필터를 설정해 달라고 요청하고, 자체 라우터에도 같은 필터를 둔다.
]

#security("BGP 세션 보호")[
  - *TCP 세션 보호*: BGP 세션은 TCP이므로 RST 주입과 세션 가로채기의 대상이 된다. TCP-AO(RFC 5925) 또는 최소한 TCP MD5 서명(RFC 2385)을 쓰고, eBGP에는 GTSM(RFC 5082, TTL 255 검사)을 적용해 멀리서 온 위조 패킷을 걸러 낸다.
  - *제어 평면 보호*: 179/TCP는 설정된 피어 주소에서만 받도록 인프라 ACL을 둔다. 라우터 CPU를 겨냥한 공격을 막는다.
  - *입력 검증*: 코덱은 모든 길이 필드를 검증하고 패닉하지 않아야 한다. 이 장의 디코더처럼 경계마다 `get` 으로 확인하고, 퍼징(`cargo fuzz`)을 CI에 넣자.
  - *수신 정책*: 첫 AS 검사, 자기 AS 루프 검사, /24·/48 초과 거부, Bogon(사설·예약 주소) 거부, RPKI Invalid 거부, max-prefix. 송신 쪽에도 반드시 필터를 두어 *내가 누출의 원인* 이 되지 않게 한다.
]

== 요약

- BGP는 TCP 179 위의 증분 경로 교환 프로토콜이며, 모든 메시지는 19바이트 헤더(마커·길이·타입)로 시작한다.
- 스트림에서 메시지 경계를 찾는 프레이머(`frame_len`)는 길이 필드를 먼저 검증해야 한다.
- 4바이트 AS는 OPEN의 AS_TRANS(23456)와 능력 65로 하위 호환을 유지한다.
- FSM을 입출력 없는 `handle(Event) -> Vec<Action>` 으로 만들면 네트워크 없이 상태 전이를 테스트할 수 있다.
- Hold Time은 양쪽 중 작은 값으로 협상하며, 빠른 장애 감지는 BFD에 맡긴다.
- 하이재킹과 누출에 대한 방어는 수신·송신 필터, max-prefix, RPKI/ROV, 그리고 ASPA로 이어진다.
- tokio의 `start_paused` 가상 시간으로 분 단위 타이머도 밀리초 만에 결정적으로 테스트한다.

#exercises(
  [`encode` 가 4096바이트를 넘는 UPDATE를 만들지 않도록, NLRI를 여러 UPDATE로 나눠 담는 `encode_updates(&Update) -> Vec<Vec<u8>>` 를 구현하고 1만 개 프리픽스로 테스트하라.],
  [`apply_update` 에 ROV를 추가하라. `(Prefix, maxLength, AS)` ROA 목록을 받아 Valid/Invalid/NotFound를 판정하고, Invalid는 거부하는 테스트를 작성하라.],
  [`max_prefixes` 를 3으로 두고 피어가 프리픽스 5개를 광고할 때 Cease 6/1 NOTIFICATION이 오는지 확인하는 테스트를 추가하라.],
  [FSM에 Route Refresh 능력(RFC 2918)을 추가해, Established에서 ROUTE-REFRESH(타입 5)를 받으면 광고 경로를 다시 보내도록 확장하라.],
  [리눅스 가상 머신에 BIRD나 FRRouting을 설치하고 예제 스피커와 eBGP 세션을 맺어 보라. 상대 구현이 보내는 능력 중 예제가 무시하는 것은 무엇이며, 세션이 수립되는 데 문제가 없는 이유는 무엇인가?],
  [`decode` 에 대해 `cargo fuzz` 대상(target)을 만들고 10분간 실행하라. 패닉이 발견되면 원인과 수정 사항을 정리하라.],
)
