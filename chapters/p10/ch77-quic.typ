#import "/style/theme.typ": *

= QUIC — quinn으로 만드는 에코 서비스

#intro[
  - QUIC이 TCP+TLS 스택을 UDP 위 사용자 공간 프로토콜로 다시 짠 이유
  - 패킷·프레임·스트림·연결 ID: QUIC을 이루는 네 가지 추상
  - 1-RTT·0-RTT 핸드셰이크, Retry와 증폭 공격 방어
  - 신뢰성 없는 데이터그램(RFC 9221)과 스트림의 차이
  - quinn 0.11 API로 에코 서버·클라이언트를 만들고 루프백에서 테스트하기
]

72장의 TCP 프록시와 76장의 TLS 종단 프록시는 모두 커널의 TCP 위에서 돌아갔다. 연결 수립, 재전송, 순서 보장, 혼잡 제어는 커널 몫이었고 애플리케이션은 바이트 스트림만 다뤘다. 이 장에서는 그 경계를 허문다. QUIC(RFC 9000)은 전송 계층 기능 전부를 사용자 공간 라이브러리로 옮기고, 그 아래에는 UDP만 남긴다. 덕분에 프로토콜이 운영체제 업데이트 주기에 묶이지 않고, 암호화가 처음부터 전송 계층에 녹아 있으며, 스트림 하나의 손실이 다른 스트림을 막지 않는다. 오늘날 웹 트래픽의 상당 부분이 HTTP/3, 곧 QUIC으로 흐른다. 망 운영자 입장에서는 방화벽 장비가 더는 TCP 플래그를 보고 상태를 추적할 수 없다는 뜻이기도 하다.

예제 크레이트 `code/crates/ch77-quicecho` 는 quinn 0.11과 rustls 0.23(ring 백엔드)으로 만든 에코 서비스다. 같은 연결 안에서 여러 스트림을 열어 메시지를 보내고, 데이터그램을 따로 왕복시키며, 신뢰하지 않는 인증서는 거절한다. 모든 테스트는 `127.0.0.1` 의 임시 포트에서만 동작한다.

== QUIC이 등장한 배경

=== TCP의 세 가지 한계

TCP는 40년 넘게 인터넷을 떠받쳐 왔지만, 현대 웹의 요구 앞에서 세 가지 구조적 한계가 드러났다.

첫째, *헤드 오브 라인 블로킹(HOL)* 이다. HTTP/2는 연결 하나에 수십 개의 요청을 다중화하지만, TCP는 그 연결을 하나의 바이트 스트림으로만 안다. 세그먼트 하나가 사라지면 커널은 뒤에 도착한 데이터를 모두 붙잡아 두고 재전송을 기다린다. 이미 도착한 이미지 응답도, 사라진 CSS 조각 때문에 애플리케이션에 전달되지 못한다. 손실률이 1\~2%인 모바일 망에서는 HTTP/2가 여러 TCP 연결을 쓰는 HTTP/1.1보다 느려지는 역전 현상까지 관측됐다.

둘째, *핸드셰이크 지연* 이다. TCP 3-way 핸드셰이크에 1 RTT, TLS 1.2에 2 RTT, TLS 1.3이라도 1 RTT가 더 필요하다. 서울–미국 서부 RTT가 130ms라면 첫 바이트를 보내기까지 260ms 이상이 흘러간다. 핸드셰이크를 합치려면 TCP와 TLS를 한 계층에서 설계해야 하는데, 둘은 서로 다른 계층(커널과 라이브러리)에 산다.

셋째, *경직화(ossification)* 다. 인터넷 곳곳의 미들박스(방화벽, NAT, 가속기)가 TCP 헤더를 해석하고 때로는 고쳐 쓴다. 이 장비들은 모르는 TCP 옵션을 지우거나 패킷을 버린다. TCP Fast Open이나 MPTCP 같은 개선이 십수 년째 보급에 고전하는 이유다. 새 기능을 넣으려 해도 경로상의 낡은 장비가 허락하지 않는다.

=== QUIC의 해법

QUIC은 이 세 문제를 한 번에 푼다. 스트림을 전송 계층의 일급 개념으로 끌어올려 스트림별로 순서를 보장하므로 HOL이 스트림 단위로 국한된다. 전송 핸드셰이크와 TLS 1.3 핸드셰이크를 하나로 합쳐 새 연결은 1 RTT, 재방문은 0 RTT에 데이터를 보낸다. 그리고 헤더 대부분, 특히 패킷 번호와 ACK 정보까지 암호화하여 미들박스가 해석할 수 있는 영역을 최소로 줄였다. 볼 수 없는 것은 고칠 수 없으니 경직화도 일어나지 않는다.

#fig("/figures/p10/ch77-quic-layers.svg", [TCP+TLS 스택과 QUIC 스택의 비교. QUIC은 전송 기능 전체를 사용자 공간으로 옮기고 TLS 1.3을 핸드셰이크 엔진으로만 사용한다.])

#table(
  columns: (auto, 1fr, 1fr),
  [항목], [TCP + TLS 1.3], [QUIC (RFC 9000/9001)],
  [구현 위치], [커널(TCP) + 라이브러리(TLS)], [사용자 공간 라이브러리 하나],
  [신규 연결 지연], [TCP 1 RTT + TLS 1 RTT], [1 RTT (재연결 0 RTT)],
  [다중화], [애플리케이션(HTTP/2)이 담당], [전송 계층 스트림],
  [HOL 범위], [연결 전체], [스트림 하나],
  [암호화 범위], [페이로드], [페이로드 + 대부분의 헤더],
  [연결 식별], [4-튜플], [연결 ID (주소 바뀌어도 유지)],
  [미들박스 가시성], [포트·플래그·시퀀스 번호], [포트, 롱/숏 헤더 구분, 연결 ID],
)

