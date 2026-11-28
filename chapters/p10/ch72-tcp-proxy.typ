#import "/style/theme.typ": *

= tokio로 만드는 TCP 프록시

#intro[
  - 왜 10부가 Rust로 네트워크 코드를 직접 짜는지, 그리고 이 부 전체의 예제 저장소 구조
  - 비동기 런타임 tokio의 실행 모델: 퓨처, 태스크, 리액터, 워커 스레드
  - accept 루프와 연결당 태스크, `copy_bidirectional` 과 직접 만든 `pump` 의 차이
  - half-close(FIN 전달)를 올바르게 다루는 양방향 릴레이
  - 세마포어 동시 연결 제한, 연결·유휴 타임아웃, 바이트 상한 — 프록시의 생존 조건
  - 라운드로빈 업스트림 선택과 장애 우회(failover)
  - 임시 포트와 인-프로세스 서버로 네트워크 코드를 단위 테스트하는 방법
]

== 10부를 시작하며: 왜 직접 만드는가

앞의 아홉 부에서 우리는 이더넷 프레임부터 BGP, TLS, 제로 트러스트까지 네트워크를 "관찰자"의 눈으로 보았다. 패킷 캡처를 읽고, 장비 설정을 해석하고, 설계 원칙을 비교했다. 10부에서는 시점을 바꾼다. 프로토콜을 _구현하는 사람_ 의 자리에 서 본다. 프로토콜 명세를 읽을 때는 대충 넘어가던 문장 — "수신자는 길이 필드가 남은 바이트보다 크면 오류로 처리해야 한다(MUST)" — 이 코드로 옮기는 순간 버그와 취약점이 갈리는 지점이 된다는 사실을 체감하는 것이 이 부의 목표다.

언어로 Rust를 고른 데는 세 가지 이유가 있다. 첫째, 네트워크 코드는 신뢰할 수 없는 입력을 가장 먼저 받는 코드다. C로 작성된 파서에서 나온 원격 코드 실행 취약점의 역사는 길다. Rust의 소유권 모델과 경계 검사는 "길이 필드를 믿었다가 버퍼 밖을 읽는" 종류의 실수를 컴파일러와 런타임이 막아 준다. 둘째, 성능이다. Rust는 가비지 컬렉터 없이 C에 가까운 처리량을 내므로 프록시·로드밸런서·패킷 처리기처럼 지연이 중요한 곳에 쓸 수 있다. Cloudflare의 Pingora, AWS의 Firecracker, 리눅스 커널의 일부 드라이버가 Rust를 채택한 배경이 여기에 있다. 셋째, 생태계다. tokio, rustls, quinn, aya 같은 크레이트는 이미 실서비스에서 검증되었고, 이 부의 예제는 모두 이들을 그대로 쓴다.

=== 예제 저장소 구조

10부의 모든 예제는 저장소의 `code/` 워크스페이스에 있다. 각 장은 `code/crates/chNN-이름` 크레이트 하나를 가지며, 모든 크레이트는 다음 명령 하나로 검증된다.

```sh
$ cd code
$ cargo test -p tnproxy          # 이 장
$ cargo test -p ch78-minibgp     # 78장
$ cargo test --workspace         # 전부
```

모든 테스트는 루프백(127.0.0.1)만 사용하고, 인터넷 접속이나 관리자 권한이 필요 없다. 이것은 의도된 설계다. 네트워크 코드를 "실제 서버에 붙여 봐야 안다"고 생각하면 테스트가 느려지고 불안정해지며, 결국 아무도 돌리지 않게 된다. 이 장에서 처음 소개하는 "임시 포트 + 인-프로세스 상대방" 패턴은 이후 열 개 장 전체에서 반복된다. 리눅스 전용인 eBPF 프로그램(79장)만 워크스페이스 밖에 따로 두었다.

#table(
  columns: (auto, 1fr, auto),
  [장], [만드는 것], [핵심 크레이트],
  [72], [L4 TCP 프록시 `tnproxy`], [tokio],
  [73], [스레드 풀 라인 서버, UDP 핑], [std::net],
  [74], [pcap 리더, 패킷 요약, 플로 통계], [etherparse],
  [75], [비동기 스텁 DNS 리졸버], [tokio],
  [76], [TLS 종단·SNI 라우팅 프록시], [rustls, tokio-rustls],
  [77], [QUIC 에코 서버/클라이언트], [quinn],
  [78], [미니 BGP 스피커], [tokio],
  [79], [XDP 패킷 드롭 필터], [aya],
  [80], [포트 스캔·SYN 플러드 탐지기], [ch74 재사용],
  [81], [WireGuard 핸드셰이크], [x25519-dalek, chacha20poly1305],
  [82], [성능 측정 도구 상자], [socket2],
)

== 목표 아키텍처

