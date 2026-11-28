#import "/style/theme.typ": *

= TCP 심층 해부

#intro[
  - TCP가 신뢰성 없는 IP 위에서 "순서 보장·무손실 바이트 스트림"을 만드는 원리
  - 세그먼트 헤더와 옵션(MSS, Window Scale, SACK, Timestamps)
  - 3-way 핸드셰이크와 4-way 종료, 11개 상태 전이, TIME_WAIT의 의미
  - 재전송 타이머(RTO), 빠른 재전송, SACK, RACK-TLP
  - 흐름 제어(윈도우)와 혼잡 제어(Reno → CUBIC → BBR), ECN
  - SYN Flood, RST 주입 등 TCP 계층 공격과 방어, 리눅스 튜닝 실무
]

== 왜 TCP인가

1974년 Vint Cerf와 Bob Kahn의 논문 「A Protocol for Packet Network Intercommunication」은 하나의 TCP를 제안했다. 이것이 1978년 IP와 TCP로 분리되면서 오늘날 인터넷의 "모래시계" 구조가 완성됐다. IP는 최선 노력(best-effort)으로 패킷을 던질 뿐이다. 패킷은 유실되고, 중복되고, 순서가 뒤바뀐다. TCP는 종단 호스트에서 이를 모두 복구한다. 이것이 *종단 간 원칙(end-to-end principle)* 이다. 망은 단순하게, 지능은 끝에.

현재 TCP의 표준은 2022년 RFC 793과 수십 개의 확장 문서를 통합한 *RFC 9293* 이다. QUIC이 확산된 2026년에도 인터넷 트래픽의 과반, 그리고 기업 내부·금융 대외계 트래픽의 거의 전부는 여전히 TCP 위에서 흐른다. 데이터베이스 복제, 메시지 큐, 파일 전송, BGP 세션, 그리고 HTTP/1.1과 HTTP/2 모두 TCP다.

TCP가 제공하는 서비스를 정리하면 다음과 같다.

- *연결 지향*: 데이터 전송 전에 양측이 상태를 맞춘다.
- *신뢰성*: 순서 번호와 확인 응답(ACK), 재전송으로 손실과 중복, 순서 뒤바뀜을 복구한다.
- *바이트 스트림*: 메시지 경계가 없다. 애플리케이션이 `write()` 를 두 번 해도 수신측은 한 번의 `read()` 로 받을 수 있다. 응용 프로토콜이 길이 필드나 구분자로 경계를 직접 정해야 하는 이유다.
- *흐름 제어와 혼잡 제어*: 수신자와 망을 압도하지 않는다.
- *전이중*: 양방향 독립 스트림.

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
  [Urgent Pointer], [16 bit], [긴급 데이터 위치. 사실상 사용 금지(RFC 6093)],
  [Options], [0–40 B], [MSS, SACK, Timestamps, Window Scale, TCP-AO],
)

=== 주요 옵션

#table(
  columns: (auto, auto, 1fr),
  [옵션], [RFC], [내용],
  [MSS], [9293], [SYN에만 실림. 받을 수 있는 최대 세그먼트 페이로드. 이더넷 IPv4는 1460],
  [Window Scale], [7323], [윈도우 값을 2#super[n] 배(최대 14). SYN에서만 협상],
  [SACK Permitted / SACK], [2018], [불연속 수신 블록을 최대 3–4개 보고 → 선택적 재전송],
  [Timestamps], [7323], [RTT 측정(RTTM)과 순서 번호 랩어라운드 방지(PAWS)],
  [TCP Fast Open], [7413], [쿠키로 SYN에 데이터를 실어 1 RTT 절약],
  [TCP-AO], [5925], [세그먼트 인증. BGP 세션 보호용],
  [MPTCP], [8684], [다중 경로 TCP. iOS Siri·Apple 서비스, 일부 이동통신 결합 서비스],
)

32비트 순서 번호는 10 Gbps에서 약 3.4초 만에 한 바퀴를 돈다. 망에 오래 떠도는 이전 세그먼트가 같은 번호를 가질 수 있는데, Timestamps의 PAWS가 이를 구분한다. 그래서 고속망에서는 Timestamps를 끄면 안 된다.

== 연결의 일생

#fig("/figures/p02/ch12-handshake.svg", [TCP 연결 수립(파랑)과 종료(빨강), 양측 상태 전이], width: 92%)

=== 3-way 핸드셰이크

클라이언트가 SYN(seq=x)을 보내고, 서버가 SYN+ACK(seq=y, ack=x+1)로 답하고, 클라이언트가 ACK(ack=y+1)로 마무리한다. 세 번인 이유는 *양방향 각각의 초기 순서 번호를 상대가 확인* 해야 하기 때문이다. SYN과 FIN은 데이터가 없어도 순서 번호 하나를 소비한다.

초기 순서 번호(ISN)는 예측 불가능해야 한다. 1985년 Robert Morris가 지적하고 1994년 Kevin Mitnick 사건에서 실제 악용된 *ISN 예측 공격* 이후, RFC 6528은 비밀 키 기반 해시로 ISN을 생성하도록 규정한다.

서버 커널은 두 개의 큐를 갖는다. SYN을 받고 SYN+ACK를 보낸 반개방 연결의 *SYN 큐* 와, 핸드셰이크가 완료되어 애플리케이션의 `accept()` 를 기다리는 *accept 큐* 다. accept 큐 크기는 `listen(backlog)` 과 `net.core.somaxconn`(리눅스 5.4부터 기본 4096) 중 작은 값이다. 애플리케이션이 느려 accept 큐가 차면 커널은 마지막 ACK를 버리고, 클라이언트는 연결된 줄 알고 데이터를 보내다 지연을 겪는다.

```sh
$ ss -ltn 'sport = :8080'
State  Recv-Q Send-Q Local Address:Port  Peer Address:Port
LISTEN 129    128    0.0.0.0:8080        0.0.0.0:*        # Recv-Q > Send-Q : accept 큐 포화
$ nstat -az TcpExtListenOverflows TcpExtListenDrops
TcpExtListenOverflows           18231              0.0
TcpExtListenDrops               18231              0.0
```

=== 종료와 상태

종료는 양방향 각각 FIN과 ACK가 필요하므로 4단계다(중간 둘이 합쳐져 3단계가 되기도 한다). 먼저 닫는 쪽(active close)은 FIN_WAIT_1 → FIN_WAIT_2 → TIME_WAIT을, 나중에 닫는 쪽(passive close)은 CLOSE_WAIT → LAST_ACK를 거친다.