== QUIC을 이루는 네 가지 추상

=== 패킷과 프레임

QUIC의 전송 단위는 UDP 데이터그램 안에 든 *패킷* 이고, 패킷 안에는 하나 이상의 *프레임* 이 들어 있다. 한 UDP 데이터그램에 여러 QUIC 패킷을 이어 붙이는 것(coalescing)도 가능해, 핸드셰이크 중에는 Initial 패킷과 Handshake 패킷이 하나의 데이터그램으로 함께 날아가곤 한다.

패킷에는 *롱 헤더* 와 *숏 헤더* 두 종류가 있다. 롱 헤더는 연결 수립 단계에서 쓰이며 버전, 목적지·출발지 연결 ID를 명시적으로 담는다. Initial, 0-RTT, Handshake, Retry가 롱 헤더 패킷이다. 연결이 수립되면 오버헤드를 줄인 숏 헤더(1-RTT 패킷)로 바뀐다. 숏 헤더에는 목적지 연결 ID와 암호화된 패킷 번호만 남는다.

프레임은 실제 의미를 실어 나른다. 대표적인 것만 추리면 다음과 같다.

#table(
  columns: (auto, 1fr),
  [프레임], [역할],
  [`CRYPTO`], [TLS 핸드셰이크 메시지를 운반(스트림 0과 별개의 전용 공간)],
  [`STREAM`], [스트림 ID, 오프셋, 길이, FIN 비트와 함께 애플리케이션 데이터],
  [`ACK`], [받은 패킷 번호 범위. ACK 지연 시간까지 보고해 RTT 추정을 정확히 한다],
  [`MAX_DATA` / `MAX_STREAM_DATA`], [연결·스트림 수준 흐름 제어 크레딧],
  [`MAX_STREAMS`], [상대가 열 수 있는 스트림 개수 상한],
  [`RESET_STREAM` / `STOP_SENDING`], [스트림 하나만 비정상 종료],
  [`NEW_CONNECTION_ID`], [예비 연결 ID 공급(이주·프라이버시)],
  [`PATH_CHALLENGE` / `PATH_RESPONSE`], [새 경로의 도달성 검증],
  [`CONNECTION_CLOSE`], [오류 코드와 함께 연결 종료],
  [`DATAGRAM`], [신뢰성 없는 애플리케이션 데이터(RFC 9221)],
)

TCP와 가장 크게 다른 점은 *패킷 번호와 데이터 오프셋의 분리* 다. TCP는 시퀀스 번호가 곧 바이트 위치라서, 재전송한 세그먼트와 원래 세그먼트를 ACK만 보고는 구별할 수 없다(재전송 모호성). QUIC 패킷 번호는 단조 증가만 하고 절대 재사용되지 않는다. 손실된 데이터는 *새 번호의 패킷* 에 같은 STREAM 오프셋으로 다시 실린다. 그래서 RTT 표본이 언제나 정확하고, 손실 감지 알고리즘(RFC 9002)이 훨씬 단순해진다.

=== 스트림

스트림은 연결 안의 독립된 순서 있는 바이트 흐름이다. 스트림 ID 하위 2비트가 개시자(클라이언트/서버)와 방향(양방향/단방향)을 나타낸다. 클라이언트 개시 양방향 스트림은 0, 4, 8, …, 서버 개시 양방향은 1, 5, 9, …다. 스트림을 여는 데 별도 핸드셰이크가 없다. 새 ID로 STREAM 프레임을 보내는 순간 스트림이 생긴다. 이 가벼움 덕분에 HTTP/3는 요청 하나에 스트림 하나를 쓴다.

스트림이 가볍다는 것은 공격자에게도 가볍다는 뜻이다. 그래서 QUIC은 `MAX_STREAMS` 로 상대가 열 수 있는 스트림 수를 처음부터 제한한다. 예제 서버가 `max_concurrent_bidi_streams(64)` 를 설정하는 이유가 이것이다.

=== 연결 ID와 연결 이주

TCP 연결은 (출발지 IP, 출발지 포트, 목적지 IP, 목적지 포트) 4-튜플로 식별된다. 스마트폰이 Wi-Fi에서 LTE로 옮겨 가면 출발지 IP가 바뀌고, 연결은 끊어진다. NAT가 유휴 매핑을 지우고 포트를 새로 할당해도 마찬가지다.

QUIC 연결은 양 끝점이 서로에게 발급한 *연결 ID* 로 식별된다. 주소가 바뀌어도 같은 연결 ID를 단 패킷이 오면 서버는 같은 연결로 인식하고, `PATH_CHALLENGE` 로 새 경로를 검증한 뒤 통신을 이어 간다. 이것이 *연결 이주(connection migration)* 다. 경로를 바꿀 때는 새 연결 ID로 갈아타서, 망 관찰자가 두 경로의 트래픽을 같은 사용자로 엮지 못하게 한다.

로드밸런서 관점에서 연결 ID는 새로운 숙제를 던진다. 4-튜플 해시로 백엔드를 고르던 L4 로드밸런서는 이주한 연결을 엉뚱한 서버로 보낸다. 그래서 QUIC-LB 초안처럼 연결 ID 안에 서버 식별 정보를 (암호화해) 심어 두고 로드밸런서가 이를 읽어 라우팅하는 방식이 쓰인다.

=== 연결

연결은 위 모든 것을 담는 그릇이다. 암호 컨텍스트(Initial, Handshake, 1-RTT 키 세트), 혼잡 제어 상태, 흐름 제어 크레딧, 스트림 테이블, 연결 ID 목록을 가진다. quinn에서는 `quinn::Connection` 이 이 상태의 핸들이며, `Clone` 이 저렴해 여러 태스크가 한 연결을 공유하는 것이 자연스럽다.