12장에서 본 TCP 연결을 이제 직접 다룬다. 만들 프로그램 `tnproxy` 는 L4 프록시다. 클라이언트 연결을 받아 업스트림 서버로 새 연결을 맺고 바이트를 그대로 중계한다. HAProxy, Envoy의 TCP 모드, 금융권 대외계의 중계 서버가 모두 이 구조를 출발점으로 한다. L4 프록시는 내용을 해석하지 않으므로 어떤 TCP 프로토콜(HTTP, PostgreSQL, SSH, 사내 전문)이든 통과시킬 수 있다. 대신 TCP 연결이 _두 개_ 생긴다는 점을 기억해야 한다. 클라이언트–프록시 연결과 프록시–업스트림 연결은 독립된 TCP 상태 기계, 독립된 윈도, 독립된 재전송 타이머를 가진다. 프록시가 하는 일은 한쪽 소켓에서 읽어 다른 쪽 소켓에 쓰는 것뿐이지만, 그 "뿐"을 제대로 하려면 생각할 것이 많다.

#fig("/figures/p10/ch72-proxy-arch.svg", [tnproxy 구조: 연결마다 독립 태스크, 공통 보안 정책 계층])

샘플 판(초판)의 `tnproxy` 는 업스트림 하나, 동시 연결 제한, 연결 타임아웃만 있었다. 이 장에서는 이것을 실서비스에 가까운 형태로 키운다. 추가되는 기능은 다음과 같다.

#table(
  columns: (auto, 1fr),
  [기능], [이유],
  [업스트림 여러 개 + 라운드로빈], [부하 분산, 단일 장애점 제거],
  [연결 실패 시 다음 후보로 우회], [업스트림 한 대가 죽어도 서비스 유지],
  [유휴 타임아웃], [좀비 연결·slowloris 차단, FD 회수],
  [연결당 바이트 상한], [대량 유출·대역폭 남용 제한],
  [half-close 전달], [`shutdown(Write)` 를 쓰는 프로토콜의 정상 동작],
  [구조화 로그(`key=value`)], [SIEM 수집, 이상 탐지 입력],
)

== tokio의 실행 모델

코드를 읽기 전에 tokio가 무엇을 해 주는지 정확히 짚고 가자. 비동기 Rust를 처음 접하는 독자가 가장 많이 헷갈리는 부분이기도 하다.

=== 퓨처는 게으르다

Rust에서 `async fn` 을 호출하면 함수 본문이 실행되지 않는다. 대신 `Future` 라는 상태 기계 값이 돌아온다. 이 값은 누군가 `poll` 해 줘야 한 걸음씩 전진한다. `poll` 의 결과는 `Ready(값)` 이거나 `Pending` 이다. `Pending` 을 돌려줄 때 퓨처는 "준비되면 나를 깨워 달라"는 `Waker` 를 어딘가(예: 소켓의 읽기 대기열)에 등록해 둔다. 이 설계 덕분에 비동기 Rust는 스레드나 힙 할당 없이도 수만 개의 동시 작업을 표현할 수 있다. 각 연결의 "지금 어디까지 했는가"가 퓨처라는 작은 구조체 안에 압축되기 때문이다.

=== 런타임 = 실행기 + 리액터

퓨처를 실제로 `poll` 해 주는 쪽이 런타임이다. tokio 런타임은 크게 두 부분으로 나뉜다.

/ 실행기(executor): 워커 스레드 풀이다. 기본값은 CPU 코어 수만큼의 스레드이며, 각 스레드는 실행 대기 중인 태스크를 꺼내 `poll` 한다. 한 스레드가 할 일이 없으면 다른 스레드의 대기열에서 태스크를 훔쳐 온다(work stealing).
/ 리액터(reactor, I/O 드라이버): 운영체제의 이벤트 통지 기구를 감싼다. 리눅스에서는 epoll, macOS·BSD에서는 kqueue, 윈도에서는 IOCP다. 소켓이 읽기 가능해지면 리액터가 해당 소켓을 기다리던 태스크의 `Waker` 를 호출하고, 그 태스크는 다시 실행 대기열에 들어간다.

즉, `stream.read(&mut buf).await` 는 "데이터가 올 때까지 이 스레드를 재운다"가 아니라 "데이터가 없으면 이 태스크를 잠시 내려놓고 스레드는 다른 태스크를 처리한다"는 뜻이다. 73장에서 보게 될 블로킹 모델(연결당 스레드)과 가장 크게 다른 점이다.

=== 태스크와 `tokio::spawn`

`tokio::spawn(fut)` 은 퓨처를 런타임에 독립 태스크로 등록한다. 태스크는 OS 스레드가 아니므로 생성 비용이 수백 바이트의 힙 할당 정도로 매우 싸다. 연결 1만 개면 태스크 1만 개를 만들어도 된다. 다만 두 가지 규칙을 지켜야 한다.

+ 태스크 안에서 _블로킹 호출을 하지 않는다._ `std::thread::sleep`, 동기 파일 I/O, 무거운 CPU 연산(큰 압축, 해시)을 태스크 안에서 직접 하면 그 워커 스레드 전체가 멈추고, 같은 스레드에 붙은 수많은 연결이 함께 지연된다. 이런 작업은 `tokio::task::spawn_blocking` 으로 별도 스레드 풀에 넘긴다.
+ 태스크에 넘기는 값은 `'static + Send` 여야 한다. 태스크가 언제 어느 스레드에서 실행될지 모르기 때문이다. 그래서 공유 설정은 `Arc` 로 감싸서 복제해 넘긴다. 아래 코드에서 `cfg.clone()` 이 반복되는 이유다.

