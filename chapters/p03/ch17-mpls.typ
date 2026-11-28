#import "/style/theme.typ": *

= MPLS와 L3VPN

#intro[
  - MPLS가 IP 라우팅 위에 "라벨 스위칭"이라는 두 번째 전달 평면을 얹은 이유
  - 라벨 헤더 구조, 라벨 연산(PUSH·SWAP·POP), PHP와 Explicit-null
  - LDP와 RSVP-TE: 라벨 분배와 트래픽 엔지니어링의 두 축
  - VRF·RD·RT·MP-BGP로 완성되는 BGP/MPLS IP VPN(L3VPN, RFC 4364)
  - Inter-AS 옵션 A/B/C, 운영 점검 명령, 국내 통신사 기업망 서비스의 일반 구조
  - 라벨 스푸핑, VRF 누수 등 MPLS 망 고유의 보안 이슈와 방어
]

== 왜 MPLS인가

1990년대 중반 인터넷 백본은 두 가지 문제에 부딪혔다. 첫째, 당시 라우터의 최장 프리픽스 매칭(LPM)은 소프트웨어 또는 초기 ASIC으로 처리돼 ATM 스위치의 고정 길이 레이블 교환보다 느렸다. 둘째, IGP는 목적지 기준 최단 경로 하나만 쓰기 때문에 링크가 비어 있어도 트래픽을 돌릴 수 없었다. Cisco의 Tag Switching, Ipsilon의 IP Switching, IBM의 ARIS 같은 경쟁 기술이 IETF에서 통합된 결과가 *MPLS(Multiprotocol Label Switching, RFC 3031, 2001)* 다.

오늘날 LPM 속도 문제는 TCAM과 알고리즘 룩업 덕분에 사라졌다. 그럼에도 MPLS가 30년 가까이 통신사 백본의 표준으로 남은 이유는 성능이 아니라 *추상화* 다. MPLS는 "패킷을 어디로 보낼지"(제어 평면의 결정)와 "패킷을 어떻게 운반할지"(전달 평면)를 분리하고, 그 사이를 20비트 라벨이라는 작은 식별자로 연결한다. 이 추상화 위에 다음과 같은 서비스가 얹힌다.

- *L3VPN*: 수천 고객의 사설 IP 라우팅 테이블을 하나의 코어에서 격리 운반
- *L2VPN*: VPWS(의사회선), VPLS, 그리고 오늘날의 EVPN
- *트래픽 엔지니어링(TE)*: 최단 경로가 아닌 명시 경로, 대역폭 예약
- *빠른 재라우팅(FRR)*: 50 ms 이내 장애 우회
- *BGP-free 코어*: 코어 라우터(P)는 인터넷 전체 경로를 몰라도 된다

국내에서도 KT의 Premium Network(구 KORNET 백본 위 기업망), SK브로드밴드·LG유플러스의 기업 전용 VPN 상품, 그리고 금융·공공 기관 광역망 다수가 MPLS L3VPN 위에서 운영된다. 이 장은 그 동작 원리를 바닥부터 정리한다.

=== MPLS 표준의 흐름

#table(
  columns: (auto, 1fr),
  [연도], [주요 사건],
  [1996–1997], [Tag Switching(Cisco), ARIS(IBM), IP Switching(Ipsilon) 경쟁, IETF MPLS 워킹그룹 결성],
  [1999], [RFC 2547 (BGP/MPLS VPN, 정보성 문서)],
  [2001], [RFC 3031 (아키텍처), RFC 3032 (라벨 스택), RFC 3036 (LDP 초판), RFC 3209 (RSVP-TE)],
  [2005], [RFC 4090 (RSVP-TE FRR)],
  [2006], [RFC 4364 (BGP/MPLS IP VPN 표준), RFC 4447 (PW 신호)],
  [2007], [RFC 4761/4762 (VPLS), RFC 5036 (LDP 개정)],
  [2010–2011], [MPLS-TP(전송 프로파일) 표준군, RFC 6513/6514 (NG-MVPN)],
  [2015], [RFC 7432 (EVPN)],
  [2018 이후], [Segment Routing 표준화와 LDP·RSVP-TE 대체 진행(다음 장)],
)

MPLS-TP는 SONET/SDH 전송망을 대체하려는 통신사 요구로 만들어진, 제어 평면 없이(또는 정적 설정으로) 동작하고 OAM을 강화한 MPLS의 하위 집합이다. 국내에서도 2010년대 PTN(Packet Transport Network) 장비로 모바일 백홀과 전용회선 전송망에 도입됐으며, 현재는 SR 기반 전송망으로의 전환이 논의되는 영역이다.

== 라벨과 전달 평면

=== 라벨 헤더(Shim Header)

MPLS 라벨은 L2 헤더와 L3 헤더 사이에 끼워 넣는 4바이트 "심(shim)" 헤더다(RFC 3032). 이더넷에서는 EtherType `0x8847`(유니캐스트)로 표시된다.

#table(
  columns: (auto, auto, 1fr),
  [필드], [크기], [역할],
  [Label], [20 bit], [0–1,048,575. 0–15는 예약 라벨(아래 표)],
  [TC (Traffic Class)], [3 bit], [QoS 표시. 과거 이름은 EXP(RFC 5462에서 개명)],
  [S (Bottom of Stack)], [1 bit], [스택의 마지막 라벨이면 1],
  [TTL], [8 bit], [IP TTL과 동일 역할. 진입 시 IP TTL을 복사(또는 255 고정)],
)

라벨은 여러 개를 쌓을 수 있다(*라벨 스택*). 바깥 라벨은 "코어에서 어느 PE까지 가는가"(전송), 안쪽 라벨은 "그 PE에서 어떤 서비스·VRF로 넘길 것인가"(서비스)를 뜻한다. 이 2단 구조가 MPLS VPN의 핵심이다.

#table(
  columns: (auto, auto, 1fr),
  [라벨 값], [이름], [의미],
  [0], [IPv4 Explicit NULL], [마지막 홉에서 pop. TC 값을 끝까지 유지할 때 사용],
  [1], [Router Alert], [제어 평면으로 펀트(OAM)],
  [2], [IPv6 Explicit NULL], [0과 같으나 IPv6 페이로드],
  [3], [Implicit NULL], [광고 전용. 실제 패킷에는 나타나지 않음 → PHP 요청],
  [7], [Entropy Label Indicator], [다음 라벨이 ECMP 해시용 엔트로피 라벨(RFC 6790)],
  [13], [GAL], [MPLS-TP OAM 채널],
  [14], [OAM Alert], [Y.1711 OAM],
)

=== 라벨 연산과 LFIB

MPLS 라우터는 역할에 따라 이름이 다르다. 망 가장자리에서 IP 패킷에 라벨을 붙이거나 떼는 *LER(Label Edge Router)*, VPN 맥락에서는 *PE(Provider Edge)* 라고 부른다. 코어에서 라벨만 바꿔 전달하는 장비가 *LSR(Label Switching Router)*, 즉 *P(Provider)* 라우터다. 고객 측 장비는 *CE(Customer Edge)* 다.

같은 방식으로 전달되는 패킷 집합을 *FEC(Forwarding Equivalence Class)* 라 하고, FEC 하나에 대해 형성된 단방향 경로를 *LSP(Label Switched Path)* 라 한다. 전통적인 LDP 망에서 FEC는 보통 "원격 PE의 루프백 /32"이다.

#fig("/figures/p03/ch17-label-switching.svg", [LDP 기반 LSP의 라벨 분배(하류→상류)와 전달(상류→하류). 마지막 홉 전 P2가 라벨을 제거한다(PHP).])

