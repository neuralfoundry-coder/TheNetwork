#import "/style/theme.typ": *

= std::net과 블로킹 소켓

#intro[
  - 운영체제 소켓 API(BSD 소켓)와 Rust `std::net` 타입의 대응 관계
  - 블로킹 I/O의 의미: 스레드가 "어디서, 왜" 잠드는가
  - 외부 크레이트 없이 만드는 고정 크기 스레드 풀과 라인 프로토콜 서버
  - 읽기·쓰기·연결 타임아웃, 줄 길이 상한 — 느린 클라이언트와 메모리 고갈 방어
  - UDP 소켓으로 만드는 핑/퐁과 RTT 측정, 손실 처리
  - 테스트 가능한 네트워크 코드를 쓰는 습관: 임시 포트, 루프백, 결정적 종료
]

72장에서는 tokio로 비동기 TCP 프록시를 먼저 만들었다. 결과물은 짧고 강력했지만, `accept().await` 한 줄 아래에서 무엇이 일어나는지는 런타임이 감춰 버렸다. 이 장에서는 한 걸음 물러나 표준 라이브러리만으로 서버를 짓는다. `std::net` 은 운영체제의 소켓 시스템 호출을 거의 그대로 감싼 얇은 계층이다. `TcpListener::bind` 는 `socket()`·`bind()`·`listen()` 을, `accept` 는 `accept()` 를, `Read::read` 는 `recv()` 를 부른다. 이 대응을 몸으로 익혀 두면 이후 장에서 만나는 tokio, quinn, socket2, eBPF 코드가 모두 같은 그림 위에 놓인다.

블로킹 모델은 낡은 방식이 아니다. 사내 관리 도구, 장비 설정 에이전트, 배치 전송기, 테스트용 가짜 서버처럼 동시 연결이 수십 개 수준인 프로그램은 오히려 블로킹 코드가 더 짧고, 디버거로 따라가기 쉽고, 스택 트레이스가 읽기 쉽다. 중요한 것은 블로킹이 만드는 위험(스레드 고갈, 무한 대기)을 정확히 알고 상한을 거는 일이다. 이 장의 예제 `ch73-blocking` 은 바로 그 상한들을 하나씩 코드로 보여 준다.

== 소켓 API와 std::net의 대응

=== BSD 소켓의 생애

1983년 4.2BSD에 들어간 소켓 API는 40년이 넘도록 거의 바뀌지 않았다. 리눅스, macOS, 윈도(Winsock)가 모두 같은 함수 이름과 의미를 따른다. 서버와 클라이언트가 호출하는 순서를 그림으로 보면 블로킹 지점이 어디인지 한눈에 들어온다.

#fig("/figures/p10/ch73-syscalls.svg", [TCP 서버·클라이언트의 시스템 호출 순서와 블로킹 지점])

서버는 `socket()` 으로 파일 기술자(fd)를 얻고, `bind()` 로 주소·포트를 붙이고, `listen()` 으로 커널에 "이 소켓으로 들어오는 연결을 받아 두라"고 알린다. 이때 커널은 두 개의 큐를 만든다. 3방향 핸드셰이크가 진행 중인 연결을 담는 SYN 큐와, 핸드셰이크가 끝나 애플리케이션이 꺼내 가기를 기다리는 accept 큐다. `accept()` 는 accept 큐에서 연결 하나를 꺼내 새 fd를 돌려주는데, 큐가 비어 있으면 호출한 스레드를 잠재운다. 이것이 첫 번째 블로킹 지점이다.

클라이언트의 `connect()` 는 SYN을 보내고 SYN/ACK를 받을 때까지 잠든다. 상대 호스트가 살아 있지만 포트가 닫혀 있으면 RST가 돌아와 즉시 `ConnectionRefused` 로 끝나고, 방화벽이 패킷을 조용히 버리면 SYN 재전송이 운영체제 기본값(리눅스 약 127초, macOS 약 75초)만큼 반복된 뒤에야 실패한다. 두 번째 블로킹 지점이자, 타임아웃을 반드시 걸어야 하는 이유다.

연결이 맺어진 뒤 `read()` 는 수신 버퍼에 데이터가 하나도 없으면 잠든다. 1바이트라도 있으면 그만큼만 돌려준다. 상대가 FIN을 보내면 0을 돌려준다. `write()` 는 송신 버퍼에 공간이 있으면 즉시 복사하고 돌아오며, 버퍼가 가득 차면(상대가 읽지 않아 수신 윈도가 0이면) 잠든다. 초보자가 가장 자주 하는 착각은 "`write()` 가 돌아왔으니 상대가 받았다"는 생각이다. `write()` 의 성공은 내 커널 버퍼에 들어갔다는 뜻일 뿐이다.

=== 타입 대응표