#note("current_thread 런타임")[
  `#[tokio::main(flavor = "current_thread")]` 를 쓰면 워커 스레드 하나로만 동작한다. 동기화 비용이 없어 단일 코어 성능은 오히려 좋을 수 있고, 테스트(`#[tokio::test]` 의 기본값)도 이 모드로 돈다. 다중 코어를 쓰려면 기본 멀티스레드 런타임을 쓰거나, 코어마다 current_thread 런타임을 하나씩 두고 `SO_REUSEPORT` 로 리슨 소켓을 나누는 "thread-per-core" 구조를 택한다. 후자는 82장에서 다시 다룬다.
]

== 전체 코드

예제는 `code/crates/ch72-tnproxy` 에 있으며 `cargo test -p tnproxy` 로 검증된다. 패키지 이름은 `tnproxy`, 의존성은 워크스페이스에 정의된 `tokio`(full 기능) 하나뿐이다.

#raw(read("/code/crates/ch72-tnproxy/Cargo.toml"), lang: "toml", block: true)

#raw(read("/code/crates/ch72-tnproxy/src/main.rs"), lang: "rust", block: true)

이제 이 코드를 위에서부터 한 덩어리씩 읽어 나간다.

== 설정: `Config`

```rust
pub struct Config {
    pub upstreams: Vec<String>,
    pub max_conn: usize,
    pub connect_timeout: Duration,
    pub idle_timeout: Duration,
    pub max_bytes: u64,
}
```

모든 운영 파라미터를 구조체 하나에 모았다. 이렇게 하면 테스트에서 `Config { idle_timeout: Duration::from_millis(100), ..Default::default() }` 처럼 _필요한 값만 바꾼_ 설정을 쉽게 만들 수 있다. 상수(`const`)로 박아 두면 100밀리초짜리 유휴 타임아웃을 시험하려고 30초를 기다려야 하거나, 테스트 전용 빌드 플래그를 만들어야 한다.

기본값은 보수적으로 잡았다. 동시 연결 1024개, 연결 타임아웃 5초, 유휴 30초, 연결당 1GiB. 이 숫자들은 "정답"이 아니라 _출발점_ 이다. 데이터베이스 프록시라면 유휴 타임아웃을 몇 시간으로 늘려야 한다. 커넥션 풀이 연결을 오래 쥐고 있기 때문이다. 반대로 공개 인터넷에 노출된 프록시라면 유휴 시간을 짧게, 동시 연결 수는 메모리 예산에 맞춰 계산해야 한다. 연결당 버퍼 16KiB 두 개와 커널 소켓 버퍼 두 쌍을 생각하면, 연결 하나가 대략 수십\~수백 KiB를 차지한다.

`main` 은 명령행에서 리슨 주소와 쉼표로 구분된 업스트림 목록을 받는다.

```sh
$ cargo run -p tnproxy -- 127.0.0.1:8080 10.0.0.11:80,10.0.0.12:80
tnproxy 127.0.0.1:8080 -> ["10.0.0.11:80", "10.0.0.12:80"]
```

실무에서는 여기에 설정 파일(TOML), 환경 변수, 시그널(SIGHUP)로 다시 읽기 같은 기능이 붙는다. 이 책에서는 네트워크 동작에 집중하기 위해 생략한다.

== accept 루프

```rust
pub async fn serve(listener: TcpListener, cfg: Arc<Config>) -> std::io::Result<()> {
    let slots = Arc::new(Semaphore::new(cfg.max_conn));
    let next = Arc::new(AtomicUsize::new(0));
    loop {
        let (client, peer) = listener.accept().await?;
        let Ok(permit) = slots.clone().try_acquire_owned() else {
            eprintln!("event=reject peer={peer} reason=max_conn");
            continue;
        };
        ...
        tokio::spawn(async move { ... });
    }
}
```

=== 커널의 accept 큐

`listener.accept().await` 는 커널의 accept 큐에서 _이미 3-way 핸드셰이크가 끝난_ 연결을 하나 꺼낸다. 12장에서 보았듯 리슨 소켓에는 두 개의 큐가 있다. SYN을 받고 SYN-ACK를 보낸 상태의 SYN 큐(반개방 연결)와, 마지막 ACK까지 받아 완성된 연결이 대기하는 accept 큐다. accept 큐의 길이는 `listen(backlog)` 인자와 커널 설정(리눅스의 `net.core.somaxconn`)이 정한다. 애플리케이션이 accept를 늦게 하면 이 큐가 차고, 그 뒤에 오는 연결은 SYN이 버려지거나(리눅스 기본) RST를 받는다. 그래서 accept 루프는 _절대 막혀서는 안 된다._ 루프 안에서 하는 일은 연결을 꺼내 태스크로 넘기는 것뿐이고, 업스트림 연결이나 데이터 복사는 모두 `tokio::spawn` 안에서 한다.

