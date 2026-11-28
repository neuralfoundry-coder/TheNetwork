#import "/style/theme.typ": *

= 비동기 DNS 리졸버

#intro[
  - DNS 메시지 형식(RFC 1035)을 바이트 단위로 인코딩·디코딩한다
  - 압축 포인터, 잘린 메시지 같은 함정을 방어적으로 파싱한다
  - tokio `UdpSocket` 으로 재시도·타임아웃·TTL 캐시가 있는 스텁 리졸버를 만든다
  - 트랜잭션 ID·소스 포트 무작위화로 캐시 오염(Kaminsky 공격)을 막는 원리를 이해한다
  - A/AAAA 동시 질의, DoT/DoH, 운영용 대안(hickory-resolver)까지 짚는다
]

== 왜 리졸버를 직접 만드는가

네트워크 프로그램이 하는 첫 일은 대개 이름을 주소로 바꾸는 것이다. 이 일은 보통 운영체제의 `getaddrinfo` 가 맡고, Rust에서는 `std::net::ToSocketAddrs` 나 `tokio::net::lookup_host` 가 이를 감싼다. 편하지만 문제가 두 가지 있다. 첫째, `getaddrinfo` 는 블로킹 함수라서 tokio는 이를 별도 블로킹 스레드 풀에서 돌린다. 초당 수천 건씩 이름을 푸는 프록시나 크롤러에서는 이 스레드 풀이 병목이 된다. 둘째, 타임아웃·재시도·캐시 정책을 애플리케이션이 통제할 수 없다. 시스템 리졸버 설정(`/etc/resolv.conf` 의 `timeout`, `attempts`)이 프로세스 전체에 똑같이 적용되기 때문이다.

이 장에서 만드는 `ch75-dnsres` 는 "스텁 리졸버(stub resolver)"다. 스텁 리졸버는 직접 루트부터 내려가며 묻지 않고, 재귀 리졸버(통신사 DNS, 사내 DNS, 8.8.8.8 같은 공개 리졸버)에게 "대신 알아봐 달라"(RD=1)고 요청하는 클라이언트다. 브라우저·운영체제·라이브러리 안에 들어 있는 리졸버가 대부분 이 종류다. 크기는 작지만 DNS 보안의 핵심 문제 — 위조 응답, 캐시 오염, 파서 취약점 — 를 모두 다뤄야 하므로 학습 재료로 훌륭하다.

#fig("/figures/p10/ch75-dns-flow.svg", [스텁 리졸버가 질의 하나를 처리하는 흐름: 캐시 → 새 소켓·난수 ID → 응답 검증 → TTL 클램프 후 저장])

크레이트는 두 모듈로 나뉜다.

#table(
  columns: (auto, 1fr),
  [파일], [역할],
  [`src/wire.rs`], [DNS 메시지 인코딩/디코딩. 입출력 없는 순수 함수. 파서 방어 로직 포함],
  [`src/lib.rs`], [`Resolver`: UDP 교환, 재시도, 응답 검증, TTL 캐시, A/AAAA 병렬 질의. 테스트용 가짜 서버],
)

이 분리는 의도적이다. 바이트 해석은 네트워크 없이 단위 테스트할 수 있어야 하고, 퍼저(fuzzer)를 붙이기도 쉬워야 한다. 입출력 코드는 얇게 유지하고 "판단"은 순수 함수로 끌어내는 것, 이것이 10부 전체에 걸쳐 반복되는 설계 원칙이다.

== DNS 메시지 형식 복습

DNS 메시지는 UDP 데이터그램 하나(또는 TCP 위 2바이트 길이 접두어 + 메시지)에 담긴다. 구조는 질의든 응답이든 같다.

#fig("/figures/p10/ch75-dns-message.svg", [DNS 메시지: 12바이트 헤더, 질문, 답 레코드. 답의 이름은 압축 포인터 0xC00C로 질문 이름을 재사용한다])

=== 헤더 12바이트

#table(
  columns: (auto, auto, 1fr),
  [필드], [크기], [의미],
  [ID], [16비트], [트랜잭션 식별자. 응답은 질의의 ID를 그대로 복사한다],
  [QR], [1비트], [0=질의, 1=응답],
  [Opcode], [4비트], [0=표준 질의],
  [AA / TC / RD / RA], [각 1비트], [권한 응답 / 잘림 / 재귀 요청 / 재귀 가능],
  [RCODE], [4비트], [0 NOERROR, 2 SERVFAIL, 3 NXDOMAIN, 5 REFUSED 등],
  [QDCOUNT \~ ARCOUNT], [각 16비트], [질문·답·권한·추가 섹션의 레코드 수],
)