#table(
  columns: (auto, 1fr),
  [상태 과다], [의미와 대응],
  [SYN_RECV 다수], [SYN Flood 또는 클라이언트 측 ACK 손실. SYN Cookie 확인],
  [CLOSE_WAIT 다수], [*애플리케이션 버그*. 상대가 닫았는데 내가 `close()` 를 안 함. 커넥션 누수],
  [FIN_WAIT_2 다수], [상대가 FIN을 안 보냄. `tcp_fin_timeout` 으로 정리],
  [TIME_WAIT 다수], [대개 정상. 짧은 연결을 많이 만드는 클라이언트 측에서 발생],
)

TIME_WAIT은 흔히 "없애야 할 골칫거리"로 오해된다. 그러나 2MSL 동안 상태를 유지하는 것은 ① 지연 도착한 이전 연결의 세그먼트가 같은 4-tuple의 새 연결을 오염시키지 않도록 하고 ② 마지막 ACK가 손실되었을 때 상대의 FIN 재전송에 응답하기 위한 안전장치다. 리눅스의 TIME_WAIT은 60초로 고정되어 있다. 대규모 프록시에서 포트 고갈이 문제라면 `tcp_tw_reuse`(Timestamps 기반으로 아웃바운드 연결에 한해 안전하게 재사용), 커넥션 풀링, 업스트림 주소 분산으로 대응하고, NAT 환경에서 장애를 일으켜 리눅스 4.12에서 삭제된 `tcp_tw_recycle` 을 찾지 말자.

RST는 우아한 종료가 아니라 *즉시 중단* 이다. 닫힌 포트로의 SYN, 존재하지 않는 연결로의 세그먼트, 애플리케이션이 `SO_LINGER` 0으로 닫을 때 발생한다. 로드밸런서나 방화벽이 유휴 연결을 조용히 지운 뒤 서버가 데이터를 보내면 RST를 받는데, 이것이 "간헐적 Connection reset by peer"의 흔한 원인이다. 유휴 타임아웃보다 짧은 애플리케이션 keepalive로 해결한다.

== 신뢰성: 재전송의 기술

=== RTO

재전송 타이머(RTO)는 RTT 추정에 기반한다. RFC 6298은 평활 RTT(SRTT)와 변동(RTTVAR)으로 `RTO = SRTT + 4·RTTVAR` 를 계산하고 최솟값 1초를 권고하지만, 리눅스는 200 ms 최솟값을 쓴다. RTO 만료 시 타이머는 지수적으로 늘어난다(백오프). 데이터센터처럼 RTT가 수십 µs인 곳에서는 200 ms RTO가 치명적이어서 *incast* 문제(동시 응답 폭주로 버퍼 오버플로 → RTO 대기)를 만든다.

재전송 모호성(재전송한 세그먼트의 ACK가 원본 것인지 재전송분 것인지 모름)은 *Karn 알고리즘* 이 재전송된 세그먼트로는 RTT를 측정하지 않는 방식으로 해결하며, Timestamps가 있으면 정확한 측정이 가능하다.

=== 빠른 재전송과 SACK

RTO를 기다리면 느리다. 수신측은 순서가 어긋난 세그먼트를 받을 때마다 마지막으로 받은 연속 바이트의 ACK를 반복(중복 ACK)한다. 송신측은 *중복 ACK 3개* 를 받으면 타이머 만료를 기다리지 않고 재전송한다(Fast Retransmit, RFC 5681).

누적 ACK만으로는 "무엇을 받았는지" 알 수 없어 여러 세그먼트가 손실되면 RTT마다 하나씩만 복구된다. *SACK(RFC 2018)* 는 받은 불연속 블록을 알려 정확히 빠진 부분만 재전송하게 한다. 현대 OS는 모두 SACK를 기본 활성화한다.

=== RACK-TLP

중복 ACK 3개 규칙은 패킷 순서 뒤바뀜에 취약하고, 꼬리 손실(마지막 세그먼트들의 손실)에는 중복 ACK 자체가 생기지 않는다. *RACK-TLP(RFC 8985)* 는 시간 기반 손실 감지(RACK: 더 늦게 보낸 세그먼트가 ACK되었는데 일정 시간 이상 ACK되지 않은 세그먼트는 손실)와 꼬리 손실 탐침(TLP: 약 2 RTT 후 마지막 세그먼트를 재전송해 SACK를 유도)을 결합한다. 리눅스 기본이며, QUIC의 손실 감지(RFC 9002)도 같은 사상이다.

== 흐름 제어와 혼잡 제어

흐름 제어는 *수신자* 를 보호하고(rwnd), 혼잡 제어는 *망* 을 보호한다(cwnd). 실제 송신량은 `min(rwnd, cwnd)` 다.

=== 흐름 제어와 BDP

수신측은 Window 필드로 남은 버퍼를 알린다. 0이면 송신측은 멈추고 *Zero Window Probe* 로 주기적으로 확인한다. 처리량의 상한은 `윈도우 / RTT` 이므로, 회선을 가득 채우려면 윈도우가 *BDP(Bandwidth-Delay Product)* 이상이어야 한다. 1 Gbps × 50 ms = 6.25 MB인데 16비트 Window는 64 KB가 한계다. Window Scale이 필요한 이유다. 리눅스는 수신 버퍼 자동 튜닝(`tcp_moderate_rcvbuf`)으로 `tcp_rmem` 최댓값까지 키운다.

애플리케이션이 조금씩 읽어 작은 윈도우를 계속 광고하는 *Silly Window Syndrome* 은 수신측 Clark 알고리즘과 송신측 Nagle 알고리즘으로 완화한다. Nagle은 작은 세그먼트를 모아 보내는데, 지연 ACK(Delayed ACK, 최대 수백 ms)와 만나면 요청-응답 프로토콜에 40–200 ms 지연을 만든다. 대화형·RPC 소켓에 `TCP_NODELAY` 를 켜는 이유다.

=== 혼잡 제어의 진화

#fig("/figures/p02/ch12-cwnd.svg", [Reno 계열 cwnd 변화. 3 중복 ACK는 절반 감소, RTO는 1로 리셋], width: 86%)

1986년 10월 인터넷의 *혼잡 붕괴* 로 LBL–UC 버클리 간 처리량이 32 kbps에서 40 bps로 떨어졌다. Van Jacobson은 1988년 슬로 스타트와 혼잡 회피를 도입해 이를 해결했다. 기본 구조는 다음과 같다.

- *슬로 스타트*: cwnd를 초기값(IW, RFC 6928에 따라 10 MSS)에서 시작해 ACK마다 1 MSS씩, 즉 RTT마다 2배로 늘린다. ssthresh에 도달할 때까지.
- *혼잡 회피*: RTT마다 1 MSS씩 선형 증가.
- *손실 반응*: 중복 ACK로 감지하면 cwnd를 절반(Fast Recovery), RTO면 1로.