tokio의 `TcpListener::bind` 는 backlog를 1024로 잡는다. 더 큰 값이 필요하면 `tokio::net::TcpSocket` 으로 소켓을 직접 만들고 `listen(4096)` 을 호출한다.

=== 세마포어: 기다리지 말고 거절하라

`Semaphore::new(max_conn)` 은 허가증(permit) `max_conn` 장을 가진 카운터다. 연결이 들어오면 `try_acquire_owned` 로 한 장을 얻고, 태스크가 끝나 `_permit` 변수가 드롭되면 자동으로 반납된다. Rust의 RAII가 정확히 들어맞는 지점이다. 연결 처리 중에 어떤 에러로 함수를 빠져나가든, 패닉이 나든, permit은 반드시 돌아온다.

여기서 `acquire().await`(빈자리가 날 때까지 기다리기)가 아니라 `try_acquire`(즉시 시도, 실패하면 포기)를 쓴 이유가 중요하다. 연결 폭주 상황에서 대기를 허용하면, 대기 중인 연결 자체가 소켓 FD와 메모리를 쥔 채 쌓인다. "대기열"이 새로운 고갈 지점이 되는 셈이다. 과부하에서는 빨리 거절하는 편이 시스템 전체를 살린다. 이것을 _load shedding_ 이라 부른다. 거절된 클라이언트는 `client` 변수가 루프 끝에서 드롭되면서 FIN을 받는다(수신 버퍼에 읽지 않은 데이터가 있으면 RST).

=== 연결 번호와 라운드로빈

`next.fetch_add(1, Ordering::Relaxed)` 는 연결마다 증가하는 번호를 만든다. 이 번호를 업스트림 개수로 나눈 나머지가 첫 후보가 된다. `Relaxed` 순서로 충분한 이유는, 이 값이 다른 메모리 접근과의 순서를 보장할 필요 없이 "대략 고르게 돌아가기"만 하면 되기 때문이다. 원자적 증가 자체는 `Relaxed` 에서도 보장된다.

== 업스트림 선택과 장애 우회

```rust
async fn connect_any(cfg: &Config, start: usize) -> std::io::Result<(TcpStream, String)> {
    let n = cfg.upstreams.len();
    for k in 0..n {
        let addr = &cfg.upstreams[(start + k) % n];
        match timeout(cfg.connect_timeout, TcpStream::connect(addr)).await {
            Ok(Ok(s)) => return Ok((s, addr.clone())),
            ...
        }
    }
    Err(last)
}
```

`start` 번째 업스트림부터 시도해서 실패하면 다음으로 넘어간다. 실패에는 두 종류가 있다.

/ 즉시 실패: 업스트림 호스트는 살아 있지만 포트가 닫혀 있으면 커널이 RST를 보내고, `connect` 는 `ConnectionRefused` 로 바로 끝난다. 수 밀리초면 다음 후보로 넘어간다.
/ 무응답: 호스트가 꺼졌거나 방화벽이 SYN을 조용히 버리면 커널은 SYN을 재전송하며 기다린다. 리눅스 기본값(`tcp_syn_retries=6`)이면 약 2분이다. `timeout(connect_timeout, ...)` 이 이 대기를 5초로 자른다.

`timeout` 의 반환형이 `Result<Result<TcpStream, io::Error>, Elapsed>` 라는 이중 구조라는 점에 주의하자. 바깥 `Err` 는 시간 초과, 안쪽 `Err` 는 연결 자체의 실패다. 코드에서는 두 경우를 모두 `last` 에 기록하고 다음 후보로 간다.

이 방식은 _수동적_ 헬스 체크다. 실제 연결 시도에서 실패를 감지한다. 단점은 죽은 업스트림 차례가 올 때마다 첫 연결이 타임아웃만큼 지연된다는 것이다. 실서비스 로드밸런서는 여기에 _능동적_ 헬스 체크(주기적으로 업스트림에 연결해 보기)와 서킷 브레이커(연속 실패한 업스트림을 일정 시간 후보에서 빼기)를 더한다. 연습문제로 남겨 둔다.

#note("DNS 이름 업스트림")[
  `TcpStream::connect("db.internal:5432")` 처럼 이름을 주면 tokio는 내부적으로 `spawn_blocking` 에서 OS 리졸버(`getaddrinfo`)를 호출한다. 이름이 여러 주소로 풀리면 순서대로 시도한다. 매 연결마다 DNS를 조회하므로 DNS 서버가 느리면 프록시도 느려진다. 75장에서 직접 만드는 비동기 리졸버와 TTL 캐시가 이 문제를 푼다.
]

== 양방향 릴레이와 half-close

샘플 판은 `tokio::io::copy_bidirectional` 한 줄로 릴레이를 끝냈다. 이 함수는 훌륭하다. 양쪽을 동시에 읽고 쓰며, 한쪽이 EOF를 보내면 반대쪽에 `shutdown` 을 호출해 FIN을 전달한다. 그런데 이 장에서는 유휴 타임아웃과 바이트 상한을 넣어야 하므로, 같은 일을 하는 `pump` 를 직접 만들었다.