플래그 16비트를 한 번에 읽어 두고 비트 마스크로 꺼내는 편이 깔끔하다. 우리 코드의 `Header` 는 필드를 그대로 보관하고 필요한 것만 메서드로 노출한다.

```rust
impl Header {
    pub fn is_response(&self) -> bool { self.flags & 0x8000 != 0 }
    pub fn truncated(&self) -> bool { self.flags & 0x0200 != 0 }
    pub fn rcode(&self) -> u8 { (self.flags & 0x000f) as u8 }
}
```

질의를 만들 때는 플래그를 `0x0100` 으로 둔다. 이진수로 `0000 0001 0000 0000`, 즉 RD 비트 하나만 켠 값이다. 테스트용 응답 생성기는 `0x8180` 을 쓴다. QR·RD·RA가 켜진 "정상 재귀 응답"이다.

=== 이름 인코딩: 레이블의 나열

`www.example.com` 은 점으로 구분된 문자열이 아니라 "길이 바이트 + 레이블" 의 나열로 표현되고, 길이 0 바이트(루트)로 끝난다.

```
03 'w' 'w' 'w' 07 'e' 'x' 'a' 'm' 'p' 'l' 'e' 03 'c' 'o' 'm' 00
```

레이블 하나는 최대 63바이트다. 길이 바이트의 상위 2비트가 레이블 종류를 나타내기 때문이다(`00` = 일반 레이블, `11` = 압축 포인터). 전체 이름은 와이어 형식으로 255바이트, 점 표기로 253자를 넘을 수 없다. `encode_name` 은 이 규칙을 그대로 검사한다.

```rust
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
```

끝의 점(FQDN 표기)은 잘라 낸다. `a..b` 처럼 빈 레이블이 생기면 거부한다. 빈 레이블은 길이 0, 즉 루트 표지와 구별되지 않아 이름이 중간에 끝난 것처럼 해석되기 때문이다. 이런 "애매한 인코딩"은 파서마다 다르게 해석될 여지를 만들고, 그 차이는 곧 보안 우회로가 된다.

=== 압축 포인터

응답 메시지에서는 같은 이름이 질문과 답에 반복된다. 이를 줄이려고 RFC 1035 §4.1.4는 "메시지 안의 앞선 위치를 가리키는 포인터"를 정의한다. 상위 2비트가 `11` 이면 나머지 14비트가 메시지 시작부터의 오프셋이다. 헤더가 12바이트이므로 첫 질문 이름은 항상 오프셋 12에 있고, 포인터 `C0 0C` 는 "질문 이름과 같다"는 뜻이 된다. 우리 테스트 서버의 `build_response` 도 답 레코드 이름을 모두 `0xc0, 12` 로 쓴다.

압축 포인터는 파서 버그의 단골 원인이다. 포인터가 자기 자신을 가리키면 무한 루프, 서로를 가리키는 두 포인터도 무한 루프, 메시지 밖을 가리키면 범위 밖 읽기가 된다. 실제로 여러 임베디드 TCP/IP 스택에서 이런 버그가 원격 코드 실행 취약점으로 이어졌다(2020년 공개된 Ripple20, 2021년 NAME:WRECK 취약점 묶음이 대표적이다). Rust는 범위 밖 읽기를 패닉으로 막아 주지만, 무한 루프와 패닉 자체는 여전히 서비스 거부다. 그래서 파서가 스스로 규칙을 강제해야 한다.

== 인코더: 질의와 응답 만들기

`build_query` 는 헤더 12바이트, 질문 하나를 이어 붙인다.

```rust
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
```

네트워크 바이트 순서는 빅 엔디언이므로 모든 정수는 `to_be_bytes` 로 쓴다. `Vec::with_capacity` 로 대략의 크기를 미리 잡아 재할당을 피한다. 테스트 `query_layout` 은 결과의 처음 네 바이트가 ID와 플래그인지, 오프셋 12부터 `3 w w w 7` 로 시작하는지, 전체 길이가 12 + 17 + 4 = 33바이트인지 확인한다. 이렇게 "바이트 배치"를 숫자로 못박는 테스트는 리팩터링할 때 와이어 형식이 조용히 바뀌는 사고를 막는다.

`build_response` 는 원래 서버가 하는 일이지만, 리졸버를 인터넷 없이 시험하려면 응답을 만들 줄 알아야 한다. 레코드 하나는 `이름 | TYPE | CLASS | TTL(32비트) | RDLENGTH | RDATA` 로 구성된다. A 레코드의 RDATA는 4바이트 IPv4 주소, AAAA는 16바이트 IPv6 주소, CNAME은 또 다른 이름이다.

== 디코더: 신뢰할 수 없는 바이트 읽기

