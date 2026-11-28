#import "/style/theme.typ": *

= 네트워크 성능 측정과 튜닝

#intro[
  - "빠르다"를 숫자로 말하는 법: 처리량, 지연 분포, 꼬리 지연, 자원 효율
  - 측정 방법론의 함정: 워밍업, 평균의 거짓말, 조정된 누락(coordinated omission), 노이즈
  - 로그 버킷 히스토그램을 직접 구현해 백분위를 정확히 구하기
  - `socket2` 로 소켓 버퍼·Nagle 설정, 대역폭-지연 곱(BDP)으로 버퍼 크기 정하기
  - 루프백 벤치마크 `tnbench` 실측 결과와 그 해석 — 그리고 해석의 한계
  - 프로파일링(perf, flamegraph, DTrace), 시스템 콜 배치(writev, sendmmsg, GSO/GRO), io_uring
  - tokio 런타임 튜닝과 thread-per-core 설계
]

== 무엇을 측정하는가

지난 열 개 장에서 프록시, 리졸버, TLS 종단, QUIC, BGP, IDS를 만들었다. 모두 "동작한다"는 것은 테스트로 확인했지만 "충분히 빠르다"는 확인하지 않았다. 성능은 기능과 달리 참/거짓이 아니라 분포이고, 환경에 따라 달라지며, 잘못 재면 정반대 결론에 이른다. 이 장은 튜닝 기법보다 _측정 방법_ 에 더 많은 지면을 쓴다. 잘못된 측정 위에서 한 튜닝은 시간 낭비이거나, 더 나쁘게는 실제 성능을 떨어뜨린다.

네트워크 소프트웨어의 성능 지표는 크게 네 가지다.

#table(
  columns: (auto, 1fr, 1fr),
  [지표], [정의], [주의점],
  [처리량(throughput)], [단위 시간당 바이트(Gbit/s) 또는 요청(req/s)], [얼마나 많이 보다 "어떤 지연 조건에서" 가 중요],
  [지연(latency)], [요청 하나의 왕복 시간], [평균이 아니라 분포(p50, p99, p99.9, max)],
  [동시성(concurrency)], [동시에 유지 가능한 연결·요청 수], [메모리·FD 한계와 함께 본다],
  [효율(efficiency)], [코어당 처리량, 요청당 CPU 시간, 바이트당 메모리], [클라우드 비용과 직결],
)