```rust
let (cr, cw) = client.into_split();
let (sr, sw) = server.into_split();
let (up, down) = tokio::try_join!(
    pump(cr, sw, cfg.idle_timeout, cfg.max_bytes),
    pump(sr, cw, cfg.idle_timeout, cfg.max_bytes),
)?;
```

=== `into_split`

`TcpStream::into_split` 은 소켓 하나를 읽기 절반(`OwnedReadHalf`)과 쓰기 절반(`OwnedWriteHalf`)으로 나눈다. 같은 소켓을 두 퓨처가 동시에 쓰려면 이렇게 나눠야 빌림 검사기를 통과한다. 내부적으로는 `Arc` 로 같은 소켓을 공유하며, 읽기와 쓰기는 커널 수준에서 서로 독립이므로 잠금이 필요 없다. 같은 태스크 안에서만 쓸 거라면 할당이 없는 `split()`(빌림 기반)도 된다.

=== `try_join!` — 한 태스크 안의 동시성

`tokio::try_join!` 은 두 퓨처를 _같은 태스크 안에서_ 번갈아 poll 한다. 둘 다 `Ok` 로 끝나면 두 값을 튜플로 돌려주고, 하나라도 `Err` 이면 즉시 그 에러를 돌려주며 나머지 퓨처는 드롭(취소)된다. 별도의 `spawn` 을 하지 않으므로 태스크 하나가 연결 하나를 온전히 책임진다. 연결이 끝나면 태스크도 끝나고, 소켓 네 절반이 모두 드롭되어 FD가 닫힌다.

에러 시 취소 동작이 중요하다. 위쪽 방향에서 유휴 타임아웃이 나면 `try_join!` 이 아래쪽 `pump` 를 드롭하고, 그 결과 소켓이 닫힌다. "한쪽이 문제면 연결 전체를 끝낸다"는 정책이 별도 코드 없이 구현된다.

=== half-close란

TCP는 전이중이다. 한쪽이 `shutdown(Write)` 로 FIN을 보내도 _반대 방향은 계속 열려 있다._ 이것을 half-close라 한다. 예를 들어 다음 명령을 보자.

```sh
$ printf 'SELECT 1;' | nc -N db.internal 5432
```

`nc -N` 은 표준 입력이 끝나면 쓰기 쪽을 닫는다(FIN). 서버는 FIN을 보고 "요청이 끝났구나"를 알아차린 뒤 응답을 보내고, 그다음 자기 쪽도 닫는다. 오래된 프로토콜(rsh, 일부 전문 시스템)과 HTTP/1.0 클라이언트가 이 패턴을 쓴다.

#fig("/figures/p10/ch72-halfclose.svg", [두 `pump` 가 각자 EOF를 만나면 반대쪽에 FIN을 전달한다. 위쪽이 먼저 닫혀도 아래쪽 응답은 계속 흐른다.])

프록시가 half-close를 모르면 두 가지 버그 중 하나가 생긴다. (1) 클라이언트 FIN을 받자마자 연결 전체를 닫아 버려 응답이 잘린다. (2) FIN을 업스트림에 전달하지 않아 서버가 영원히 요청의 끝을 기다린다. `pump` 는 `read` 가 0(EOF)을 돌려주면 `w.shutdown().await` 로 반대 소켓에 FIN을 보내고 _자기 방향만_ 끝낸다. 반대 방향 `pump` 는 계속 돈다. 테스트 `relays_bytes_both_ways` 가 정확히 이것을 확인한다. 클라이언트가 `shutdown` 한 뒤에도 `read` 가 0을 돌려받아야, 즉 FIN이 에코 서버까지 갔다가 다시 돌아와야 테스트가 통과한다.

=== `pump` 의 몸체

```rust
async fn pump<R, W>(mut r: R, mut w: W, idle: Duration, cap: u64) -> std::io::Result<u64>
where R: AsyncRead + Unpin, W: AsyncWrite + Unpin,
{
    let mut buf = vec![0u8; 16 * 1024];
    let mut total = 0u64;
    loop {
        let n = match timeout(idle, r.read(&mut buf)).await { ... };
        if n == 0 { w.shutdown().await?; return Ok(total); }
        total += n as u64;
        if total > cap { return Err(std::io::Error::other("byte cap exceeded")); }
        w.write_all(&buf[..n]).await?;
    }
}
```

몇 가지 설계 결정을 짚어 보자.