디코더의 핵심은 작은 `Cursor` 구조체다. 모든 읽기가 `take` 를 거치고, `take` 는 `checked_add` 와 슬라이스의 `get` 으로 경계를 확인한다. 인덱싱(`buf[i]`)을 직접 쓰지 않으므로 어떤 입력에서도 패닉 대신 `WireError::Truncated` 가 돌아온다.

```rust
fn take(&mut self, n: usize) -> Result<&'a [u8], WireError> {
    let end = self.pos.checked_add(n).ok_or(WireError::Truncated)?;
    let s = self.buf.get(self.pos..end).ok_or(WireError::Truncated)?;
    self.pos = end;
    Ok(s)
}
```

=== 이름 읽기와 포인터 루프 방어

이름 읽기는 이 파일에서 가장 섬세한 부분이다. 상태는 세 가지다.

/ `pos`: 지금 읽고 있는 위치. 포인터를 따라가면 바뀐다.
/ `jumped`: 한 번이라도 포인터를 따라갔는가. 따라갔다면 커서의 "다음 읽을 위치"는 첫 포인터 바로 뒤(2바이트)로 고정된다.
/ `hops`: 따라간 포인터 수.

```rust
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
```

규칙 `target >= pos` 가 핵심이다. 포인터는 반드시 "지금보다 앞"만 가리켜야 한다. 위치가 매번 엄격히 줄어드므로 유한한 메시지에서 루프는 불가능하다. RFC는 이를 명시적으로 요구하지 않지만, 정상 인코더는 항상 앞선 이름만 가리키므로 실무 리졸버 대부분이 같은 규칙을 쓴다. `hops > 16` 은 이중 안전장치다. 앞으로만 가더라도 수천 번 점프하게 만든 메시지는 CPU를 낭비시키기 때문이다. 이름 길이가 253자를 넘으면 `NameTooLong` 으로 끊는다.

상위 2비트가 `01` 이나 `10` 인 경우(과거 실험용 확장 레이블)는 `BadLabel` 로 거부한다. 모르는 형식은 "최선을 다해 해석"하지 말고 거부하는 것이 안전하다.

테스트 `pointer_loop_is_rejected` 는 헤더 뒤에 자기 자신을 가리키는 `C0 0C` 를 넣어 루프 방어를 확인하고, `truncated_is_rejected` 는 정상 질의를 0바이트부터 한 바이트씩 잘라 모든 길이에서 에러가 나는지 본다. 이 두 번째 테스트는 소박한 형태의 퍼징이다. 운영 코드라면 `cargo fuzz` 로 `parse` 에 무작위 입력을 몇 시간 넣어 보는 것을 권한다.

=== 레코드 해석과 상한

```rust
for _ in 0..header.qd.min(4) { ... }
...
for _ in 0..header.an.min(64) { ... }
```

헤더의 개수 필드는 공격자가 마음대로 쓸 수 있다. ANCOUNT=65535라고 적어 놓고 실제로는 레코드가 없을 수도 있고, 메시지 크기 한도 안에서 작은 레코드를 수백 개 넣을 수도 있다. 질문은 최대 4개, 답은 최대 64개까지만 읽는다. 스텁 리졸버가 필요한 것은 주소 몇 개뿐이므로 이 상한은 정상 동작에 영향을 주지 않으면서 처리 비용의 상한을 보장한다.

RDATA는 길이(`rdlen`)를 먼저 읽고 그만큼 잘라 낸 뒤 타입과 길이가 맞을 때만 해석한다. A인데 길이가 4가 아니면 `RData::Other` 로 남긴다. CNAME의 RDATA는 이름이고, 그 이름 안에도 압축 포인터가 있을 수 있으므로 메시지 전체 버퍼를 보는 새 커서(`sub`)를 만들어 읽는다.

전체 코드는 다음과 같다.

#raw(read("/code/crates/ch75-dnsres/src/wire.rs"), lang: "rust", block: true)

== 리졸버: UDP 위의 신뢰성

UDP는 손실·중복·순서 바뀜을 전혀 처리하지 않는다. 그 위에서 "한 번의 질의"를 믿을 만하게 만드는 것이 리졸버의 일이다.

=== 한 번의 교환

```rust
async fn exchange(&self, server: SocketAddr, name: &str, qtype: u16)
    -> Result<wire::Message, ResolveError>
{
    let sock = UdpSocket::bind(if server.is_ipv4() { "0.0.0.0:0" } else { "[::]:0" }).await?;
    sock.connect(server).await?;
    let id = rand_u16();
    let q = build_query(id, name, qtype).map_err(ResolveError::Wire)?;
    sock.send(&q).await?;
    let mut buf = [0u8; 1232];
    loop {
        let n = timeout(self.attempt_timeout, sock.recv(&mut buf)).await
            .map_err(|_| ResolveError::Timeout)??;
        let Ok(m) = parse(&buf[..n]) else { continue };
        let same_q = m.questions.first().is_some_and(|qq|
            qq.name.eq_ignore_ascii_case(name.trim_end_matches('.')) && qq.qtype == qtype);
        if m.header.id == id && m.header.is_response() && same_q {
            return Ok(m);
        }
    }
}
```