#table(
  columns: (auto, auto, 1fr),
  [std::net / std::io], [시스템 호출], [비고],
  [`TcpListener::bind(addr)`], [`socket`, `setsockopt(SO_REUSEADDR)`, `bind`, `listen(128)`], [유닉스에서 SO_REUSEADDR 자동 설정, 백로그 128 고정],
  [`listener.accept()`], [`accept4(SOCK_CLOEXEC)`], [`(TcpStream, SocketAddr)` 반환],
  [`listener.incoming()`], [`accept` 반복], [끝나지 않는 반복자],
  [`TcpStream::connect(addr)`], [`socket`, `connect`], [여러 주소면 차례로 시도],
  [`TcpStream::connect_timeout`], [논블로킹 `connect` + `poll`], [주소 하나만 받음],
  [`stream.read(&mut buf)`], [`recv`], [0 = EOF],
  [`stream.write(&buf)`], [`send`], [부분 쓰기 가능 → `write_all`],
  [`set_read_timeout`], [`setsockopt(SO_RCVTIMEO)`], [만료 시 `WouldBlock`/`TimedOut`],
  [`set_nodelay(true)`], [`setsockopt(TCP_NODELAY)`], [Nagle 끄기],
  [`try_clone()`], [`dup`/`fcntl(F_DUPFD_CLOEXEC)`], [같은 소켓의 두 번째 핸들],
  [`shutdown(Write)`], [`shutdown(SHUT_WR)`], [FIN만 보내고 읽기는 계속],
  [`UdpSocket::bind`], [`socket(SOCK_DGRAM)`, `bind`], [연결 없는 소켓],
  [`UdpSocket::connect`], [`connect`], [기본 목적지 지정 + 다른 출발지 필터],
)

표에서 눈여겨볼 것이 몇 가지 있다. 첫째, `std` 는 백로그 크기를 바꾸는 방법을 주지 않는다. 대량 연결을 받는 서버라면 82장에서 다룰 `socket2` 로 직접 `listen(n)` 을 불러야 한다. 둘째, `connect_timeout` 은 `SocketAddr` 하나만 받는다. 호스트 이름을 넘기려면 먼저 `ToSocketAddrs` 로 해석해 주소 목록을 얻고 하나씩 시도해야 한다. 이 해석 단계(`getaddrinfo`)는 그 자체로 블로킹이며 타임아웃을 걸 방법이 없다. 75장에서 직접 리졸버를 만드는 동기 중 하나다. 셋째, 모든 소켓은 `CLOEXEC` 로 열린다. 자식 프로세스를 띄워도 소켓이 새어 나가지 않는다.

=== 블로킹이 "나쁜" 경우와 "좋은" 경우

블로킹 호출은 스레드 하나를 붙잡는다. 스레드는 기본 스택 2MiB(리눅스 기준 가상 메모리, 실제로는 사용한 만큼만 물리 메모리)와 커널 자료구조를 먹고, 수천 개를 넘으면 문맥 교환 비용과 스케줄러 부담이 커진다. 연결 하나당 스레드 하나를 쓰는 모델이 C10K 문제로 비판받은 이유다.

그러나 같은 모델은 다음 장점이 있다.

- 코드가 위에서 아래로 읽힌다. 상태 기계를 손으로 쪼갤 필요가 없다.
- 디버거와 프로파일러가 그대로 동작한다. 스택 트레이스가 실제 호출 경로다.
- `Send`/`'static` 경계, `Pin`, 취소 안전성 같은 비동기 고유의 개념이 필요 없다.
- CPU를 많이 쓰는 작업(압축, 암호화)이 섞여도 런타임을 굶기지 않는다.

실무 기준을 하나 제시하면, 동시 연결이 수백 개 이하이고 연결 수명이 짧다면 스레드 풀 + 블로킹이 충분하다. 수천 개 이상이거나 연결이 오래 유지되면서 대부분 놀고 있다면(채팅, 푸시, 프록시) 비동기를 쓴다.

== 예제 구조

`code/crates/ch73-blocking` 은 의존성이 하나도 없는 라이브러리 크레이트다. `Cargo.toml` 의 `[dependencies]` 가 비어 있다. 구성은 네 부분이다.

#table(
  columns: (auto, 1fr),
  [부분], [역할],
  [1. `ThreadPool`], [고정 개수 워커 스레드와 작업 채널],
  [2. `respond` / `handle_client` / `serve`], [`PING`, `ECHO`, `QUIT` 를 처리하는 줄 단위 TCP 서버],
  [3. `connect_with_timeout`], [연결 타임아웃 래퍼],
  [4. `udp_echo_once` / `udp_ping`], [UDP 에코와 RTT 측정],
)

테스트는 여섯 개다. 프로토콜 파싱, 왕복, 16개 동시 클라이언트, 긴 줄 거부, UDP 핑, UDP 무응답 타임아웃을 검증한다. 모두 `127.0.0.1:0` 에 바인드하므로 포트 충돌이 없고, 인터넷이나 관리자 권한이 필요 없다.

```sh
$ cd code
$ cargo test -p ch73-blocking
running 6 tests
test tests::protocol_commands ... ok
test tests::udp_ping_pong ... ok
test tests::line_server_round_trip ... ok
test tests::rejects_overlong_line ... ok
test tests::many_concurrent_clients ... ok
test tests::udp_timeout_when_no_reply ... ok
```

== 스레드 풀 만들기