이 *AIMD* 가 공정성과 안정성을 보장한다는 것이 Chiu–Jain 분석의 결론이다.

#table(
  columns: (auto, 1fr, auto),
  [알고리즘], [핵심 아이디어], [대표 환경],
  [Reno/NewReno (RFC 6582)], [손실 = 혼잡. AIMD], [교과서, 레거시],
  [CUBIC (RFC 9438)], [마지막 손실 시점 기준 3차 함수로 cwnd 회복. RTT 공정성 개선], [Linux·Windows·macOS 기본],
  [BBR v1/v2/v3], [병목 대역폭·최소 RTT를 직접 추정해 BDP만큼만 보내고 큐를 비움], [Google, YouTube, CDN],
  [DCTCP (RFC 8257)], [ECN 표시 비율에 비례해 감속], [데이터센터 내부],
  [L4S / Prague (RFC 9330–9332)], [초저지연 ECN 큐와 확장 가능한 혼잡 제어], [이동통신·액세스망 실험·도입 초기],
)

손실 기반 알고리즘은 버퍼가 가득 찰 때까지 속도를 올리므로 큰 버퍼를 가진 장비에서 지연이 급증한다. 이것이 *버퍼블로트(bufferbloat)* 다. BBR은 손실이 아니라 대역폭과 RTT의 모델로 동작해 지연을 낮게 유지하며, 무선처럼 혼잡과 무관한 손실이 있는 환경에서 처리량이 크게 높다. 다만 초기 BBR v1은 CUBIC 흐름과 공존할 때 불공정 문제가 지적되어 v2, v3에서 손실·ECN 신호를 반영하도록 개선되었다.

=== ECN

ECN(RFC 3168)은 혼잡을 *패킷 폐기 대신 표시* 로 알린다. 라우터 큐가 차기 시작하면 IP 헤더 ECN 필드를 CE로 바꾸고, 수신측은 TCP ECE 플래그로 송신측에 알리며, 송신측은 cwnd를 줄이고 CWR로 응답한다. 손실 없이 혼잡 신호를 받으므로 재전송이 없고 지연이 낮다. 데이터센터 DCTCP와 L4S의 전제다. 리눅스 기본값 `tcp_ecn=2` 는 상대가 요청할 때만 수락하는 모드다.

```sh
$ sysctl net.ipv4.tcp_congestion_control net.ipv4.tcp_available_congestion_control
net.ipv4.tcp_congestion_control = cubic
net.ipv4.tcp_available_congestion_control = reno cubic bbr
$ ss -tin dst 10.20.0.15
ESTAB 0 0 10.1.1.7:51544 10.20.0.15:443
   cubic wscale:7,7 rto:204 rtt:3.1/0.4 mss:1448 pmtu:1500 rcvmss:1448
   cwnd:42 ssthresh:38 bytes_acked:8812331 segs_out:6120 segs_in:3011
   send 157Mbps lastsnd:12 pacing_rate 188Mbps delivery_rate 151Mbps
   retrans:0/14 reordering:3 rcv_space:62720 notsent:0 minrtt:2.7
```

`ss -ti` 출력은 TCP 진단의 보물 창고다. `retrans:0/14` 는 현재 미확인 재전송 0개, 누적 14개다. `rtt:3.1/0.4` 는 SRTT와 변동이다. `delivery_rate` 가 회선 속도보다 한참 낮고 `cwnd` 가 작은데 재전송이 없다면 rwnd(상대 버퍼)나 애플리케이션 제한이 원인이다.

#practice("금융 대외계 회선의 지연")[
  국내 금융사 대외계는 VAN·금융결제원 등과 전용회선으로 연결되며 RTT는 수 ms지만 대역폭은 상대적으로 작다. 이런 환경에서 대용량 배치 파일 전송이 느리다면 대개 혼잡 제어가 아니라 *소켓 버퍼(rwnd) 부족* 이나 애플리케이션 레벨 블록 크기가 원인이다. BDP(대역폭×지연) 계산 → `net.ipv4.tcp_rmem/wmem` 조정 → `ss -ti` 로 cwnd·rtt 확인 순으로 점검한다. 또 하나 흔한 원인은 중간 방화벽의 *TCP 시퀀스 랜덤화·윈도우 스케일 제거* 기능이다. 일부 장비는 SYN에서 Window Scale 옵션을 지워 윈도우를 64 KB로 묶어 버린다. 양 끝에서 패킷을 캡처해 SYN 옵션이 동일한지 비교하면 바로 드러난다. 대외기관 연동 시에는 상대측 장비를 직접 볼 수 없으므로, 협의된 시험 시간에 양측 캡처를 교환하는 절차를 운영 매뉴얼에 넣어 두는 것이 좋다.
]

```sh
# 양 끝 SYN 옵션 비교
$ sudo tcpdump -nn -c 1 'tcp[tcpflags] == tcp-syn and host 10.20.0.15'
IP 10.1.1.7.51544 > 10.20.0.15.443: Flags [S], seq 1290712233, win 64240,
   options [mss 1460,sackOK,TS val 3411 ecr 0,nop,wscale 7], length 0
# 상대측에서 본 같은 SYN: options [mss 1380,nop,nop,sackOK]  <- wscale·TS 제거됨
```

== TCP 계층 공격과 방어

#security("SYN Flood와 SYN Cookie")[
  공격자는 위조 출발지로 SYN만 대량 전송해 서버의 반개방(SYN_RECV) 큐를 고갈시킨다. *SYN Cookie(RFC 4987에 기술)* 는 상태를 저장하지 않고 ISN 안에 연결 정보(MSS 인덱스, 시각, 4-tuple 해시)를 인코딩해, 정상 ACK가 돌아왔을 때만 상태를 만든다. 리눅스: `net.ipv4.tcp_syncookies=1`(기본, 큐가 넘칠 때만 동작). 대규모 공격은 호스트가 아니라 통신사·클라우드 스크러빙 센터(7부 DDoS 장)에서 막아야 한다. 탐지 지표: SYN 대 SYN-ACK 대비 최종 ACK 비율, `TcpExtSyncookiesSent` 카운터, 출발지 다양성 급증.
]