한 줄씩 의미를 짚어 보자.

/ 질의마다 새 소켓: 포트 0으로 바인드하면 커널이 임시 포트(ephemeral port)를 무작위로 고른다. 질의마다 소스 포트가 달라지므로 공격자는 ID 16비트뿐 아니라 포트 약 16비트까지 맞혀야 한다. 이것이 2008년 Kaminsky 공격 이후 모든 리졸버가 도입한 "소스 포트 무작위화"다.
/ `connect` 한 UDP 소켓: UDP에서 `connect` 는 패킷을 보내지 않는다. 대신 커널에 "이 상대와만 이야기한다"고 등록해, 다른 주소에서 온 데이터그램을 커널이 버리게 한다. ICMP 포트 도달 불가 에러도 이 소켓으로 전달되어 `recv` 가 즉시 에러를 돌려준다.
/ 1232바이트 버퍼: EDNS(0) 없이 순수 DNS는 512바이트가 한도지만, 실무에서는 EDNS로 더 큰 응답을 받는다. 1232는 2020년 "DNS Flag Day" 에서 IP 단편화를 피하는 안전한 크기로 권고된 값이다(IPv6 최소 MTU 1280 − IPv6 헤더 40 − UDP 헤더 8).
/ 루프와 `continue`: 파싱 실패나 ID 불일치 응답은 에러로 끝내지 않고 버린 뒤 계속 기다린다. 만약 첫 번째 이상한 패킷에 포기한다면, 공격자는 엉터리 패킷 하나로 정상 질의를 실패시킬 수 있다. 진짜 응답은 타임아웃 안에 오면 여전히 받아들여진다.
/ 검증 세 가지: ID 일치, QR=1(응답), 질문 섹션이 우리가 물은 이름·타입과 같은가. 이름 비교는 대소문자를 구분하지 않는다. DNS 이름은 원래 대소문자 무관이기 때문이다.

=== 트랜잭션 ID 난수

```rust
fn rand_u16() -> u16 { /* thread_local xorshift */ }
```

예제는 외부 크레이트 없이 동작하도록 시각으로 시드한 xorshift를 쓴다. 솔직하게 말하면 이것은 *교육용 타협*이다. xorshift는 출력 몇 개로 내부 상태를 복원할 수 있어서, 공격자가 우리 질의 몇 개를 관찰할 수 있다면 다음 ID를 예측할 수 있다. 운영 코드는 반드시 운영체제의 암호학적 난수(`getrandom` 크레이트, 또는 `rand::rngs::OsRng`)를 써야 한다. 코드 주석에도 이를 적어 두었고, 연습문제에서 바꿔 보도록 한다.

=== 재시도와 서버 순회

```rust
for _ in 0..self.attempts {
    for &server in &self.servers {
        match self.exchange(server, name, qtype).await {
            Ok(m) => { /* rcode 분기, 캐시 저장 */ }
            Err(e) => last = e,
        }
    }
}
Err(last)
```

시도 2회 × 서버 목록이다. 각 시도의 타임아웃은 400ms. 서버 두 개라면 최악의 경우 1.6초 뒤에 실패한다. glibc 기본값(타임아웃 5초 × 시도 2회)과 비교하면 훨씬 공격적인 설정인데, 데이터센터 안에서 사내 리졸버를 쓰는 서비스라면 이 정도가 적당하다. 사용자 단말이라면 이동통신망의 큰 지연을 고려해 1초 이상으로 늘린다.

RCODE별 처리도 중요하다.

#table(
  columns: (auto, auto, 1fr),
  [RCODE], [의미], [처리],
  [0], [NOERROR], [답에서 원하는 타입의 주소를 모은다. 하나도 없으면 `NoAnswer`(NODATA)],
  [3], [NXDOMAIN], [이름이 존재하지 않는다는 *확정* 답. 다른 서버에 다시 묻지 않고 즉시 반환],
  [2, 5 등], [SERVFAIL, REFUSED], [이 서버의 일시 문제일 수 있으므로 다음 서버로 넘어간다],
)

NXDOMAIN에서 재시도하지 않는 이유는, 그것이 오류가 아니라 정답이기 때문이다. 재시도하면 같은 답을 기다리느라 지연만 늘어난다. 반면 SERVFAIL은 DNSSEC 검증 실패, 상위 권한 서버 응답 없음 등 서버별 사정일 수 있다.

=== TTL 캐시와 클램프