각 LSR은 *LFIB(Label FIB)* 에 "들어온 라벨 → 연산, 나가는 라벨, 출력 인터페이스" 항목을 둔다. 연산은 세 가지다.

- *PUSH(impose)*: 라벨을 스택 맨 위에 추가. 진입 LER에서 발생
- *SWAP*: 맨 위 라벨을 다른 값으로 교체. 코어 LSR의 기본 동작
- *POP(dispose)*: 맨 위 라벨 제거

라벨은 *링크 로컬 의미(locally significant)* 다. P1이 할당한 24001은 P1에게만 의미가 있고, P2는 같은 FEC에 대해 전혀 다른 24017을 쓴다. 덕분에 라벨 공간은 라우터마다 독립적이며, 전역 조정 없이 분산 할당이 가능하다. (다음 장의 Segment Routing은 이 원칙을 일부 뒤집어 "전역 라벨"을 도입한다.)

=== 라벨 할당과 라벨 공간

라우터는 라벨 공간을 용도별로 나눠 쓴다. 0–15는 예약, 16–15999 구간은 벤더별로 정적 라벨이나 SR(다음 장)용으로 비워 두는 경우가 많고, 동적 할당은 보통 24000(IOS-XR)이나 299776(Junos) 이상에서 시작한다. 라벨 공간은 *플랫폼 전역(per-platform)* 이 일반적이어서, 같은 FEC라면 어느 인터페이스로 들어오든 같은 로컬 라벨을 쓴다(ATM 시절의 per-interface 라벨 공간은 사라졌다).

대형 PE에서는 라벨 소모량이 장비 선정 기준이 된다. per-prefix VPN 라벨을 쓰면 VRF 경로 수만큼 라벨이 필요하고, 인터넷 전체 경로를 VRF에 넣으면 100만 개를 넘는다. 하드웨어 LFIB 크기, 라벨 재할당 시의 수렴 시간까지 고려해 per-VRF/per-CE 방식을 고르는 것이 일반적이다. per-VRF 방식은 출구 PE에서 IP 룩업을 한 번 더 해야 하지만, 오늘날 ASIC에서는 문제가 되지 않는다.

=== 라벨 연산의 하드웨어 관점

라벨 스위칭이 "LPM보다 빠르다"는 1990년대의 논리는 사라졌지만, 하드웨어 관점에서 MPLS는 여전히 유리한 점이 있다. 라벨 룩업은 정확 일치(exact match)이므로 해시 테이블이나 직접 인덱싱으로 처리돼 TCAM을 쓰지 않는다. P 라우터는 고객 주소나 인터넷 경로를 저장하지 않으므로 FIB가 작고, 그만큼 저렴한 칩셋과 낮은 전력으로 높은 대역폭을 낼 수 있다. 400G·800G 시대의 코어 장비가 여전히 "MPLS 전용 경량 P 라우터"를 별도 제품군으로 두는 이유다.

ECMP 해싱에서는 주의할 점이 있다. P 라우터가 라벨 스택 아래의 IP 헤더를 들여다보고 해시하려면 페이로드 종류를 추측해야 한다(첫 니블이 4면 IPv4로 가정). L2VPN의 이더넷 프레임이 우연히 4나 6으로 시작하면 잘못 파싱돼 같은 흐름의 패킷 순서가 뒤바뀔 수 있다. 이를 막기 위해 L2VPN에는 *Control Word(RFC 4385)* 를 넣고, 해시 엔트로피가 필요하면 진입 PE가 흐름 해시를 담은 *엔트로피 라벨(RFC 6790)* 이나 *FAT 라벨(RFC 6391)* 을 추가한다.

=== PHP와 Explicit NULL

출구 PE(PE2)가 라벨을 받으면 pop한 뒤 다시 IP 룩업을 해야 한다. 한 패킷에 두 번 룩업하는 부담을 줄이려고, PE2는 자신의 루프백 FEC에 대해 *Implicit NULL(3)* 을 광고한다. 그러면 직전 홉 P2가 라벨을 미리 떼어 순수 IP 패킷(또는 VPN 라벨만 남은 패킷)을 넘긴다. 이것이 *PHP(Penultimate Hop Popping)* 다.

PHP의 부작용은 마지막 구간에서 TC(QoS) 정보가 사라진다는 점이다. 고객별 QoS 정책을 PE2 출구 큐에 적용해야 한다면 Explicit NULL(0)을 광고하도록 설정한다(예: IOS-XR `mpls ldp address-family ipv4 label local advertise explicit-null`).

=== TTL 처리와 traceroute

진입 LER은 기본적으로 IP TTL을 MPLS TTL로 복사(*uniform 모드*)하므로 고객의 traceroute에 코어 P 라우터가 그대로 드러난다. 사업자는 보통 `no mpls ip propagate-ttl`(IOS) 또는 `mpls ip-ttl-propagate disable`(IOS-XR)로 *pipe 모드* 를 써서 코어 홉을 숨긴다. 코어 토폴로지 은닉은 운영 보안의 기본이다.

== 라벨 분배: LDP와 RSVP-TE

=== LDP

*LDP(Label Distribution Protocol, RFC 5036)* 는 IGP가 계산한 최단 경로를 그대로 따라가는 라벨을 분배한다. 동작 순서는 다음과 같다.

+ *Discovery*: UDP 646으로 Hello를 멀티캐스트(224.0.0.2)해 이웃을 찾는다. 원격 이웃은 Targeted Hello(유니캐스트)를 쓴다.
+ *Session*: 주소가 큰 쪽(LSR-ID 기준)이 TCP 646으로 세션을 연다.
+ *Label Mapping*: 각 라우터가 IGP 테이블의 프리픽스마다 로컬 라벨을 할당해 모든 이웃에게 광고한다(*Downstream Unsolicited*, *Liberal Retention*).
+ 각 라우터는 IGP의 넥스트홉이 광고한 라벨만 LFIB에 설치한다.

LDP의 고질적 문제는 *IGP-LDP 동기화* 다. 링크가 올라와 IGP 인접이 먼저 맺어지면 트래픽이 그 링크로 몰리는데, LDP 세션이 아직 라벨을 교환하지 않았다면 VPN 트래픽은 라벨 없는 IP 패킷이 되어 P 라우터에서 버려진다(P는 고객 경로를 모른다). 그래서 `mpls ldp sync`(IGP가 LDP 준비 전까지 최대 메트릭 광고)와 `session protection`(링크 장애 시에도 Targeted 세션으로 라벨 유지)은 사실상 필수 설정이다.

=== LDP 메시지와 동작 모드

LDP는 네 종류의 메시지 범주를 쓴다.

#table(
  columns: (auto, auto, 1fr),
  [범주], [메시지], [역할],
  [Discovery], [Hello], [이웃 발견(UDP 646). Link Hello와 Targeted Hello],
  [Session], [Initialization, KeepAlive], [TCP 646 세션 수립과 유지, 파라미터 협상],
  [Advertisement], [Address, Label Mapping, Label Withdraw, Label Release, Label Request], [인터페이스 주소와 FEC–라벨 바인딩 교환],
  [Notification], [Notification], [오류·상태 통지],
)