이 넷은 서로 엮여 있다. 리틀의 법칙(Little's law) `L = λ × W` — 시스템 안의 평균 요청 수(L)는 도착률(λ)과 평균 체류 시간(W)의 곱 — 이 그 관계를 요약한다. 지연이 10ms인 서버가 초당 1만 요청을 처리하려면 평균 100개 요청이 동시에 처리 중이어야 한다. 동시성 상한이 64라면 처리량은 6,400 req/s를 넘을 수 없다. 72장의 `max_conn`, 77장의 `max_concurrent_bidi_streams` 가 처리량 상한을 정하는 이유다.

=== 꼬리 지연이 중요한 이유

웹 페이지 하나가 백엔드 호출 100개를 병렬로 한다고 하자. 각 호출의 p99가 100ms라면, 100개 중 적어도 하나가 100ms를 넘을 확률은 `1 − 0.99^100 ≈ 63%` 다. 즉 사용자 대부분이 "p99 지연"을 경험한다. Google의 Jeff Dean이 "The Tail at Scale"에서 지적한 현상이다. 팬아웃이 큰 시스템에서 p50은 거의 의미가 없고, p99와 p99.9가 사용자 경험을 결정한다. 그래서 이 장의 도구는 평균 대신 히스토그램을 기본으로 한다.

== 측정 방법론

=== 워밍업

프로그램을 시작한 직후의 측정은 대개 느리다. 원인은 여러 겹이다.

- CPU 캐시와 분기 예측기가 비어 있다.
- 메모리 할당자가 아직 OS에서 페이지를 받아 오는 중이다(첫 페이지 폴트).
- TCP 연결이 슬로 스타트 중이라 혼잡 윈도가 작다.
- CPU 주파수가 절전 상태에서 올라오는 중이다(macOS·노트북에서 특히 크다).
- DNS·TLS 세션 캐시가 비어 있다.

`measure_rtt` 는 앞 10% 표본을 버린다. `if i >= n / 10 { h.record(...) }` 한 줄이다. 실무 벤치마크 도구(criterion, wrk, k6)도 모두 워밍업 단계를 둔다. 다만 "콜드 스타트 지연"이 중요한 상황(서버리스 함수, 첫 페이지 로드)에서는 워밍업을 버리지 말고 따로 보고해야 한다.

=== 평균의 거짓말

요청 1000개 중 999개가 1ms, 1개가 1초 걸렸다면 평균은 약 2ms다. 평균만 보면 "아주 빠름"이지만, 사용자 1000명 중 한 명은 1초를 기다렸다. 반대로 GC 멈춤이 주기적으로 있는 시스템은 평균이 꽤 나빠 보여도 p50은 훌륭할 수 있다. 평균과 표준편차는 정규분포를 가정하는데, 지연 분포는 오른쪽 꼬리가 긴 _다봉_ 분포인 경우가 많아 이 가정이 맞지 않는다. 반드시 백분위와 최댓값을 함께 본다.

=== 조정된 누락(coordinated omission)

Gil Tene가 이름 붙인 이 함정은 가장 흔하면서도 가장 잘 알려지지 않았다. 대부분의 간단한 부하 생성기는 "요청 보내기 → 응답 기다리기 → 다음 요청" 의 _닫힌 루프(closed loop)_ 다. 이 장의 `measure_rtt` 와 `concurrent_echo_load` 도 그렇다.

#fig("/figures/p10/ch82-latency.svg", [닫힌 루프 측정은 서버가 멈춘 동안 요청을 보내지 않으므로, 멈춤의 영향을 표본 하나로 축소한다.])

서버가 50ms 멈추면 닫힌 루프 클라이언트도 함께 멈춘다. 그동안 "보냈어야 할" 요청은 아예 생기지 않으므로 기록되지 않는다. 측정 도구가 서버와 _공모(coordinate)_ 해서 나쁜 표본을 _누락(omit)_ 한 셈이다. 실제 사용자는 서버 사정을 봐주지 않고 계속 요청을 보내므로, 그 50ms 동안 도착한 모든 요청이 지연을 겪는다.

보정 방법은 두 가지다.

+ _열린 루프(open loop)_ 부하: 응답과 무관하게 계획된 일정(예: 10ms마다)대로 요청을 보낸다. wrk2, Vegeta, k6의 constant-arrival-rate 모드가 이렇게 동작한다.
+ _계획 시각 기준 지연_: 닫힌 루프라도 각 요청의 지연을 "실제로 보낸 시각"이 아니라 "보냈어야 할 시각"부터 잰다. HdrHistogram의 `recordValueWithExpectedInterval` 이 누락된 표본을 보간해 채운다.

이 장의 도구는 단순화를 위해 닫힌 루프를 쓴다. 따라서 결과는 "포화 상태 처리량"과 "부하가 없을 때의 서비스 시간" 측정으로 해석해야 하며, "이 처리량에서 사용자가 겪는 지연"으로 읽으면 안 된다. 연습문제 2에서 열린 루프로 바꿔 본다.

=== 노이즈와 반복

같은 벤치마크를 다섯 번 돌려 결과가 ±20% 흔들리면, 10% 개선은 측정할 수 없다. 노이즈의 원천은 많다. 다른 프로세스, CPU 주파수 조절(터보 부스트, 열 제한), 인터럽트, 스케줄러가 스레드를 다른 코어로 옮기는 것, 메모리 배치(ASLR)에 따른 캐시 충돌까지. 노이즈를 줄이는 표준 절차는 다음과 같다.

- 전용 장비, 다른 작업 중지. 노트북이면 전원 연결, 절전 해제.
- 리눅스: CPU 주파수 고정(`cpupower frequency-set -g performance`), 터보 끄기, 측정 스레드 코어 고정(`taskset`), IRQ 친화도 조정.
- 같은 측정을 여러 번(최소 5\~10회) 반복해 중앙값과 범위를 보고한다.
- 변경 전후를 _교대로_ 측정한다(A B A B …). 시간에 따른 환경 변화(발열)가 한쪽에만 몰리지 않게.
- 통계적으로 비교한다. criterion은 부트스트랩으로 신뢰구간을 계산해 "유의미한 변화인가"를 알려 준다.

== 지연 히스토그램 구현

모든 표본을 `Vec<Duration>` 에 모아 정렬하면 정확한 백분위를 얻는다. 하지만 표본 1억 개면 메모리 800MB, 정렬 수 초가 든다. 장시간 실행되는 서버의 지표로도 쓸 수 없다. 그래서 고정 크기 히스토그램에 _근사_ 해서 담는다.

=== 로그 버킷의 아이디어

지연은 1µs부터 수 초까지 여섯 자릿수 이상에 걸쳐 분포한다. 균등 버킷(예: 1µs 간격)으로 1초까지 담으려면 100만 칸이 필요하다. 그런데 우리가 원하는 정밀도는 _상대적_ 이다. 10µs 근처에서는 ±0.3µs, 100ms 근처에서는 ±3ms면 충분하다. 그래서 2의 거듭제곱 구간마다 같은 개수의 하위 버킷을 둔다. HdrHistogram의 핵심 아이디어다.

```rust
const SUB: u64 = 32; // 2의 거듭제곱 구간당 하위 버킷 수

fn index(ns: u64) -> usize {
    let v = ns.max(1);
    let exp = 63 - v.leading_zeros() as u64; // floor(log2 v)
    let sub = if exp >= 5 { (v >> (exp - 5)) & (SUB - 1) }
              else { (v << (5 - exp)) & (SUB - 1) };
    (exp * SUB + sub) as usize
}
```

/ 지수: `63 − leading_zeros` 는 값의 최상위 비트 위치, 즉 `floor(log2 v)` 다. CPU 명령 하나(`lzcnt`/`clz`)로 계산된다.
/ 가수: 최상위 비트 바로 아래 5비트(32 = 2^5)를 하위 버킷 번호로 쓴다. `[2^exp, 2^(exp+1))` 구간을 32칸으로 나누는 셈이다. 각 칸의 폭은 구간 시작값의 1/32이므로 상대 오차는 최대 약 3.1%다.
/ 크기: 지수 64개 × 32 = 2048칸, `u64` 카운터로 16KiB. 1ns부터 `u64::MAX` 나노초(584년)까지 담는다.

`lower_bound` 는 그 역함수로, 버킷 번호에서 구간의 하한값을 복원한다. `quantile(q)` 는 누적 카운트가 `ceil(q × count)` 에 처음 도달하는 버킷의 하한을 돌려준다. 하한을 돌려주므로 백분위를 _최대 3% 낮게_ 보고할 수 있다는 점을 기억하자. 보수적으로 보고하려면 상한을 쓰면 된다.

두 테스트가 성질을 확인한다. `histogram_quantiles_are_close` 는 1\~1000µs를 균등하게 넣고 p50, p99가 참값의 5% 안에 있는지, `histogram_index_monotonic` 은 값이 커질 때 버킷 번호가 줄지 않고 하한이 실제 값을 넘지 않는지 확인한다. 이런 _성질 기반_ 단언은 "정확히 어떤 값이 나와야 한다"보다 견고하다.

#note("실무에서는")[
  `hdrhistogram` 크레이트는 같은 구조에 유효 자릿수 설정, 히스토그램 병합, 압축 직렬화, 조정된 누락 보정을 더했다. Prometheus의 네이티브 히스토그램과 OpenTelemetry의 지수 히스토그램도 같은 로그 버킷 방식이다. 여러 서버의 히스토그램은 칸별로 더하면 합쳐지지만, _백분위끼리는 평균 낼 수 없다_ 는 점을 기억하자. 서버 A의 p99와 서버 B의 p99의 평균은 전체 p99가 아니다.
]