- *RST 주입*: 경로상 공격자(또는 검열 장비)가 위조 RST로 연결을 끊는다. RFC 5961은 RST의 순서 번호가 정확히 다음 기대 값일 때만 즉시 수용하고, 윈도우 안이지만 정확하지 않으면 *challenge ACK* 를 보내도록 해 블라인드 공격을 어렵게 만든다. 다만 2016년 보고된 CVE-2016-5696은 리눅스의 challenge ACK 전역 속도 제한이 부채널이 되어 오프패스 추론이 가능했던 사례다. 이후 제한값에 랜덤성이 추가되었다.
- *BGP 세션 보호*: 라우터 간 BGP는 TCP 179번을 쓴다. 과거 TCP-MD5(RFC 2385), 현재는 *TCP-AO(RFC 5925)* 로 세션을 인증하고, GTSM(RFC 5082, TTL 255 검사)으로 원격 위조를 차단한다.
- *슬로 공격(Slowloris류)*: 연결을 열고 헤더를 아주 천천히 보내 서버의 연결 슬롯을 점유한다. 연결당 타임아웃, 리버스 프록시의 요청 헤더 시간 제한으로 막는다.
- *상태 기반 장비 고갈*: 방화벽·로드밸런서의 세션 테이블 역시 SYN Flood의 표적이다. 장비의 SYN 프록시 기능과 세션 생성 속도 제한을 구성한다.
- *AI 관점*: 최근 ML 기반 NDR은 SYN/ACK 비율, RTT 분포, 윈도우 패턴 같은 TCP 메타데이터만으로 암호화 트래픽 안의 스캔·C2 비콘을 분류한다(8부).

== 리눅스 TCP 튜닝 체크리스트

#table(
  columns: (auto, auto, 1fr),
  [파라미터], [기본(예)], [언제 바꾸나],
  [`net.core.somaxconn`], [4096], [초당 수만 연결을 받는 서버],
  [`net.ipv4.tcp_max_syn_backlog`], [환경 의존], [SYN 큐 확대],
  [`net.ipv4.tcp_rmem / wmem`], [4096 131072 6291456], [장거리·고대역 회선(BDP 기준)],
  [`net.ipv4.tcp_congestion_control`], [cubic], [CDN·장거리·무선 → bbr 검토 (`fq` qdisc와 함께)],
  [`net.ipv4.ip_local_port_range`], [32768 60999], [아웃바운드 연결이 많은 프록시],
  [`net.ipv4.tcp_tw_reuse`], [2(루프백만)], [아웃바운드 프록시에서 1],
  [`net.ipv4.tcp_keepalive_time`], [7200초], [방화벽 유휴 타임아웃보다 짧게(애플리케이션 keepalive 우선)],
  [`net.ipv4.tcp_slow_start_after_idle`], [1], [긴 유휴 후 대량 전송하는 연결 → 0],
)

튜닝은 *측정 후* 에 한다. `nstat`, `ss -ti`, 양 끝 패킷 캡처로 병목이 어디인지 먼저 확인하자. 기본값은 대부분의 환경에서 이미 합리적이다.

== 실습: tc netem으로 망 조건 재현하기

TCP의 동작은 지연·손실·대역폭이 바뀔 때 비로소 드러난다. 리눅스 `tc` 의 *netem* 과 *tbf* 로 원하는 망 조건을 만들 수 있다. 7장 실습의 네임스페이스(host–rtr–srv)를 그대로 쓰자.

```sh
# rtr → srv 방향에 RTT 40 ms(단방향 20 ms), 0.5% 손실, 100 Mbps 병목
sudo ip netns exec rtr tc qdisc add dev r1 root handle 1: netem delay 20ms loss 0.5%
sudo ip netns exec rtr tc qdisc add dev r1 parent 1: handle 2: tbf rate 100mbit burst 64k latency 50ms
# 서버에서 iperf3 대기, 호스트에서 혼잡 제어별 측정
sudo ip netns exec srv iperf3 -s -D
sudo ip netns exec host iperf3 -c 198.51.100.80 -t 20 -C cubic
sudo ip netns exec host iperf3 -c 198.51.100.80 -t 20 -C bbr
```

```text
[ ID] Interval           Transfer     Bitrate         Retr
[  5]   0.00-20.00  sec   61.2 MBytes  25.7 Mbits/sec  412    sender   (cubic)
[  5]   0.00-20.00  sec    219 MBytes  91.9 Mbits/sec  1630   sender   (bbr)
```

(수치는 실행 환경에 따라 다르다.) 0.5%의 *무작위* 손실은 혼잡과 무관한데, CUBIC은 손실마다 cwnd를 줄이므로 병목 100 Mbps의 1/4 수준에 머문다. 이는 Mathis 공식 `처리량 ≈ (MSS/RTT) × (1.22/√p)` 로 예측할 수 있다: 1448 B / 40 ms × 1.22 / √0.005 ≈ 5 Mbps(Reno 기준)이며, CUBIC은 이보다 높지만 여전히 손실에 민감하다. BBR은 손실을 혼잡 신호로 보지 않아 병목 가까이 쓴다. 대신 재전송이 많다. 이어서 손실을 0으로 하고 tbf의 `latency` 를 500 ms로 늘려 *큰 버퍼* 를 만든 뒤, 전송 중 다른 터미널에서 ping을 보내 보라. CUBIC 전송 중에는 RTT가 수백 ms로 치솟는 버퍼블로트가, BBR이나 `fq_codel` qdisc에서는 낮은 RTT가 관찰된다.

== 패킷 캡처로 읽는 TCP

Wireshark와 tshark는 TCP 분석 플래그를 자동으로 붙여 준다. 대량 캡처에서 문제 흐름을 빠르게 찾는 필터들이다.

#table(
  columns: (auto, 1fr),
  [필터], [의미],
  [`tcp.analysis.retransmission`], [재전송(RTO 또는 빠른 재전송)],
  [`tcp.analysis.fast_retransmission`], [중복 ACK에 의한 재전송],
  [`tcp.analysis.duplicate_ack`], [중복 ACK],
  [`tcp.analysis.zero_window`], [수신측 버퍼 가득 — 수신 애플리케이션이 느림],
  [`tcp.analysis.window_full`], [송신측이 상대 윈도우를 다 씀 — rwnd 제한],
  [`tcp.analysis.out_of_order`], [순서 뒤바뀜 — ECMP·다중 경로 의심],
  [`tcp.flags.reset == 1`], [RST — 누가 먼저 보냈는지 방향 확인],
  [`tcp.time_delta > 0.2`], [흐름 내 200 ms 이상 공백 — 애플리케이션 대기 또는 RTO],
)

```sh
$ tshark -r slow.pcap -q -z io,stat,0,"COUNT(tcp.analysis.retransmission)tcp.analysis.retransmission","COUNT(tcp.analysis.zero_window)tcp.analysis.zero_window"
| Interval  | COUNT | COUNT |
| 0 <> 62   |     3 |   418 |
```

