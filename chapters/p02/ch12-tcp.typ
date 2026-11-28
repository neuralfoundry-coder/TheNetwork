#import "../../style/theme.typ": *

= TCP 심층 해부

#intro[
  - TCP가 신뢰성 없는 IP 위에서 "순서 보장·무손실 바이트 스트림"을 만드는 원리
  - 3-way 핸드셰이크와 4-way 종료, 11개 상태 전이
  - 흐름 제어(윈도우)와 혼잡 제어(Reno → CUBIC → BBR)
  - SYN Flood, RST 주입 등 TCP 계층 공격과 방어
]

== 왜 TCP인가

1974년 Vint Cerf와 Bob Kahn의 논문 「A Protocol for Packet Network Intercommunication」은 하나의 TCP를 제안했다. 이것이 1978년 IP와 TCP로 분리되면서 오늘날 인터넷의 "모래시계" 구조가 완성됐다. IP는 최선 노력(best-effort)으로 패킷을 던질 뿐이다. 패킷은 유실되고, 중복되고, 순서가 뒤바뀐다. TCP는 종단 호스트에서 이를 모두 복구한다. 이것이 *종단 간 원칙(end-to-end principle)* 이다. 망은 단순하게, 지능은 끝에.

현재 TCP의 표준은 2022년 RFC 793과 수십 개의 확장 문서를 통합한 *RFC 9293* 이다. QUIC이 확산된 2026년에도 인터넷 트래픽의 과반, 그리고 기업 내부·금융 대외계 트래픽의 거의 전부는 여전히 TCP 위에서 흐른다.

== 세그먼트 구조

#table(
  columns: (auto, auto, 1fr),
  [필드], [크기], [역할],
  [Source / Dest Port], [16 bit ×2], [소켓 식별(5-tuple의 일부)],
  [Sequence Number], [32 bit], [이 세그먼트 첫 바이트의 스트림 내 위치],
  [Ack Number], [32 bit], [다음에 받기를 기대하는 바이트 번호(누적 ACK)],
  [Data Offset / Flags], [4 + 12 bit], [헤더 길이, CWR·ECE·URG·ACK·PSH·RST·SYN·FIN],
  [Window], [16 bit], [수신 가능 바이트(Window Scale 옵션으로 최대 1 GiB)],
  [Checksum], [16 bit], [의사 헤더 포함 무결성 검사],
  [Options], [0–40 B], [MSS, SACK, Timestamps, Window Scale, TCP-AO],
)

== 연결의 일생

#fig("/figures/p02/ch12-handshake.svg", [TCP 연결 수립(파랑)과 종료(빨강), 양측 상태 전이], width: 92%)

초기 순서 번호(ISN)는 예측 불가능해야 한다. 1985년 Robert Morris가 지적하고 1994년 Kevin Mitnick 사건에서 실제 악용된 *ISN 예측 공격* 이후, RFC 6528은 비밀 키 기반 해시로 ISN을 생성하도록 규정한다.

TIME_WAIT은 흔히 "없애야 할 골칫거리"로 오해된다. 그러나 2MSL 동안 상태를 유지하는 것은 지연 도착한 이전 연결의 세그먼트가 새 연결을 오염시키지 않도록 하는 안전장치다. 대규모 프록시에서 포트 고갈이 문제라면 `tcp_tw_reuse`, 커넥션 풀링, 업스트림 주소 분산으로 대응하고, 이미 삭제된 `tcp_tw_recycle`을 찾지 말자.

== 흐름 제어와 혼잡 제어

흐름 제어는 *수신자* 를 보호하고(rwnd), 혼잡 제어는 *망* 을 보호한다(cwnd). 실제 송신량은 `min(rwnd, cwnd)` 다.

#table(
  columns: (auto, 1fr, auto),
  [알고리즘], [핵심 아이디어], [대표 환경],
  [Reno/NewReno], [손실 = 혼잡. AIMD(가산 증가·승산 감소)], [교과서, 레거시],
  [CUBIC (RFC 9438)], [마지막 손실 시점 기준 3차 함수로 cwnd 회복], [Linux·Windows 기본값],
  [BBR v1/v2/v3], [대역폭·RTT를 직접 추정해 병목 큐를 비움], [Google, YouTube, CDN],
  [DCTCP], [ECN 표시 비율에 비례해 감속], [데이터센터 내부],
)

#practice("금융 대외계 회선의 지연")[
  국내 금융사 대외계는 VAN·금결원 등과 전용회선으로 연결되며 RTT는 수 ms지만 대역폭은 상대적으로 작다. 이런 환경에서 대용량 배치 파일 전송이 느리다면 대개 혼잡 제어가 아니라 *소켓 버퍼(rwnd) 부족* 이 원인이다. BDP(대역폭×지연) 계산 → `net.ipv4.tcp_rmem/wmem` 조정 → `ss -ti` 로 cwnd·rtt 확인 순으로 점검한다.
]

```sh
$ ss -ti dst 10.20.0.15
ESTAB 0 0 10.1.1.7:51544 10.20.0.15:443
   cubic wscale:7,7 rto:204 rtt:3.1/0.4 mss:1448 cwnd:42 bytes_acked:8812331
```

== TCP 계층 공격과 방어

#security("SYN Flood와 SYN Cookie")[
  공격자는 위조 출발지로 SYN만 대량 전송해 서버의 반개방(SYN_RCVD) 큐를 고갈시킨다. *SYN Cookie* 는 상태를 저장하지 않고 ISN 안에 연결 정보를 인코딩해, 정상 ACK가 돌아왔을 때만 상태를 만든다. 리눅스: `net.ipv4.tcp_syncookies=1`. 대규모 공격은 호스트가 아니라 통신사·클라우드 스크러빙 센터(7부 DDoS 장)에서 막아야 한다.
]

- *RST 주입*: 경로상 공격자(또는 검열 장비)가 위조 RST로 연결을 끊는다. RFC 5961의 엄격한 시퀀스 검사로 블라인드 공격을 완화한다.
- *BGP 세션 보호*: 라우터 간 BGP는 TCP 179번을 쓴다. 과거 TCP-MD5(RFC 2385), 현재는 *TCP-AO(RFC 5925)* 로 세션을 인증한다.
- *AI 관점*: 최근 ML 기반 NDR은 SYN/ACK 비율, RTT 분포, 윈도우 패턴 같은 TCP 메타데이터만으로 암호화 트래픽 안의 스캔·C2 비콘을 분류한다(8부).

== 요약

- TCP는 순서 번호·ACK·재전송으로 신뢰성을, 윈도우로 흐름·혼잡 제어를 구현한다.
- TIME_WAIT은 안전장치이며, 문제는 설계(풀링)로 푼다.
- 혼잡 제어는 손실 기반(CUBIC)에서 모델 기반(BBR)으로 진화 중이다.
- SYN Cookie, RFC 5961, TCP-AO는 TCP 계층 방어의 기본기다.

#exercises(
  [RTT 20 ms, 1 Gbps 회선의 BDP를 계산하고 필요한 Window Scale 값을 구하라.],
  [TIME_WAIT 이 없으면 어떤 시나리오에서 데이터가 오염되는가?],
  [`tcpdump -nn 'tcp[tcpflags] & tcp-syn != 0'` 출력에서 SYN Flood를 구별하는 지표 세 가지를 들어라.],
)
