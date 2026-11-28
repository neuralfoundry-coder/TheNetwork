#import "/style/theme.typ": *

= UDP와 실시간 전송(RTP)

#intro[
  - 8바이트 헤더 UDP(RFC 768)가 단순함으로 얻는 것과 잃는 것
  - UDP 위 애플리케이션의 책임: 혼잡 제어, 재전송, 경로 MTU(RFC 8085)
  - RTP/RTCP(RFC 3550)의 순서 번호·타임스탬프·SSRC, 지터 버퍼
  - SRTP, SIP/SDP, NAT 통과(STUN·TURN·ICE), WebRTC
  - VoIP 품질 지표(MOS, 지연, 지터, 손실)와 UDP 증폭 공격 방어
]

== 단순함의 미덕

UDP(User Datagram Protocol)는 1980년 *RFC 768* 로 정의되었다. 문서 전체가 3쪽이다. UDP가 IP 위에 더하는 것은 단 두 가지, *포트 번호* 와 *선택적 체크섬* 이다. 연결도, 순서 보장도, 재전송도, 흐름 제어도 없다. 그렇기에 UDP는 다음과 같은 경우에 선택된다.

- *지연이 신뢰성보다 중요할 때*: 음성·영상 통화에서 200 ms 늦게 도착한 패킷은 도착하지 않은 것과 같다. TCP의 재전송은 오히려 해가 된다.
- *요청-응답이 한 패킷으로 끝날 때*: DNS, NTP, SNMP, DHCP. 핸드셰이크 비용이 본 작업보다 크다.
- *멀티캐스트·브로드캐스트*: TCP는 1:1 연결이라 불가능하다. IPTV, 금융 시세 배포가 UDP 멀티캐스트를 쓴다.
- *새 전송 프로토콜의 토대*: QUIC(HTTP/3), WireGuard, DTLS, 게임 엔진의 자체 프로토콜은 모두 UDP 위에 사용자 공간에서 구현된다. 커널과 중간 장비를 바꾸지 않고 진화할 수 있기 때문이다(3부).

#table(
  columns: (auto, auto, 1fr),
  [필드], [크기], [설명],
  [Source Port], [16 bit], [응답이 필요 없으면 0 가능],
  [Destination Port], [16 bit], [서비스 식별],
  [Length], [16 bit], [헤더 포함 길이(최소 8)],
  [Checksum], [16 bit], [IPv4에서는 선택(0 = 없음), IPv6에서는 필수(RFC 8200, 터널 예외 RFC 6935)],
)

== UDP 애플리케이션의 책임

UDP는 아무것도 하지 않으므로 그 위의 애플리케이션이 모든 것을 해야 한다. *RFC 8085(UDP Usage Guidelines, BCP 145)* 는 UDP를 쓰는 프로토콜이 지켜야 할 의무를 정리한다.

#table(
  columns: (auto, 1fr),
  [책임], [권고],
  [혼잡 제어], [대량 전송이면 TCP 친화적 속도로. 저속(초당 수 패킷)이면 최소한 RTT당 1패킷 수준과 지수 백오프],
  [메시지 크기], [경로 MTU를 넘지 않게. IPv4는 576, IPv6는 1280 바이트가 보장 하한. 단편화에 의존하지 말 것],
  [신뢰성], [필요하면 애플리케이션이 재전송·타임아웃 구현],
  [체크섬], [끄지 말 것],
  [증폭 방지], [요청보다 큰 응답을 검증되지 않은 출발지로 보내지 말 것],
  [미들박스 수명], [NAT UDP 매핑은 수십 초 만에 만료(RFC 4787 최소 2분 권고, 실제는 더 짧은 장비 다수) → 15–30초 keepalive],
)

DNS가 좋은 사례다. 512바이트 제한이 있던 시절을 지나 EDNS(0)로 큰 응답을 실을 수 있게 되었지만, 큰 UDP 응답은 단편화되어 손실되거나 증폭 공격에 악용되었다. 2020년 "DNS Flag Day"는 EDNS 버퍼 크기 기본값을 1232바이트로 낮춰 단편화를 피하도록 권고했다. 그보다 큰 응답은 TC 비트로 TCP 재시도를 유도한다(15장).

=== 소켓 수준 실무

```sh
$ ss -uanp | head -4
State  Recv-Q Send-Q Local Address:Port  Peer Address:Port Process
UNCONN 0      0      0.0.0.0:123        0.0.0.0:*     users:(("chronyd",pid=812,fd=7))
UNCONN 213760 0      0.0.0.0:5060       0.0.0.0:*     users:(("sipd",pid=2201,fd=12))
$ nstat -az UdpInErrors UdpRcvbufErrors
UdpInErrors                     48210              0.0
UdpRcvbufErrors                 48210              0.0
```

위 출력의 SIP 서버는 Recv-Q가 쌓이고 `UdpRcvbufErrors` 가 증가한다. 애플리케이션이 소켓 버퍼를 비우는 속도보다 패킷이 빨리 들어와 *커널에서 조용히 버려지는* 상태다. UDP에는 흐름 제어가 없으므로 송신측은 이를 모른다. 대책은 수신 버퍼 증가(`SO_RCVBUF`, `net.core.rmem_max`), 다중 소켓 분산(`SO_REUSEPORT`), 배치 수신(`recvmmsg`, GRO)이다.

고성능 UDP 서버(QUIC, 게임 서버)는 GSO/GRO로 세그먼트를 묶어 시스템 호출 비용을 줄인다. 리눅스 4.18 이후 UDP GSO, 5.0 이후 UDP GRO가 지원된다.

== RTP: 실시간 미디어의 표준 운반자

실시간 음성·영상은 UDP 위에 *RTP(Real-time Transport Protocol, RFC 3550)* 를 얹어 운반한다. RTP는 전송 보장을 하지 않는다. 대신 수신측이 *재생* 을 올바르게 하는 데 필요한 정보를 싣는다.