재전송은 거의 없는데 Zero Window가 418번이다. 망이 아니라 *수신측 애플리케이션* 이 데이터를 늦게 읽는 문제다. 네트워크팀이 "망 문제가 아니다"를 증명하는 가장 강력한 증거가 이런 통계다. 반대로 재전송이 많다면 어느 지점에서 캡처했는지가 중요하다. 송신측에서 본 재전송은 손실 지점이 송신측 이후라는 뜻이고, 수신측에서 원본과 재전송이 둘 다 보이면 손실이 아니라 ACK 손실이나 과도한 지연(가짜 재전송, spurious retransmission)이다.

=== 시퀀스 다이어그램으로 본 빠른 재전송

```text
  송신                                  수신
   | seq=1000 (1448B) ------------------>|  ack=2448
   | seq=2448 ----------X (손실)         |
   | seq=3896 -------------------------->|  ack=2448, SACK 3896-5344   (dup #1)
   | seq=5344 -------------------------->|  ack=2448, SACK 3896-6792   (dup #2)
   | seq=6792 -------------------------->|  ack=2448, SACK 3896-8240   (dup #3)
   | seq=2448 (재전송) ----------------->|  ack=9688 (누적 ACK 점프)
   | cwnd ↓ (CUBIC: ×0.7), 복구 진입     |
```

CUBIC은 손실 시 cwnd를 절반이 아니라 0.7배로 줄인다(β=0.7, RFC 9438). 누적 ACK가 한 번에 9688로 뛰는 것은 수신측이 SACK 블록을 버퍼에 이미 갖고 있었기 때문이다.

== 커널 내부: 송신 경로와 페이싱

애플리케이션의 `write()` 에서 NIC까지 TCP 데이터는 소켓 송신 버퍼 → TCP 세그먼트화(TSO로 NIC에 64 KB 덩어리를 넘기기도 함) → qdisc → 드라이버 링 버퍼를 지난다. 현대 리눅스의 두 가지 장치가 성능에 큰 영향을 준다.

- *페이싱(pacing)*: cwnd만큼을 한 번에 몰아 보내지(burst) 않고 RTT에 걸쳐 고르게 분산해 보낸다. BBR은 페이싱을 필수로 하며, `fq` qdisc나 커널 내부 TCP 페이싱이 이를 구현한다. 버스트가 줄어 스위치 버퍼 손실이 크게 감소한다.
- *TSQ(TCP Small Queues)*: 흐름 하나가 qdisc와 드라이버 큐에 쌓을 수 있는 양을 제한해, 큐가 길어져 지연이 늘어나는 것을 막는다.

```sh
$ tc -s qdisc show dev ens5 | head -4
qdisc fq 8001: root refcnt 2 limit 10000p flow_limit 100p buckets 1024 quantum 3028
 Sent 92811033412 bytes 61203311 pkt (dropped 0, overlimits 0 requeues 1203)
  flows 211 (inactive 198 throttled 3)
$ cat /proc/sys/net/core/default_qdisc
fq
```

`throttled 3` 은 페이싱 때문에 잠시 대기 중인 흐름 수다. BBR을 쓰려면 `net.core.default_qdisc=fq` 와 `net.ipv4.tcp_congestion_control=bbr` 를 함께 설정하는 것이 일반적이다.

== TCP와 미들박스

TCP는 종단 간 프로토콜이지만 실제 경로에는 방화벽, NAT, 로드밸런서, WAN 가속기, IPS가 끼어 있다. 이들은 종종 TCP를 "고친다".

#table(
  columns: (auto, 1fr),
  [미들박스 동작], [부작용],
  [ISN 랜덤화(시퀀스 재작성)], [SACK 블록을 같이 고치지 않으면 SACK 무효화 → 성능 저하],
  [옵션 제거(Window Scale, TS)], [윈도우 64 KB 제한, PAWS 불능],
  [MSS 재작성], [의도적(터널 MSS 클램핑)일 때는 정상],
  [유휴 세션 삭제], [이후 데이터에 RST 또는 블랙홀 → keepalive 필요],
  [TCP 프록시(분할 연결)], [종단 간 RTT·혼잡 제어가 구간별로 분리 — 지표 해석 주의(10부 TCP 프록시 장)],
  [새 옵션 차단], [TFO, MPTCP, 새 ECN 방식의 배포를 막는 *골화(ossification)* — QUIC이 UDP 위 암호화를 택한 이유],
)

== 상태 기계 전체 지도

본문에서 핸드셰이크와 종료를 따로 보았다. 11개 상태를 한 장에 놓으면, 운영 중 `ss -tan` 출력에 보이는 상태가 *어느 쪽의 어떤 행동을 기다리고 있는지* 바로 읽을 수 있다.

#fig("/figures/p02/ch12-states.svg", [TCP 상태 전이 요약(RFC 9293 기준). 파란색은 능동 개방·종료, 녹색은 수동 개방, 붉은색은 문제의 징후가 되는 상태], width: 96%)

#table(
  columns: (auto, auto, 1fr),
  [상태], [누구를 기다리나], [오래 머물 때의 의미],
  [SYN_SENT], [상대의 SYN-ACK], [경로 차단·방화벽 drop. RST가 오면 즉시 실패하므로 *무응답* 의 징후],
  [SYN_RECV], [클라이언트의 마지막 ACK], [대량 발생 시 SYN Flood 또는 비대칭 경로로 ACK가 다른 곳에 도착],
  [ESTABLISHED], [—], [정상. 유휴 연결이 미들박스 타임아웃으로 조용히 죽는 경우는 keepalive로 탐지],
  [FIN_WAIT_1], [내 FIN에 대한 ACK], [상대 수신 윈도우 0으로 FIN을 보낼 수 없음, 또는 경로 단절],
  [FIN_WAIT_2], [상대의 FIN], [상대 앱이 `close()` 를 안 함. 리눅스는 `tcp_fin_timeout`(기본 60초) 후 정리],
  [CLOSE_WAIT], [*내 애플리케이션* 의 close()], [소켓 누수 버그. 커널은 절대 대신 닫지 않음],
  [LAST_ACK], [내 FIN에 대한 ACK], [상대가 이미 사라짐. 재전송 후 정리],
  [TIME_WAIT], [2MSL 타이머], [정상(리눅스 60초 고정). 포트 고갈은 연결 재사용으로 해결],
)

== 시퀀스와 윈도우를 숫자로 따라가기

와이어샤크는 기본적으로 *상대 시퀀스 번호* 를 보여 주지만, 실제 헤더에는 임의의 32비트 ISN에서 시작한 절대값이 들어 있다. 다음은 클라이언트가 HTTP 요청 300바이트를 보내고 서버가 4,000바이트를 응답하는 짧은 교환이다. MSS는 1,460바이트다.