== 소켓 옵션과 `socket2`

표준 라이브러리 `std::net` 은 소켓 옵션 중 일부(`set_nodelay`, `set_ttl`)만 노출한다. 송수신 버퍼 크기, `SO_REUSEPORT`, `TCP_KEEPALIVE` 세부값, `IP_TOS` 등은 `socket2` 크레이트로 설정한다. socket2는 tokio와 mio 내부에서도 쓰이는 얇은 래퍼로, 운영체제별 차이를 감싼다.

#raw(read("/code/crates/ch82-perf/Cargo.toml"), lang: "toml", block: true)

```rust
pub fn connect_tuned(addr: SocketAddr, t: Tuning) -> io::Result<TcpStream> {
    let s = Socket::new(Domain::for_address(addr), Type::STREAM, Some(Protocol::TCP))?;
    if let Some(n) = t.sndbuf { s.set_send_buffer_size(n)?; }
    if let Some(n) = t.rcvbuf { s.set_recv_buffer_size(n)?; }
    s.set_tcp_nodelay(t.nodelay)?;
    s.connect(&addr.into())?;
    Ok(s.into())
}
```

순서가 중요하다. 수신 버퍼 크기는 _connect 전에_ 설정해야 한다. TCP 윈도 스케일 옵션(RFC 7323)은 SYN에서 한 번만 협상되는데, 커널은 이때의 수신 버퍼 크기를 보고 스케일 계수를 정한다. 연결 후에 버퍼를 키워도 스케일 계수가 작게 잡혀 있으면 광고할 수 있는 윈도가 제한된다. 서버 쪽은 리슨 소켓에 설정하면 accept된 소켓이 상속한다.

`effective_buffers` 는 `SockRef::from(&stream)` 으로 표준 `TcpStream` 을 빌려 실제 적용된 값을 읽는다. 테스트 `buffer_sizes_are_applied` 의 단언이 느슨한 이유가 여기 있다. 리눅스는 요청값의 _두 배_ 를 돌려준다(커널 장부 오버헤드 몫). 또 `net.core.wmem_max`/`rmem_max` 를 넘는 요청은 조용히 잘린다. macOS는 요청값을 그대로 쓰되 `kern.ipc.maxsockbuf` 로 상한이 걸린다. 설정 함수가 에러 없이 끝났다고 해서 원하는 값이 적용된 것이 아니므로, 항상 읽어서 확인하라.

=== 자동 튜닝을 끄지 마라

리눅스와 macOS는 모두 소켓 버퍼 _자동 튜닝_ 을 한다. 리눅스의 `tcp_rmem = 4096 131072 6291456`(최소, 기본, 최대)은 연결의 실제 BDP에 맞춰 버퍼를 최대 6MiB까지 키운다는 뜻이다. 그런데 애플리케이션이 `SO_RCVBUF` 를 명시적으로 설정하면 그 소켓의 자동 튜닝이 _꺼진다_. 256KiB로 "키웠다"고 생각했는데 실은 6MiB까지 자랄 수 있던 것을 256KiB로 묶어 버리는 일이 흔하다. 원칙은 이렇다. 기본적으로 설정하지 않는다. 측정해서 자동 튜닝이 부족할 때만, BDP 계산에 근거해 설정한다.

== 대역폭-지연 곱

#fig("/figures/p10/ch82-bdp.svg", [윈도가 BDP보다 작으면 링크가 아무리 넓어도 처리량은 윈도/RTT에서 막힌다.])

TCP 송신자는 확인응답을 받지 못한 데이터를 최대 윈도 크기만큼만 내보낸다. 윈도는 수신 버퍼(수신 윈도)와 혼잡 윈도 중 작은 값이다. 한 RTT 동안 윈도만큼 보내고 ACK를 기다리므로, 처리량 상한은 `윈도 / RTT` 다. 링크를 꽉 채우려면 윈도가 _대역폭 × RTT_(BDP) 이상이어야 한다.

#table(
  columns: (auto, auto, auto, auto),
  [링크], [대역폭], [RTT], [BDP],
  [같은 랙], [25 Gbit/s], [50 µs], [156 KB],
  [서울–부산], [1 Gbit/s], [10 ms], [1.25 MB],
  [서울–프랑크푸르트], [1 Gbit/s], [250 ms], [31 MB],
  [위성(정지궤도)], [100 Mbit/s], [600 ms], [7.5 MB],
  [루프백], [\~100 Gbit/s], [\~20 µs], [\~250 KB],
)