#fig("/figures/p02/ch13-rtp-header.svg", [RTP 고정 헤더. 초록 Timestamp는 미디어 클록 단위], width: 92%)

#table(
  columns: (auto, 1fr),
  [필드], [의미],
  [V(2), P, X], [버전 2, 패딩, 확장 헤더(RFC 8285 헤더 확장 — 음량, 영상 방향 등)],
  [CC / CSRC], [믹서가 섞은 원본 소스 수와 목록(회의 브리지)],
  [M], [마커. 영상 프레임의 마지막 패킷, 음성 토크스퍼트 시작],
  [PT], [페이로드 유형. 0=PCMU(G.711 µ-law), 8=PCMA, 9=G.722, 96–127은 동적(SDP로 매핑: Opus, H.264, VP8 등)],
  [Sequence Number], [패킷마다 1 증가. 손실·순서 뒤바뀜 감지],
  [Timestamp], [첫 샘플의 샘플링 시각(미디어 클록). 음성 8 kHz면 20 ms 패킷마다 160 증가, 영상은 90 kHz],
  [SSRC], [스트림 식별자(랜덤 32비트)],
)

순서 번호와 타임스탬프가 따로 있는 이유가 중요하다. 순서 번호는 *전송* 의 순서를, 타임스탬프는 *재생* 의 시각을 나타낸다. 영상 한 프레임이 패킷 10개로 쪼개지면 순서 번호는 10개 다르지만 타임스탬프는 같다. 무음 구간에서 송신을 멈추면(VAD) 순서 번호는 연속이지만 타임스탬프는 건너뛴다.

=== RTCP

RTP의 짝인 *RTCP* 는 품질 피드백 채널이다. 전통적으로 RTP 포트 + 1을 썼지만 현재는 같은 포트로 다중화한다(RFC 5761, rtcp-mux).

- *SR(Sender Report)*: NTP 벽시계 시각과 RTP 타임스탬프의 대응 → 음성과 영상 *립싱크* 에 필요.
- *RR(Receiver Report)*: 손실률, 누적 손실, 최대 순서 번호, *도착 간 지터*, 마지막 SR 이후 지연 → 송신측이 RTT를 계산.
- *SDES, BYE, APP*, 그리고 RTP/AVPF(RFC 4585)의 NACK·PLI(키프레임 요청) 피드백.

RTCP 대역폭은 세션 대역폭의 5%로 제한된다. 대규모 회의에서도 피드백이 미디어를 압도하지 않게 하기 위함이다.

=== 지터와 지터 버퍼

#fig("/figures/p02/ch13-jitter.svg", [지터 버퍼는 지연을 조금 더 감수하고 끊김을 없앤다])

송신측은 20 ms마다 패킷을 보내지만 망을 거치며 도착 간격은 15 ms, 31 ms, 18 ms처럼 흔들린다. 이것이 *지터* 다. 수신측은 패킷을 *지터 버퍼* 에 잠시 담아 두고 일정한 간격으로 꺼내 재생한다. 버퍼가 길수록 끊김은 줄지만 입-귀 지연이 늘어난다. 현대 구현(WebRTC NetEQ 등)은 측정된 지터에 따라 버퍼 길이를 동적으로 조절하고, 손실된 패킷은 *PLC(Packet Loss Concealment)* 로 이전 음성을 늘이거나 보간해 숨긴다. Opus 코덱은 FEC(인밴드 전방 오류 정정)와 DRED(심층 중복) 기능으로 손실 환경에 특히 강하다.

RFC 3550의 지터 추정은 다음과 같은 지수 평활이다. D는 연속한 두 패킷의 (도착 간격 − 타임스탬프 간격) 차이다.

```text
J(i) = J(i-1) + ( |D(i-1,i)| - J(i-1) ) / 16
```

== 품질 지표와 QoS

#table(
  columns: (auto, auto, 1fr),
  [지표], [음성 목표(일반적 기준)], [비고],
  [단방향 지연], [≤ 150 ms (ITU-T G.114)], [400 ms 이상이면 대화가 어려움],
  [지터], [≤ 30 ms], [지터 버퍼가 흡수 가능한 수준],
  [손실], [≤ 1%], [코덱·PLC에 따라 다름. 연속 손실(burst)이 더 해롭다],
  [MOS], [≥ 4.0 (1–5척도)], [E-model(ITU-T G.107)의 R값에서 환산],
)

망에서는 음성 패킷에 DSCP EF(46), 영상에 AF41(34)을 표시하고 *우선순위 큐(LLQ)* 로 처리한다. 사내 망에서는 이 표시가 유효하지만 인터넷에서는 대개 무시되거나 지워진다. 기업 VoIP는 그래서 전용망·MPLS·SD-WAN의 애플리케이션 인지 경로 선택에 의존한다.

```sh
$ sudo tshark -r call.pcap -q -z rtp,streams
========================= RTP Streams ========================
   Src IP addr  Port    Dest IP addr  Port  SSRC       Payload  Pkts Lost  Max Jitter Mean Jitter
   10.30.1.21  16384   10.30.9.5    20000  0x3A9F21C0 g711U    7512 31 (0.4%)  18.42  4.11
   10.30.9.5   20000   10.30.1.21   16384  0x91B0E4D2 g711U    7498 2 (0.0%)    6.03  1.92
```

== 시그널링과 NAT 통과

RTP는 미디어만 나른다. 누가 누구에게 어떤 코덱으로 어느 포트로 보낼지는 *시그널링* 이 정한다.