== 핸드셰이크: 1-RTT, 0-RTT, Retry

=== 1-RTT 핸드셰이크

QUIC은 TLS 1.3의 레코드 계층을 쓰지 않는다. TLS 라이브러리는 핸드셰이크 메시지를 만들고 키를 내놓는 역할만 하고, 그 메시지는 QUIC의 `CRYPTO` 프레임에 실려 간다(RFC 9001). 암호화 수준은 네 단계로 나뉜다.

/ Initial: 클라이언트가 고른 목적지 연결 ID에서 *공개적으로* 유도되는 키. 기밀성은 없고, 경로상의 엉뚱한 장비가 패킷을 조작하지 못하게 하는 무결성 장치일 뿐이다.
/ 0-RTT: 재방문 시 이전 세션의 PSK에서 유도한 키. 재생 공격에 취약하다.
/ Handshake: ServerHello 이후 (EC)DHE 공유 비밀에서 유도한 키.
/ 1-RTT: 핸드셰이크 완료 후 애플리케이션 데이터용 키.

클라이언트의 첫 Initial 패킷은 반드시 1200바이트 이상으로 패딩해야 한다. 이유는 뒤에서 다룰 증폭 공격 방어와 관련이 있고, 동시에 경로가 최소 1200바이트 데이터그램을 통과시키는지 검증하는 효과도 있다. 포스트 양자 키 공유(X25519MLKEM768)를 쓰면 ClientHello 자체가 1200바이트를 넘어 Initial 패킷이 둘로 쪼개지기도 한다.

#fig("/figures/p10/ch77-quic-handshake.svg", [QUIC 1-RTT 핸드셰이크. 점선은 서버가 주소 검증을 요구할 때 끼어드는 Retry 왕복이다.])

서버는 첫 응답에서 Initial(ServerHello), Handshake(EncryptedExtensions, Certificate, CertificateVerify, Finished)를 한 번에 보내고, 이 시점에 이미 1-RTT 키를 가지므로 서버 쪽 애플리케이션 데이터("0.5-RTT 데이터")도 함께 보낼 수 있다. 클라이언트는 Finished를 보내는 패킷에 첫 요청을 실어 보낸다. 결과적으로 TCP+TLS 1.3이 2 RTT 걸리던 첫 요청이 1 RTT로 줄어든다.

=== 0-RTT와 재생 공격

재방문 클라이언트는 이전 연결에서 받은 세션 티켓으로 첫 비행(flight)에 바로 애플리케이션 데이터를 실을 수 있다. 지연은 0 RTT가 되지만 대가가 있다. 0-RTT 데이터는 서버의 새 무작위값과 섞이지 않은 키로 암호화되므로, 공격자가 패킷을 녹화해 두었다가 다시 보내면 서버는 이를 정상 요청으로 처리할 수 있다. "계좌 이체 POST"가 두 번 실행될 수 있다는 뜻이다.

그래서 0-RTT에는 멱등(idempotent) 요청만 허용하는 것이 원칙이다. HTTP/3 구현은 0-RTT로 받은 요청에 `Early-Data: 1` 헤더를 붙여 백엔드가 판단하게 하고(RFC 8470), 백엔드는 위험한 요청에 `425 Too Early` 로 답한다. 금융·공공 시스템처럼 재생이 치명적인 서비스는 0-RTT를 아예 끄는 편이 낫다. 예제는 0-RTT를 쓰지 않는다. quinn에서 0-RTT를 쓰려면 클라이언트가 `Connecting::into_0rtt()` 를 명시적으로 호출해야 하므로 실수로 켜질 일은 없다.

=== 증폭 공격과 Retry

UDP 기반 프로토콜의 고질병은 *반사·증폭 공격* 이다. 공격자가 피해자 IP로 출발지를 위조한 작은 요청을 보내면, 서버는 큰 응답을 피해자에게 쏟아붓는다. DNS, NTP, memcached가 수백 배 증폭으로 악용됐다. QUIC 서버의 첫 응답에는 인증서 체인이 들어 있어 수 KB에 이르므로 같은 위험이 있다.

QUIC은 두 단계로 막는다. 첫째, *3배 제한(anti-amplification limit)* 이다. 서버는 클라이언트 주소를 검증하기 전까지 받은 바이트의 3배를 넘게 보낼 수 없다. 클라이언트 첫 패킷을 1200바이트 이상으로 강제하는 것이 이 때문이다. 3600바이트 안에 인증서 체인이 다 들어가지 않으면 서버는 클라이언트의 다음 패킷을 기다린다. 인증서 체인을 작게(ECDSA 키, 짧은 체인, 인증서 압축 RFC 8879) 유지하는 것이 QUIC 성능 튜닝의 첫 항목이 되는 이유다.

둘째, *Retry* 다. 서버가 부하 상태이거나 위조가 의심되면, 상태를 하나도 만들지 않고 Retry 패킷에 암호화된 토큰만 담아 돌려보낸다. 토큰에는 클라이언트 주소와 시각이 들어 있고 서버만 아는 키로 봉인된다. 진짜 클라이언트는 토큰을 실어 Initial을 다시 보내고, 서버는 토큰을 검증해 주소가 진짜임을 확인한다. TCP의 SYN 쿠키와 같은 발상이며, 대가는 1 RTT 추가다.