서울–프랑크푸르트 구간에서 기본 최대 6MiB 버퍼로는 `6 MiB / 250 ms ≈ 200 Mbit/s` 가 한계다. 1Gbit/s 회선을 샀는데 단일 TCP 연결이 200Mbit/s밖에 안 나온다는 민원의 전형적인 원인이다. 해결책은 `tcp_rmem`/`tcp_wmem` 최댓값과 `rmem_max` 를 BDP의 2배 정도로 올리는 것, 그리고 혼잡 제어를 BBR로 바꾸는 것이다(손실 기반 CUBIC은 장거리 링크의 작은 손실에도 윈도를 크게 줄인다). 병렬 연결로 나누는 것(`-P 8`)은 근본 해결이 아니라 우회다.

마지막 행이 이 장 실험의 한계를 보여 준다. 루프백의 RTT는 수십 마이크로초여서 BDP가 작다. 루프백 벤치마크로는 버퍼 크기 효과를 거의 관찰할 수 없다. 장거리 효과를 재현하려면 리눅스 `tc qdisc add dev lo root netem delay 25ms` 처럼 인위적 지연을 넣거나(macOS는 `dnctl`/`pfctl`), 실제 원격 호스트를 써야 한다.

== 처리량 측정: `measure_throughput`

```rust
pub fn measure_throughput(total: u64, chunk: usize, t: Tuning) -> io::Result<Throughput> {
    let l = TcpListener::bind("127.0.0.1:0")?;
    let sink = thread::spawn(move || { /* 256 KiB 버퍼로 EOF까지 읽고 바이트 수 반환 */ });
    let mut c = connect_tuned(addr, t)?;
    let data = vec![0xabu8; chunk];
    let start = Instant::now();
    while sent < total { c.write_all(&data[..k])?; sent += k as u64; }
    c.shutdown(std::net::Shutdown::Write)?;
    let got = sink.join().unwrap()?;
    Ok(Throughput { bytes: got, elapsed: start.elapsed() })
}
```

구조는 단순하다. 싱크 스레드는 EOF까지 읽기만 하고, 송신 쪽은 `chunk` 크기 `write_all` 을 반복한다. 측정 구간이 송신 시작부터 _싱크가 마지막 바이트를 받을 때까지_ 라는 점이 중요하다. `write_all` 이 끝난 시점에서 시계를 멈추면, 마지막 소켓 버퍼 분량(수백 KiB)이 아직 전송 중인데 측정이 끝나 처리량이 과대평가된다. `shutdown(Write)` 로 FIN을 보내고 싱크 스레드의 `join` 을 기다려야 진짜 종단 간 시간이 된다. 그리고 받은 바이트 수를 반환해 테스트 `throughput_delivers_all_bytes` 가 8MiB가 모두 도착했는지 확인한다. 성능 도구도 _정확성_ 부터 테스트해야 한다.

== 지연 측정: `measure_rtt` 와 Nagle

```rust
let half = req / 2;
c.write_all(&msg[..half])?;
c.write_all(&msg[half..])?;
c.read_exact(&mut buf)?;
```

요청을 일부러 _두 번에 나눠_ 쓴다. 이것이 Nagle 알고리즘과 지연 ACK의 고전적 상호작용을 드러내는 장치다.

/ Nagle(RFC 896): 확인응답을 받지 못한 작은 세그먼트가 있으면, 다음 작은 쓰기는 ACK가 올 때까지 모아 둔다. 텔넷 시절 한 글자마다 40바이트 헤더를 붙여 보내던 낭비를 줄이려고 만들었다.
/ 지연 ACK(RFC 1122): 수신자는 ACK를 즉시 보내지 않고 최대 수백 ms(리눅스 기본 40ms 최소, 윈도 200ms) 기다린다. 응답 데이터에 ACK를 얹어(piggyback) 보내려는 것이다.

두 기능이 만나면 교착이 생긴다. 클라이언트가 요청 앞부분을 보낸다 → 서버는 요청이 덜 와서 응답하지 않고 ACK도 지연한다 → 클라이언트의 Nagle은 앞부분 ACK를 기다리며 뒷부분을 붙잡는다 → 지연 ACK 타이머(40ms)가 끝나야 진행된다. 요청마다 40ms가 추가된다. "쓰기–쓰기–읽기" 패턴이 이 문제를 일으키는 전형이며, `TCP_NODELAY` 로 Nagle을 끄거나 요청을 한 번에 쓰면(`writev`, 버퍼링) 해결된다.

== `tnbench` 실측과 해석

#raw(read("/code/crates/ch82-perf/src/bin/tnbench.rs"), lang: "rust", block: true)

저자의 MacBook(Apple Silicon, macOS, 전원 연결, 다른 앱 실행 중)에서 `cargo run --release -p ch82-perf --bin tnbench` 를 _한 번_ 돌린 결과다.

#table(
  columns: (auto, auto),
  [write 크기], [처리량(Gbit/s)],
  [512 B], [0.44],
  [4 KiB], [3.30],
  [16 KiB], [33.48],
  [64 KiB], [7.75],
  [256 KiB], [83.12],
)

#table(
  columns: (auto, auto, auto, auto),
  [설정], [p50], [p99], [max],
  [nodelay=false (Nagle 켬)], [19.5 µs], [102.4 µs], [461.7 µs],
  [nodelay=true], [13.1 µs], [86.0 µs], [26.8 ms],
)

동시 연결 1000개 × 100 왕복(tokio): 약 110,581 req/s, p50 1.44ms, p99 67.1ms, p99.9 104.9ms.

=== 확실하게 말할 수 있는 것