- *SIP(RFC 3261)*: VoIP·IMS(VoLTE, VoNR)의 표준 시그널링. INVITE/200 OK/ACK로 세션을 만들고 본문에 SDP를 싣는다. UDP/TCP 5060, TLS 5061.
- *SDP(RFC 8866)*: 미디어 기술(코덱, IP, 포트, 암호 키 정보)을 텍스트로 표현. Offer/Answer 모델(RFC 3264).
- *WebRTC*: 브라우저 간 실시간 통신. 시그널링 방식은 자유(WebSocket 등)이고 미디어는 SRTP, 데이터 채널은 SCTP over DTLS over UDP. 2021년 W3C 권고·IETF RFC 8825 등 문서군으로 표준화되었다.

```text
v=0
o=- 4611731400430051336 2 IN IP4 127.0.0.1
s=-
c=IN IP4 198.51.100.7
m=audio 40002 UDP/TLS/RTP/SAVPF 111 0
a=rtpmap:111 opus/48000/2
a=rtcp-mux
a=fingerprint:sha-256 4A:AD:...:9C
a=candidate:1 1 udp 2122260223 10.0.0.5 51000 typ host
a=candidate:2 1 udp 1686052607 198.51.100.7 40002 typ srflx raddr 10.0.0.5 rport 51000
```

SDP 안에 IP와 포트가 들어간다는 점이 NAT와 충돌한다(7장). 사설 주소를 적어 보내면 상대는 도달할 수 없다. 해법은 다음 세 가지 조합이다.

#table(
  columns: (auto, auto, 1fr),
  [기술], [RFC], [역할],
  [STUN], [8489], [외부 서버에 물어 "밖에서 본 내 주소·포트"(server-reflexive)를 알아냄],
  [TURN], [8656], [직접 연결이 불가능할 때(Symmetric NAT, UDP 차단) 중계 서버 경유],
  [ICE], [8445], [후보 주소(host, srflx, relay)를 모두 수집해 짝지어 연결성 검사 후 최선 선택],
)

일반적으로 WebRTC 통화의 상당 비율은 직접 연결에 성공하지만, 기업망처럼 UDP가 막힌 환경에서는 TURN over TCP/TLS 443으로 우회한다. TURN 서버는 비용(대역폭)이 큰 인프라이므로 서비스 운영자는 TURN 사용률을 핵심 지표로 관리한다.

#practice("콜센터·VoLTE 망의 음성 품질 관리")[
  국내 대형 콜센터는 IP-PBX·SBC(Session Border Controller)를 경계에 두고 통신사 SIP 트렁크와 연결하는 구조가 일반적이다. SBC는 시그널링 정규화, 토폴로지 은닉, 미디어 앵커링(RTP를 SBC가 중계), 코덱 변환, DoS 보호를 담당한다. 품질 민원("말이 끊긴다")이 생기면 점검 순서는 ① SBC의 통화별 RTCP 통계(손실·지터)로 구간 특정 — 상담원 측인지 트렁크 측인지 ② 상담원 PC·소프트폰이라면 Wi-Fi 구간과 VPN 터널의 지연·지터 ③ DSCP 표시가 엣지 스위치에서 신뢰되는지(trust 설정) ④ WAN 구간 LLQ 대역폭이 동시 통화 수 × 코덱 대역폭(G.711 20 ms ≈ 87 kbps/이더넷 기준 단방향)을 수용하는지. 이동통신 VoLTE/VoNR은 IMS 코어 안에서 같은 SIP/RTP 구조를 쓰며 EVS·AMR-WB 코덱과 QCI/5QI 1번 전용 베어러로 품질을 보장한다(5부).
]

#security("UDP 기반 공격과 방어")[
  - *반사·증폭 DDoS*: 공격자가 피해자 주소로 출발지를 위조해 작은 요청을 보내면, 서버가 큰 응답을 피해자에게 보낸다. 증폭률이 큰 프로토콜은 Memcached(최대 수만 배, 2018년 1.35 Tbps 공격), NTP monlist, CLDAP, DNS(ANY·DNSSEC 응답), SSDP, CharGEN 등이다. 대응: 노출된 UDP 서비스를 인터넷에서 닫기, NTP `monlist` 비활성화(15장), DNS 응답 속도 제한(RRL), 통신사의 BCP 38 출발지 검증.
  - *QUIC·DTLS의 증폭 방지*: 주소가 검증되기 전에는 받은 바이트의 3배까지만 보낸다(RFC 9000). UDP 위 새 프로토콜을 설계할 때 따라야 할 원칙이다.
  - *SIP 스캐닝과 요금 사기(Toll Fraud)*: 인터넷에 노출된 SIP 서버에 계정 대입 공격 후 국제 고액 번호로 통화를 발생시킨다. SBC의 등록 속도 제한, 국가별 발신 제한, 비정상 통화 패턴 탐지가 표준 대응이다.
  - *미디어 암호화*: 평문 RTP는 캡처만으로 통화 내용을 복원할 수 있다(tshark·Wireshark의 RTP 재생 기능). *SRTP(RFC 3711)* 와 키 교환 DTLS-SRTP(RFC 5764)를 쓴다. WebRTC는 SRTP가 의무다. 구형 SDES(SDP에 키를 평문으로) 방식은 시그널링이 TLS가 아니면 의미가 없다.
  - *UDP 스캔 탐지*: UDP 포트 스캔은 닫힌 포트의 ICMP Port Unreachable로 드러난다. 출구 ICMP Type 3 Code 3의 급증은 내부 대상 스캔의 신호다.
]

== 코드로 보는 RTP 수신 통계