LDP 동작은 세 가지 축으로 조합된다. *라벨 광고 모드* 는 요청 없이 광고하는 Downstream Unsolicited(DU)와 상류가 요청할 때만 주는 Downstream on Demand(DoD), *라벨 보존 모드* 는 넥스트홉이 아닌 이웃의 라벨도 저장하는 Liberal과 넥스트홉 라벨만 저장하는 Conservative, *라벨 분배 제어* 는 하류 라벨을 받기 전에도 광고하는 Independent와 받은 후에만 광고하는 Ordered다. 이더넷 기반 통신사 코어의 사실상 표준은 *DU + Liberal + Independent(Cisco)/Ordered(Juniper)* 조합이다. Liberal 보존 덕에 IGP 경로가 바뀌면 새 넥스트홉의 라벨을 이미 갖고 있어 즉시 전환할 수 있다. 메모리가 작은 액세스 장비나 Seamless MPLS의 셀 사이트 라우터에서는 DoD + Conservative로 필요한 라벨만 받는다.

LDP가 라벨을 할당하는 대상도 제한해야 한다. 기본값으로 모든 IGP 프리픽스(링크 주소 포함)에 라벨을 할당하면 라벨과 메모리가 낭비되므로, 실무에서는 루프백 /32에만 라벨을 할당하도록 필터를 건다(IOS-XR `mpls ldp address-family ipv4 label local allocate for host-routes`).

=== RSVP-TE

*RSVP-TE(RFC 3209)* 는 진입 LER(head-end)이 경로를 직접 계산(CSPF)하고 신호(PATH/RESV 메시지)를 보내 경로상 모든 홉에 상태를 만드는 방식이다. IGP(OSPF-TE, IS-IS TE 확장)는 링크별 예약 가능 대역폭, 관리 그룹(색상), SRLG를 광고하고, head-end는 이 TE 데이터베이스로 제약 조건을 만족하는 경로를 찾는다.

RSVP-TE의 장점은 명시 경로, 대역폭 예약, 그리고 *FRR(RFC 4090)* 이다. 링크/노드 보호용 우회 터널(bypass)을 미리 만들어 두면 장애 지점 직전 라우터(PLR)가 50 ms 안에 트래픽을 우회시킨다. 단점은 상태 확장성이다. 풀메시 PE 100대면 터널이 약 1만 개, 각 P 라우터가 그 상태를 주기적으로 refresh해야 한다. 이 상태 부담이 다음 장 Segment Routing의 직접적인 동기다.

=== RSVP-TE 구성 예

다음은 IOS-XR에서 대역폭 2 Gbps를 예약하고, 명시 경로를 우선 사용하되 실패 시 동적 경로로 대체하며, FRR 보호를 요청하는 TE 터널이다. P 라우터 쪽에는 RSVP 대역폭 풀과 link-protection용 bypass 터널(auto-tunnel backup)을 설정한다.

```
mpls traffic-eng
 interface HundredGigE0/0/0/0
  auto-tunnel backup
 !
!
rsvp
 interface HundredGigE0/0/0/0
  bandwidth 80000000
!
explicit-path name VIA-P2
 index 10 next-address strict ipv4 unicast 10.0.0.3
 index 20 next-address loose ipv4 unicast 10.0.0.4
!
interface tunnel-te100
 ipv4 unnumbered Loopback0
 destination 10.0.0.4
 signalled-bandwidth 2000000
 autoroute announce
 fast-reroute
 path-option 10 explicit name VIA-P2
 path-option 20 dynamic
 auto-bw
  application 300
```

`autoroute announce` 는 IGP가 목적지 계산 시 이 터널을 직행 링크처럼 쓰게 한다. `auto-bw` 는 실제 트래픽량을 주기적으로 측정해 예약 대역폭을 조정하는데, 망 전체에서 수천 개 터널이 동시에 재최적화되면 신호 폭주가 생길 수 있어 타이머 분산이 중요하다. 이런 운영 복잡성이 SR-TE와 PCE로의 이행을 이끌었다.

#table(
  columns: (auto, 1fr, 1fr),
  [항목], [LDP], [RSVP-TE],
  [경로], [IGP 최단 경로 추종], [CSPF 명시 경로],
  [대역폭 예약], [없음], [있음(admission control)],
  [보호], [LFA/rLFA(토폴로지 의존)], [FRR link/node protection],
  [코어 상태], [프리픽스당 라벨], [터널(LSP)당 상태 + refresh],
  [운영 난이도], [낮음], [높음(터널 설계·재최적화)],
  [2026년 추세], [SR-MPLS로 대체 진행], [SR-TE/Flex-Algo로 대체 진행],
)

== BGP/MPLS IP VPN (L3VPN)

=== 문제 정의

통신사가 은행 A와 유통사 B에게 각각 전국 지점 연결을 판다고 하자. 두 고객 모두 10.0.0.0/8 사설 주소를 쓴다. 사업자는 (1) 주소 중복을 허용하면서 (2) 고객 간 완전 격리를 보장하고 (3) 코어 라우터 부담 없이 (4) 수천 고객을 수용해야 한다. RFC 4364(구 RFC 2547bis)가 정의한 L3VPN은 네 가지 구성 요소로 이 문제를 푼다.

#fig("/figures/p03/ch17-l3vpn.svg", [L3VPN 구성 요소. PE는 고객별 VRF를 두고 MP-BGP(RR 경유)로 VPNv4 경로를 교환하며, 데이터는 2단 라벨 스택으로 운반된다.])

=== VRF

*VRF(VPN Routing and Forwarding)* 는 PE 안의 독립 라우팅 테이블이다. CE와 연결된 인터페이스가 VRF에 속하고, PE–CE 간에는 정적 경로, eBGP, OSPF 등 어떤 프로토콜이든 쓸 수 있다(사업자 망에서는 eBGP가 표준). 서로 다른 VRF의 10.1.1.0/24는 서로 다른 테이블에 있으므로 충돌하지 않는다.

=== RD: 주소를 유일하게

BGP로 VRF 경로를 다른 PE에 보내려면 경로가 전역적으로 유일해야 한다. *RD(Route Distinguisher)* 는 IPv4 프리픽스 앞에 붙는 8바이트 값으로, `65000:1` + `10.1.1.0/24` 를 합쳐 12바이트 *VPNv4 주소* 를 만든다. RD는 오직 "유일하게 만들기" 위한 값이며 어떤 VRF로 들어갈지는 결정하지 *않는다*. 실무에서는 PE마다 다른 RD(예: `PE루프백:VRF번호`, Type 1)를 써서, RR이 같은 고객 프리픽스의 경로 두 개를 모두 반사하게 하고 PE가 빠른 이중화(BGP PIC)를 할 수 있게 한다.

=== RT: 누가 받을 것인가

*RT(Route Target)* 는 BGP 확장 커뮤니티(RFC 4360)다. PE는 VRF에서 경로를 내보낼 때 export RT를 붙이고, 받은 VPNv4 경로 중 import RT가 일치하는 것만 해당 VRF에 설치한다. RT 설계로 다양한 토폴로지가 나온다.

- *Full mesh*: 모든 사이트가 같은 RT를 import/export
- *Hub-and-spoke*: 지점은 spoke RT를 export하고 hub RT만 import. 모든 지점 간 트래픽이 본점(방화벽)을 경유 — 금융권에서 흔함
- *Extranet / 공유 서비스*: 공용 서비스 VRF(DNS, 관제)의 RT를 여러 고객 VRF가 import

=== MP-BGP와 VPN 라벨

PE 간에는 *MP-BGP(RFC 4760)* 의 AFI 1 / SAFI 128(VPNv4), IPv6는 AFI 2 / SAFI 128(VPNv6, 6VPE, RFC 4659)으로 경로를 교환한다. 이 업데이트에는 VPNv4 프리픽스, RT, 넥스트홉(광고 PE의 루프백), 그리고 *VPN 라벨* 이 실린다. VPN 라벨 할당 방식은 프리픽스별(per-prefix), CE별(per-CE), VRF별(per-VRF) 중 선택하며, 대규모 PE는 라벨 소모를 줄이려 per-VRF나 per-CE를 쓴다.