/ 작은 쓰기는 비싸다: 512바이트 쓰기의 처리량은 256KiB 쓰기의 약 1/190이다. 처리량 차이의 대부분은 데이터 양이 아니라 _시스템 콜 횟수_ 에서 온다. 256MiB를 512바이트로 쓰면 `write` 호출이 52만 번이고, 호출마다 커널 진입·소켓 잠금·skb 할당·루프백 경로 처리 비용이 붙는다. 루프백에서는 "네트워크"가 사실상 메모리 복사이므로 고정비가 처리량을 결정한다. 이 경향은 반복해도 바뀌지 않는다.
/ 큰 쓰기의 상한은 메모리 대역폭이다: 83Gbit/s ≈ 10GB/s는 커널이 사용자 버퍼를 소켓 버퍼로, 다시 수신 사용자 버퍼로 두 번 복사하는 비용과 비슷한 규모다. 실제 NIC로는 이 숫자가 나오지 않는다.

=== 확실하게 말할 수 _없는_ 것

/ 64KiB가 16KiB보다 느린가: 7.75 대 33.48은 경향에서 벗어난다. 한 번의 측정이고, 64KiB 측정 시점에 다른 앱이 CPU를 쓰거나 스케줄러가 송수신 스레드를 효율 코어로 옮겼을 수 있다. 다시 돌리면 순서가 바뀔 가능성이 높다. 이 숫자로 "64KiB 쓰기를 피하라"는 결론을 내리면 안 된다. 최소 10회 반복, 중앙값과 사분위 범위를 보고해야 판단할 수 있다.
/ Nagle 효과: macOS 루프백에서는 앞에서 설명한 40ms 교착이 _나타나지 않았다._ p50 차이(19.5 대 13.1µs)는 의미가 있어 보이지만, max는 오히려 nodelay=true 쪽이 26.8ms로 크다. 이 max는 Nagle과 무관한, 측정 중 한 번 생긴 스케줄링 지연(다른 프로세스, 타이머 병합)일 가능성이 높다. 표본 1800개 중 하나의 최댓값은 노이즈에 극도로 민감하다. 지연 ACK 동작은 운영체제와 루프백 구현에 따라 다르므로, 리눅스 실제 NIC 환경에서 다시 측정해야 이 패턴의 실제 영향을 볼 수 있다.
/ 동시 부하의 p99: p99 67ms는 서버가 느려서가 아니라 _클라이언트 1000개 태스크와 서버 1000개 태스크가 같은 런타임, 같은 코어를 나눠 쓰기 때문_ 이다. 부하 생성기와 대상 시스템을 같은 프로세스에 두면 둘이 자원을 경쟁해 결과를 오염시킨다. 실무에서는 부하 생성기를 별도 장비에 둔다. 이 숫자는 "tokio가 1000개 연결을 문제없이 다룬다"는 동작 확인으로만 읽어야 한다. 또한 닫힌 루프이므로 조정된 누락의 영향도 받는다.

이렇게 결과의 절반 이상에 단서를 다는 것이 정직한 성능 보고다. 표 하나를 던지고 "64KiB가 느리다"고 쓰는 문서는 대개 다음 사람의 시간을 낭비시킨다.

== 동시 부하: `concurrent_echo_load`

```rust
let tasks: Vec<_> = (0..conns).map(|_| tokio::spawn(async move {
    let mut s = tokio::net::TcpStream::connect(addr).await?;
    s.set_nodelay(true)?;
    for _ in 0..msgs {
        let t = Instant::now();
        s.write_all(&[7u8; 64]).await?;
        s.read_exact(&mut buf).await?;
        lat.push(t.elapsed());
    }
    Ok::<_, io::Error>(lat)
})).collect();
```

각 태스크는 지연을 자기 `Vec` 에 모으고, 끝난 뒤 하나의 히스토그램으로 합친다. 측정 중에 공유 히스토그램을 `Mutex` 로 잠그면 잠금 경쟁이 측정 대상에 끼어들기 때문이다. 이것도 일반 원칙이다. _측정 도구가 측정 대상을 바꾸지 않게 하라_ (관찰자 효과). 1000개 연결이면 macOS 기본 FD 상한(`ulimit -n`, 256)을 넘을 수 있으므로, 실행 전에 `ulimit -n 10240` 이 필요할 수 있다. 테스트는 50개 연결만 쓴다.

== 전체 코드

#raw(read("/code/crates/ch82-perf/src/lib.rs"), lang: "rust", block: true)

== 어디가 느린지 찾기: 프로파일링

숫자가 기대에 못 미치면 추측하지 말고 프로파일러로 시간이 어디에 쓰이는지 본다.

=== CPU 프로파일

/ 리눅스 perf: `perf record -g --call-graph dwarf ./target/release/tnbench` 후 `perf report`. 커널 함수까지 보이므로 `tcp_sendmsg`, `copy_user_enhanced_fast_string`, `__x64_sys_write` 가 상위에 있으면 시스템 콜·복사 비용이 지배적이라는 뜻이다.
/ flamegraph: `cargo install flamegraph` 후 `cargo flamegraph --bin tnbench`. 호출 스택을 폭 = 시간 비율로 그린 그림이다. 넓은 "고원"이 최적화 대상이다. Rust 릴리스 빌드에서 스택을 제대로 보려면 `Cargo.toml` 에 `[profile.release] debug = true` 를 넣는다(최적화에는 영향 없다).
/ macOS: `perf` 가 없으므로 Instruments의 Time Profiler, 또는 DTrace를 쓴다. `sudo dtrace -n 'syscall::write:entry /execname == "tnbench"/ { @[ustack()] = count(); }'` 는 `write` 호출을 사용자 스택별로 센다. SIP 때문에 일부 프로브는 제한된다. `samply`(Firefox 프로파일러 UI)는 macOS와 리눅스 모두에서 동작하는 편리한 샘플링 프로파일러다.