RTCP 수신 보고서(RR)의 손실률과 지터는 수신측이 RTP 헤더만 보고 계산한다. 아래 코드는 RFC 3550 부록 A의 알고리즘을 단순화한 것이다. 순서 번호는 16비트라 금방 한 바퀴 돌기 때문에 `wrapping_sub` 로 비교하고, "앞으로 32768 이내면 더 새로운 패킷"으로 간주한다. 지터는 *전송 시간(transit = 도착 시각 − 타임스탬프)* 의 변화량을 1/16 가중치로 평활한다. 도착 시각은 반드시 RTP 클록 단위(음성 8 kHz면 1 ms = 8틱)로 환산해야 한다.

#raw(read("/code/crates/ch13-rtpstat/src/lib.rs"), lang: "rust", block: true)

실제 구현은 여기에 몇 가지를 더한다. 순서 번호 랩어라운드 횟수(cycles)를 세어 확장 최대 순서 번호를 만들고, SSRC 충돌이나 송신측 재시작(순서 번호 급변)을 감지하며, 보고 간격마다 *구간 손실률(fraction lost)* 을 8비트 고정소수로 보고한다. 손실이 음수가 될 수도 있다는 점(중복 패킷 때문)도 RFC가 명시한다.

== 대역폭 계산과 코덱 선택

VoIP 대역폭은 코덱 비트레이트보다 *헤더 오버헤드* 가 지배하는 경우가 많다. 20 ms 패킷화 기준으로 계산해 보자.

#table(
  columns: (auto, auto, auto, auto, auto),
  [코덱], [비트레이트], [페이로드/패킷], [IP+UDP+RTP], [IP 계층 대역폭],
  [G.711], [64 kbps], [160 B], [40 B], [80 kbps],
  [G.729], [8 kbps], [20 B], [40 B], [24 kbps],
  [G.722], [64 kbps], [160 B], [40 B], [80 kbps],
  [Opus(음성, 가변)], [약 16–32 kbps], [40–80 B], [40 B], [약 32–48 kbps],
  [AMR-WB 12.65], [12.65 kbps], [약 33 B], [40 B(+RoHC로 압축 가능)], [약 29 kbps],
)

이더넷 프레임 헤더(14 B + FCS 4 B, 프리앰블·IFG 20 B)를 더하면 G.711은 회선상 약 87–95 kbps가 된다. IPsec·GRE·SD-WAN 오버레이를 거치면 패킷당 50–80 B가 더 붙어 G.729의 경우 헤더가 페이로드의 5배가 된다. 이동통신은 *RoHC(RFC 3095, 5795)* 로 40 B 헤더를 1–3 B로 압축해 무선 구간 효율을 높인다.

패킷화 간격도 트레이드오프다. 10 ms로 줄이면 지연은 10 ms 감소하지만 패킷 수가 2배가 되어 헤더 오버헤드도 2배다. 30–40 ms로 늘리면 효율은 좋아지지만 패킷 하나의 손실이 더 긴 음성 구간을 지운다.

== 실습: 손실·지터가 음성에 미치는 영향

```sh
# 12장 netem 랩 재사용: 지연 40 ms ± 15 ms(정규분포), 2% 버스트 손실(Gilbert-Elliott)
sudo ip netns exec rtr tc qdisc change dev r1 root handle 1: netem \
     delay 40ms 15ms distribution normal loss gemodel 2% 30%
# GStreamer로 Opus RTP 송수신 (테스트 톤)
sudo ip netns exec srv gst-launch-1.0 udpsrc port 5004 caps="application/x-rtp,media=audio,encoding-name=OPUS,clock-rate=48000" \
     ! rtpjitterbuffer latency=60 ! rtpopusdepay ! opusdec plc=true ! fakesink &
sudo ip netns exec host gst-launch-1.0 audiotestsrc ! opusenc inband-fec=true packet-loss-percentage=5 \
     ! rtpopuspay ! udpsink host=198.51.100.80 port=5004
```

`rtpjitterbuffer latency` 를 20, 60, 150 ms로 바꾸며 수신측 로그의 `num-lost`, `num-late` 통계(`GST_DEBUG=rtpjitterbuffer:5`)를 비교하면, 버퍼가 짧을 때는 늦게 도착한 패킷이 손실로 처리되고(late), 길 때는 손실은 줄지만 지연이 늘어나는 트레이드오프를 숫자로 확인할 수 있다. 같은 캡처를 Wireshark의 *Telephony → RTP → Stream Analysis* 에 넣으면 패킷별 지터·델타 그래프를 볼 수 있다.

#table(
  columns: (auto, 1fr),
  [Wireshark 지표], [해석],
  [Max Delta], [연속 패킷 사이 최대 간격. 송신 간격(20 ms)보다 크게 튀면 경로 지연 스파이크],
  [Max Jitter / Mean Jitter], [RFC 3550 지터(ms). 30 ms 이상 지속이면 지터 버퍼 재검토],
  [Lost (Sequence errors)], [순서 번호 누락. 연속(burst) 여부 확인],
  [Wrong timestamp], [송신측 클록 문제·믹서 오류],
)

== 멀티캐스트와 실시간 스트리밍

IPTV와 증권 시세처럼 하나의 원천이 수천 수신자에게 같은 데이터를 보내는 경우 *IP 멀티캐스트* 가 쓰인다. 수신 호스트는 *IGMPv3(RFC 3376)* / *MLDv2* 로 그룹 가입을 알리고, 라우터는 *PIM-SM(RFC 7761)* 이나 원천을 지정하는 *SSM(RFC 4607, 232.0.0.0/8)* 으로 분배 트리를 만든다. 스위치는 IGMP 스누핑으로 가입한 포트에만 전달한다.

국내 IPTV 서비스는 통신사 망 내부에서 멀티캐스트로 실시간 채널을 분배하는 구조가 일반적이며, 채널 전환 지연을 줄이기 위해 전환 순간에는 유니캐스트 버스트로 시작하고 멀티캐스트로 갈아타는 기법(RFC 6285 유형)이 쓰인다. 거래소 시세 배포 역시 UDP 멀티캐스트를 쓰며, 손실 복구를 위해 A/B 두 개의 동일 피드를 서로 다른 경로로 보내고 수신측이 먼저 온 패킷을 택하는 *아비트리지* 방식을 쓴다. 이 방식은 순서 번호 기반이라는 점에서 RTP의 사고방식과 같다.