#table(
  columns: (auto, auto, auto, auto, auto, 1fr),
  [\#], [방향], [Flags], [Seq(상대)], [Ack(상대)], [설명],
  [1], [C→S], [SYN], [0], [—], [ISN 실제값 예: 1,834,551,019. SYN은 시퀀스 1개를 소비],
  [2], [S→C], [SYN,ACK], [0], [1], [서버 ISN. Ack 1 = "네 SYN 받았고 다음은 1번"],
  [3], [C→S], [ACK], [1], [1], [핸드셰이크 완료. 데이터 없음],
  [4], [C→S], [PSH,ACK], [1], [1], [요청 300바이트 (1–300)],
  [5], [S→C], [ACK], [1], [301], [순수 ACK (지연 ACK 없이 즉시 보낸 경우)],
  [6], [S→C], [ACK], [1], [301], [응답 1,460바이트 (1–1,460)],
  [7], [S→C], [ACK], [1,461], [301], [1,460바이트 — *이 세그먼트가 손실*],
  [8], [S→C], [PSH,ACK], [2,921], [301], [1,080바이트 (2,921–4,000)],
  [9], [C→S], [ACK], [301], [1,461], [SACK 2,921–4,001 — "중간이 비었다"],
  [10], [S→C], [ACK], [1,461], [301], [RACK·SACK 기반 재전송],
  [11], [C→S], [ACK], [301], [4,001], [누적 ACK가 끝까지 전진],
)

9번 ACK의 SACK 블록 `2921-4001` 은 *오른쪽 끝이 다음에 기대하는 바이트* 라서 4,000이 아니라 4,001이다. Ack 번호도 마찬가지로 "받은 마지막 바이트 + 1"이다. 이 한 칸 차이가 캡처 해석에서 가장 많이 틀리는 부분이다. 또 10번 재전송이 3개의 중복 ACK를 기다리지 않고 일어난 것은 이 예처럼 뒤따르는 세그먼트가 적을 때도 RACK-TLP(RFC 8985)가 시간 기반으로 손실을 판단하기 때문이다. 전통적 빠른 재전송만 있었다면 중복 ACK가 1개뿐이므로 RTO(최소 200 ms 이상)까지 기다렸을 것이다.

윈도우 필드도 그대로 읽으면 안 된다. SYN에서 Window Scale 옵션 7을 교환했다면, 이후 세그먼트의 Window 값 501은 501 × 2#super[7] = 64,128바이트를 뜻한다. 캡처를 연결 중간부터 시작하면 SYN을 못 봤으므로 와이어샤크는 스케일 계수를 모른다("window size scaling factor: -1 (unknown)"). 성능 분석용 캡처는 *연결 시작 전부터* 떠야 하는 이유다.

=== SYN 옵션을 바이트로 읽기

```text
# 예시 출력 — 리눅스 클라이언트 SYN의 TCP 옵션 영역 (20바이트)
02 04 05 b4        MSS, len 4, 1460
04 02              SACK-Permitted, len 2
08 0a 00 98 c1 7d 00 00 00 00   Timestamps, len 10, TSval=10011005, TSecr=0
01                 NOP (정렬용)
03 03 07           Window Scale, len 3, shift 7
```

옵션 영역은 최대 40바이트(데이터 오프셋 15 × 4 − 20)다. 위 SYN은 이미 20바이트를 썼으므로 남는 공간은 20바이트뿐이다. MPTCP(RFC 8684), TCP-AO(RFC 5925), TFO 쿠키를 동시에 넣기 어려운 이유이며, TCP 확장이 점점 어려워지는 구조적 한계이기도 하다.

== 느린 전송 진단: 누가 속도를 제한하는가

"파일 전송이 느리다"의 원인은 셋 중 하나다. *송신 애플리케이션이 데이터를 늦게 준다(app-limited), 수신 측 윈도우가 작다(rwnd-limited), 혼잡 윈도우나 송신 버퍼가 작다(cwnd/sndbuf-limited).* 리눅스 커널은 이 시간을 연결별로 누적해 `ss` 로 보여 준다(커널 4.9 이후 `tcp_info` 의 busy/rwnd_limited/sndbuf_limited 필드).

```text
# 예시 출력 — RTT 32 ms 구간의 대용량 전송
$ ss -tin dst 198.51.100.40
ESTAB 0 3145728 10.20.0.5:52210 198.51.100.40:22
   cubic wscale:7,7 rto:236 rtt:32.4/1.1 mss:1448 cwnd:742 ssthresh:512
   bytes_sent:2147483648 bytes_acked:2144338000 send 265Mbps
   pacing_rate 318Mbps delivery_rate 92Mbps
   busy:38420ms rwnd_limited:31100ms(80.9%) sndbuf_limited:120ms(0.3%)
   rcv_space:14480 notsent:2900000 minrtt:31.2
```

`rwnd_limited` 가 80%이므로 병목은 *수신 측* 이다. 상대가 광고하는 윈도우가 BDP(92 Mbps가 아니라 회선 1 Gbps × 32 ms ≈ 4 MB)보다 훨씬 작다. 수신 서버의 `net.ipv4.tcp_rmem` 최댓값이나 애플리케이션이 `SO_RCVBUF` 를 고정해 자동 튜닝을 꺼 버렸는지(소켓 옵션을 명시하면 리눅스는 그 연결의 자동 튜닝을 중단한다) 확인한다. 반대로 `sndbuf_limited` 가 크면 송신 측 `tcp_wmem`, 둘 다 작고 `cwnd` 가 계속 꺾이면 경로 손실(`retrans` 증가)이나 큐 문제다.

#table(
  columns: (auto, 1fr, 1fr),
  [지표], [의미], [다음 행동],
  [`rwnd_limited` 높음], [수신 윈도우 부족], [수신 측 `tcp_rmem`, 앱의 고정 `SO_RCVBUF`, 수신 앱 처리 속도],
  [`sndbuf_limited` 높음], [송신 버퍼 부족], [`tcp_wmem` 최댓값, 앱의 `SO_SNDBUF`],
  [`busy` 대비 둘 다 낮음 + `app_limited`], [애플리케이션이 데이터를 늦게 씀], [디스크 I/O, 암호화 CPU, 단일 스레드 병목],
  [`retrans` 증가, `cwnd` 감소 반복], [경로 손실·혼잡], [`mtr` 로 손실 지점, 큐 길이, 정책기(policer) 의심],
  [`rtt` 가 `minrtt` 의 수 배], [큐 지연(버퍼블로트)], [AQM(fq\_codel), BBR 검토],
)