#fig("/figures/p10/ch73-threadpool.svg", [메인 스레드가 연결을 받아 작업 큐에 넣고, 고정된 워커들이 꺼내 처리한다])

연결마다 `thread::spawn` 을 부르면 가장 간단하지만, 공격자가 연결을 1만 개 열면 스레드도 1만 개가 생긴다. 고정 크기 풀은 동시 처리량의 상한을 코드로 못 박는다. 상한을 넘는 연결은 큐에서 기다리거나(이 예제), 즉시 거절된다(72장의 세마포어 방식).

=== 채널과 공유 수신자

```rust
type Job = Box<dyn FnOnce() + Send + 'static>;

pub struct ThreadPool {
    workers: Vec<JoinHandle<()>>,
    tx: Option<Sender<Job>>,
}
```

작업은 "한 번 호출되고 사라지는 클로저"다. 크기가 제각각이므로 `Box<dyn FnOnce()>` 로 힙에 담는다. 다른 스레드로 보내야 하므로 `Send`, 풀이 언제 끝날지 모르는 스레드에서 실행되므로 `'static` 이어야 한다. 이 두 경계 덕분에 지역 변수의 참조를 실수로 넘기는 코드는 컴파일되지 않는다. C나 Go라면 런타임 경쟁 상태로 나타날 버그가 Rust에서는 타입 오류가 된다.

`std::sync::mpsc` 채널은 이름 그대로 다중 생산자·단일 소비자다. 워커 여러 개가 하나의 `Receiver` 를 나눠 가지려면 `Arc<Mutex<Receiver<Job>>>` 로 감싸야 한다.

```rust
.spawn(move || loop {
    // 잠금은 recv 동안만 잡고, 작업 실행 전에 놓는다.
    let job = rx.lock().unwrap().recv();
    match job {
        Ok(job) => job(),
        Err(_) => break, // 송신측이 닫힘 → 종료
    }
})
```

여기에 Rust 입문자가 자주 빠지는 함정이 하나 있다. `while let Ok(job) = rx.lock().unwrap().recv() { job(); }` 라고 쓰면, `while let` 의 조건식에서 만든 임시값(`MutexGuard`)이 루프 본문이 끝날 때까지 살아 있다. 결국 한 워커가 작업을 실행하는 동안 잠금을 쥐고 있어 나머지 워커가 모두 놀게 된다. 풀이 있지만 실제로는 직렬로 동작하는 것이다. 위 코드처럼 `let job = ...;` 으로 문장을 끊으면 문장 끝에서 가드가 해제된다. 16개 동시 클라이언트 테스트(`many_concurrent_clients`)는 이 문제를 간접적으로 검증한다. 풀 크기는 4인데, 잠금이 작업 동안 유지되면 처리 시간이 크게 늘어난다.

=== 우아한 종료: Drop

```rust
impl Drop for ThreadPool {
    fn drop(&mut self) {
        drop(self.tx.take()); // 채널을 닫아 워커 루프를 끝낸다
        for w in self.workers.drain(..) {
            let _ = w.join();
        }
    }
}
```

송신자를 `Option` 으로 둔 이유가 여기 있다. `take()` 로 꺼내 버리면 모든 `Sender` 가 사라지고, 워커들의 `recv()` 는 큐에 남은 작업을 다 꺼낸 뒤 `Err` 를 돌려준다. 워커는 루프를 빠져나오고, `join()` 이 그것을 기다린다. 이 순서가 바뀌면(먼저 join, 나중에 채널 닫기) 워커가 영원히 `recv()` 에서 잠들어 교착 상태가 된다.

`serve` 함수가 반환될 때 지역 변수 `pool` 이 드롭되므로, "진행 중인 연결 처리가 모두 끝난 뒤 함수가 끝난다"는 성질이 자동으로 생긴다. 테스트가 `h.join()` 으로 서버 스레드를 기다리는 것만으로 모든 클라이언트 처리가 끝났음을 보장받는 이유다.

=== 풀 크기는 어떻게 정하나

#table(
  columns: (auto, 1fr),
  [작업 성격], [경험칙],
  [CPU 위주(압축, 서명)], [코어 수(`std::thread::available_parallelism()`)],
  [I/O 대기 위주(DB, 원격 API 호출)], [코어 수 × (1 + 대기시간/처리시간)],
  [사람이 붙는 대화형 연결], [최대 동시 사용자 수 + 여유분, 그리고 유휴 타임아웃],
)

I/O 대기 위주 작업에서 스레드를 늘리면 처리량이 오르지만, 그만큼 하위 시스템(DB 연결 풀 등)에 동시 부하가 커진다. 풀 크기는 성능 손잡이이자 동시에 "뒤쪽 시스템을 보호하는 차단기"다.

== 줄 단위 프로토콜 서버

=== 프로토콜 정의

SMTP, POP3, Redis RESP, memcached 텍스트 프로토콜처럼 CRLF로 끝나는 줄을 주고받는 프로토콜은 지금도 흔하다. `telnet` 이나 `nc` 로 손으로 시험할 수 있다는 장점 때문이다. 예제의 프로토콜은 세 명령뿐이다.