인터넷 규모에서는 멀티캐스트가 실패했고, 대신 *HTTP 기반 적응형 스트리밍(HLS, DASH)* 과 CDN이 주류가 되었다. 실시간 지연이 중요하면 LL-HLS나 WebRTC 기반 방송(송출은 WHIP, RFC 9725 — 시청용 WHEP은 2026년 11월 현재 인터넷 초안)이 쓰이며, 2020년대 중반에는 QUIC 위 미디어 전송인 *MoQ(Media over QUIC)* 표준화가 IETF에서 진행 중이다(3부).

#fig("/figures/p02/ch13-ice.svg", [ICE의 연결 시도 순서: 직접 연결을 우선하고 실패 시 TURN 중계])

== RTP 패킷 한 개를 바이트로 읽기

WebRTC 통화에서 캡처한 Opus 오디오 RTP 패킷의 앞부분을 보자. 20 ms 프레임, 48 kHz 클록, 동적 PT 111이다(SDP의 `a=rtpmap:111 opus/48000/2`).

```text
# 예시 출력 — RTP 헤더 12바이트 + 헤더 확장
90 6f 1a 2b  00 0e 4d 80  3c 9f 21 aa  be de 00 01  10 ff 00 00 ...
```

#table(
  columns: (auto, auto, 1fr),
  [바이트], [값], [해석],
  [0x90], [1001 0000], [V=2, P=0, *X=1(헤더 확장 있음)*, CC=0(CSRC 없음)],
  [0x6f], [0110 1111], [M=0, PT=0x6f=111 → Opus],
  [0x1a2b], [6,699], [Sequence Number. 패킷마다 1 증가, 65,535 다음 0으로 랩],
  [0x000e4d80], [937,344], [Timestamp. 20 ms × 48,000 Hz = *패킷마다 960씩 증가*],
  [0x3c9f21aa], [—], [SSRC. 송신 스트림 식별자(무작위)],
  [0xbede 0001], [—], [RFC 8285 1바이트 헤더 확장, 길이 1워드],
  [0x10 0xff], [ID=1, L=0, 값 0xff], [예: audio-level 확장(RFC 6464). 음성 활동·레벨 표시],
)

타임스탬프 증가량은 *샘플링 클록 기준* 이므로 코덱마다 다르다. G.711(8 kHz, 20 ms)은 160씩, 비디오(90 kHz 클록)는 프레임 간격 33.3 ms에서 약 3,000씩 늘어난다. 비디오의 한 프레임은 여러 RTP 패킷으로 나뉘고, 이 패킷들은 *같은 타임스탬프* 를 가지며 마지막 패킷만 Marker 비트가 1이다. 그래서 비디오 스트림 분석에서 "타임스탬프가 같은 패킷 묶음 = 한 프레임"이다.

SRTP로 암호화되어도 RTP 헤더 12바이트는 *평문* 으로 남고(무결성만 보호), 페이로드만 암호화된다. 그래서 망 장비는 암호화된 통화에서도 순서 번호로 손실을, 타임스탬프로 지터를 측정할 수 있다. 반대로 헤더 확장의 audio-level은 말하는 구간을 노출하는 프라이버시 문제가 있어 RFC 6904(헤더 확장 암호화)나 cryptex(RFC 9335)로 보호할 수 있다.

== RTCP 보고에서 품질 지표 계산하기

RTCP 수신 보고(RR) 블록 하나에는 송신 SSRC별로 다음 값이 들어간다. 각 값이 *어떻게 계산되는지* 알면 장비가 보여 주는 MOS·손실률 수치를 검증할 수 있다.

#table(
  columns: (auto, auto, 1fr),
  [필드], [크기], [계산],
  [fraction lost], [8 bit], [직전 보고 이후 (기대 − 수신) / 기대 × 256. 0x0c = 12/256 ≈ 4.7%],
  [cumulative lost], [24 bit], [세션 시작 이후 누적 손실(중복 수신이 있으면 음수 가능)],
  [extended highest seq], [32 bit], [상위 16비트는 랩어라운드 횟수, 하위 16비트는 최대 순서 번호],
  [interarrival jitter], [32 bit], [RFC 3550 §6.4.1 평활 추정치, *타임스탬프 단위*],
  [LSR], [32 bit], [마지막으로 받은 SR의 NTP 타임스탬프 중간 32비트],
  [DLSR], [32 bit], [그 SR을 받은 뒤 이 RR을 보낼 때까지의 지연(1/65,536초 단위)],
)

지터는 연속한 두 패킷 i−1, i에 대해 도착 간격과 타임스탬프 간격의 차이 D를 구하고, J ← J + (|D| − J)/16 으로 평활한다. 값이 타임스탬프 단위이므로 Opus에서 jitter 480은 480 / 48,000 = *10 ms* 다. 이 단위 변환을 빼먹고 "지터 480 ms"라고 보고하는 실수가 흔하다.

왕복 시간은 송신자가 RR을 받은 시각 A에서 계산한다. RTT = A − LSR − DLSR. 예를 들어 송신자가 SR을 보낸 시각(LSR)이 0x5a3c.8000(초.분수), RR 도착 시각이 0x5a3c.a666, DLSR이 0x0000.1000이라면, (0xa666 − 0x8000 − 0x1000)/65,536 = 0x1666/65,536 ≈ 87.5 ms다. 송신자는 자기 시계만으로 계산하므로 양 끝 시계가 동기화될 필요가 없다는 점이 이 설계의 영리함이다.