수백 대의 PE가 풀메시 iBGP를 맺을 수는 없으므로 *RR(Route Reflector)* 을 둔다. RR은 데이터 경로에 있을 필요가 없어 보통 전용 서버나 가상 라우터(vRR)로 운영한다. 또한 RR이 모든 VPN 경로를 PE에 뿌리면 낭비이므로, PE가 자신이 import하는 RT만 요청하는 *RT Constraint(RFC 4684)* 를 쓴다.

=== 패킷의 일생

CE-A1이 10.20.1.5로 보내는 패킷을 따라가 보자.

+ PE1이 VRF A 인터페이스로 IP 패킷을 받고 VRF A 테이블을 룩업한다. 결과: BGP 넥스트홉 PE2(10.0.0.4), VPN 라벨 30012.
+ PE1이 넥스트홉 10.0.0.4에 대한 전송 라벨(LDP 24001)을 찾아 `[24001 | 30012 | IP]` 로 PUSH 두 번.
+ P1은 바깥 라벨만 SWAP(24001→24017). 고객 주소는 보지 않는다.
+ P2는 PHP로 바깥 라벨을 POP하고 `[30012 | IP]` 를 PE2에 전달.
+ PE2는 30012가 VRF A에 할당된 라벨임을 알고 POP 후 VRF A에서 IP 룩업, CE-A2로 전달.

P 라우터는 고객 경로도, 인터넷 경로도 갖지 않는다. 이것이 *BGP-free 코어* 이며, 코어 장비를 단순·고속·저렴하게 유지하는 MPLS의 경제적 가치다.

== 구성 예

=== Cisco IOS-XR PE

```
vrf BANK-A
 address-family ipv4 unicast
  import route-target 65000:100
  export route-target 65000:100
!
interface GigabitEthernet0/0/0/1
 vrf BANK-A
 ipv4 address 192.0.2.1 255.255.255.252
!
router isis CORE
 net 49.0001.0100.0000.0001.00
 interface Loopback0
  passive
  address-family ipv4 unicast
 interface HundredGigE0/0/0/0
  point-to-point
  address-family ipv4 unicast
   mpls ldp sync
!
mpls ldp
 router-id 10.0.0.1
 session protection
 interface HundredGigE0/0/0/0
!
router bgp 65000
 bgp router-id 10.0.0.1
 address-family vpnv4 unicast
 neighbor 10.0.0.100
  remote-as 65000
  update-source Loopback0
  address-family vpnv4 unicast
 vrf BANK-A
  rd auto
  address-family ipv4 unicast
   label mode per-vrf
  neighbor 192.0.2.2
   remote-as 64512
   address-family ipv4 unicast
    route-policy CE-IN in
    route-policy CE-OUT out
    maximum-prefix 500 80
```

IOS-XR은 eBGP 이웃에 route-policy가 없으면 경로를 주고받지 않는다(RFC 8212 기본 거부). `maximum-prefix` 는 고객이 실수로 전체 경로를 광고해 PE 메모리를 소진시키는 사고를 막는다.

=== Junos PE

```
routing-instances {
    BANK-A {
        instance-type vrf;
        interface ge-0/0/1.0;
        route-distinguisher 10.0.0.4:100;
        vrf-target target:65000:100;
        vrf-table-label;
        protocols {
            bgp {
                group CE {
                    type external;
                    peer-as 64512;
                    neighbor 192.0.2.6;
                }
            }
        }
    }
}
protocols {
    mpls { interface et-0/0/0.0; }
    ldp  { interface et-0/0/0.0; }
    bgp {
        group RR {
            type internal;
            local-address 10.0.0.4;
            family inet-vpn unicast;
            neighbor 10.0.0.100;
        }
    }
}
```

Junos의 `vrf-table-label` 은 per-VRF 라벨을 할당하고 출구 PE에서 VRF 테이블 룩업을 강제한다. 인터페이스에는 `family mpls` 도 함께 설정해야 한다.

=== FRR (리눅스)

리눅스 커널은 4.1부터 MPLS 전달(`mpls_router` 모듈), 4.3부터 VRF 디바이스를 지원한다. FRR은 `ldpd` 와 `bgpd` 로 실험실 PE를 구성할 수 있다.

```
# sysctl -w net.mpls.platform_labels=100000
# sysctl -w net.mpls.conf.eth1.input=1
! frr.conf
mpls ldp
 router-id 10.0.0.9
 address-family ipv4
  discovery transport-address 10.0.0.9
  interface eth1
!
router bgp 65000 vrf BANK-A
 address-family ipv4 unicast
  label vpn export auto
  rd vpn export 10.0.0.9:100
  rt vpn both 65000:100
  export vpn
  import vpn
```

=== 점검 명령

```
RP/0/RP0/CPU0:PE1# show mpls ldp neighbor brief
RP/0/RP0/CPU0:PE1# show mpls forwarding prefix 10.0.0.4/32
Local  Outgoing    Prefix          Outgoing     Next Hop     Bytes
Label  Label       or ID           Interface                 Switched
------ ----------- --------------- ------------ ------------ --------
24005  24001       10.0.0.4/32     Hu0/0/0/0    10.1.12.2    8812331
RP/0/RP0/CPU0:PE1# show bgp vpnv4 unicast vrf BANK-A 10.20.1.0/24
RP/0/RP0/CPU0:PE1# ping mpls ipv4 10.0.0.4/32
RP/0/RP0/CPU0:PE1# traceroute mpls ipv4 10.0.0.4/32
```

`ping/traceroute mpls`(LSP Ping, RFC 8029)는 일반 ping이 성공해도 LSP가 끊긴 경우(라벨 없이 IP로 새는 경우)를 찾아낸다. VPN 장애의 상당수가 "IP ping은 되는데 VPN은 안 된다" 유형이며 원인은 대개 LDP 라벨 누락이다.

== Inter-AS와 확장

고객 VPN이 두 사업자, 또는 한 사업자의 두 AS(예: 합병 전 망)에 걸치면 *Inter-AS VPN* 이 필요하다(RFC 4364 10절).

#table(
  columns: (auto, 1fr, auto, auto),
  [옵션], [방식], [확장성], [보안·격리],
  [A (back-to-back VRF)], [ASBR 간 VRF마다 서브인터페이스와 eBGP. 상대 ASBR을 CE처럼 취급], [낮음], [가장 높음],
  [B], [ASBR 간 eBGP VPNv4 교환, 라벨 재할당], [중간], [중간],
  [C], [RR 간 multihop eBGP VPNv4, ASBR은 PE 루프백만 labeled-unicast(RFC 8277)로 교환], [높음], [낮음(상호 신뢰 필요)],
)

사업자 간에는 신뢰 경계를 지키기 위해 옵션 A가 여전히 가장 흔하다. 한 회사 내부 AS 간이나 대규모 모바일 백홀처럼 수만 PE를 하나의 LSP 도메인으로 묶을 때는 옵션 C 계열인 *Seamless MPLS* (BGP-LU로 계층적 LSP 구성)를 쓴다.

=== 옵션 B의 동작