quinn에서는 `Endpoint::accept()` 가 돌려주는 `Incoming` 에 대해 `incoming.remote_address_validated()` 로 검증 여부를 확인하고, 검증되지 않았으면 `incoming.retry()` 를 호출하는 식으로 정책을 짠다. 예제 서버는 단순화를 위해 바로 `await` 하지만, 해당 지점에 주석을 남겨 두었다. 공개 서비스라면 "동시 핸드셰이크 수가 임계값을 넘으면 Retry"처럼 부하 기반 정책을 쓰는 것이 일반적이다.

== 데이터그램 확장 (RFC 9221)

스트림은 신뢰성과 순서를 보장한다. 하지만 실시간 음성, 게임 상태, 터널링된 IP 패킷처럼 늦게 오느니 안 오는 게 나은 데이터도 있다. RFC 9221의 `DATAGRAM` 프레임은 QUIC 연결의 암호화와 혼잡 제어는 그대로 누리되 재전송은 하지 않는 데이터를 실어 나른다.

데이터그램은 한 QUIC 패킷 안에 들어가야 하므로 크기 상한이 있고, 이 값은 경로 MTU와 상대가 광고한 `max_datagram_frame_size` 전송 파라미터에 따라 정해진다. quinn에서는 `Connection::max_datagram_size()` 가 현재 보낼 수 있는 최대 크기를 `Option<usize>` 로 돌려주며, 상대가 확장을 지원하지 않으면 `None` 이다. 예제 테스트 `datagram_echo` 가 맨 먼저 이 값이 `Some` 인지 확인하는 이유다.

MASQUE(RFC 9298, CONNECT-UDP)와 HTTP/3 위 IP 터널(RFC 9484)이 데이터그램을 사용하는 대표 사례다. iCloud Private Relay나 기업용 ZTNA 제품 일부가 이 구조를 따른다. 망 보안 담당자에게 이는 "443/UDP 안에 임의의 UDP·IP 트래픽이 숨을 수 있다"는 의미이기도 하다.

#table(
  columns: (auto, 1fr, 1fr),
  [성질], [스트림], [데이터그램],
  [신뢰성], [재전송으로 보장], [없음(손실 시 그대로 유실)],
  [순서], [스트림 안에서 보장], [보장 안 함],
  [크기], [무제한(흐름 제어 범위 안)], [한 패킷 이하],
  [흐름 제어], [스트림·연결 크레딧], [없음(혼잡 제어만 적용)],
  [quinn API], [`open_bi`, `accept_bi`, `read_to_end`], [`send_datagram`, `read_datagram`],
)

== quinn의 구조

quinn은 세 층으로 나뉜다. `quinn-proto` 는 입출력이 전혀 없는 순수 상태 기계로, 받은 데이터그램과 현재 시각을 넣으면 보낼 데이터그램과 타이머를 돌려준다. `quinn-udp` 는 GSO/GRO, ECN, 소스 주소 지정 같은 플랫폼별 UDP 최적화를 담당한다. 그리고 우리가 쓰는 `quinn` 이 이 둘을 tokio 위에서 묶어 `async` API를 제공한다. 78장의 BGP FSM을 입출력과 분리해 설계하는 것도 같은 철학이다. 상태 기계가 순수하면 시간을 흉내 내는 테스트, 퍼징, 다른 런타임으로의 이식이 모두 쉬워진다.

주요 타입은 다음과 같다.

/ `Endpoint`: UDP 소켓 하나와 그 위의 모든 연결. 서버이자 클라이언트가 될 수 있다.
/ `ServerConfig` / `ClientConfig`: 암호 설정(rustls)과 전송 설정(`TransportConfig`)의 묶음.
/ `Incoming` → `Connecting` → `Connection`: 들어온 연결 시도, 핸드셰이크 중인 연결, 수립된 연결.
/ `SendStream` / `RecvStream`: 스트림의 송신·수신 반쪽.

== 코드 읽기

전체 코드는 다음과 같다. 이어서 부분별로 살펴본다.

#raw(read("/code/crates/ch77-quicecho/src/lib.rs"), lang: "rust", block: true)

=== 의존성과 기능 플래그

```toml
quinn = { version = "0.11.11", default-features = false,
          features = ["runtime-tokio", "rustls-ring", "log"] }
rustls = { version = "0.23.46", default-features = false, features = ["ring", "std"] }
rcgen = "0.13.2"
```

quinn과 rustls 모두 기본 기능을 끄고 `ring` 암호 백엔드를 명시했다. rustls 0.23의 기본 백엔드는 aws-lc-rs인데, 빌드에 CMake와 C 컴파일러가 필요하다. 교재 예제는 어떤 환경에서도 `cargo test` 가 통과해야 하므로 순수 Rust 빌드에 가까운 ring을 택했다. 실무에서는 FIPS 인증이 필요하면 aws-lc-rs의 FIPS 모드를, 그렇지 않으면 성능이 좋은 쪽을 고른다. 중요한 것은 *한 프로세스 안에서 백엔드를 섞지 않는 것* 이다. 두 백엔드가 모두 켜지면 rustls는 기본 프로바이더를 고르지 못해 런타임에 패닉하므로, 예제처럼 `builder_with_provider` 로 명시하는 습관을 들이자.

=== 서버 설정

```rust
let mut tls = rustls::ServerConfig::builder_with_provider(
        Arc::new(rustls::crypto::ring::default_provider()))
    .with_protocol_versions(&[&rustls::version::TLS13])?
    .with_no_client_auth()
    .with_single_cert(vec![cert.clone()], key)?;
tls.alpn_protocols = vec![ALPN.to_vec()];
let crypto = quinn::crypto::rustls::QuicServerConfig::try_from(tls)?;
```