```text
# 예시 출력 — tshark로 RTCP RR 해석
$ tshark -r call.pcap -Y rtcp.pt==201 -V | grep -E 'fraction|cumulative|jitter|delay since'
    Fraction lost: 12 / 256
    Cumulative number of packets lost: 381
    Interarrival jitter: 480
    Delay since last SR timestamp: 4096 (62 milliseconds)
```

== SDP 협상 실전: 무엇을 보고 무엇을 의심하나

SIP나 WebRTC 문제의 상당수는 SDP 한 쌍(offer/answer)을 나란히 놓고 비교하면 풀린다. 다음은 WebRTC 오디오 offer의 핵심 줄이다.

```text
v=0
o=- 4611731400430051336 2 IN IP4 127.0.0.1
s=-
t=0 0
a=group:BUNDLE 0 1
m=audio 9 UDP/TLS/RTP/SAVPF 111 63 9 0 8
c=IN IP4 0.0.0.0
a=mid:0
a=ice-ufrag:Vh3p
a=ice-pwd:7c1pMxB4qT0n1Lh8n6s9Qe2a
a=fingerprint:sha-256 4A:1F:...:9C
a=setup:actpass
a=rtcp-mux
a=rtpmap:111 opus/48000/2
a=fmtp:111 minptime=10;useinbandfec=1
a=extmap:1 urn:ietf:params:rtp-hdrext:ssrc-audio-level
a=candidate:1 1 udp 2122260223 192.168.0.12 54400 typ host
a=candidate:2 1 udp 1686052607 203.0.113.44 54400 typ srflx raddr 192.168.0.12 rport 54400
```

#table(
  columns: (auto, 1fr),
  [줄], [점검 포인트],
  [`m=audio 9 ... 0.0.0.0`], [ICE를 쓰므로 m 줄의 포트·주소는 의미 없는 자리표시자. 실제 주소는 candidate 줄],
  [PT 목록과 `rtpmap`], [answer가 고른 PT가 offer 목록 안에 있는지. 코덱 불일치는 "통화는 연결되는데 소리가 없음"의 원인],
  [`a=setup`], [DTLS 역할(actpass/active/passive). 양쪽 모두 active면 DTLS 핸드셰이크 실패],
  [`a=fingerprint`], [DTLS 인증서 해시. 시그널링이 변조되면 중간자 공격이 가능하므로 시그널링은 반드시 TLS로],
  [`candidate ... typ`], [host / srflx(STUN) / relay(TURN). relay 후보가 없고 양쪽이 대칭 NAT면 연결 불가],
  [`useinbandfec=1`], [Opus 인밴드 FEC 사용. 손실 많은 무선망에서 체감 품질 개선],
)

SIP 환경에서는 SBC(Session Border Controller)가 SDP의 `c=` 줄과 포트를 자기 주소로 다시 쓰는 *미디어 앵커링* 을 한다. "한쪽만 들리는(one-way audio)" 장애의 1순위 원인은 사설 주소가 `c=` 에 그대로 남아 상대가 미디어를 엉뚱한 곳으로 보내는 것이다. 다음 순위는 방화벽의 SIP ALG가 SDP를 *잘못* 고치는 경우로, SBC가 있는 망에서는 ALG를 끄는 것이 일반적인 권고다.

== 실시간 미디어 트러블슈팅 흐름

+ *시그널링 성공 여부*: SIP라면 INVITE → 180/183 → 200 OK → ACK가 완결되었는지. WebRTC라면 offer/answer 교환과 ICE 상태(`checking` → `connected`).
+ *ICE 후보 쌍*: 브라우저의 `chrome://webrtc-internals` 또는 `getStats()` 의 `candidate-pair` 에서 선택된 쌍의 유형. relay로만 붙는다면 UDP가 막혀 TURN/TCP·TLS(443)로 우회 중일 수 있고, 지연이 늘어난다.
+ *방향별 패킷 수*: `inbound-rtp.packetsReceived` 와 상대의 `outbound-rtp.packetsSent` 비교. 한쪽이 0이면 one-way audio.
+ *손실과 지터*: `packetsLost`, `jitter`(초 단위로 환산된 값), `jitterBufferDelay / jitterBufferEmittedCount` 로 평균 버퍼 지연.
+ *망 구간 분리*: 단말 Wi-Fi(재전송·혼잡), 액세스망, 기업 경계(QoS 재표시, 방화벽 세션 타임아웃 30초 미만 여부), 클라우드 미디어 서버.
+ *서버 측*: `nstat UdpRcvbufErrors`, 미디어 서버의 CPU(트랜스코딩), 네트워크 큐 드롭(`tc -s qdisc`).

```text
# 예시 출력 — getStats() 요약(JSON 일부)
{ "type": "inbound-rtp", "kind": "audio", "packetsReceived": 14872,
  "packetsLost": 412, "jitter": 0.031, "jitterBufferDelay": 1187.4,
  "jitterBufferEmittedCount": 14400, "concealedSamples": 52800 }
```

위 값에서 손실률은 412 / (14,872 + 412) ≈ 2.7%, 평균 지터 버퍼 지연은 1,187.4 / 14,400 ≈ 82 ms다. `concealedSamples` 52,800은 48 kHz 기준 1.1초 분량을 손실 은닉(PLC)으로 메웠다는 뜻이다. 2–3% 손실은 Opus FEC와 PLC로 대부분 가려지지만, 손실이 버스트로 몰리면 같은 평균에서도 체감 품질이 크게 떨어진다. 평균 손실률보다 *연속 손실 길이* 를 함께 보아야 하는 이유다.

== 사례 연구: 재택근무 영상회의 품질 저하