/ 제네릭: `R: AsyncRead`, `W: AsyncWrite` 로 받았기 때문에 이 함수는 TCP뿐 아니라 TLS 스트림(76장), 유닉스 도메인 소켓, 메모리 파이프(`tokio::io::duplex`)에도 그대로 쓸 수 있다. 테스트에서 소켓 없이 `duplex` 로 시험하는 것도 가능하다.
/ 16KiB 버퍼: 너무 작으면 시스템 콜이 많아지고, 너무 크면 연결 수만큼 메모리가 곱해진다. 16KiB는 TLS 레코드 최대 크기와 같아 무난한 값이다. 82장에서 버퍼 크기별 처리량을 직접 측정한다.
/ 유휴 타임아웃의 위치: `timeout` 이 _각 read_ 를 감싼다. 데이터가 오면 다음 read에서 타이머가 새로 시작되므로, "마지막 데이터 이후 N초"라는 의미가 된다. 연결 전체를 `timeout` 으로 감싸면 "총 지속 시간 상한"이 되는데, 이것은 다른 정책이다(대용량 다운로드가 끊긴다).
/ 한쪽 방향만의 유휴: 엄밀히 말하면 이 구현은 _각 방향_ 이 따로 유휴 판정을 한다. 클라이언트가 아무것도 보내지 않고 서버 응답만 길게 스트리밍하는 경우(예: 로그 tail), 위쪽 방향이 30초 뒤 타임아웃을 내서 연결이 끊긴다. 실무에서는 두 방향이 공유하는 "마지막 활동 시각"을 `AtomicU64` 로 두고 별도 타이머로 검사하는 방식을 쓴다. 연습문제 1에서 다룬다.
/ 바이트 상한 검사 순서: 상한을 넘는 청크는 _쓰기 전에_ 버린다. 테스트 `byte_cap_enforced` 는 5000바이트를 보내고 1000바이트 이하만 돌아오는지 확인한다.
/ `write_all`: `write` 는 일부만 쓰고 돌아올 수 있다. 부분 쓰기를 처리하지 않는 것은 네트워크 코드의 고전적인 버그다. `write_all` 은 다 쓸 때까지 반복한다.

=== 역압(backpressure)은 공짜로 따라온다

업스트림이 느려서 프록시→업스트림 소켓의 송신 버퍼가 차면 `write_all` 이 `Pending` 이 된다. 그동안 이 `pump` 는 다음 `read` 를 하지 않으므로, 클라이언트→프록시 소켓의 수신 버퍼가 차고, TCP 수신 윈도가 0이 되어 클라이언트의 송신이 멈춘다. 프록시가 중간에서 데이터를 무한히 쌓아 두는 일이 없다. 이 성질이 `read → write_all` 을 _순서대로_ 하는 단순한 루프의 가장 큰 장점이다. 읽은 데이터를 채널에 넣고 다른 태스크가 쓰게 하는 구조로 바꾸면, 채널 크기를 제한하지 않는 한 이 역압이 깨진다.

== 구조화 로그

```rust
eprintln!("event=close peer={peer} upstream={who} up={up} down={down} ms={}", ...);
eprintln!("event=reject peer={peer} reason=max_conn");
```

`key=value` 형식(logfmt)은 사람도 읽을 수 있고 기계도 파싱할 수 있다. 연결마다 출발지, 선택된 업스트림, 방향별 바이트 수, 지속 시간을 남긴다. 이 다섯 개 필드만으로도 다음 질문에 답할 수 있다.

- 특정 출발지가 평소보다 훨씬 많은 바이트를 _내려받았는가_ (유출 의심)?
- 지속 시간이 0에 가깝고 바이트도 0인 연결이 한 출발지에서 대량으로 오는가 (스캔)?
- 특정 업스트림으로 간 연결만 `event=error` 가 많은가 (장애 업스트림)?

80장의 IDS와 8부의 AI 기반 이상 탐지가 바로 이런 로그를 입력으로 쓴다. 실서비스에서는 `tracing` 크레이트로 바꿔 JSON 출력, 스팬(span), 분산 추적 ID를 붙이는 것이 일반적이다.

#fig("/figures/p10/ch72-limits.svg", [연결 하나가 거치는 다섯 개의 상한과 각각이 막는 공격])

== 테스트로 검증하는 네트워크 코드

네트워크 코드의 테스트가 어렵다고 느끼는 이유는 대개 "진짜 서버"에 의존하기 때문이다. 이 장의 테스트는 다섯 개이며, 모두 같은 패턴을 쓴다.

+ `TcpListener::bind("127.0.0.1:0")` 으로 _운영체제가 고른 빈 포트_ 에 리슨한다. 포트 번호를 하드코딩하지 않으므로 테스트를 병렬로 돌려도 충돌이 없다.
+ `local_addr()` 로 실제 포트를 알아내 상대방에게 알려 준다.
+ 상대방(에코 서버, 가짜 업스트림)은 같은 프로세스 안의 태스크로 띄운다.
+ 기다림이 있는 단언에는 반드시 `timeout` 을 씌워, 버그가 있어도 테스트가 영원히 멈추지 않게 한다.

=== 가짜 업스트림 `echo_server(tag)`

```rust
async fn echo_server(tag: &'static [u8]) -> String {
    let l = TcpListener::bind("127.0.0.1:0").await.unwrap();
    ...
    s.write_all(tag).await.unwrap();       // 먼저 자기 이름을 보낸다
    tokio::io::copy(&mut r, &mut w).await;  // 나머지는 에코
}
```