세 가지가 핵심이다. 첫째, QUIC은 TLS 1.3 전용이므로 버전을 1.3으로 고정한다. 1.2를 넣으면 `QuicServerConfig::try_from` 이 실패한다. 둘째, ALPN을 반드시 설정한다. QUIC은 ALPN 협상을 필수로 요구하며(RFC 9001 §8.1), 서로 맞는 프로토콜이 없으면 핸드셰이크가 `no_application_protocol` 경보로 끝난다. 예제는 `tn-echo/1` 이라는 자체 식별자를 쓴다. HTTP/3라면 `h3` 다. 셋째, `rcgen` 으로 만든 자체 서명 인증서를 쓴다. 테스트에서는 클라이언트가 이 인증서를 신뢰 루트로 직접 등록하므로 공인 CA가 필요 없다.

=== 전송 설정: 자원 상한

```rust
let mut t = TransportConfig::default();
t.max_concurrent_bidi_streams(VarInt::from_u32(64));
t.max_concurrent_uni_streams(VarInt::from_u32(0));
t.max_idle_timeout(Some(Duration::from_secs(10).try_into()?));
t.datagram_receive_buffer_size(Some(64 * 1024));
```

`TransportConfig` 는 상대에게 광고할 전송 파라미터와 로컬 동작을 정한다. 이 값들은 성능 손잡이이면서 동시에 방어선이다.

- 양방향 스트림 동시 64개, 단방향 0개. 쓰지 않는 기능은 0으로 닫아 공격면을 줄인다.
- 유휴 타임아웃 10초. 양쪽이 각자 광고한 값 중 작은 쪽이 적용된다. `VarInt` 범위를 넘는 값은 `try_into` 에서 실패하므로 `?` 로 처리했다.
- 데이터그램 수신 버퍼 64 KiB. 애플리케이션이 `read_datagram` 을 늦게 부르면 넘치는 데이터그램은 버려진다. 버퍼를 무한히 키우지 않는 것이 핵심이다.

이 밖에도 `stream_receive_window`, `receive_window`, `send_window` 로 흐름 제어 창을 조정하고, `congestion_controller_factory` 로 Cubic, NewReno, BBR을 고를 수 있다. 82장에서 이런 손잡이를 측정과 함께 다룬다.

=== 클라이언트 설정

```rust
let mut roots = rustls::RootCertStore::empty();
roots.add(trusted)?;
let mut tls = rustls::ClientConfig::builder_with_provider(...)
    .with_protocol_versions(&[&rustls::version::TLS13])?
    .with_root_certificates(roots)
    .with_no_client_auth();
tls.alpn_protocols = vec![ALPN.to_vec()];
Ok(ClientConfig::new(Arc::new(QuicClientConfig::try_from(tls)?)))
```

빈 루트 저장소에 서버 인증서 하나만 넣는다. 인증서 고정(pinning)과 같은 효과다. 인터넷 서비스에 접속하는 클라이언트라면 `webpki-roots` 나 `rustls-native-certs` 로 공인 루트를 채운다. 인터넷 예제 코드에서 흔히 보이는 "인증서 검증을 건너뛰는 `ServerCertVerifier`" 는 절대 복사해 쓰지 말자. 테스트에서도 예제처럼 진짜 인증서를 만들어 신뢰하는 편이 훨씬 안전하고, 어렵지도 않다.

=== 서버 루프: 연결마다 태스크, 스트림마다 태스크

```rust
while let Some(incoming) = endpoint.accept().await {
    tokio::spawn(async move {
        match incoming.await {
            Ok(conn) => { if let Err(e) = handle_conn(conn).await { ... } }
            Err(e) => eprintln!("handshake failed: {e}"),
        }
    });
}
```

72장의 TCP accept 루프와 모양이 같다. 차이는 `accept()` 가 돌려주는 것이 아직 핸드셰이크 전인 `Incoming` 이라는 점이다. 핸드셰이크는 `await` 하는 순간 진행되므로, 반드시 별도 태스크 안에서 기다려야 accept 루프가 느린 클라이언트에 막히지 않는다. 엔드포인트가 닫히면 `accept()` 가 `None` 을 돌려주어 루프가 끝난다.

`handle_conn` 은 두 가지 일을 한다. 데이터그램 에코 태스크를 따로 띄우고, 스트림 수락 루프를 돈다.

```rust
let (mut send, mut recv) = match conn.accept_bi().await {
    Ok(s) => s,
    Err(quinn::ConnectionError::ApplicationClosed(_)) => return Ok(()),
    Err(e) => return Err(e.into()),
};
tokio::spawn(async move {
    let msg = recv.read_to_end(MAX_MSG).await?;
    ...
    send.write_all(&reply).await?;
    send.finish()?;
    Ok::<_, BoxErr>(())
});
```

스트림마다 태스크를 띄우는 것이 QUIC다운 설계다. 한 스트림의 처리가 느려도 다른 스트림이 영향을 받지 않는다. TCP 위 HTTP/2에서 애플리케이션이 직접 하던 일을 전송 계층이 해 주는 셈이다. 상대가 `close` 로 정상 종료하면 `ApplicationClosed` 가 오므로 오류가 아닌 정상 종료로 처리한다.

`read_to_end(MAX_MSG)` 의 인자는 *상한* 이다. 상대가 그보다 많이 보내면 `ReadToEndError::TooLong` 으로 실패한다. 인자 없는 "끝까지 읽기"를 제공하지 않는 것은 quinn의 의도적인 설계로, 공격자가 끝없는 스트림으로 메모리를 소진시키는 것을 막는다. 응답을 다 쓴 뒤 `finish()` 를 호출해 FIN을 보낸다. quinn 0.11에서 `finish()` 는 동기 함수다. 이전 판(0.10)은 `async` 였으므로, 오래된 예제를 옮길 때 자주 걸리는 부분이다. 송신 데이터가 실제로 상대에게 확인됐는지 알고 싶다면 `send.stopped().await` 를 쓴다.