응답의 모든 주소 레코드 중 *가장 작은* TTL을 캐시 수명으로 쓴다. 그리고 `min_ttl`(5초)과 `max_ttl`(1일) 사이로 자른다.

```rust
let ttl = ttl.clamp(self.min_ttl, self.max_ttl);
```

/ 하한 5초: TTL 0인 레코드(로드밸런서가 흔히 쓴다)는 매 요청마다 질의를 유발한다. 초당 수만 요청을 처리하는 서비스가 DNS 서버를 공격하는 꼴이 된다.
/ 상한 1일: 비정상적으로 긴 TTL(최대 약 68년까지 표현 가능)이 들어오면, 한 번 오염된 답이 사실상 영구히 남는다. 상한은 오염의 지속 시간을 제한한다.

캐시 키는 `(소문자 이름, 타입)` 이다. `WWW.test` 와 `www.test` 가 같은 항목을 쓴다는 것을 테스트 `resolves_and_caches` 가 확인한다. 가짜 서버가 받은 질의 수를 `AtomicUsize` 로 세어 두 번째 조회가 네트워크에 나가지 않았음을 증명하는 방식에 주목하자. 캐시는 "빨라졌다"가 아니라 "질의가 몇 번 나갔다"로 테스트해야 결정적(deterministic)이다.

캐시에는 `tokio::sync::Mutex` 를 썼다. 잠금을 `.await` 너머로 들고 있지 않으므로 `std::sync::Mutex` 로도 충분하고 더 빠르다. 다만 교재에서는 혼동을 줄이려고 비동기 뮤텍스를 썼다. 부하가 큰 운영 환경에서는 샤딩된 해시맵(`dashmap`)이나 `moka` 같은 동시성 캐시를 고려한다. 또 이 캐시에는 크기 상한이 없다는 점에 유의하라. 공격자가 무작위 서브도메인을 끝없이 조회하게 만들 수 있다면 메모리가 계속 늘어난다. LRU 상한은 연습문제로 남긴다.

=== A와 AAAA를 동시에

```rust
pub async fn lookup_ip(&self, name: &str) -> Result<Vec<IpAddr>, ResolveError> {
    let (v6, v4) = tokio::join!(self.lookup(name, TYPE_AAAA), self.lookup(name, TYPE_A));
    ...
}
```

듀얼 스택 호스트는 두 타입을 모두 물어야 한다. 순서대로 물으면 지연이 두 배가 되므로 `tokio::join!` 으로 동시에 보낸다. 결과는 IPv6을 앞에 둔다. RFC 8305 "Happy Eyeballs v2" 는 IPv6 연결을 먼저 시도하되 짧은 지연(권장 250ms) 뒤에도 성공하지 못하면 IPv4를 병행 시도하라고 권한다. 우리 리졸버는 그 앞 단계인 "두 주소 목록을 빨리 확보"까지를 담당한다. 한쪽만 실패하면 다른 쪽 결과를 돌려주고, 둘 다 실패할 때만 에러를 낸다.

== 인-프로세스 가짜 DNS 서버로 테스트하기

인터넷의 실제 DNS에 의존하는 테스트는 느리고, 네트워크 상태에 따라 깨지며, CI에서 막혀 있기도 하다. 우리는 테스트 안에서 `127.0.0.1:0` 에 UDP 소켓을 열고 간단한 서버를 돌린다.

```rust
async fn fake_server(drop_first: usize, spoof: bool) -> (SocketAddr, Arc<AtomicUsize>)
```

두 매개변수로 장애를 주입한다.

/ `drop_first`: 처음 N개 질의를 무시한다. 패킷 손실을 흉내 내어 재시도 경로를 시험한다(`retries_after_loss`).
/ `spoof`: 진짜 응답 직전에 ID를 1 틀린 위조 응답을 먼저 보낸다. 위조 응답은 `6.6.6.6` 을 담고 있으며, 테스트 `ignores_spoofed_id` 는 리졸버가 이를 버리고 진짜 주소를 돌려주는지 확인한다.

서버는 이름에 따라 답을 고른다. `nx.test` 는 NXDOMAIN, `dual.test` 는 AAAA로 `::1`, 그 외 A 질의는 `192.0.2.10`(RFC 5737 문서용 주소)이다. `timeout_when_server_silent` 는 바인드만 하고 아무 응답도 하지 않는 소켓을 서버로 지정해, 정해진 시간 안에 `Timeout` 이 나오는지 본다. 다섯 개 테스트가 정상 경로, 손실, 위조, NXDOMAIN, 듀얼 스택, 무응답을 모두 덮는다.

#raw(read("/code/crates/ch75-dnsres/src/lib.rs"), lang: "rust", block: true)