=== 오프-CPU 분석과 시스템 콜

CPU 프로파일은 "CPU를 쓰는 시간"만 보여 준다. 네트워크 코드는 대부분의 시간을 _기다리며_ 보낸다. 소켓 대기, 잠금 대기, 스케줄러 대기. 지연이 나쁜데 CPU 사용률이 낮다면 오프-CPU 분석이 필요하다. 리눅스에서는 `offcputime`(bcc), `perf sched`, `strace -c -f`(시스템 콜 횟수·시간 요약), `ss -tin`(연결별 cwnd, rtt, 재전송)이 첫 도구다. tokio 쪽 문제(태스크가 너무 오래 poll을 잡고 있음, 블로킹 호출)는 `tokio-console` 로 태스크별 poll 시간과 대기 시간을 볼 수 있다.

#table(
  columns: (auto, 1fr),
  [증상], [먼저 볼 것],
  [CPU 100%, 처리량 낮음], [flamegraph: 시스템 콜·복사·할당·해시 중 무엇이 넓은가],
  [CPU 낮음, 지연 높음], [오프-CPU, 잠금 경합, 블로킹 호출(tokio-console)],
  [단일 연결만 느림], [`ss -tin` 의 cwnd·rtt·retrans, 버퍼 크기 vs BDP],
  [주기적 지연 스파이크], [GC·로그 플러시·타이머, 스케줄러(코어 이동), 지연 ACK],
  [처리량이 코어 수만큼 안 늘어남], [공유 상태 경합(`Mutex`, `Arc` 카운터 핑퐁), 단일 리슨 소켓],
)

== 시스템 콜 줄이기

처리량 실험에서 보았듯 작은 I/O의 비용은 대부분 고정비다. 해결은 _한 번의 시스템 콜로 더 많은 일_ 을 하는 것이다.

=== 사용자 공간 버퍼링과 writev

가장 쉬운 방법은 작은 쓰기를 사용자 공간 버퍼에 모았다가 한 번에 쓰는 것이다. `BufWriter`(std), `tokio::io::BufWriter` 가 그 역할을 한다. 단, 지연이 중요한 프로토콜이라면 메시지 경계마다 `flush` 해야 한다. 헤더와 본문이 다른 버퍼에 있을 때 복사 없이 한 번에 보내려면 `writev`(벡터 쓰기)를 쓴다. Rust에서는 `write_vectored(&[IoSlice::new(&hdr), IoSlice::new(&body)])` 이고, tokio의 `AsyncWriteExt::write_vectored` 도 있다. 측정에서 쓴 "쓰기–쓰기–읽기" 패턴을 `writev` 한 번으로 바꾸면 Nagle 문제도 함께 사라진다.

=== UDP: sendmmsg·recvmmsg, GSO·GRO

UDP는 데이터그램마다 시스템 콜이 하나씩 필요해 더 심각하다. QUIC(77장)과 WireGuard(81장)의 사용자 공간 구현이 초기에 커널 TCP보다 느렸던 주된 이유다.

/ `sendmmsg`/`recvmmsg`(리눅스): 여러 데이터그램을 시스템 콜 한 번에 주고받는다. 각 데이터그램은 여전히 커널 안에서 따로 처리된다.
/ UDP GSO(Generic Segmentation Offload, `UDP_SEGMENT`): 64KB짜리 큰 버퍼 하나를 커널에 넘기고 "1200바이트씩 잘라 보내라"고 지시한다. 커널 네트워크 스택을 _한 번만_ 통과하고, NIC가 지원하면 분할 자체도 하드웨어가 한다.
/ UDP GRO(`UDP_GRO`): 수신 쪽에서 같은 플로의 연속 데이터그램을 하나로 합쳐 올려 준다.

`quinn-udp` 크레이트는 이 기법들을 운영체제별로 감싸, quinn이 지원되는 플랫폼에서 자동으로 쓴다. macOS는 GSO가 없지만 최근 버전에서 `sendmsg_x`/`recvmsg_x` 배치 API를 제공한다. TCP 쪽에서는 커널이 이미 TSO/GSO/GRO를 하므로 애플리케이션은 큰 쓰기만 하면 된다. `ethtool -k eth0` 으로 오프로드 상태를 확인한다.

=== 복사 줄이기

`sendfile`/`splice` 는 파일이나 파이프의 데이터를 사용자 공간을 거치지 않고 소켓으로 보낸다. 정적 파일 서버와 72장 같은 L4 프록시(`splice` 로 소켓→파이프→소켓)에 쓰인다. 다만 TLS가 끼면 사용자 공간에서 암호화해야 하므로 이점이 사라진다. 리눅스의 kTLS는 암호화를 커널(또는 NIC)로 내려 이 문제를 푼다. `MSG_ZEROCOPY` 는 대용량 송신에서 복사를 없애지만, 완료 통지를 따로 처리해야 해서 10KB 이하 쓰기에서는 오히려 느리다.

=== io_uring

리눅스 5.1부터 들어온 io_uring은 사용자 공간과 커널이 공유하는 두 개의 링 버퍼(제출 큐, 완료 큐)로 I/O를 주고받는다. 여러 요청을 큐에 넣고 시스템 콜 한 번(`io_uring_enter`)으로 제출하며, `SQPOLL` 모드에서는 커널 스레드가 큐를 폴링해 시스템 콜조차 없앤다. epoll이 "준비되면 알려 줄게, 그다음 네가 read 해"(readiness)라면, io_uring은 "읽어서 이 버퍼에 넣어 줄게"(completion) 모델이다. Rust에서는 `tokio-uring`, `monoio`, `glommio` 가 io_uring 기반 런타임이다. 완료 모델은 버퍼 소유권을 커널에 넘기므로 `AsyncRead` 와 API가 달라 기존 tokio 코드와 그대로 호환되지 않는다. 또한 io_uring은 커널 공격 표면이 넓어 일부 환경(Android, ChromeOS, 일부 컨테이너 런타임의 seccomp 기본값)에서 비활성화되어 있다.