재택근무 확대 후 한 기업에서 "영상회의가 사내 VPN 접속 시에만 끊긴다"는 민원이 몰렸다. 원인은 *전체 터널(full tunnel) VPN* 이었다. 모든 트래픽이 본사를 거쳐 나가면서 ① RTT가 수십 ms 증가 ② VPN 캡슐화로 MTU 감소와 UDP 단편화 ③ 본사 인터넷 회선·VPN 집선 장비의 혼잡 ④ VPN 장비가 UDP를 TCP 터널(SSL VPN)로 감싸면서 *TCP-over-TCP* 재전송 지연이 중첩되었다.

해결책은 영상회의 서비스의 공개 IP 대역·도메인을 *스플릿 터널* 로 VPN에서 제외해 단말에서 직접 인터넷으로 보내는 것이었다. 주요 협업 서비스 사업자는 이를 위한 IP 대역 목록을 공개하고 있다. 보안 정책상 스플릿 터널이 불가능하다면, DTLS(UDP) 기반 VPN 모드를 쓰고 VPN 집선 장비의 UDP 처리 용량을 증설한다. 이 사례는 13장의 원칙 — 실시간 미디어는 재전송보다 지연이 중요하다 — 이 망 설계 결정으로 이어지는 예다.

== 더 읽을거리: 핵심 RFC

#table(
  columns: (auto, 1fr),
  [RFC], [제목·의의],
  [768 / 8085], [UDP / UDP 사용 지침(BCP 145)],
  [3550 / 3551], [RTP·RTCP / 오디오·비디오 프로파일],
  [3711 / 5764], [SRTP / DTLS-SRTP],
  [4585 / 5761 / 8285], [RTCP 피드백(AVPF) / rtcp-mux / RTP 헤더 확장],
  [3261 / 3264 / 8866], [SIP / Offer–Answer / SDP],
  [8445 / 8489 / 8656], [ICE / STUN / TURN],
  [8825], [WebRTC 개요],
  [6716], [Opus 코덱],
  [3376 / 7761 / 4607], [IGMPv3 / PIM-SM / SSM],
)

== 깊이 읽기: UDP 위에 쌓이는 새로운 인터넷

UDP는 오랫동안 "DNS와 VoIP나 쓰는 프로토콜"로 여겨졌다. 2020년대에 들어 상황은 완전히 바뀌었다. HTTP/3(QUIC)의 확산으로 대형 웹 서비스 트래픽의 상당 부분이 UDP 443으로 흐르고, WireGuard 기반 VPN, 클라우드 게임, WebRTC 회의, 영상 스트리밍의 저지연 전송까지 UDP 위에서 구현된다. 이 변화는 운영자에게 몇 가지 새로운 과제를 남긴다.

첫째, *상태 기반 장비의 UDP 처리* 다. 방화벽·NAT는 UDP 흐름의 시작과 끝을 알 수 없어 타임아웃에 의존한다. QUIC 연결은 수 분간 유휴 상태일 수 있고, 연결 ID로 NAT 재바인딩을 견딜 수 있지만, 장비가 UDP 매핑을 30초 만에 지워 버리면 매번 새 경로 검증이 필요해진다. 대규모 UDP 흐름을 처리하도록 설계되지 않은 장비는 CPU와 세션 테이블이 먼저 고갈된다. 기업망에서 QUIC을 차단하면 브라우저는 TCP(HTTP/2)로 폴백하므로 서비스는 계속되지만, 어떤 정책을 택하든 의도적으로 결정해야 한다. 가시성(TLS 검사)을 이유로 QUIC을 차단하는 조직이 많지만, 장기적으로는 QUIC을 처리할 수 있는 보안 장비로 이행하는 추세다.

둘째, *UDP 성능 최적화* 다. TCP는 커널과 NIC 오프로드가 수십 년간 최적화되어 있지만, UDP 위 사용자 공간 프로토콜은 패킷마다 시스템 호출을 하면 CPU 효율이 크게 떨어진다. 이를 위해 GSO/GRO, `sendmmsg/recvmmsg`, io_uring, AF_XDP, 그리고 NIC의 QUIC 암호 오프로드 같은 기술이 빠르게 도입되고 있다. 대형 CDN은 UDP 패킷 처리 성능이 곧 HTTP/3 서비스 비용이라는 것을 공개적으로 이야기해 왔다.

셋째, *혼잡 제어의 책임 이동* 이다. TCP는 커널이 혼잡 제어를 강제하지만, UDP 위 프로토콜은 애플리케이션이 직접 구현한다. 잘 만든 QUIC 구현은 CUBIC이나 BBR을 그대로 쓰지만, 일부 게임·스트리밍 프로토콜은 공정성을 고려하지 않은 고정 속도 전송을 한다. RFC 8085가 강조하는 "UDP 애플리케이션의 의무"는 인터넷 전체의 안정성과 직결된다. 실시간 미디어에는 지연 기반 혼잡 제어인 GCC(Google Congestion Control)나 SCReAM(RFC 8298) 같은 알고리즘이 쓰인다. 이들은 지연 증가를 혼잡의 초기 신호로 보고 큐가 차기 전에 비트레이트를 낮춘다. 영상회의 화질이 망 상태에 따라 부드럽게 바뀌는 것이 바로 이 알고리즘의 작동 결과다.

넷째, *관측성* 이다. TCP는 헤더만으로 RTT·재전송·윈도우를 수동 측정할 수 있지만, QUIC은 거의 모든 것이 암호화되어 있다. 운영자가 볼 수 있는 것은 패킷 크기·간격과 선택적으로 노출되는 *스핀 비트*(RTT 측정용 1비트, RFC 9000 §17.4) 정도다. 결국 관측은 종단 — 서버 로그(qlog 형식), 클라이언트 텔레메트리 — 으로 이동한다. 망 운영자와 서비스 운영자의 협력이 더 중요해지는 이유다. 13장에서 본 RTP 역시 SRTP로 페이로드는 암호화되지만 헤더는 평문이므로, RTP 순서 번호로 손실을 측정할 수 있다는 점에서 QUIC보다 망 친화적인 셈이다.