=== 클라이언트: 연결과 스트림 열기

```rust
let mut ep = Endpoint::client("127.0.0.1:0".parse()?)?;
ep.set_default_client_config(client_config(cert)?);
let conn = ep.connect(server, "localhost")?.await?;
```

`connect` 의 두 번째 인자 `"localhost"` 는 SNI이자 인증서 검증 대상 이름이다. `rcgen` 으로 만든 인증서의 SAN이 `localhost` 이므로 일치한다. IP 주소로 접속하더라도 이름 검증은 이 문자열로 한다는 점을 기억하자. `connect` 자체는 동기 호출로 설정 오류만 검사하고, 실제 핸드셰이크는 돌려받은 `Connecting` 을 `await` 할 때 일어난다.

```rust
pub async fn echo(conn: &Connection, msg: &[u8]) -> Result<Vec<u8>, BoxErr> {
    let (mut send, mut recv) = conn.open_bi().await?;
    send.write_all(msg).await?;
    send.finish()?;
    Ok(recv.read_to_end(MAX_MSG + 16).await?)
}
```

`open_bi()` 가 `async` 인 이유는 서버가 허용한 동시 스트림 수(`MAX_STREAMS`)를 다 쓰면 크레딧이 생길 때까지 기다리기 때문이다. 흥미로운 사실 하나는, `open_bi()` 만으로는 상대가 스트림을 알 수 없다는 것이다. 스트림은 첫 STREAM 프레임이 도착해야 생긴다. 그래서 서버의 `accept_bi()` 는 클라이언트가 첫 바이트를 쓴 뒤에야 깨어난다. 데이터 없이 스트림만 열어 두고 서버의 응답을 기다리는 프로토콜을 설계하면 영원히 멈춘다. 초보자가 가장 자주 겪는 QUIC 함정이다.

=== 데이터그램

```rust
conn.send_datagram(Bytes::from_static(msg))?;
Ok(tokio::time::timeout(Duration::from_secs(2), conn.read_datagram()).await??)
```

`send_datagram` 은 동기 함수이며, 혼잡 창이 부족하거나 크기가 너무 크면 즉시 오류를 낸다. 데이터그램은 손실될 수 있으므로 응답 대기에는 반드시 타임아웃을 건다. 루프백에서는 손실이 거의 없지만, 실망(網)에서 이 코드를 쓴다면 재시도나 손실 허용 로직이 필요하다.

== 테스트로 확인하기

```sh
$ cd code && cargo test -p ch77-quicecho
running 4 tests
test tests::untrusted_cert_is_rejected ... ok
test tests::datagram_echo ... ok
test tests::stream_echo ... ok
test tests::many_streams_one_connection ... ok
```

/ `stream_echo`: 가장 기본적인 왕복. 마지막에 `conn.close(0, b"bye")` 로 애플리케이션 오류 코드 0과 사유 문자열을 담은 `CONNECTION_CLOSE` 를 보낸다.
/ `many_streams_one_connection`: 한 연결에서 32개 스트림을 동시에 연다. 서버의 동시 스트림 상한(64) 안이므로 모두 즉시 열린다. 상한을 8로 낮춰 보면, 테스트는 여전히 통과하지만 스트림이 차례로 열리며 시간이 늘어나는 것을 관찰할 수 있다. 마지막에 `handshake_data()` 에서 협상된 ALPN이 `tn-echo/1` 인지 확인한다.
/ `datagram_echo`: 데이터그램 확장 협상과 왕복.
/ `untrusted_cert_is_rejected`: 다른 자체 서명 인증서를 신뢰하는 클라이언트는 핸드셰이크에 실패해야 한다. "실패해야 하는 경우"를 테스트하는 것은 보안 코드에서 성공 경로만큼 중요하다.

모든 테스트는 `127.0.0.1:0` 에 바인딩해 운영체제가 고른 임시 포트를 쓴다. 병렬로 실행돼도 충돌하지 않고, 외부 네트워크나 관리자 권한이 필요 없다.

=== 패킷 관찰

QUIC은 암호화되어 있으므로 Wireshark로 보아도 롱 헤더의 버전과 연결 ID 정도만 보인다. 디버깅을 위해 키를 내보내려면 rustls의 `KeyLogFile` 을 `tls.key_log` 에 설정하고 `SSLKEYLOGFILE` 환경 변수를 지정한다. Wireshark에 이 파일을 지정하면 QUIC 프레임까지 해독된다. 또 하나의 강력한 도구는 qlog(구조화된 QUIC 이벤트 로그)와 qvis 시각화 도구다. 혼잡 창, RTT, 손실 이벤트를 시간축에 그려 주어 성능 문제 분석에 필수다.

#note("키 로그는 운영에서 끈다")[
  `SSLKEYLOGFILE` 은 세션 키를 평문으로 파일에 쓴다. 이 파일을 가진 사람은 녹화된 트래픽을 모두 해독할 수 있다. 개발 빌드에서만 켜고, 운영 바이너리에서는 코드 경로 자체를 기능 플래그로 제거하는 것이 안전하다.
]

== 손실 복구와 혼잡 제어 (RFC 9002)

=== 손실 감지

QUIC은 TCP의 경험을 정리해 손실 감지를 두 가지 규칙으로 단순화했다. *패킷 임계값* 규칙은 어떤 패킷보다 3개 이상 뒤에 보낸 패킷이 확인됐는데 그 패킷이 확인되지 않았다면 손실로 본다. TCP의 "중복 ACK 3개"에 해당한다. *시간 임계값* 규칙은 더 나중에 보낸 패킷이 확인된 뒤 `9/8 × max(smoothed_rtt, latest_rtt)` 가 지나도 확인되지 않으면 손실로 본다. 패킷 번호가 재사용되지 않으므로 두 규칙 모두 모호함 없이 동작한다.