#table(
  columns: (auto, auto, 1fr),
  [요청], [응답], [동작],
  [`PING`], [`PONG`], [생존 확인],
  [`ECHO <text>`], [`<text>`], [인자를 그대로 돌려줌],
  [`QUIT`], [`BYE`], [서버가 연결을 닫음],
  [그 밖], [`ERR unknown command: X`], [오류 보고 후 계속],
)

```rust
pub fn respond(line: &str) -> Option<String> {
    let line = line.trim_end_matches(['\r', '\n']);
    let (cmd, rest) = line.split_once(' ').unwrap_or((line, ""));
    match cmd.to_ascii_uppercase().as_str() {
        "PING" => Some("PONG".into()),
        "ECHO" => Some(rest.to_string()),
        "QUIT" => None,
        _ => Some(format!("ERR unknown command: {cmd}")),
    }
}
```

`respond` 는 소켓을 모르는 순수 함수다. 입력 문자열 하나를 받아 응답을 돌려줄 뿐이므로 네트워크 없이 단위 테스트할 수 있다(`protocol_commands`). 프로토콜 해석과 입출력을 분리하는 것은 이 책의 모든 예제에 반복되는 원칙이다. 78장의 BGP FSM, 80장의 IDS 탐지기도 같은 방식으로 나뉜다. `None` 은 "연결을 끊으라"는 신호다. 반환형으로 제어 흐름을 표현하면 호출자가 그 경우를 빠뜨릴 수 없다.

`trim_end_matches(['\r', '\n'])` 는 `\n` 만 보내는 유닉스 클라이언트와 `\r\n` 을 보내는 텔넷·윈도 클라이언트를 모두 받아 준다. 명령어는 대소문자를 무시하지만 인자는 그대로 둔다.

=== 연결 처리: 타임아웃부터

```rust
pub fn handle_client(stream: TcpStream) -> io::Result<()> {
    stream.set_read_timeout(Some(IO_TIMEOUT))?;
    stream.set_write_timeout(Some(IO_TIMEOUT))?;
    stream.set_nodelay(true)?;
    let mut writer = stream.try_clone()?;
    let mut reader = BufReader::new(stream);
```

연결을 받자마자 하는 첫 일이 타임아웃 설정이다. 이 세 줄이 없으면 접속만 하고 아무것도 보내지 않는 클라이언트 4개로 풀 크기 4인 서버가 영원히 멈춘다. 이것이 2009년 발표된 Slowloris 공격의 본질이다. 공격자는 대역폭이 거의 필요 없다. HTTP 헤더를 몇 초에 한 바이트씩 보내면서 연결을 붙잡고 있기만 하면 된다.

`SO_RCVTIMEO` 는 `read()` 호출 "한 번"의 대기 상한이라는 점에 주의하자. 공격자가 9초마다 1바이트씩 보내면 10초 타임아웃은 매번 리셋된다. 따라서 진짜 방어에는 (1) 호출당 타임아웃, (2) 요청 전체를 받는 데 걸리는 총 시간 상한, (3) 연결 총 수명 상한이 함께 필요하다. 예제는 (1)만 구현하고, (2)·(3)은 연습문제로 남겼다.

`try_clone()` 은 같은 소켓을 가리키는 두 번째 핸들을 만든다. 하나는 `BufReader` 에 넘겨 읽기 전용으로, 다른 하나는 쓰기 전용으로 쓴다. 두 핸들은 같은 커널 소켓을 공유하므로 타임아웃 설정도 공유된다. 비동기 세계의 `into_split()` 과 같은 역할이다.

`set_nodelay(true)` 는 Nagle 알고리즘을 끈다. Nagle은 작은 세그먼트를 모아 보내려고, 앞서 보낸 데이터의 ACK가 오기 전에는 새 작은 쓰기를 붙잡아 둔다. 수신 측의 지연 ACK(최대 40\~200ms)와 맞물리면 한 줄짜리 응답이 수십 밀리초씩 늦어진다. 대화형 프로토콜이라면 끄는 것이 정답에 가깝다. 다만 끄면 작은 `write` 마다 패킷이 하나씩 나가므로, 응답을 여러 번 나눠 쓰지 말고 한 번에 쓰는 습관이 필요하다. 예제는 `reply` 와 `"\n"` 을 두 번 쓰는데, 82장에서 이런 패턴이 성능에 어떤 영향을 주는지 측정한다.

=== 줄 길이 상한: take()

```rust
let n = (&mut reader).take(MAX_LINE as u64 + 1).read_line(&mut line)?;
if n == 0 {
    return Ok(()); // EOF: 상대가 FIN을 보냄
}
if n > MAX_LINE {
    writer.write_all(b"ERR line too long\n")?;
    return Ok(());
}
```