```sh
$ cargo test -p ch75-dnsres
running 10 tests
test wire::tests::bad_names ... ok
test wire::tests::pointer_loop_is_rejected ... ok
test tests::ignores_spoofed_id ... ok
test tests::timeout_when_server_silent ... ok
...
test result: ok. 10 passed; 0 failed
```

== 캐시 오염과 Kaminsky 공격

DNS 보안 이야기는 2008년 댄 카민스키(Dan Kaminsky)가 공개한 공격을 빼놓고 할 수 없다.

=== 공격 원리

재귀 리졸버가 권한 서버에 질의를 보내면, 공격자는 권한 서버보다 먼저 위조 응답을 쏟아붓는다. 위조 응답이 받아들여지려면 (1) 질의의 소스 포트, (2) 트랜잭션 ID, (3) 질문 섹션이 맞아야 하고, (4) 진짜 응답보다 먼저 도착해야 한다. 당시 많은 리졸버가 소스 포트를 고정해 썼으므로 맞혀야 할 것은 ID 16비트, 즉 65,536가지뿐이었다.

그래도 과거에는 한 번 실패하면 정답이 캐시에 들어가 TTL 동안 다시 시도할 수 없었다. 카민스키의 통찰은 *존재하지 않는 무작위 서브도메인*을 묻게 하는 것이었다. `a1.bank.example`, `a2.bank.example`, ... 를 계속 질의하게 만들면 매번 새 경쟁이 열리고, 위조 응답의 권한(authority) 섹션에 "bank.example 의 네임서버는 공격자 서버다"라는 정보를 끼워 넣는다. 한 번만 성공하면 도메인 전체가 넘어간다. 계산상 수 분 안에 성공할 수 있었다.

=== 방어 계층

#table(
  columns: (auto, 1fr, auto),
  [방어], [내용], [우리 코드],
  [소스 포트 무작위화], [맞혀야 할 경우의 수를 약 2#super[16]에서 2#super[32] 근처로], [질의마다 새 소켓],
  [ID 무작위화], [예측 가능한 ID 금지, CSPRNG 사용], [xorshift (운영용은 OS 난수로 교체)],
  [질문 일치 검사], [다른 질문에 대한 응답 거부], [`same_q`],
  [0x20 인코딩], [질의 이름 대소문자를 무작위로 섞고 응답에서 그대로 돌아오는지 확인], [연습문제],
  [베일리위크 검사], [질의한 영역 밖의 레코드(권한·추가 섹션)를 캐시하지 않음], [답 섹션 주소만 사용],
  [DNSSEC], [서명 검증으로 위조를 원천 차단], [범위 밖],
  [암호화 전송], [DoT/DoH: 경로상 위조·관찰 불가], [범위 밖],
)

=== 0x20 비트 인코딩

DNS 이름은 대소문자를 구분하지 않지만, 서버는 질문 섹션을 받은 그대로 복사해 돌려준다. 이 성질을 이용해 `wWw.ExAmPlE.cOm` 처럼 글자마다 대소문자를 무작위로 섞어 보내면, 이름 길이만큼 추가 엔트로피가 생긴다. ASCII에서 대문자와 소문자는 비트 0x20 하나만 다르기 때문에 "0x20 인코딩"이라 부른다(2008년 Dagon 등 제안). 응답의 질문 이름이 바이트 단위로 정확히 같아야만 받아들인다. 우리 코드는 현재 `eq_ignore_ascii_case` 로 비교하므로 0x20을 적용하려면 질의 시 대소문자를 섞고 비교를 `==` 로 바꾸면 된다. 단, 일부 오래된 서버나 중간 장비가 대소문자를 정규화해 버려서 0x20이 실패하는 경우가 있으므로, 실패 시 일반 질의로 물러서는 폴백이 필요하다.

=== 스텁 리졸버에 남는 위험

스텁 리졸버는 재귀 리졸버만큼 노출되지는 않지만 안전하지 않다. 공용 Wi-Fi처럼 같은 L2에 공격자가 있다면 그는 우리 질의를 *볼 수 있다*. 관찰할 수 있는 공격자 앞에서는 ID·포트 무작위화가 아무 소용이 없다. 공격자는 질의를 보고 정확한 ID로 즉시 응답하면 된다. 이 위협은 암호화(DoT/DoH)나 DNSSEC 검증만이 막는다.

== 암호화 DNS: DoT, DoH, DoQ

#table(
  columns: (auto, auto, 1fr),
  [방식], [전송], [특징],
  [Do53], [UDP/TCP 53], [평문. 관찰·위조·검열에 노출],
  [DoT (RFC 7858)], [TLS over TCP 853], [전용 포트라 식별·차단이 쉬움. 운영체제 수준 설정(안드로이드 "비공개 DNS")],
  [DoH (RFC 8484)], [HTTPS 443], [웹 트래픽과 섞여 차단이 어려움. 브라우저가 OS 설정을 우회할 수 있음],
  [DoQ (RFC 9250)], [QUIC UDP 853], [헤드오브라인 블로킹 없음, 연결 수립 빠름 (77장 QUIC 참고)],
)