ACK 프레임은 받은 패킷 번호를 *범위* 로 보고하며, 범위 개수에 사실상 제한이 없다. TCP SACK 옵션이 헤더 공간 때문에 블록 4개 정도로 제한되던 것과 대조적이다. 또 ACK에는 수신자가 ACK를 일부러 늦춘 시간(`ack_delay`)이 들어 있어서, 송신자는 이를 빼고 순수한 경로 RTT를 계산한다.

=== PTO: 프로브 타임아웃

TCP의 재전송 타임아웃(RTO)은 만료되면 혼잡 창을 1로 줄이는 강한 조치였다. QUIC은 이를 *PTO(Probe Timeout)* 로 바꿨다. PTO가 만료되면 손실로 단정하지 않고 탐침 패킷 한두 개를 보내 ACK를 유도한다. 실제 손실 판정은 ACK가 도착한 뒤 위의 두 규칙으로 내린다. 덕분에 꼬리 손실(tail loss), 즉 마지막 몇 패킷이 사라져 중복 ACK조차 생기지 않는 상황에서도 빠르게 회복한다.

=== 혼잡 제어 알고리즘의 선택

RFC 9002는 NewReno 계열 알고리즘을 기준으로 기술하지만, 혼잡 제어는 송신자 단독의 결정이라 구현마다 자유롭게 고를 수 있다. 사용자 공간에 있으니 커널 업데이트 없이 알고리즘을 바꾸고 실험할 수 있다는 것이 QUIC의 큰 장점이다. quinn은 `congestion::CubicConfig`(기본), `NewRenoConfig`, `BbrConfig`(실험적)를 제공한다.

```rust
use quinn::congestion::BbrConfig;
let mut t = TransportConfig::default();
t.congestion_controller_factory(Arc::new(BbrConfig::default()));
```

손실 기반인 Cubic은 버퍼가 깊은 경로에서 큐를 가득 채워 지연을 키우는 경향이 있고, 모델 기반인 BBR은 대역폭과 최소 RTT를 추정해 큐를 짧게 유지한다. 어느 쪽이 나은지는 경로 특성에 따라 다르므로 82장에서 다루는 방식대로 측정해서 결정해야 한다.

=== 흐름 제어

QUIC의 흐름 제어는 두 층이다. 스트림마다 `MAX_STREAM_DATA` 로 "이 스트림에서 오프셋 N까지 보내도 좋다"는 크레딧을 주고, 연결 전체에 `MAX_DATA` 로 총량 크레딧을 준다. 수신 애플리케이션이 데이터를 읽어 가면 quinn이 자동으로 크레딧을 늘려 보낸다. 대역폭 지연 곱(BDP)이 큰 경로, 예를 들어 1 Gbit/s × 100 ms = 12.5 MB에서 창이 이보다 작으면 처리량이 창 크기에 묶인다. `stream_receive_window` 와 `receive_window` 를 BDP에 맞춰 키우는 것이 장거리 대용량 전송의 첫 튜닝이다. 반대로 창을 키우면 연결당 최대 메모리 사용량도 커지므로, 동시 연결 수와 곱해 서버 메모리 예산을 넘지 않는지 계산해야 한다.

== HTTP/3로 가는 길

이 장의 예제는 자체 ALPN `tn-echo/1` 을 썼지만, 같은 구조 위에 HTTP/3(RFC 9114)가 올라간다. HTTP/3는 요청마다 클라이언트 개시 양방향 스트림 하나를 쓰고, 제어용 단방향 스트림과 헤더 압축 QPACK(RFC 9204)용 단방향 스트림 두 개를 추가로 연다. HTTP/2의 HPACK이 순서 보장을 전제로 했기 때문에, 스트림 간 순서가 없는 QUIC에서는 HOL을 다시 만들지 않도록 QPACK이 새로 설계됐다. Rust에서는 `h3` 와 `h3-quinn` 크레이트가 quinn 위에 HTTP/3를 구현하고, `reqwest` 도 실험적 HTTP/3 기능을 제공한다.

브라우저는 처음부터 QUIC으로 접속하지 않는다. TCP로 받은 응답의 `Alt-Svc: h3=":443"` 헤더나 DNS의 HTTPS 레코드(RFC 9460)를 보고 다음 연결부터 QUIC을 시도하며, 실패하면 조용히 TCP로 돌아간다. 이 "행복한 경주(happy eyeballs)" 덕분에 UDP가 막힌 망에서도 서비스는 동작하지만, 반대로 운영자는 QUIC이 실제로 쓰이고 있는지 측정하지 않으면 알 수 없다.

== 운영 환경에서의 QUIC

=== UDP 성능과 커널 오프로드

QUIC 구현이 사용자 공간에 있다는 것은 패킷마다 시스템 콜이 필요하다는 뜻이다. TCP는 커널이 세그먼트 분할(TSO)과 병합(GRO)을 해 주지만 UDP는 그렇지 않았다. 이를 메우는 것이 리눅스의 UDP GSO(`UDP_SEGMENT`)와 GRO, `sendmmsg`/`recvmmsg` 다. quinn-udp는 이 기능들을 자동으로 쓴다. 대역폭이 큰 서버에서 QUIC의 CPU 비용은 여전히 TCP+TLS보다 높은 편이며, 그 차이를 줄이는 것이 각 구현의 주요 과제다.

=== 방화벽과 가시성