옵션 B에서 ASBR1은 자기 AS의 PE들로부터 받은 VPNv4 경로를 eBGP로 ASBR2에게 넘기며 넥스트홉을 자기 자신으로 바꾸고(next-hop-self), VPN 라벨을 새로 할당한다. ASBR2도 같은 일을 반복한다. 데이터 평면에서는 ASBR 간 링크에 라벨 하나(ASBR이 할당한 VPN 라벨)만 실려 가며, ASBR 간 링크에는 LDP나 IGP가 필요 없다. 대신 ASBR은 두 AS 사이의 모든 VPN 경로를 저장해야 하고, 기본적으로 자기 VRF가 없는 VPNv4 경로를 버리는 RT 필터링(`retain route-target all` 이 필요)을 해제해야 한다. 상대 사업자가 보낸 RT를 그대로 수용하면 고객 VRF가 엉뚱하게 연결될 수 있으므로, ASBR에서 RT 재작성(RT rewrite)과 허용 RT 목록을 반드시 둔다.

=== Route Leaking과 공유 서비스

L3VPN의 격리는 필요에 따라 의도적으로 깨야 할 때도 있다. 관제 시스템, DNS, 보안 업데이트 서버처럼 여러 VRF가 접근해야 하는 공유 서비스는 별도 VRF에 두고 RT로 경로를 선택적으로 교차 import한다. 이때 공유 VRF가 고객 VRF의 *모든* 경로를 import하면 고객 간 경로가 공유 VRF를 통해 이어질 수 있으므로, import 정책(route-policy, RT 필터)에서 공유 서비스 프리픽스만 허용하고, 고객 간 주소 중복도 고려해 공유 VRF 쪽에서 NAT를 쓰기도 한다.

```
! IOS-XR: 관제 VRF는 고객 VRF의 관리망(/24)만 가져오고, 고객은 관제 서버만 가져감
route-policy MGMT-ONLY
  if destination in (10.255.0.0/16 le 24) then pass else drop endif
end-policy
vrf NOC
 address-family ipv4 unicast
  import route-policy MGMT-ONLY
  import route-target 65000:9001
  export route-target 65000:9000
vrf BANK-A
 address-family ipv4 unicast
  import route-target 65000:100 65000:9000
  export route-target 65000:100 65000:9001
```

#note("MTU")[
  라벨 하나는 4바이트다. L3VPN은 최소 2개, TE·FRR 우회 시 3–4개가 쌓인다. 고객에게 1500바이트 IP MTU를 보장하려면 코어 링크 MTU는 최소 1500 + 16 = 1516 이상이어야 하며, 실무에서는 9000 이상의 점보 프레임으로 여유를 둔다. MTU 부족은 "작은 패킷은 되고 대용량 전송만 실패"하는 전형적 증상을 낸다.
]

#practice("국내 통신사 기업 전용 VPN의 일반 구조")[
  국내 주요 통신사의 기업 VPN 상품(공개 상품 소개 자료 기준)은 공통적으로 다음 참조 모델을 따른다. (1) 전국 국사에 PE를 두고 고객 지점은 전용회선 또는 메트로 이더넷으로 PE에 접속, (2) PE–CE는 정적 경로나 eBGP(고객 사설 AS 64512–65534), (3) 코어는 IS-IS + LDP(최근에는 SR-MPLS로 전환), (4) VPNv4 RR 이중화, (5) 고객별 QoS 등급을 TC 비트에 매핑.

  금융권 고객은 대개 *hub-and-spoke* RT 설계를 요구한다. 「전자금융감독규정」의 망 분리·접근통제 요구 때문에 지점 간 직접 통신을 막고 모든 트래픽을 본점·백업센터의 방화벽으로 모은다. 이중화를 위해 두 통신사의 L3VPN을 동시에 쓰고(이원화), CE에서 BGP local-preference로 주/부 회선을 정한다. 장애 대응 표준 절차는 CE 측 BGP 세션 확인 → PE에서 `show bgp vrf` → `traceroute mpls` 로 코어 LSP 확인 순이다.
]

== MPLS QoS

MPLS 헤더에는 IP의 DSCP(6비트)보다 좁은 3비트 TC 필드만 있다. 따라서 PE는 진입 시 고객의 DSCP나 사업자 서비스 등급을 8개 이하의 TC 값으로 *매핑* 해야 한다. RFC 3270은 이 매핑 방식으로 두 가지 LSP 유형을 정의한다.

- *E-LSP*: 하나의 LSP 안에서 TC 값으로 최대 8개 PHB(Per-Hop Behavior)를 구분한다. 오늘날 거의 모든 망이 이 방식이다.
- *L-LSP*: 클래스마다 별도 LSP를 만들고 라벨 자체로 PHB를 추론한다. 신호 부담 때문에 실무에서 드물다.

또한 고객 DSCP를 어떻게 다룰지에 대해 RFC 3270은 세 가지 *터널링 모드* 를 정의한다.

#table(
  columns: (auto, 1fr, 1fr),
  [모드], [코어 내부], [출구에서],
  [Uniform], [TC가 IP DSCP를 반영. 코어에서 재마킹하면 고객 DSCP도 바뀜], [최종 TC를 DSCP로 복사],
  [Short Pipe], [사업자 TC로 처리, 고객 DSCP는 보존], [고객 DSCP 기준으로 출구 큐잉],
  [Pipe], [사업자 TC로 처리, 고객 DSCP는 보존], [사업자 TC 기준으로 출구 큐잉(Explicit NULL 필요)],
)

국내 기업 VPN 상품은 보통 4–6개 등급(음성·실시간, 업무 중요, 일반, Best Effort 등)을 제공하며, 계약 대역폭을 초과한 트래픽은 진입 PE에서 폴리싱하거나 하위 등급으로 재마킹한다. 고객 입장에서는 "CE에서 DSCP를 정확히 마킹하고, 계약된 등급별 대역폭 안에서 셰이핑"하는 것이 QoS 설계의 시작이다. 사업자가 고객 DSCP를 신뢰하지 않고 일괄 재마킹하는 경우도 많으므로 계약서의 매핑표를 반드시 확인하자.

```
! IOS-XR: 진입 PE에서 고객 DSCP를 사업자 TC로 매핑
class-map match-any VOICE
 match dscp ef
policy-map PE-IN
 class VOICE
  set mpls experimental imposition 5
  police rate 20 mbps
 class class-default
  set mpls experimental imposition 0
interface GigabitEthernet0/0/0/1
 service-policy input PE-IN
```

== 장애 복구: FRR, LFA, BGP PIC

통신사 SLA는 흔히 "코어 장애 시 50 ms 이내 복구"를 요구한다. IGP 재계산과 FIB 갱신만으로는 대규모 망에서 수백 ms–수 초가 걸리므로, 미리 계산해 둔 백업 경로로 즉시 전환하는 *로컬 보호* 가 필요하다.

#table(
  columns: (auto, 1fr, auto),
  [기술], [원리], [한계],
  [RSVP-TE FRR], [PLR이 미리 설정한 bypass 터널로 라벨 스택을 하나 더 얹어 우회], [터널 상태 관리 부담],
  [LFA (RFC 5286)], [루프를 만들지 않는 이웃을 백업 넥스트홉으로 미리 설치], [토폴로지에 따라 커버리지 60–90%],
  [Remote LFA (RFC 7490)], [멀리 떨어진 PQ 노드까지 LDP 터널로 보낸 뒤 IP 전달], [Targeted LDP 필요, 여전히 100% 아님],
  [TI-LFA], [Segment Routing으로 수렴 후 경로를 그대로 백업으로 사용], [SR 필요(다음 장)],
)