== tokio 런타임 튜닝

=== 워커 수와 블로킹 풀

```rust
let rt = tokio::runtime::Builder::new_multi_thread()
    .worker_threads(8)                // 기본: CPU 코어 수
    .max_blocking_threads(64)         // spawn_blocking 풀 상한(기본 512)
    .event_interval(31)               // 몇 번 poll마다 I/O 이벤트를 확인할지
    .enable_all()
    .build()?;
```

워커 수는 대개 기본값이 최선이다. 컨테이너에서는 CPU 쿼터(cgroup)를 인식하지 못하는 오래된 버전에서 호스트 코어 수만큼 스레드를 만들어 과도한 문맥 전환이 생길 수 있으니, `worker_threads` 를 쿼터에 맞춘다. 블로킹 풀은 `spawn_blocking` 과 파일 I/O, DNS(`getaddrinfo`)에 쓰인다. 블로킹 작업이 폭주하면 스레드가 512개까지 생기므로 상한을 적당히 낮추는 것이 안전하다.

=== 협조적 스케줄링과 예산

tokio 태스크는 `.await` 에서만 양보한다. 데이터가 계속 준비되어 있는 소켓을 도는 루프는 `Pending` 을 만나지 않아 워커를 독점할 수 있다. tokio는 이를 막기 위해 태스크마다 _연산 예산_(기본 128회)을 두고, 예산을 다 쓰면 리소스가 준비되어 있어도 `Pending` 을 돌려 양보시킨다. CPU를 오래 쓰는 계산 루프에는 이 장치가 없으므로 `tokio::task::yield_now().await` 를 중간중간 넣거나 `spawn_blocking`/rayon으로 보낸다. 워커 하나가 막히면 그 워커에 쌓인 다른 태스크의 꼬리 지연이 폭증한다.

=== thread-per-core

멀티스레드 런타임의 work stealing은 범용적이지만, 태스크가 코어 사이를 옮겨 다니며 캐시를 잃고 `Arc`·원자적 카운터가 코어 간에 핑퐁한다. 극단적 성능이 필요한 프록시·데이터베이스는 _코어마다 독립된 current_thread 런타임_ 을 두고 공유 상태를 없앤다.

```rust
for core in 0..n {
    std::thread::spawn(move || {
        // 코어 고정은 core_affinity 크레이트 등으로
        let rt = tokio::runtime::Builder::new_current_thread().enable_all().build().unwrap();
        rt.block_on(async {
            let sock = socket2::Socket::new(Domain::IPV4, Type::STREAM, None).unwrap();
            sock.set_reuse_port(true).unwrap();   // 커널이 연결을 소켓들에 분산
            sock.bind(&addr.into()).unwrap();
            sock.listen(1024).unwrap();
            serve(tokio::net::TcpListener::from_std(sock.into()).unwrap()).await
        });
    });
}
```

`SO_REUSEPORT` 로 같은 포트에 리슨 소켓을 여러 개 열면 리눅스 커널이 4튜플 해시로 새 연결을 분산한다. 각 코어는 자기 연결만 처리하므로 잠금이 없다. 이것이 Seastar(ScyllaDB), glommio, Pingora의 일부 구성이 택한 구조다. 대가는 부하 불균형이다. 한 코어에 무거운 연결이 몰려도 다른 코어가 도와줄 수 없다. NIC의 RSS(수신 측 스케일링) 큐를 코어와 맞추고 IRQ 친화도까지 정렬하면, 패킷이 NIC에서 애플리케이션까지 한 코어 안에서만 처리된다.

== 튜닝 체크리스트

#table(
  columns: (auto, 1fr),
  [영역], [점검 항목],
  [측정], [워밍업 제외, 백분위·최댓값, 반복 10회 이상, 열린 루프, 부하 생성기 분리],
  [애플리케이션], [작은 쓰기 모으기(BufWriter, writev), NODELAY, 버퍼 재사용(할당 줄이기)],
  [런타임], [블로킹 호출 제거, 워커 수 = CPU 쿼터, 공유 상태 축소, 필요 시 thread-per-core],
  [소켓], [버퍼는 기본값 우선, 장거리면 BDP 기반으로 최댓값 상향, backlog/somaxconn],
  [커널], [혼잡 제어(BBR), `tcp_rmem`/`tcp_wmem` 최댓값, 임시 포트 범위, `nofile` 상한],
  [UDP], [sendmmsg/GSO/GRO(quinn-udp), 소켓 수신 버퍼(드롭 카운터 확인)],
  [NIC], [오프로드(TSO/GRO/체크섬), RSS 큐 수, IRQ 친화도, 링 버퍼 크기],
)