#note("정책기(policer)와 TCP")[
  통신사 회선이나 클라우드 인스턴스의 대역폭 제한이 *셰이퍼(shaper, 큐에 쌓았다 내보냄)* 가 아니라 *정책기(policer, 초과분 즉시 폐기)* 로 구현되면, 손실 기반 혼잡 제어(CUBIC)는 톱니 모양으로 크게 흔들린다. Google의 대규모 측정 연구는 정책기를 거치는 흐름의 손실률이 그렇지 않은 흐름보다 여러 배 높음을 보였다. 계약 대역폭보다 약간 낮게 송신 측에서 셰이핑(`tc tbf`)하거나 BBR처럼 전송률을 직접 제어하는 알고리즘이 도움이 된다.
]

=== 연결이 안 맺어질 때

+ 클라이언트에서 `ss -tan state syn-sent` — SYN_SENT가 쌓이면 SYN이 사라지거나 SYN-ACK이 돌아오지 않는 것이다.
+ 서버에서 `ss -ltn` 의 Recv-Q(현재 accept 대기열)와 Send-Q(백로그 최댓값) 비교, `nstat -az TcpExtListenOverflows TcpExtListenDrops` 증가 여부. 백로그가 넘치면 커널은 SYN이나 마지막 ACK를 *조용히 버린다*.
+ `TcpExtSyncookiesSent` 증가 — SYN Cookie가 동작 중이면 대기열 압박(공격 또는 정상 피크).
+ 양 끝 캡처로 SYN, SYN-ACK이 어디서 사라지는지 확인. SYN-ACK이 서버에서 나갔는데 클라이언트에 도착하지 않으면 경로상 상태 기반 장비(비대칭 경로)를 의심한다.

== 사례 연구: 피크 시간의 연결 지연

#fig("/figures/p02/ch12-queues.svg", [리스닝 소켓의 두 큐. accept 큐가 차면 핸드셰이크가 끝난 연결도 버려진다])

한 서비스의 API 서버가 이벤트 시작 시각마다 수 초씩 응답이 늦어지는 현상을 보였다. CPU는 여유가 있었다. 분석은 다음과 같이 진행되었다.

+ `nstat` 에서 `TcpExtListenOverflows` 가 이벤트 시각마다 급증.
+ `ss -ltn` 에서 리스닝 소켓의 Send-Q(백로그 한도)가 128 — 애플리케이션 프레임워크의 기본 `listen(128)` 값.
+ 클라이언트 측 캡처에서 SYN 재전송(1초, 3초 간격)이 보임 — 서버가 핸드셰이크 마지막 ACK를 버려 클라이언트가 재전송하거나, SYN 큐 처리 지연.

조치는 애플리케이션의 백로그를 4096으로 올리고(`somaxconn` 도 확인), accept 루프를 별도 스레드로 분리하며, 로드밸런서와 서버 사이 연결을 keepalive 풀로 바꿔 새 연결 생성 자체를 줄이는 것이었다. 1초 단위로 튀는 지연은 거의 항상 *TCP 재전송 타이머(초기 RTO 1초)* 의 흔적이라는 점을 기억하자. 지연 분포 그래프에서 1초, 3초, 7초에 봉우리가 있다면 SYN 손실이다.

== 더 읽을거리: 핵심 RFC

#table(
  columns: (auto, 1fr),
  [RFC], [제목·의의],
  [9293], [TCP 통합 명세(RFC 793 대체)],
  [5681 / 6582], [혼잡 제어 기본 / NewReno],
  [6298 / 8985], [RTO 계산 / RACK-TLP],
  [2018 / 7323], [SACK / Window Scale·Timestamps],
  [6928 / 7413], [초기 윈도우 10 / TCP Fast Open],
  [9438 / 8257], [CUBIC / DCTCP],
  [3168 / 9330–9332], [ECN / L4S 구조·DualQ·ECN 확장],
  [4987 / 5961 / 6528], [SYN Flood 대응 / 블라인드 공격 완화 / ISN 생성],
  [5925 / 5082], [TCP-AO / GTSM],
  [8684], [MPTCP v1],
)

== 깊이 읽기: TCP는 왜 아직도 진화하는가

TCP는 50년 된 프로토콜이지만 리눅스 커널의 TCP 코드는 지금도 매 릴리스마다 바뀐다. 그 원동력은 *망 환경의 변화* 다. 1980년대 TCP는 수십 kbps 링크와 수백 ms RTT를 상정했다. 오늘날 TCP는 데이터센터 안의 400 Gbps·수 µs RTT부터, 위성 인터넷의 수백 ms RTT, 이동통신의 급변하는 대역폭과 무선 손실까지 같은 코드로 감당해야 한다. 한 가지 혼잡 제어가 모든 환경에 최적일 수 없는 이유다.

데이터센터에서는 RTO 최솟값 200 ms가 µs 단위 RTT와 맞지 않아 incast 문제가 생기고, 이를 위해 DCTCP와 같은 ECN 기반 제어, RTO 최솟값을 낮추는 설정, 그리고 아예 TCP를 우회하는 RDMA(RoCEv2)와 같은 기술이 쓰인다. AI 학습 클러스터의 GPU 간 통신은 대부분 RDMA이며, 손실에 극도로 민감해 PFC·ECN 기반의 무손실 이더넷을 만든다(4부). 반대로 위성 인터넷(저궤도 LEO 포함)처럼 RTT가 길고 지터가 큰 환경에서는 BBR류의 모델 기반 제어나 성능 향상 프록시(PEP)가 쓰인다.

이동통신 환경은 TCP에 특히 가혹하다. 무선 구간의 대역폭이 초 단위로 몇 배씩 변하고, 기지국은 큰 버퍼를 가지며, 핸드오버 중에는 일시적으로 패킷이 몰려 도착한다. 손실 기반 혼잡 제어는 큰 버퍼를 채워 지연을 키우고, 핸드오버 지연을 손실로 오인해 속도를 떨어뜨린다. 그래서 동영상 스트리밍·SNS 서비스 사업자들은 서버 측에서 BBR 등 지연 기반 알고리즘을 채택해 왔고, 통신사들은 L4S(초저지연·저손실·확장 가능 처리량) 같은 망 측 협력 메커니즘을 시험하고 있다. L4S는 ECN 표시를 아주 일찍, 자주 해 주고 송신측이 이에 미세하게 반응하게 해 큐 지연을 1 ms 수준으로 낮추는 것을 목표로 한다. 클라우드 게임, 원격 제어, XR처럼 지연이 중요한 서비스가 주 대상이다.