코어 링크 보호와 별개로, *출구 PE* 나 PE–CE 링크가 죽었을 때의 수렴은 BGP가 결정한다. 수십만 개의 VPN 경로를 하나씩 갱신하면 수 초가 걸리므로, *BGP PIC(Prefix Independent Convergence)* 는 FIB를 계층화해 "프리픽스 → BGP 넥스트홉 → IGP 경로" 로 간접 참조하게 한다. 출구 PE가 죽어 IGP에서 그 루프백이 사라지면 넥스트홉 객체 하나만 백업으로 바꾸면 되므로 경로 수와 무관하게 수렴한다(PIC Core). 백업 PE 경로를 미리 FIB에 설치해 두는 PIC Edge는 앞에서 말한 "PE마다 다른 RD" 설계가 있어야 동작한다. 출구 PE의 루프백 /32가 IGP에서 사라지는 것을 빠르게 감지하려면 BFD와 IGP 빠른 타이머도 함께 조정한다.

== L3VPN 위의 다양한 서비스

=== 인터넷 접속과 VRF

고객이 VPN과 인터넷을 함께 쓰는 경우 사업자는 세 가지 중 하나를 고른다. (1) 별도 인터넷 회선(물리 분리), (2) 같은 회선의 서브인터페이스를 글로벌 테이블에 연결, (3) "인터넷 VRF"를 만들어 고객 VRF에서 기본 경로를 import(공유 NAT/방화벽 경유). 대형 사업자는 인터넷 전체 경로 자체를 VRF에 넣어 코어를 완전히 BGP-free로 만드는 *Internet-in-a-VRF* 설계를 쓰기도 한다. 이 경우 PE의 FIB 용량(인터넷 IPv4 약 100만 경로, IPv6 약 22만 경로, 2026년 기준)이 장비 선정의 핵심 기준이 된다.

=== 6PE와 6VPE

IPv6를 코어에 활성화하지 않고 IPv4 LDP 코어 위로 IPv6를 운반하는 기술이 *6PE(RFC 4798)* 와 *6VPE(RFC 4659)* 다. PE는 IPv6 경로를 IPv4-mapped 넥스트홉(`::ffff:10.0.0.4`)과 라벨을 붙여 BGP로 광고하고, 코어는 기존 IPv4 LSP로 운반한다. IPv6 전환기 통신사가 코어를 건드리지 않고 IPv6 서비스를 낸 표준 방법이었다.

=== CsC와 멀티캐스트 VPN

*CsC(Carrier supporting Carrier)* 는 상위 사업자가 하위 사업자(예: 지역 케이블 사업자, 알뜰 사업자)에게 MPLS 전송만 제공하고 하위 사업자가 그 위에 다시 자기 VPN을 올리는 계층 구조다. 고객 VRF 안에서 멀티캐스트(증권 시세, IPTV)를 전달해야 하면 *MVPN(RFC 6513/6514)* 을 쓴다. 과거 Draft Rosen(GRE 기반 MDT)에서 BGP 신호 + mLDP/P2MP RSVP-TE 기반의 NG-MVPN으로 넘어왔고, 최근에는 상태를 코어에서 없애는 BIER(RFC 8279)가 연구·초기 도입 단계에 있다.

=== L2VPN과 EVPN

MPLS 위의 L2 서비스는 점대점 *VPWS*(LDP 신호, RFC 4447)와 다지점 *VPLS*(RFC 4761/4762)에서 출발했다. VPLS는 MAC 학습을 데이터 평면 플러딩에 의존하고 멀티호밍이 약했다. 이를 대체한 *EVPN(RFC 7432)* 은 MAC 주소를 BGP로 광고하고, all-active 멀티호밍과 ARP 억제를 지원한다. EVPN은 MPLS뿐 아니라 VXLAN 위에서도 동작해 데이터센터 패브릭의 표준 제어 평면이 됐다(19장). 2026년 현재 신규 L2 서비스 설계는 사실상 EVPN이다.

== 장애 사례로 배우는 트러블슈팅

다음은 MPLS L3VPN 운영에서 반복적으로 등장하는 장애 유형이다. 원리를 이해했다면 증상만 보고도 원인 후보를 좁힐 수 있다.

=== 사례 1: "IP ping은 되는데 VPN은 안 된다"

PE1에서 `ping 10.0.0.4 source Loopback0` 은 성공하지만 VRF 간 통신은 실패한다. 원인은 거의 항상 *전송 LSP의 단절* 이다. 경로상 어느 P 라우터에서 10.0.0.4/32에 대한 라벨이 없으면(LDP 세션 다운, LDP 미활성 인터페이스, 루프백 대신 링크 주소로 LDP 바인딩) 패킷은 그 지점에서 라벨이 벗겨진 채 VPN 라벨만 남거나 IP로 전달된다. P 라우터는 VPN 라벨이나 고객 주소를 모르므로 버린다. `traceroute mpls ipv4 10.0.0.4/32` 를 하면 라벨이 "Unlabelled"로 바뀌는 홉이 정확히 드러난다. IGP에서 루프백을 /32가 아닌 다른 마스크로 광고해 FEC가 불일치하는 경우도 같은 증상을 낸다.

=== 사례 2: 경로는 보이는데 VRF에 설치되지 않는다

PE2에서 `show bgp vpnv4 unicast` 로 원격 경로가 보이지만 VRF 테이블에는 없다. 점검 순서는 (1) import RT가 경로의 export RT와 일치하는가, (2) BGP 넥스트홉(원격 PE 루프백)이 IGP로 도달 가능하고 라벨이 있는가(넥스트홉 미도달이면 경로는 best가 될 수 없다), (3) import route-policy가 걸러내지 않는가, (4) VRF 최대 경로 수 제한에 걸리지 않았는가다.

=== 사례 3: 대용량 파일 전송만 실패

웹 페이지 첫 화면은 뜨지만 파일 업로드나 DB 복제가 멈춘다. 전형적인 *MTU* 문제다. 코어 링크 MTU가 1500인데 라벨 2–3개가 붙으면 1500바이트 고객 패킷은 1508–1512바이트가 되어 드롭된다. MPLS 라우터는 라벨 패킷을 위해 ICMP Fragmentation Needed를 고객에게 돌려보내기 어렵고(RFC 3032에 절차가 있지만 VPN 맥락에서는 원 출발지로 보내기가 까다롭다), 고객 측 방화벽이 ICMP를 막으면 PMTUD도 동작하지 않는다. 코어 MTU 확대가 근본 해결이고, 단기적으로 CE에서 TCP MSS 조정(`ip tcp adjust-mss`)을 한다.

=== 사례 4: 링크 복구 직후 수 초간 VPN 단절

장애 링크가 복구되는 순간 오히려 트래픽이 끊긴다. IGP는 링크가 올라오자마자 인접을 맺고 경로를 그 링크로 옮기지만 LDP 라벨 교환이 아직 끝나지 않은 경우다. 앞에서 본 *LDP-IGP 동기화* 를 설정하면 해결된다. 같은 원리로 라우터 재부팅 시에는 IS-IS overload bit 또는 OSPF max-metric on-startup으로 BGP·LDP가 준비될 때까지 트래픽을 받지 않게 한다.

=== 사례 5: 한 고객의 경로 폭주가 PE 전체를 흔든다

고객 CE가 실수로 인터넷 전체 경로나 내부 수만 개 경로를 BGP로 광고하면, VRF 경로 제한이 없을 때 PE 메모리와 CPU가 고갈되고 같은 PE의 다른 고객 세션까지 흔들린다. PE–CE eBGP에는 `maximum-prefix`, VRF에는 경로 수 제한, 그리고 고객별로 허용 프리픽스 목록을 두는 것이 사업자 표준이다. 이는 운영 안정성이자 보안 통제다.

== L3VPN 설계 체크리스트