접속하면 먼저 태그(`"A"`, `"B"`)를 보내고 이후는 에코한다. 태그 덕분에 클라이언트는 _어느 업스트림에 붙었는지_ 알 수 있다. 라운드로빈 테스트의 핵심 장치다.

=== 각 테스트가 확인하는 것

#table(
  columns: (auto, 1fr),
  [테스트], [확인하는 성질],
  [`relays_bytes_both_ways`], [양방향 중계, half-close 후 EOF 전달],
  [`round_robin_and_failover`], [A → (죽은 서버 건너뛰고) B → B 순서],
  [`idle_connection_is_closed`], [100ms 유휴 후 프록시가 연결을 끊음],
  [`byte_cap_enforced`], [상한 1000바이트를 넘는 데이터는 전달되지 않음],
  [`connection_limit_rejects_extra`], [`max_conn=1` 에서 두 번째 연결이 즉시 닫힘],
)

`round_robin_and_failover` 의 "죽은 서버"는 재미있는 기법으로 만든다. 리스너를 바인드해서 주소만 얻고 _곧바로 드롭_ 한다. 그 포트에는 아무도 리슨하지 않으므로 connect가 RST로 즉시 거절된다. 이론적으로는 그 사이 다른 프로세스가 같은 포트를 가져갈 수 있지만, 임시 포트 범위가 넓어 테스트에서는 문제가 되지 않는다.

`connection_limit_rejects_extra` 에서는 순서에 신경 써야 한다. 첫 연결이 accept되고 permit을 얻기 _전에_ 두 번째 연결을 만들면 경합이 생긴다. 그래서 첫 연결로 바이트 하나를 왕복시켜 "프록시가 이 연결을 확실히 처리 중"인 상태를 만든 뒤 두 번째 연결을 시도한다. 비동기 테스트에서 `sleep` 으로 순서를 맞추는 대신 _관찰 가능한 사건_ 으로 동기화하는 것이 안정적인 테스트의 비결이다.

```sh
$ cargo test -p tnproxy
running 5 tests
test tests::relays_bytes_both_ways ... ok
test tests::round_robin_and_failover ... ok
test tests::byte_cap_enforced ... ok
test tests::connection_limit_rejects_extra ... ok
test tests::idle_connection_is_closed ... ok
test result: ok. 5 passed; 0 failed; finished in 0.10s
```

== 직접 돌려 보기

로컬에서 간단한 HTTP 서버 두 개를 띄우고 프록시를 거쳐 접속해 보자.

```sh
$ python3 -m http.server 9001 --bind 127.0.0.1 &
$ python3 -m http.server 9002 --bind 127.0.0.1 &
$ cargo run -p tnproxy -- 127.0.0.1:8080 127.0.0.1:9001,127.0.0.1:9002
$ for i in 1 2 3 4; do curl -s -o /dev/null http://127.0.0.1:8080/; done
event=close peer=127.0.0.1:53122 upstream=127.0.0.1:9001 up=78 down=1043 ms=3
event=close peer=127.0.0.1:53123 upstream=127.0.0.1:9002 up=78 down=1043 ms=2
...
```

한 서버를 `kill` 하고 다시 curl을 보내면, 죽은 쪽 차례에도 다른 서버로 우회되는 것을 볼 수 있다. 이때 tcpdump로 루프백을 보면(`sudo tcpdump -i lo0 -nn port 9001`) 죽은 포트로 SYN이 가고 RST가 돌아오는 장면이 찍힌다.

=== 무엇이 L4 프록시로는 안 되는가

L4 프록시는 HTTP 요청을 이해하지 못하므로 다음은 할 수 없다.

- URL 경로·Host 헤더 기반 라우팅 (TLS라면 SNI까지는 가능 — 76장)
- HTTP keep-alive 연결 안의 _요청 단위_ 분산 (연결 단위로만 분산된다)
- 응답 캐싱, 헤더 추가(`X-Forwarded-For`)

마지막 항목 때문에 생기는 실무 문제가 있다. 업스트림이 보는 출발지 주소는 모두 _프록시 주소_ 가 된다. 원래 클라이언트 주소를 업스트림에 전달하려면 HAProxy가 정의한 PROXY 프로토콜(연결 시작에 `PROXY TCP4 198.51.100.7 10.0.0.1 53122 443\r\n` 한 줄을 붙이는 방식)을 쓰거나, 리눅스의 `IP_TRANSPARENT` 로 출발지를 위장하는 투명 프록시를 구성한다. 연습문제 4에서 PROXY v1 헤더를 붙여 본다.

#practice("금융권 대외계 중계 서버")[
  국내 금융권의 대외계(대외 기관과 전문을 주고받는 구간)에는 오래전부터 "중계 서버"가 있다. 내부 업무 서버는 외부 기관에 직접 연결하지 않고, DMZ의 중계 서버만 외부와 연결한다. 구조는 이 장의 `tnproxy` 와 거의 같다. 다른 점은 (1) 업스트림이 기관별로 고정되어 있고, (2) 회선 이중화를 위해 주·부 업스트림을 두며 주 회선 장애 시에만 부 회선으로 넘어가는 _active-standby_ 방식을 쓰고, (3) 전문 단위의 송수신 로그를 법정 보존 기간 동안 남긴다는 점이다. 라운드로빈 대신 "항상 0번부터 시도"하도록 `start` 를 0으로 고정하면 active-standby가 된다. 장애 전환 시간이 connect_timeout에 좌우되므로, 실무에서는 능동 헬스 체크로 장애를 미리 감지해 둔다.
]