`BufRead::read_line` 은 줄바꿈이 나올 때까지 계속 읽어 `String` 을 늘린다. 공격자가 줄바꿈 없이 1GB를 보내면 서버 메모리가 1GB 늘어난다. 스레드 4개면 4GB다. `Read::take(n)` 은 원래 리더를 감싸 최대 `n` 바이트만 읽게 하는 어댑터다. `MAX_LINE + 1` 로 제한한 뒤 실제로 읽은 양이 `MAX_LINE` 을 넘으면 "줄이 너무 길다"고 판단한다. 딱 `MAX_LINE` 바이트로 제한하면 "정확히 4096바이트 줄"과 "그보다 긴 줄"을 구분할 수 없기 때문에 1바이트를 더 읽는다.

`(&mut reader).take(...)` 라고 쓴 이유는 `take` 가 `self` 를 소비하기 때문이다. 리더의 가변 참조도 `Read` 를 구현하므로 참조에 `take` 를 걸면 원래 `reader` 는 다음 반복에서 다시 쓸 수 있다. 참조를 소비하는 이 관용구는 `std::io` 에서 자주 쓰인다. 이 메서드를 쓰려면 `Read` 트레이트가 범위 안에 있어야 한다(`use std::io::Read`). 빠뜨리면 "`&mut BufReader<TcpStream>` is not an iterator"라는 엉뚱한 오류가 나는데, 컴파일러가 `Iterator::take` 를 대신 찾기 때문이다.

`read_line` 은 UTF-8이 아닌 바이트가 들어오면 `InvalidData` 오류를 낸다. 이진 데이터를 다루는 프로토콜이라면 `read_until(b'\n', &mut Vec<u8>)` 을 쓴다.

=== 응답 쓰기와 EOF

```rust
match respond(&line) {
    Some(reply) => {
        writer.write_all(reply.as_bytes())?;
        writer.write_all(b"\n")?;
    }
    None => {
        writer.write_all(b"BYE\n")?;
        return Ok(());
    }
}
```

`write` 가 아니라 `write_all` 을 쓴다. `write` 는 송신 버퍼 공간만큼만 쓰고 쓴 바이트 수를 돌려주므로, 반환값을 확인하지 않으면 데이터 일부가 조용히 사라진다. `write_all` 은 전부 쓸 때까지 반복하고, 중간에 `Interrupted`(시그널) 오류가 나면 자동으로 재시도한다.

함수가 반환되면 `writer` 와 `reader` 가 드롭되고, 마지막 핸들이 닫힐 때 커널이 FIN을 보낸다. 클라이언트의 `read_to_string` 은 그 FIN을 보고 끝난다. `line_server_round_trip` 테스트는 세 명령을 한 번에 보내고(`PING\nECHO hello\nQUIT\n`) 연결이 닫힐 때까지 모두 읽어 `"PONG\nhello\nBYE\n"` 과 비교한다. TCP는 메시지 경계가 없는 바이트 스트림이므로 세 줄이 한 세그먼트로 갈 수도, 바이트 단위로 쪼개져 갈 수도 있다. `BufReader` 가 이를 줄 단위로 다시 맞춰 준다.

=== accept 루프

```rust
pub fn serve(listener: TcpListener, workers: usize, max_conns: Option<usize>) -> io::Result<()> {
    let pool = ThreadPool::new(workers);
    for (i, conn) in listener.incoming().enumerate() {
        match conn {
            Ok(stream) => pool.execute(move || { /* handle_client */ }),
            Err(e) => eprintln!("accept error: {e}"),
        }
        if max_conns.is_some_and(|m| i + 1 >= m) {
            break;
        }
    }
    Ok(())
}
```

`incoming()` 은 `accept()` 를 무한히 반복하는 반복자다. `accept` 오류는 로그만 남기고 계속한다. 대표적인 오류가 `EMFILE`(프로세스 fd 한도 초과)과 `ECONNABORTED`(큐에 있던 연결이 꺼내기 전에 RST로 끊김)인데, 둘 다 서버 전체를 죽일 이유가 아니다. 다만 `EMFILE` 이 나면 `accept` 가 즉시 다시 실패하므로 루프가 CPU를 100% 쓰며 오류를 토해 낸다. 실서비스라면 짧게 잠들거나, 미리 열어 둔 예비 fd를 닫아 연결 하나를 받고 곧바로 닫는 기법을 쓴다.

`max_conns` 는 테스트를 위한 장치다. 서버를 무한 루프로 두면 테스트가 끝날 때 스레드가 남는다. 정해진 수만큼 받고 반환하게 하면 테스트가 서버의 종료까지 결정적으로 검증할 수 있다. 실서비스에서는 이 자리에 종료 신호(채널, `AtomicBool`)를 확인하는 코드가 들어간다. 블로킹 `accept` 는 신호로 깨울 수 없으므로, 리스너를 논블로킹으로 바꾸고 주기적으로 깨거나, 자기 자신에게 접속해 루프를 한 번 돌리는 "셀프 커넥트" 기법을 쓴다.

== 연결 타임아웃

```rust
pub fn connect_with_timeout(addr: &SocketAddr, t: Duration) -> io::Result<TcpStream> {
    TcpStream::connect_timeout(addr, t)
}
```