#table(
  columns: (auto, 1fr),
  [항목], [확인 내용],
  [IGP], [IS-IS L2 단일 영역 또는 계층 설계, 루프백 /32 광고, BFD와 빠른 타이머],
  [라벨 분배], [LDP sync, session protection, 루프백 기반 라벨만 할당(label allocation for host-routes)],
  [RD 정책], [PE별 고유 RD(Type 1, 루프백:번호), 자동 RD 사용 여부],
  [RT 정책], [고객·서비스별 RT 대장, 토폴로지(full mesh·hub-spoke·extranet) 문서화],
  [RR], [최소 2대, 데이터 경로 밖 배치, RT Constraint, Add-Path(다중 경로 광고)],
  [PE–CE], [eBGP 기본, maximum-prefix, 고객별 프리픽스 필터, BFD],
  [수렴], [BGP PIC Core/Edge, LFA/rLFA 또는 TI-LFA, 목표 복구 시간 정의],
  [QoS], [DSCP–TC 매핑표, 터널링 모드, 등급별 폴리싱·셰이핑],
  [MTU], [코어 9000 이상, 고객 보장 MTU 명시],
  [보안], [고객 인터페이스 MPLS 비활성, iACL/CoPP, 제어 평면 인증, TTL pipe 모드],
  [OAM], [LSP Ping/Trace 정기 점검, VRF별 SLA 측정(TWAMP, IP SLA)],
)

== MPLS VPN과 SD-WAN

2020년대 기업 WAN 시장의 가장 큰 변화는 *SD-WAN* 이다. SD-WAN은 인터넷 회선·LTE/5G·MPLS 회선을 묶어 그 위에 IPsec 오버레이를 만들고, 중앙 컨트롤러가 애플리케이션별로 회선을 선택한다. 그렇다면 MPLS VPN은 사라지는가?

#table(
  columns: (auto, 1fr, 1fr),
  [항목], [MPLS L3VPN], [SD-WAN(인터넷 기반)],
  [품질 보장], [사업자 SLA(지연·손실·가용성)], [최선 노력, 다중 회선으로 보완],
  [암호화], [기본 없음(별도 IPsec 필요)], [기본 IPsec],
  [회선 비용], [높음], [낮음],
  [구축 속도], [회선 개통 수 주], [인터넷만 있으면 수 일],
  [클라우드 접속], [사업자 클라우드 연동 상품 필요], [직접 인터넷 브레이크아웃·클라우드 게이트웨이],
  [운영 주체], [사업자], [기업 또는 관리형 서비스],
)

현실적인 답은 *공존* 이다. 금융·공공·제조 핵심망처럼 SLA와 규제가 중요한 구간은 MPLS L3VPN을 유지하고, 그 위에 SD-WAN 오버레이로 암호화와 애플리케이션 경로 제어를 더한다. 소규모 지점이나 매장은 인터넷 + LTE/5G 기반 SD-WAN으로 비용을 낮춘다. 통신사도 이 흐름에 맞춰 "MPLS VPN + SD-WAN + 클라우드 직접 연결"을 묶은 관리형 상품을 내놓고 있다. 즉 MPLS는 고객의 직접 구매 대상에서 점차 *사업자 내부의 전송 기술* 로 위치가 바뀌고 있으며, 그 사업자 내부 전송은 다음 장의 Segment Routing으로 진화하고 있다.

== MPLS 망의 보안

L3VPN의 격리는 암호가 아니라 *제어 평면의 정직성* 에 기반한다. 사업자 코어를 신뢰할 수 있다는 전제에서 RFC 4381은 L3VPN의 격리가 ATM/프레임 릴레이 전용선과 동등하다고 분석했다. 그 전제가 깨지는 지점을 알아야 한다.

#security("라벨 스푸핑과 VRF 누수 방어")[
  - *외부 라벨 차단*: PE의 고객 측(CE) 인터페이스와 인터넷 피어링 인터페이스에서는 MPLS를 활성화하지 않는다. 라벨이 붙은 패킷을 받아들이면 공격자가 VPN 라벨을 추측해 다른 고객 VRF에 패킷을 주입할 수 있다. 옵션 B/C 사업자 간 경계에서는 상대가 광고한 라벨만 허용하는지 점검한다.
  - *RT 오설정*: 가장 흔한 실제 사고는 공격이 아니라 운영 실수다. 잘못된 import RT 하나로 은행 VRF와 다른 고객 VRF가 연결된다. 변경 전 자동 검증(intended-config diff, RT 사용 대장)과 VRF별 `maximum prefix` 를 적용한다.
  - *제어 평면 보호*: LDP(TCP 646)·BGP(179)는 코어 내부 주소에서만 허용하는 iACL/CoPP로 보호하고, LDP와 BGP 세션에 MD5 또는 TCP-AO 인증을 건다. 코어 주소 대역을 외부에 라우팅하지 않는다.
  - *토폴로지 은닉*: TTL pipe 모드로 고객 traceroute에서 P 라우터를 숨긴다.
  - *암호화*: MPLS VPN은 기밀성을 제공하지 않는다. 금융·공공 규제나 사업자 신뢰 범위를 넘는 데이터는 CE 간 IPsec, 또는 MACsec(링크 단위)을 덧씌운다. 2020년대 들어 "사업자 망도 제로 트러스트 관점에서 신뢰하지 않는다"는 원칙이 확산되면서 L3VPN 위 IPsec/SD-WAN 오버레이가 표준 설계가 됐다.
]

== 구성 예 확장: Arista EOS PE와 FRR 실험실

앞의 IOS-XR·Junos 예에 더해, 데이터센터 경계(DCI)와 소규모 사업자에서 자주 쓰이는 Arista EOS로 같은 L3VPN을 구성해 보자. EOS는 IS-IS + LDP 또는 IS-IS SR을 코어로, MP-BGP VPN-IPv4를 서비스로 쓰는 구성을 지원한다.

```
! Arista EOS PE (PE3, 루프백 10.0.0.3)
service routing protocols model multi-agent
!
vrf instance BANK-A
!
interface Ethernet1
   no switchport
   ip address 10.1.13.1/31
   mpls ip
   isis enable CORE
   isis network point-to-point
!
interface Ethernet10
   no switchport
   vrf BANK-A
   ip address 192.0.2.9/30
!
interface Loopback0
   ip address 10.0.0.3/32
   isis enable CORE
   isis passive
!
ip routing
ip routing vrf BANK-A
mpls ip
!
mpls ldp
   router-id interface Loopback0
   transport-address interface Loopback0
   no shutdown
!
router isis CORE
   net 49.0001.0100.0000.0003.00
   is-type level-2
   address-family ipv4 unicast
!
router bgp 65000
   router-id 10.0.0.3
   neighbor RR peer group
   neighbor RR remote-as 65000
   neighbor RR update-source Loopback0
   neighbor RR send-community extended
   neighbor 10.0.0.100 peer group RR
   !
   address-family vpn-ipv4
      neighbor RR activate
      neighbor default encapsulation mpls next-hop-self source-interface Loopback0
   !
   vrf BANK-A
      rd 10.0.0.3:100
      route-target import vpn-ipv4 65000:100
      route-target export vpn-ipv4 65000:100
      neighbor 192.0.2.10 remote-as 64512
      neighbor 192.0.2.10 maximum-routes 500
      address-family ipv4
         neighbor 192.0.2.10 activate
```

EOS에서는 `service routing protocols model multi-agent`(최근 릴리스에서는 기본값)가 있어야 VPN 주소 패밀리가 동작한다. `route-target` 이 주소 패밀리별(`vpn-ipv4`, `vpn-ipv6`, `evpn`)로 분리돼 있는 점이 IOS-XR과 다르다. EOS의 `maximum-routes` 는 IOS-XR의 `maximum-prefix` 에 해당한다.