DoT를 우리 리졸버에 붙이는 방법은 간단하다. DNS-over-TCP는 메시지 앞에 2바이트 길이를 붙이는 것만 다르고, 그 TCP 스트림을 76장에서 배울 `tokio-rustls` 로 감싸면 DoT가 된다. 이때 서버 인증서의 이름(예: `dns.google`)을 반드시 검증해야 한다. 검증하지 않는 DoT는 "암호화된 채로 공격자와 대화하는" 것에 불과하다.

기업 보안의 관점에서 DoH는 양날의 검이다. 사용자 프라이버시는 지켜 주지만, 사내 DNS 기반 보안 통제(악성 도메인 차단, DNS 로그 기반 위협 탐지)를 우회한다. 많은 조직이 사내 DoH 리졸버를 직접 운영하거나, 알려진 공개 DoH 엔드포인트로의 접속을 차단하고 브라우저 정책으로 DoH를 관리한다. 악성코드가 C2 통신에 DoH를 쓰는 사례도 보고되어 있으므로, 이그레스(egress) 정책(64장)과 함께 설계해야 한다.

== 운영용 대안: hickory-resolver

여기까지 만든 리졸버는 약 300줄이다. 실제 서비스에 필요한 기능 — `/etc/resolv.conf` 해석, 검색 도메인(search list)과 `ndots`, TC 비트를 받았을 때 TCP 재질의, EDNS(0) OPT 레코드, CNAME 체인 추적, 음성 캐시(RFC 2308), DNSSEC 검증, DoT/DoH/DoQ — 을 모두 구현하면 수만 줄이 된다. Rust 생태계에서 이 일을 해 놓은 라이브러리가 `hickory-resolver`(구 trust-dns, 이 책 집필 시점 0.26)다.

```rust
// Cargo.toml: hickory-resolver = "0.26"
use hickory_resolver::Resolver;

let resolver = Resolver::builder_tokio()?.build();
let ips = resolver.lookup_ip("www.example.com").await?;
for ip in ips.iter() { println!("{ip}"); }
```

API는 버전마다 조금씩 바뀌어 왔으므로 사용 전에 docs.rs에서 해당 버전 문서를 확인하라. 직접 만든 리졸버로 원리를 익히고, 운영에는 검증된 라이브러리를 쓰는 것이 이 책이 권하는 순서다. 그래도 직접 구현한 경험은 쓸모가 있다. 라이브러리의 타임아웃이 왜 그 값인지, 캐시가 왜 TTL을 자르는지, 패킷 캡처에서 이상한 응답을 봤을 때 무엇을 의심해야 하는지 판단할 수 있게 된다.

== 디버깅: dig, tcpdump와 함께 보기

리졸버를 개발할 때는 표준 도구의 출력과 내 프로그램의 출력을 나란히 놓고 비교한다.

```sh
$ dig +norecurse @127.0.0.1 -p 5353 www.test A
$ dig +dnssec +bufsize=1232 example.com
$ sudo tcpdump -ni lo0 -vvv udp port 5353
```

`dig` 출력의 `flags: qr rd ra` 줄은 헤더 플래그, `status: NXDOMAIN` 은 RCODE, `ANSWER SECTION` 의 두 번째 열은 TTL이다. 같은 질의를 반복하면 재귀 리졸버 캐시에서 TTL이 줄어드는 것을 볼 수 있다. tcpdump의 `-vvv` 는 질문·답 섹션을 해석해 보여 주므로, 우리 인코더가 만든 바이트가 표준 해석과 일치하는지 검증하기 좋다. 74장의 pcap 리더로 캡처 파일을 읽어 DNS 페이로드를 `wire::parse` 에 넣어 보는 것도 좋은 연습이다.

#practice("사내 DNS 장애가 서비스 장애로 번진 사례")[
  한 결제 대행사에서 사내 DNS 서버 한 대가 하드웨어 문제로 응답을 멈췄다. 서버는 두 대였지만 애플리케이션은 시스템 기본값(타임아웃 5초, 첫 서버 우선)을 쓰고 있었다. 모든 외부 API 호출이 첫 서버를 5초 기다린 뒤에야 두 번째 서버로 넘어갔고, 요청 스레드가 고갈되어 전체 결제가 멈췄다. 사후 조치는 세 가지였다. (1) 애플리케이션 내부 리졸버의 시도 타임아웃을 수백 ms로 줄이고 서버를 번갈아 쓰게(`rotate`) 했다. (2) 응답 성공 시 TTL 캐시, 실패 시 짧은 음성 캐시와 "만료된 답 재사용(serve-stale, RFC 8767)"을 도입했다. (3) DNS 질의 지연을 대시보드 지표로 올렸다. 이 장의 `attempt_timeout`, TTL 클램프, 서버 순회가 바로 이 교훈을 코드로 옮긴 것이다.
]