한 줄짜리 래퍼지만, 내부에서는 꽤 많은 일이 일어난다. 표준 라이브러리는 소켓을 논블로킹으로 바꾸고 `connect()` 를 호출한다. 당연히 `EINPROGRESS` 가 즉시 돌아온다. 그다음 `poll()` 로 "쓰기 가능" 이벤트를 최대 `t` 만큼 기다리고, 깨어나면 `getsockopt(SO_ERROR)` 로 연결 결과를 확인한 뒤 소켓을 다시 블로킹으로 되돌린다. 블로킹 API 아래에 논블로킹 기법이 숨어 있는 셈이다. 비동기 런타임은 이 기법을 모든 호출로 일반화한 것이다.

#table(
  columns: (auto, auto, 1fr),
  [상황], [관찰되는 오류], [원인],
  [포트 닫힘], [`ConnectionRefused`], [상대가 RST 응답],
  [방화벽 DROP], [`TimedOut`], [SYN 무응답],
  [경로 없음], [`HostUnreachable`/`NetworkUnreachable`], [ICMP 도달 불가 또는 로컬 라우팅 없음],
  [임시 포트 고갈], [`AddrNotAvailable`], [TIME_WAIT 대량 누적],
)

`TimedOut` 과 `ConnectionRefused` 의 차이는 운영에서 중요한 단서다. "거부됨"은 호스트까지는 갔다는 뜻이고, "타임아웃"은 중간 어딘가에서 패킷이 버려졌다는 뜻이다. 장애 대응 시 이 구분만으로 확인 범위가 절반으로 준다.

== UDP: 연결 없는 소켓

=== 데이터그램의 성질

UDP 소켓에는 `accept` 도 스트림도 없다. `send_to` 는 데이터그램 하나를 통째로 보내고, `recv_from` 은 데이터그램 하나를 통째로 받는다. 받는 버퍼가 데이터그램보다 작으면 나머지는 잘려 사라진다(리눅스는 `MSG_TRUNC` 로 알 수 있지만 `std` 는 알려 주지 않는다). 그래서 예제는 이더넷 MTU 크기인 1500바이트 버퍼를 쓴다.

```rust
pub fn udp_echo_once(sock: &UdpSocket) -> io::Result<SocketAddr> {
    let mut buf = [0u8; 1500];
    let (n, from) = sock.recv_from(&mut buf)?;
    sock.send_to(&buf[..n], from)?;
    Ok(from)
}
```

`recv_from` 은 보낸 쪽 주소를 함께 돌려준다. 이 주소는 IP 헤더의 출발지 필드를 그대로 믿은 것이므로 위조될 수 있다. UDP 서버가 받은 요청보다 큰 응답을 그 주소로 보내면, 공격자는 피해자의 주소로 위조한 작은 요청을 보내 큰 응답을 피해자에게 쏟아붓게 만든다. 이것이 DNS·NTP·memcached 증폭 공격이다. 에코는 증폭률이 1이지만, 루프 공격(두 에코 서버가 서로를 출발지로 위조당해 무한히 주고받기)에 이용될 수 있다. 실서비스 UDP 서버는 응답 크기를 요청 이하로 제한하거나, 쿠키·토큰으로 출발지를 검증한다(77장 QUIC의 Retry, 81장 WireGuard의 쿠키).

=== 핑과 RTT

```rust
pub fn udp_ping(sock: &UdpSocket, target: SocketAddr, seq: u32) -> io::Result<Duration> {
    sock.set_read_timeout(Some(Duration::from_millis(500)))?;
    let start = Instant::now();
    sock.send_to(&seq.to_be_bytes(), target)?;
    let mut buf = [0u8; 16];
    loop {
        let (n, from) = sock.recv_from(&mut buf)?;
        if from == target && n == 4 && buf[..4] == seq.to_be_bytes() {
            return Ok(start.elapsed());
        }
    }
}
```

UDP는 손실, 중복, 순서 바뀜이 모두 가능하다. 이 함수는 세 가지에 대비한다.

- 손실: 읽기 타임아웃 500ms. 응답이 없으면 `recv_from` 이 오류로 돌아온다. 유닉스에서는 `WouldBlock`, 윈도에서는 `TimedOut` 이 나오므로 테스트는 둘 다 허용한다(`udp_timeout_when_no_reply`).
- 늦게 온 이전 응답: 시퀀스 번호를 실어 보내고 같은 번호만 받아들인다. 앞선 핑의 응답이 늦게 도착해도 이번 측정을 오염시키지 않는다.
- 엉뚱한 출발지: `from == target` 확인. 같은 포트로 다른 호스트가 보낸 데이터그램을 무시한다.

시간 측정에는 `Instant` 를 쓴다. `SystemTime` 은 NTP 보정으로 앞뒤로 움직일 수 있어 경과 시간 측정에 부적합하다. `Instant` 는 단조 증가 시계(리눅스 `CLOCK_MONOTONIC`, macOS `mach_absolute_time`)를 쓴다.

한 가지 미묘한 버그가 남아 있다. 엉뚱한 데이터그램이 계속 들어오면 루프가 돌 때마다 타임아웃이 리셋되어, 함수 전체로는 500ms보다 오래 걸릴 수 있다. 정확히 하려면 남은 시간을 계산해 매번 `set_read_timeout` 을 다시 걸어야 한다. 연습문제에서 고쳐 보자.