이 흐름에서 보듯 UDP는 "신뢰성 없는 프로토콜"이 아니라 *전송 계층 혁신의 기판* 이 되었다. 신뢰성·순서·혼잡 제어·암호화를 애플리케이션 요구에 맞게 조합할 수 있는 자유가 UDP의 진짜 가치다. 다음 3부에서 그 대표인 QUIC과 HTTP/3를 자세히 다룬다.

== 점검 질문과 해설

*Q1. 음성은 왜 TCP로 보내지 않나?* \
TCP는 손실 패킷을 재전송하는 동안 뒤의 데이터를 애플리케이션에 넘기지 않는다(HOL 블로킹). 실시간 음성에서는 재전송된 패킷이 도착할 즈음 이미 재생 시점이 지나 쓸모가 없고, 그동안 쌓인 뒤 패킷들까지 지연된다. 그래서 손실은 PLC·FEC로 숨기고 새 패킷을 제때 재생하는 것이 낫다. 다만 방화벽 때문에 UDP가 막히면 어쩔 수 없이 TCP(TURN over TCP/TLS)로 보내며, 이때 품질 저하를 감수한다.

*Q2. RTP 포트는 왜 짝수였나?* \
RFC 3550 시절 관례로 RTP는 짝수, RTCP는 다음 홀수 포트를 썼다. rtcp-mux(RFC 5761)와 BUNDLE(RFC 9143, 여러 미디어를 하나의 5-tuple에 묶음)이 일반화되면서 WebRTC는 대부분 *하나의 UDP 포트* 로 음성·영상·RTCP·데이터 채널을 모두 보낸다. 방화벽·NAT 친화적이고 ICE 검사 횟수도 줄어든다.

*Q3. MOS는 어떻게 측정하나?* \
본래 MOS는 사람 청취자들의 주관적 평가 평균이다. 운영에서는 E-model(ITU-T G.107)로 지연·손실·코덱 특성에서 R값을 계산해 MOS로 환산하는 *예측 MOS* 를 쓰고, 정밀 평가에는 원본과 수신 음성을 비교하는 POLQA(ITU-T P.863) 같은 객관 측정을 쓴다. SBC와 VoIP 모니터링 도구가 보여 주는 MOS는 대부분 E-model 기반이다.

*Q4. UDP 체크섬을 0으로 보내는 경우가 있나?* \
IPv4에서는 허용되지만 권장되지 않는다. 터널(VXLAN 등)에서는 내부 패킷에 자체 체크섬이 있고 외부 UDP 체크섬 계산 비용을 줄이기 위해 0을 쓰는 경우가 있으며, IPv6에서도 RFC 6935/6936이 특정 터널에 한해 0을 허용한다.

*Q5. TURN 서버가 없으면 WebRTC는 동작하지 않나?* \
양측이 같은 망에 있거나, 한쪽이라도 공인 주소이거나, NAT가 엔드포인트 독립 매핑이면 STUN만으로 직접 연결된다. 그러나 기업망·이동통신 CGNAT·대칭 NAT 환경에서는 일정 비율의 통화가 TURN 없이는 실패한다. 서비스를 운영한다면 TURN은 선택이 아니라 필수다.

== 핵심 용어

#table(
  columns: (auto, 1fr),
  [용어], [정의],
  [RTP / RTCP], [실시간 미디어 운반 / 품질 피드백·제어],
  [SSRC], [RTP 스트림 식별자],
  [지터 버퍼], [도착 간격 변동을 흡수하는 수신 버퍼],
  [PLC / FEC], [손실 은닉 / 전방 오류 정정],
  [SRTP], [RTP 암호화·인증 프로파일],
  [SBC], [SIP 경계 장비. 토폴로지 은닉·미디어 중계·보호],
  [ICE / STUN / TURN], [NAT 통과 절차 / 외부 주소 발견 / 중계],
  [증폭률], [공격 요청 대비 응답 크기의 비율],
)

== 요약

- UDP는 포트와 체크섬만 제공하며, 혼잡 제어·크기 제한·증폭 방지는 애플리케이션의 의무다(RFC 8085).
- UDP 수신 손실은 커널 소켓 버퍼에서 조용히 일어난다. `UdpRcvbufErrors` 를 감시하자.
- RTP는 순서 번호(전송 순서)와 타임스탬프(재생 시각), SSRC를 싣고, RTCP가 손실·지터·RTT·립싱크 정보를 제공한다.
- 지터 버퍼와 PLC가 망의 불규칙성을 흡수하며, 음성 목표는 단방향 150 ms·지터 30 ms·손실 1% 이하다.
- SIP/SDP·WebRTC는 STUN/TURN/ICE로 NAT를 통과하고, 미디어는 SRTP로 암호화한다.
- UDP 증폭 공격은 노출 서비스 차단, RRL, 출발지 검증으로 막는다.

#exercises(
  [G.711 20 ms 패킷화 시 IP/UDP/RTP 헤더를 포함한 이더넷 프레임 크기와 통화당 단방향 대역폭을 계산하라.],
  [RTP 타임스탬프가 90 kHz 클록인 영상 스트림에서 30 fps일 때 프레임 간 타임스탬프 증가량은?],
  [`UdpRcvbufErrors` 가 증가하는 서버에서 확인하고 조치할 항목을 순서대로 나열하라.],
  [Symmetric NAT 두 개 뒤의 WebRTC 단말이 연결에 성공하기까지 ICE가 시도하는 후보 쌍을 설명하라.],
  [Memcached 증폭 공격이 가능했던 조건 세 가지와 각각의 방어책을 서술하라.],
)