#security("DNS는 공격 경로이자 탐지 센서다")[
  - *파서는 공격 표면이다.* DNS 응답은 외부에서 오는 신뢰할 수 없는 입력이다. 경계 검사, 개수 상한, 포인터 방향 규칙을 지키고 퍼징하라.
  - *예측 가능한 난수 금지.* 트랜잭션 ID와 0x20 비트는 OS CSPRNG로 만든다. 교재 예제의 xorshift를 그대로 운영에 쓰지 말 것.
  - *TTL은 상한을 둔다.* 오염된 답의 수명을 제한하고, 음성 캐시도 짧게 유지한다.
  - *캐시 크기를 제한한다.* 무작위 서브도메인 질의(water torture 공격)로 메모리가 고갈되지 않도록 LRU 상한을 둔다.
  - *DNS 로그를 수집한다.* 질의 이름의 엔트로피, 비정상적으로 긴 서브도메인, TXT 질의 급증은 DNS 터널링·DGA 악성코드의 신호다. 80장의 IDS와 8부의 이상 탐지 모델에 좋은 입력이 된다.
  - *암호화 DNS 정책을 정한다.* DoH는 프라이버시를 지키지만 사내 통제를 우회한다. 허용할 리졸버를 명시하고 나머지는 이그레스에서 차단한다.
]

== 요약

- DNS 메시지는 12바이트 헤더 + 질문 + 레코드 섹션이며, 이름은 길이 접두 레이블과 압축 포인터로 표현된다.
- 디코더는 모든 읽기에 경계 검사를 하고, 포인터는 "앞으로만", 홉·이름 길이·레코드 개수에 상한을 둔다.
- 스텁 리졸버는 질의마다 새 임시 포트와 무작위 ID를 쓰고, ID·QR·질문이 일치하는 응답만 받아들이며, 엉뚱한 패킷은 버리고 계속 기다린다.
- 재시도는 짧은 시도 타임아웃 × 서버 순회로, NXDOMAIN은 즉시 확정, SERVFAIL은 다음 서버로 넘어간다.
- TTL 캐시는 최소 TTL을 쓰되 하한·상한으로 자른다. A/AAAA는 `join!` 으로 병렬 질의한다.
- Kaminsky 공격은 포트·ID 무작위화, 0x20, 베일리위크 검사, DNSSEC, 암호화 전송으로 겹겹이 막는다.
- 운영에는 hickory-resolver 같은 검증된 라이브러리를 쓰되, 직접 구현 경험으로 설정값과 장애를 판단한다.

#exercises(
  [`rand_u16` 을 `getrandom` 크레이트 기반 CSPRNG로 바꾸고, 질의 이름에 0x20 인코딩을 적용하라. 응답 질문 이름이 바이트 단위로 같지 않으면 버리도록 비교를 수정하고, 대소문자를 정규화해 돌려주는 가짜 서버로 테스트를 작성하라.],
  [응답 헤더의 TC(잘림) 비트가 켜져 있으면 같은 질의를 TCP(2바이트 길이 접두)로 다시 보내는 기능을 구현하라. 가짜 서버가 UDP에는 TC=1 빈 응답을, TCP에는 전체 응답을 보내게 하여 검증하라.],
  [캐시에 최대 항목 수(예: 10,000)를 두고 가장 오래 쓰지 않은 항목부터 내보내는 LRU 정책을 추가하라. 무작위 서브도메인 10만 개를 질의하는 테스트로 메모리 상한을 확인하라.],
  [NXDOMAIN 응답을 짧은 시간(예: 30초) 동안 음성 캐시하라. RFC 2308에 따르면 음성 캐시 TTL은 권한 섹션 SOA 레코드의 MINIMUM 필드와 SOA TTL 중 작은 값이다. 이를 파싱하도록 `wire.rs` 를 확장하라.],
  [CNAME 체인(`www.a.test` → `cdn.b.test` → A 레코드)을 담은 응답을 만들어, 리졸버가 체인을 따라 최종 주소를 반환하도록 하라. 체인 길이 상한과 루프(A→B→A) 검출도 넣어라.],
  [74장의 pcap 리더로 실제 DNS 트래픽 캡처를 읽어 UDP 53 페이로드를 `wire::parse` 에 넣고, 질의 이름 길이·엔트로피 분포를 출력하는 도구를 만들어라. DNS 터널링 탐지에 어떤 임계값이 적당한지 논하라.],
)