=== UdpSocket::connect

UDP 소켓에도 `connect` 가 있다. 패킷을 보내지는 않고, 커널에 "기본 목적지"를 기록할 뿐이다. 그 효과는 두 가지다. `send`/`recv` 를 주소 없이 쓸 수 있고, 다른 출발지에서 온 데이터그램을 커널이 걸러 준다. 또 상대 포트가 닫혀 있어 ICMP Port Unreachable이 돌아오면 다음 `recv` 가 `ConnectionRefused` 오류를 낸다. 연결하지 않은 소켓은 이 ICMP를 알 방법이 없다. 75장의 DNS 리졸버는 이 성질을 이용해 위조 응답의 일부를 커널 단계에서 거른다.

== 전체 코드

#raw(read("/code/crates/ch73-blocking/src/lib.rs"), lang: "rust", block: true)

== 테스트 읽기

=== 임시 포트와 루프백

모든 테스트는 `127.0.0.1:0` 에 바인드한다. 포트 0은 "커널이 빈 임시 포트를 골라 달라"는 뜻이고, `local_addr()` 로 실제 번호를 얻는다. `cargo test` 는 테스트를 여러 스레드에서 병렬로 돌리므로 고정 포트를 쓰면 테스트끼리 충돌한다. 또 `0.0.0.0` 이 아닌 `127.0.0.1` 에 바인드하므로 테스트 중에도 외부에서 접근할 수 없다. macOS에서 `0.0.0.0` 에 바인드하면 방화벽 허용 창이 뜨기도 한다.

```rust
fn start_server(conns: usize) -> (SocketAddr, JoinHandle<()>) {
    let l = TcpListener::bind("127.0.0.1:0").unwrap();
    let addr = l.local_addr().unwrap();
    let h = thread::spawn(move || serve(l, 4, Some(conns)).unwrap());
    (addr, h)
}
```

바인드를 서버 스레드 안이 아니라 테스트 스레드에서 한 뒤 리스너를 넘긴다. 이렇게 하면 `start_server` 가 반환되는 순간 이미 `listen` 상태이므로, 클라이언트가 너무 일찍 접속해 `ConnectionRefused` 를 받는 경쟁 상태가 없다. `sleep` 으로 "서버가 뜰 때까지 기다리는" 테스트는 느리고 가끔 실패한다. 순서를 구조로 보장하는 편이 낫다.

=== 긴 줄 테스트의 미묘함

`rejects_overlong_line` 은 4106바이트를 보내고 `ERR line too long` 을 기대한다. 서버는 4097바이트만 읽은 뒤 오류를 쓰고 연결을 닫는다. 이때 클라이언트가 보낸 나머지 9바이트가 서버 수신 버퍼에 읽히지 않은 채 남아 있다. TCP 규약상 읽지 않은 데이터가 남은 소켓을 닫으면 커널은 FIN 대신 RST를 보낸다. RST를 받은 클라이언트는 아직 읽지 않은 응답까지 버릴 수 있다. 그래서 테스트는 `write_all` 의 결과를 무시하고(`let _ =`), 응답 한 줄만 읽는다. 루프백에서는 응답이 RST보다 먼저 도착해 읽히지만, 실제 네트워크에서는 클라이언트가 `ERR` 을 못 보고 "connection reset"만 볼 수도 있다. 오류를 알린 뒤 닫는 서버라면 `shutdown(Write)` 후 남은 입력을 잠시 읽어 버리는 "lingering close"를 구현하는 것이 정석이다. nginx의 `lingering_close` 지시어가 바로 이것이다.

== 블로킹에서 비동기로 가는 다리

블로킹 서버를 지금 만든 구조 그대로 키울 수 있는 한계는 어디일까? 풀 크기를 1000으로 올리면 스레드 1000개가 대부분 `read()` 에서 잠든 채 메모리를 차지한다. 그다음 단계는 대개 세 가지 중 하나다.

#table(
  columns: (auto, 1fr, auto),
  [방식], [핵심], [Rust 도구],
  [논블로킹 + 이벤트 루프], [`set_nonblocking(true)` 후 `epoll`/`kqueue` 로 준비된 소켓만 처리], [`mio`, `polling`],
  [비동기 런타임], [이벤트 루프 위에 `Future` 와 태스크 스케줄러], [`tokio`, `smol`],
  [완료 기반 I/O], [커널이 작업을 끝내고 알려 줌], [`io_uring`(리눅스), `tokio-uring`, `monoio`],
)

`std::net` 의 `set_nonblocking(true)` 를 켜면 `read` 는 데이터가 없을 때 잠들지 않고 `WouldBlock` 을 즉시 돌려준다. 이 상태의 소켓 수천 개를 `kqueue` 에 등록하고 "읽을 수 있게 된" 것만 처리하는 것이 tokio의 밑바탕인 mio가 하는 일이다. 72장의 `accept().await` 는 결국 이 장의 `accept()` 를 `WouldBlock` 이 나면 반응기에 등록하고 태스크를 재우는 코드로 바뀐다. 두 장을 나란히 놓고 읽으면 "비동기는 블로킹을 런타임이 대신 기다려 주는 것"이라는 직관이 생긴다.