#security("프록시는 공격 표면이다")[
  오픈 프록시는 스팸·스캔·공격의 발판이 된다. 운영 환경에서는 다음을 지킨다.
  + 리슨 주소를 내부망 인터페이스로 한정한다. `0.0.0.0` 바인드는 마지막 수단이다.
  + 업스트림을 고정 허용 목록으로 제한한다. 클라이언트가 목적지를 고를 수 있는 프록시(SOCKS, HTTP CONNECT)라면 내부망 대역(10/8, 169.254.169.254 같은 클라우드 메타데이터 주소)으로의 접근을 반드시 막는다. SSRF의 고전적 경로다.
  + 연결당 유휴 타임아웃과 바이트 상한, 출발지별 동시 연결 상한을 둔다. 이 장의 구현은 _전체_ 연결 수만 제한하므로, 공격자 한 명이 1024 슬롯을 다 차지할 수 있다. 출발지 IP별 카운터(`HashMap<IpAddr, usize>`)를 더하라.
  + 출발지·바이트 수·지속시간을 구조화 로그로 남겨 SIEM에 보낸다. 로그가 없는 프록시는 사고 후 아무것도 설명하지 못한다.
  + 프록시 프로세스는 권한 없는 사용자로 돌리고, 1024 미만 포트가 필요하면 `CAP_NET_BIND_SERVICE` 만 준다.
]

#note("확장 과제")[
  `pump` 에서 읽은 바이트를 엿보면 L7 프록시가 된다. 첫 줄이 `GET ` 으로 시작하면 HTTP로 보고 Host 헤더로 라우팅하는 식이다. 76장에서는 이 구조 위에 TLS 종단(rustls)과 SNI 기반 라우팅을 얹고, 77장에서는 같은 일을 UDP 위의 QUIC로 해 본다.
]

== 요약

- tokio 프록시의 뼈대는 _막히지 않는 accept 루프 + 연결당 태스크 + 양방향 복사_ 다. 런타임은 epoll/kqueue로 소켓 준비 상태를 감시하고, 준비된 태스크만 워커 스레드에서 poll 한다.
- 양방향 복사는 두 `pump` 를 `try_join!` 으로 묶어 구현한다. 한쪽 EOF는 반대쪽 `shutdown` 으로 전달해 half-close를 보존하고, 한쪽 에러는 연결 전체를 끝낸다.
- `read → write_all` 순차 루프는 TCP 윈도를 통해 역압을 자연스럽게 전달한다.
- 동시 연결 제한(즉시 거절), 연결 타임아웃, 유휴 타임아웃, 바이트 상한은 기능이 아니라 _생존 조건_ 이다.
- 업스트림 목록과 라운드로빈, 연결 실패 시 다음 후보로 넘어가는 수동적 장애 우회만으로도 단일 장애점을 없앨 수 있다.
- 네트워크 코드도 임시 포트(`:0`)와 인-프로세스 가짜 서버, `timeout` 으로 감싼 단언으로 빠르고 결정적으로 단위 테스트할 수 있다.

#exercises(
  [두 방향이 공유하는 "마지막 활동 시각"을 `Arc<AtomicU64>` 로 두고, 1초 주기 타이머로 검사해 _양방향 모두_ 30초 동안 조용할 때만 끊도록 `relay` 를 수정하라. 서버만 스트리밍하는 경우 연결이 유지되는지 테스트로 확인하라.],
  [업스트림별 연속 실패 횟수를 세어 3회 연속 실패한 업스트림을 30초 동안 후보에서 제외하는 서킷 브레이커를 구현하라.],
  [출발지 IP별 동시 연결 상한(예: 32)을 추가하라. `HashMap` 을 `Mutex` 로 감쌀 때 잠금을 `await` 너머로 들고 있지 않도록 주의하라.],
  [업스트림에 연결한 직후 PROXY 프로토콜 v1 헤더(`PROXY TCP4 <src> <dst> <sport> <dport>\r\n`)를 먼저 보내는 옵션을 추가하고, 가짜 업스트림에서 이를 파싱하는 테스트를 작성하라.],
  [연결 거부 시 클라이언트가 RST와 FIN 중 무엇을 받는지 tcpdump로 확인하라. 클라이언트가 거부 전에 데이터를 보낸 경우와 보내지 않은 경우를 비교하고, 차이의 원인을 커널 동작으로 설명하라.],
  [`tokio::io::copy_bidirectional` 로 되돌린 판과 `pump` 판의 처리량을 82장의 측정 도구로 비교하라. 버퍼 크기(4KiB, 16KiB, 64KiB)를 바꾸며 결과를 표로 정리하라.],
)