TCP의 진화를 가로막는 가장 큰 장애물은 앞서 본 *미들박스 골화* 다. TCP 헤더는 암호화되지 않으므로 중간 장비가 이를 읽고 "알려진 형태"가 아니면 버리거나 고친다. 새 옵션이나 새로운 플래그 사용법은 배포에 10년 이상이 걸리기도 한다. MPTCP는 미들박스가 옵션을 지워도 일반 TCP로 폴백하도록 복잡한 설계를 해야 했고, TCP Fast Open은 일부 미들박스가 SYN에 실린 데이터를 버리는 문제 때문에 광범위하게 켜지지 못했다. QUIC이 전송 헤더 대부분을 암호화한 것은 이 경험에서 나온 결정이다. 중간 장비가 볼 수 없으면 간섭할 수도 없다(3부).

그렇다고 TCP가 QUIC으로 완전히 대체될 것 같지는 않다. 커널 TCP는 하드웨어 오프로드(TSO, LRO, TLS 오프로드 kTLS)와 결합해 CPU 효율이 매우 높고, 데이터베이스·스토리지·메시징처럼 장시간 연결을 유지하는 내부 트래픽에서 QUIC의 이점(연결 수립 지연 단축, 연결 이동성)은 상대적으로 작다. 또한 TCP의 동작은 수십 년간 축적된 진단 도구와 운영 지식으로 뒷받침된다. 네트워크 엔지니어에게 TCP는 앞으로도 오랫동안 "가장 자주 마주치는 프로토콜"일 것이다. 그러므로 `ss -ti` 한 줄을 읽고 병목이 망인지, 수신측인지, 송신측 애플리케이션인지 판단하는 능력은 여전히 가장 가치 있는 기술 중 하나다.

== 점검 질문과 해설

*Q1. "TCP 연결이 끊겼다"는 것을 애플리케이션은 언제 알게 되나?* \
상대가 FIN을 보내면 `read()` 가 0을 반환하고, RST를 보내면 다음 `read/write` 가 오류(ECONNRESET)를 낸다. 그러나 상대가 전원이 꺼지거나 망이 끊긴 경우에는 *아무 신호도 오지 않는다*. 데이터를 보내는 중이라면 재전송이 계속 실패한 뒤(리눅스 `tcp_retries2` 기본 15회, 약 15분) 오류가 나고, 아무것도 보내지 않는 유휴 연결은 keepalive가 없으면 영원히 살아 있는 것처럼 보인다. 그래서 애플리케이션 수준 하트비트와 `TCP_USER_TIMEOUT` 설정이 중요하다.

*Q2. MSS와 MTU의 관계는?* \
MSS = MTU − IP 헤더 − TCP 헤더(옵션 제외). IPv4 이더넷에서 1500 − 20 − 20 = 1460, IPv6에서는 1500 − 40 − 20 = 1440이다. Timestamps 옵션(12바이트)을 쓰면 실제 페이로드는 1448(IPv4)이 된다. `ss -ti` 의 `mss:1448` 이 그 값이다.

*Q3. 재전송률이 몇 %면 문제인가?* \
환경에 따라 다르지만, 데이터센터 내부에서 0.1%를 넘으면 조사 대상이고, 인터넷 구간에서는 1–2%까지 흔하다. 중요한 것은 절대값보다 *변화* 다. 평소 0.05%였던 링크가 1%가 되었다면 원인을 찾는다. 재전송이 특정 경로·특정 시간에 몰리는지 보면 혼잡인지 물리 계층 오류인지 구별할 수 있다.

*Q4. 큰 소켓 버퍼는 항상 좋은가?* \
장거리 고대역 회선에서는 필요하지만, 버퍼가 크면 메모리 사용이 늘고 애플리케이션 수준 지연(송신 버퍼에 쌓여 대기)이 커질 수 있다. 실시간성이 중요한 애플리케이션은 `TCP_NOTSENT_LOWAT` 으로 커널 송신 큐에 쌓이는 미전송 데이터를 제한해 최신 데이터를 우선 보낸다.

*Q5. SYN Cookie를 켜면 단점은 없나?* \
상태를 저장하지 않으므로 SYN에 있던 일부 옵션(Window Scale, SACK 등) 정보가 손실될 수 있었으나, 리눅스는 Timestamps 필드에 이를 인코딩해 대부분 보존한다. 큐가 넘칠 때만 동작하므로 평상시 성능 영향은 없다. 켜 두는 것이 표준이다.

== 핵심 용어

#table(
  columns: (auto, 1fr),
  [용어], [정의],
  [ISN], [초기 순서 번호. 예측 불가능해야 함(RFC 6528)],
  [MSS], [TCP 세그먼트가 실을 수 있는 최대 페이로드],
  [rwnd / cwnd], [수신자 광고 윈도우 / 혼잡 윈도우],
  [BDP], [대역폭 × 지연. 회선을 채우는 데 필요한 미확인 데이터 양],
  [RTO], [재전송 타임아웃],
  [SACK], [선택적 확인 응답],
  [RACK-TLP], [시간 기반 손실 감지와 꼬리 손실 탐침],
  [버퍼블로트], [과도한 버퍼로 인한 큐 지연 증가],
  [ECN], [폐기 대신 표시로 혼잡을 알리는 메커니즘],
)

== 요약

- TCP는 순서 번호·ACK·재전송으로 신뢰성을, 윈도우로 흐름·혼잡 제어를 구현한다.
- 핸드셰이크는 양방향 ISN 확인이며, accept 큐 포화는 `ss -ltn` 의 Recv-Q로 보인다.
- CLOSE_WAIT 과다는 애플리케이션 버그, TIME_WAIT은 안전장치이며 문제는 설계(풀링)로 푼다.
- 손실 복구는 중복 ACK → SACK → RACK-TLP로 정교해졌다.
- 혼잡 제어는 손실 기반(CUBIC)에서 모델 기반(BBR)과 ECN 기반(DCTCP, L4S)으로 진화 중이다.
- SYN Cookie, RFC 5961, TCP-AO·GTSM은 TCP 계층 방어의 기본기다.

#exercises(
  [RTT 20 ms, 1 Gbps 회선의 BDP를 계산하고 필요한 Window Scale 값을 구하라.],
  [TIME_WAIT 이 없으면 어떤 시나리오에서 데이터가 오염되는가?],
  [서버에 CLOSE_WAIT 연결이 수천 개 쌓였다. 원인 후보와 확인 방법을 설명하라.],
  [Nagle 알고리즘과 Delayed ACK가 결합해 지연을 만드는 과정을 시퀀스 다이어그램으로 그려라.],
  [BBR이 무선 환경에서 CUBIC보다 높은 처리량을 내는 이유를 손실의 원인 관점에서 설명하라.],
  [`tcpdump -nn 'tcp[tcpflags] & tcp-syn != 0'` 출력에서 SYN Flood를 구별하는 지표 세 가지를 들어라.],
)