또 한 가지 다리가 있다. tokio 안에서 블로킹 코드를 불러야 할 때(레거시 라이브러리, 파일 압축 등)는 `tokio::task::spawn_blocking` 으로 별도 스레드 풀에 넘긴다. 이 장에서 만든 스레드 풀과 같은 개념이 런타임에 내장된 것이다.

#practice("장비 관리 에이전트")[
  통신사·금융권 망 관리 시스템에는 각 장비 옆 관리 서버에서 도는 작은 에이전트가 많다. 수집 서버가 하루 몇 번 접속해 명령을 보내고 결과를 받는 식이라 동시 연결은 많아야 수십 개다. 이런 에이전트를 비동기로 짜면 의존성이 늘고 바이너리가 커지며, 장애 시 덤프 분석이 어려워진다. 실제로 한 사업자는 Go로 작성된 에이전트를 Rust `std::net` + 고정 스레드 풀로 다시 써서 바이너리를 정적 링크 1MB대로 줄이고, 장비 OS의 오래된 glibc에서도 돌게 만들었다. 핵심은 이 장의 세 가지 상한, 곧 스레드 수·타임아웃·입력 길이를 설정 파일로 노출한 것이었다. 점검 때 "왜 연결이 끊겼나"는 질문에 로그 한 줄(`read timeout after 10s`)로 답할 수 있게 된 것도 큰 성과였다.
]

#security("블로킹 서버의 자원 고갈 공격")[
  블로킹 서버는 "스레드 수"라는 작고 명확한 자원을 갖는다. 공격자는 이를 노린다.
  - *Slowloris류*: 연결만 열고 천천히 보낸다. 호출당 타임아웃에 더해 요청 전체 시간·연결 수명 상한을 둔다.
  - *큰 입력*: 줄바꿈 없는 대용량 데이터. `take()` 로 버퍼 상한을 건다. 길이 접두사 프로토콜이라면 길이 필드를 먼저 검사한다.
  - *fd 고갈*: `ulimit -n` 이 낮으면 정상 사용자의 연결도 `EMFILE` 로 실패한다. 출발지 IP당 동시 연결 수를 제한한다.
  - *UDP 반사·증폭*: 응답 크기를 요청 이하로, 위조 가능 출발지에 큰 응답을 보내지 않는다.
  - *바인드 주소*: 관리용 서비스는 `127.0.0.1` 또는 관리망 인터페이스에만 바인드한다. `0.0.0.0` 은 의도한 것일 때만.
  어떤 상한이든 "초과 시 무엇을 했는지"를 로그로 남겨야 탐지(80장)와 연결된다.
]

== 요약

- `std::net` 은 BSD 소켓 시스템 호출을 얇게 감싼다. `accept`·`connect`·`read`·`write` 가 블로킹 지점이다.
- 스레드 풀은 동시 처리의 상한이다. `Arc<Mutex<Receiver>>` 에서 잠금 범위를 짧게 유지하고, 종료는 송신자 드롭 → `join` 순서로 한다.
- 모든 연결에는 읽기·쓰기 타임아웃, 모든 입력에는 길이 상한(`take`)을 건다.
- `write` 가 아닌 `write_all`, `SystemTime` 이 아닌 `Instant`, 고정 포트가 아닌 `127.0.0.1:0`.
- UDP는 손실·중복·순서 바뀜·위조를 전제로 시퀀스 번호, 출발지 확인, 타임아웃을 둔다.
- 블로킹 소켓에 논블로킹 모드와 이벤트 통지를 더한 것이 비동기 런타임이다.

#exercises(
  [`handle_client` 에 "연결 총 수명 60초" 상한을 추가하라. 매 읽기 전에 남은 시간을 계산해 `set_read_timeout` 을 다시 거는 방식으로 구현하고, 9초마다 1바이트씩 보내는 테스트 클라이언트로 검증하라.],
  [풀이 가득 찼을 때 큐에 쌓지 않고 즉시 `ERR busy` 를 보내고 닫도록 바꿔라(힌트: `mpsc::sync_channel(0)` 과 `try_send`). 두 방식의 장단점을 비교하라.],
  [`udp_ping` 이 엉뚱한 데이터그램을 받을 때마다 타임아웃이 리셋되는 문제를 고치고, 이를 재현하는 테스트를 작성하라.],
  [`rejects_overlong_line` 상황에서 서버가 lingering close(쓰기 종료 후 1초간 입력 버리기)를 하도록 고치고, `tcpdump -i lo0` 로 RST가 FIN으로 바뀌는지 확인하라.],
  [`incoming()` 루프가 `EMFILE` 을 받을 때의 동작을 `ulimit -n 32` 환경에서 관찰하고, 바쁜 루프를 피하는 대책을 구현하라.],
  [같은 프로토콜을 72장 방식(tokio)으로 다시 작성하고, 동시 클라이언트 2000개에서 두 구현의 메모리 사용량(`ps -o rss`)을 비교하라.],
)