=== FRR 실험실 PE의 점검 출력

리눅스 컨테이너 두 대(PE1, PE2)와 P 라우터 한 대로 containerlab 실험실을 만들고, 앞 절의 FRR 설정을 적용했다면 다음과 같은 출력으로 단계별 동작을 확인할 수 있다. (주소·라벨 값은 예시다.)

```
PE1# show mpls ldp neighbor
AF   ID              State       Remote Address    Uptime
ipv4 10.0.0.8        OPERATIONAL 10.0.0.8        00:12:41

PE1# show mpls ldp binding 10.0.0.9/32
AF   Destination          Nexthop         Local Label Remote Label  In Use
ipv4 10.0.0.9/32          10.0.0.8        19          18               yes

PE1# show bgp ipv4 vpn
Route Distinguisher: 10.0.0.9:100
*>i10.20.1.0/24     10.0.0.9      0    100      0 64513 i
    UN=10.0.0.9 EC{65000:100} label=80 type=bgp, subtype=0

PE1# show ip route vrf BANK-A 10.20.1.0/24
B>  10.20.1.0/24 [200/0] via 10.0.0.9 (vrf default) (recursive), label 80
  *   via 10.1.18.2, eth1 (vrf default), label 18/80
```

마지막 줄의 `label 18/80` 이 라벨 스택이다. 바깥 18은 LDP가 받은 PE2 루프백(10.0.0.9)의 전송 라벨, 안쪽 80은 PE2가 MP-BGP로 광고한 VPN 라벨이다. 커널 수준에서는 `ip -M route` 와 `ip route show vrf BANK-A` 로 같은 정보를 볼 수 있다. 이 네 단계 — LDP 이웃, LDP 바인딩, VPN 경로 수신, VRF FIB의 2단 라벨 — 가 모두 맞아야 VPN 패킷이 흐른다. 하나라도 빠지면 앞의 "IP ping은 되는데 VPN은 안 된다" 사례가 재현된다.

=== Junos 점검 출력 읽기

Junos에서는 `show route table BANK-A.inet.0 detail` 과 `show route table mpls.0` 이 핵심이다.

```
user@PE2> show route table BANK-A.inet.0 10.10.1.0/24 detail
10.10.1.0/24 (1 entry, 1 announced)
        *BGP    Preference: 170/-101
                Route Distinguisher: 10.0.0.1:100
                Next hop: 10.1.24.1 via et-0/0/0.0, selected
                Label operation: Push 24008, Push 24001(top)
                Protocol next hop: 10.0.0.1
                Communities: target:65000:100
                VPN Label: 24008
                Primary Routing Table: bgp.l3vpn.0

user@PE2> show route table mpls.0 label 16
16    *[VPN/0] 1d 02:11:05
        > via lsi.0 (BANK-A), Pop
```

`Push 24008, Push 24001(top)` 은 IOS-XR의 두 라벨 출력과 같은 의미다. `Primary Routing Table: bgp.l3vpn.0` 은 이 경로가 먼저 전역 VPN 테이블에 받아진 뒤 RT 일치로 VRF에 복사됐음을 보여 준다. `vrf-table-label` 을 쓰면 mpls.0에 `lsi.0` 논리 인터페이스를 가리키는 VPN 라벨(위의 16)이 생기고, 이 라벨로 들어온 패킷은 VRF 테이블에서 다시 IP 룩업된다.

== PE 용량 계획과 인터넷 경로 규모

L3VPN PE를 고를 때 가장 먼저 계산하는 값은 FIB 용량이다. 2026년 현재 인터넷 전체 경로(DFZ)는 IPv4 약 106만 개(APNIC 주간 보고, 2026년 7월 기준 1,062,294개), IPv6는 IPv4의 약 5분의 1 수준인 20만 개 남짓이며 IPv6는 해마다 약 2만 개씩 늘어난다. IPv4는 신규 주소가 고갈돼 증가 속도가 둔화됐지만, 기존 블록을 잘게 쪼개 광고하는 디어그리게이션 때문에 여전히 늘고 있다. 이 수치를 기준으로 PE FIB 예산은 대략 다음처럼 잡는다.

#table(
  columns: (auto, auto, 1fr),
  [항목], [예시 규모], [비고],
  [글로벌 인터넷(IPv4+IPv6)], [약 130만], [Internet-in-a-VRF면 VRF 하나에 통째로 들어간다],
  [고객 VRF 경로], [VRF 2,000개 × 평균 50 = 10만], [대형 고객은 수천 개, maximum-prefix로 상한],
  [IGP·LDP·SR 전송 경로], [수천], [PE 루프백과 링크],
  [성장 여유], [연 3–5% + 50% 헤드룸], [교체 주기 5–7년을 고려],
)

ASIC 벤더는 FIB를 "IPv4 /32 등가 몇 개" 로 표기하는 경우가 많고, IPv6 /64 이하 경로는 2배, /128은 4배 자원을 쓰는 등 계산식이 칩마다 다르다. 또한 per-prefix 라벨 모드에서는 FIB와 별도로 LFIB(라벨 테이블)도 같은 규모로 소모되므로, 앞서 본 per-VRF 라벨 모드가 대형 PE의 사실상 기본값이 된다. 경로 수는 고정값이 아니므로 설계 문서에는 날짜와 출처(CIDR Report, potaroo.net 등)를 함께 적어 두고 정기적으로 갱신하는 습관이 필요하다.


== 요약

- MPLS는 20비트 라벨로 제어 평면의 결정과 전달을 분리하며, 그 가치는 속도가 아니라 서비스 추상화(VPN, TE, FRR)다.
- 라벨은 PUSH·SWAP·POP으로 처리되고, PHP는 출구 PE의 이중 룩업을 줄인다. QoS를 끝까지 유지하려면 Explicit NULL.
- LDP는 IGP 최단 경로를 따르는 단순한 라벨 분배, RSVP-TE는 명시 경로·대역폭 예약·FRR을 제공하지만 상태가 무겁다.
- L3VPN = VRF(격리) + RD(유일성) + RT(배포 정책) + MP-BGP VPN 라벨(서비스). P 라우터는 고객 경로를 모른다.
- Inter-AS는 신뢰 경계에 따라 옵션 A/B/C를 고른다. 사업자 간에는 A가 여전히 주류.
- MPLS VPN의 격리는 암호화가 아니다. 경계에서 라벨 차단, RT 검증, 제어 평면 인증, 상위 계층 암호화가 필요하다.

#exercises(
  [PHP를 사용할 때 출구 PE의 QoS 정책이 고객 패킷의 TC 값을 볼 수 없는 이유를 설명하고 해결책을 제시하라.],
  [RD와 RT의 역할 차이를 설명하라. PE마다 서로 다른 RD를 쓰는 설계가 BGP PIC 수렴에 유리한 이유는 무엇인가?],
  [LDP-IGP 동기화가 없을 때 새로 복구된 링크에서 VPN 트래픽이 유실되는 과정을 단계별로 서술하라.],
  [본점 방화벽을 반드시 경유하는 hub-and-spoke L3VPN의 RT import/export 설계를 그려라.],
  [Inter-AS 옵션 A와 C를 확장성과 보안 측면에서 비교하고, 금융 고객의 이원화 회선에 어느 쪽이 적합한지 논하라.],
  [고객 측 인터페이스에서 MPLS가 활성화되어 있을 때 가능한 공격 시나리오와 방어 설정을 기술하라.],
)
