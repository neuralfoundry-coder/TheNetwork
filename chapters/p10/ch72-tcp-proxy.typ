#import "../../style/theme.typ": *

= tokio로 만드는 TCP 프록시

#intro[
  - 비동기 런타임 tokio의 accept 루프와 태스크 모델
  - `copy_bidirectional` 로 양방향 릴레이 구현
  - 세마포어 기반 동시 연결 제한, 연결 타임아웃 — 보안 기본기
  - 테스트로 검증하는 네트워크 코드
]

== 목표 아키텍처

12장에서 본 TCP 연결을 이제 직접 다룬다. 만들 프로그램 `tnproxy` 는 L4 프록시다. 클라이언트 연결을 받아 업스트림 서버로 새 연결을 맺고 바이트를 그대로 중계한다. HAProxy, Envoy의 TCP 모드, 금융권 대외계의 중계 서버가 모두 이 구조를 출발점으로 한다.

#fig("/figures/p10/ch72-proxy-arch.svg", [tnproxy 구조: 연결마다 독립 태스크, 공통 보안 정책 계층])

== 전체 코드

예제는 `code/crates/ch72-tnproxy` 에 있으며 `cargo test -p tnproxy` 로 검증된다.

#raw(read("/code/crates/ch72-tnproxy/src/main.rs"), lang: "rust", block: true)

== 코드 읽기

/ accept 루프: `listener.accept().await` 는 커널 accept 큐에서 연결을 꺼낸다. 루프 자체는 절대 블록되지 않도록 실제 처리는 `tokio::spawn` 으로 넘긴다.
/ 세마포어: `try_acquire_owned` 가 실패하면 즉시 연결을 버린다. 대기시키지 않는 이유는 공격 상황에서 대기열 자체가 메모리 고갈 지점이 되기 때문이다.
/ 타임아웃: 업스트림이 SYN에 응답하지 않으면 OS 기본값으로 수십 초~2분을 기다린다. 5초 상한으로 자원 점유를 끊는다.
/ `set_nodelay`: Nagle 알고리즘을 끄고 작은 쓰기를 즉시 보낸다. 대화형 프로토콜 프록시에서 지연을 줄인다.

```sh
$ cargo run -p tnproxy -- 127.0.0.1:8080 example.com:80
$ curl -H 'Host: example.com' http://127.0.0.1:8080/
```

#security("프록시는 공격 표면이다")[
  오픈 프록시는 스팸·스캔의 발판이 된다. 운영 환경에서는 (1) 리슨 주소를 내부망으로 한정하고, (2) 업스트림을 고정 허용 목록으로 제한하며, (3) 연결당 유휴 타임아웃과 총 바이트 상한을 두고, (4) 출발지·바이트 수·지속시간을 구조화 로그로 남겨 SIEM에 보낸다. 이 로그는 8부에서 다룰 AI 기반 이상 탐지의 입력이 된다.
]

#note("확장 과제")[
  `tokio::io::copy_bidirectional` 를 직접 구현한 루프로 바꿔 바이트를 엿보면 L7 프록시가 된다. 76장에서 이 위에 TLS 종단(rustls)과 SNI 기반 라우팅을 얹는다.
]

== 요약

- tokio 프록시의 뼈대는 accept 루프 + 연결당 태스크 + 양방향 복사다.
- 동시 연결 제한과 타임아웃은 기능이 아니라 생존 조건이다.
- 네트워크 코드도 임시 포트(`:0`)와 에코 서버로 단위 테스트할 수 있다.

#exercises(
  [유휴 30초 동안 데이터가 없으면 연결을 끊도록 수정하라.],
  [업스트림 여러 개를 라운드로빈으로 분산하도록 확장하라.],
  [연결 거부 시 클라이언트가 RST와 FIN 중 무엇을 받는지 tcpdump로 확인하라.],
)