많은 기업망이 443/UDP를 막아 브라우저가 TCP로 폴백하도록 만든다. 이유는 두 가지다. 하나는 TLS 가시성 장비(SSL 복호화 프록시)가 QUIC을 해석하지 못하기 때문이고, 다른 하나는 상태 기반 방화벽이 UDP 흐름의 시작과 끝을 TCP처럼 명확히 알 수 없기 때문이다. 망 분리 환경의 정책 담당자라면 "QUIC을 허용할 것인가"를 명시적으로 결정하고, 허용한다면 엔드포인트 쪽(EDR, 브라우저 정책)에서 가시성을 확보하는 방향을 고려해야 한다.

=== 버전 협상과 GREASE

QUIC은 처음부터 버전 협상을 설계에 넣었다. 서버가 모르는 버전을 받으면 Version Negotiation 패킷으로 지원 목록을 돌려준다. 또한 구현들은 일부러 예약된 의미 없는 버전·전송 파라미터 값(GREASE)을 섞어 보내, 미들박스가 특정 값에 의존하지 못하게 한다. QUIC v2(RFC 9369)가 기능상 v1과 거의 같은데도 정의된 것도 경직화 방지 목적이 크다.

#practice("CDN과 모바일 앱의 HTTP/3 전환")[
  대형 CDN과 포털, 동영상 서비스는 HTTP/3를 기본으로 켜고 `Alt-Svc` 헤더로 클라이언트를 QUIC으로 유도한다. 전환 후 보고되는 공통 효과는 고손실 모바일 망에서의 재버퍼링 감소와 첫 바이트 시간 단축이다. 반면 운영팀이 겪는 공통 문제도 있다. (1) 일부 기업망·공공 와이파이가 UDP를 막아 폴백 비율을 모니터링해야 하고, (2) L4 로드밸런서가 연결 ID를 이해하지 못해 이주한 연결이 끊기며, (3) CPU 사용량이 같은 트래픽의 TCP 대비 높게 나온다. 사내 서비스에 QUIC을 도입할 때는 폴백 경로를 반드시 남겨 두고, 클라이언트 측 지표(HTTP/3 성공률, 핸드셰이크 시간)를 먼저 수집하는 것이 순서다.
]

#security("QUIC 서버 방어 체크리스트")[
  - *증폭*: 3배 제한은 프로토콜이 강제하지만, 인증서 체인을 작게 유지해 추가 왕복을 줄인다. 부하가 높을 때는 `Incoming::retry()` 로 주소 검증을 강제한다.
  - *자원 고갈*: 동시 스트림 수, 흐름 제어 창, 유휴 타임아웃, `read_to_end` 상한을 모두 명시한다. 기본값을 믿지 말고 서비스 특성에 맞춘다.
  - *0-RTT 재생*: 멱등하지 않은 요청에는 0-RTT를 쓰지 않는다. 확신이 없으면 끈다.
  - *인증서 검증*: 검증을 건너뛰는 코드를 테스트용이라도 남기지 않는다. 예제처럼 자체 CA나 고정 인증서를 쓴다.
  - *가시성*: 서버는 연결 ID, 원격 주소, 핸드셰이크 결과, 종료 코드를 구조화 로그로 남긴다. 네트워크 장비가 볼 수 없는 만큼 엔드포인트 로그가 유일한 근거가 된다.
]

== 요약

- QUIC은 TCP의 HOL 블로킹, 핸드셰이크 지연, 경직화를 해결하기 위해 전송 계층을 UDP 위 사용자 공간으로 옮긴 프로토콜이다.
- 패킷 번호와 스트림 오프셋을 분리해 재전송 모호성을 없앴고, 스트림 단위 순서 보장으로 HOL을 국한한다.
- 연결 ID 덕분에 주소가 바뀌어도 연결이 유지되지만, 로드밸런서 설계에는 새 과제가 생긴다.
- 핸드셰이크는 TLS 1.3과 합쳐져 1 RTT, 재방문 시 0 RTT이며, 0-RTT는 재생 공격에 취약하다.
- 증폭 공격은 3배 제한과 Retry 토큰으로 막는다.
- quinn은 순수 상태 기계(quinn-proto) 위에 tokio API를 얹은 구조이며, `TransportConfig` 의 상한 값들이 곧 방어선이다.

#exercises(
  [예제 서버에 "동시 핸드셰이크 수가 100을 넘으면 `Incoming::retry()` 를 호출"하는 정책을 추가하고, 주소가 검증된 연결만 바로 수락되는지 테스트로 확인하라.],
  [`max_concurrent_bidi_streams` 를 4로 낮춘 뒤 `many_streams_one_connection` 의 실행 시간을 측정하라. `open_bi()` 가 기다리는 이유를 `MAX_STREAMS` 프레임 관점에서 설명하라.],
  [클라이언트가 `open_bi()` 만 하고 아무것도 쓰지 않은 채 응답을 기다리면 어떻게 되는가? 직접 실험하고, 프로토콜 설계에서 이를 피하는 방법을 제시하라.],
  [`SSLKEYLOGFILE` 을 지원하도록 예제를 수정하고(테스트 빌드에서만), Wireshark로 루프백 트래픽을 해독해 CRYPTO·STREAM·ACK·DATAGRAM 프레임을 확인하라.],
  [`read_to_end` 의 상한을 넘는 메시지를 보내면 서버 태스크에서 어떤 오류가 나는가? 이때 서버가 `STOP_SENDING` 을 보내 클라이언트에 알리도록 개선하라.],
  [사내망에서 443/UDP를 허용할지 결정하기 위한 검토서를 작성하라. 가시성, 폴백, 성능, 정책 측면을 포함하라.],
)