#practice("증권사 시세 배포 서버의 꼬리 지연")[
  한 증권사의 시세 배포 서버는 평균 지연은 수십 µs였지만 장 시작 직후 p99.9가 수십 ms로 튀었다. 처음에는 "서버 사양 부족"으로 판단해 장비를 늘리려 했으나, 측정을 다시 설계하자 원인이 갈렸다. (1) 부하 생성기가 닫힌 루프여서 스파이크가 실제보다 작게 보였고, 열린 루프로 바꾸자 p99.9가 두 배 넘게 나왔다. (2) flamegraph에서 시세 메시지마다 `write` 를 호출하는 경로가 CPU의 40%를 차지했다. 구독자별 메시지를 묶어 `writev` 로 보내자 시스템 콜이 1/8로 줄었다. (3) 오프-CPU 분석에서 로그 파일 동기 쓰기가 워커 스레드를 막고 있었다. 로그를 전용 스레드 채널로 넘기자 스파이크가 사라졌다. 장비 증설 없이 p99.9가 1ms 아래로 내려갔다. 교훈은 "측정을 먼저 고친다"였다.
]

#security("성능 튜닝이 만드는 보안 문제")[
  + 버퍼를 키우면 연결당 메모리가 커진다. 수신 버퍼 최댓값 32MiB에 연결 1만 개면 이론상 320GiB다. 공격자가 윈도를 열어 놓고 읽지 않는(zero-window) 연결을 대량으로 만들면 메모리가 고갈된다. 큰 버퍼는 신뢰할 수 있는 장거리 대용량 경로에만 쓰고, 공개 서비스는 72장처럼 연결 수·유휴 시간 상한과 함께 둔다.
  + `SO_REUSEPORT` 는 같은 사용자(UID)의 다른 프로세스가 같은 포트에 붙어 연결 일부를 가로챌 수 있게 한다. 리눅스는 같은 UID로 제한하지만, 서비스별로 사용자를 분리해야 의미가 있다.
  + io_uring은 커널 취약점이 반복 보고된 영역이다. 다중 테넌트 환경에서는 seccomp로 차단하는 것이 기본값인 경우가 많다. 성능 이득이 위험을 정당화하는지 따져 본다.
  + 성능 측정 엔드포인트(디버그 HTTP, tokio-console 포트, `/metrics`)는 내부망에만 연다. 프로파일링 정보는 메모리 배치와 코드 경로를 드러낸다.
  + 성능을 위해 검증을 생략하지 않는다(예: 길이 검사 제거, `unsafe` 로 경계 검사 우회). 패킷 파서의 경계 검사 비용은 대부분 분기 예측으로 거의 0에 가깝다. 프로파일러가 증명하기 전에는 손대지 않는다.
]

== 요약

- 성능은 분포다. 처리량은 "어떤 지연 조건에서"와 함께, 지연은 평균이 아니라 p50·p99·p99.9·max로 말한다. 리틀의 법칙이 동시성·처리량·지연을 묶는다.
- 측정 방법론이 결과를 좌우한다. 워밍업을 제외하고, 반복해서 범위를 보고하며, 닫힌 루프의 조정된 누락과 부하 생성기·대상의 자원 경쟁을 경계한다.
- 로그 버킷 히스토그램은 16KiB로 수 나노초부터 수백 년까지를 약 3% 상대 오차로 담는다. 백분위끼리는 평균 낼 수 없고 히스토그램은 합칠 수 있다.
- 소켓 버퍼는 기본(자동 튜닝)을 우선하고, 장거리 링크에서는 BDP에 맞춰 최댓값을 올린다. 수신 버퍼는 connect 전에 설정하고, 적용된 값을 읽어 확인한다.
- 루프백 실측에서 작은 쓰기의 시스템 콜 비용이 처리량을 지배한다는 경향은 분명했지만, 한 번 측정의 개별 값(64KiB 이상치, Nagle max)은 노이즈로 해석해야 했다.
- 시스템 콜 배치(BufWriter, writev, sendmmsg, GSO/GRO), 복사 줄이기(sendfile, splice, kTLS), io_uring이 고정비를 줄인다. tokio에서는 블로킹 제거, 예산과 양보, thread-per-core가 핵심 튜닝 축이다.

#exercises(
  [`tnbench` 의 처리량 측정을 write 크기별로 10회씩 반복하고 중앙값과 최소·최대를 표로 보고하도록 수정하라. 64KiB 이상치가 재현되는지 확인하고, A B A B 교대 측정과 연속 측정의 차이를 비교하라.],
  [`measure_rtt` 를 열린 루프로 바꿔라: 요청을 1ms 간격의 계획 시각에 보내고 지연을 계획 시각부터 재라. 응답 대기 중 계획 시각이 지나면 그 요청도 지연으로 기록하라. 에코 서버에 100요청마다 20ms 멈춤을 넣고 닫힌 루프와 p99를 비교하라.],
  [`measure_rtt` 의 두 번 쓰기를 `write_vectored` 한 번으로 바꾸고 nodelay=false에서 p50·p99를 비교하라. 리눅스 장비가 있다면 같은 실험을 실제 NIC를 거쳐 반복해 지연 ACK의 40ms 효과를 관찰하라.],
  [리눅스에서 `tc qdisc add dev lo root netem delay 25ms` 로 RTT 50ms를 만들고, 수신 버퍼를 지정하지 않은 경우, 64KiB, 4MiB로 설정한 경우의 처리량을 측정하라. BDP 계산과 일치하는지 설명하라.],
  [`concurrent_echo_load` 의 서버를 별도 프로세스(또는 별도 런타임과 코어 고정)로 분리하고 p99가 어떻게 바뀌는지 측정하라. 결과 차이를 "부하 생성기와 대상의 자원 경쟁"으로 설명하라.],
  [`SO_REUSEPORT` 와 코어당 current_thread 런타임을 쓰는 72장 tnproxy 판을 만들고, 멀티스레드 런타임 판과 처리량·p99를 비교하라. 연결이 코어에 고르게 분산되는지 코어별 카운터로 확인하라.],
)
