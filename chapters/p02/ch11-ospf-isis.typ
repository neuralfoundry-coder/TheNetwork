#import "/style/theme.typ": *

= OSPF·IS-IS

#intro[
  - 링크 상태 라우팅의 원리: LSDB 동기화와 다익스트라 SPF
  - OSPFv2(RFC 2328)의 이웃 상태 기계, DR/BDR, LSA 유형
  - 에어리어 설계: 백본, Stub, Totally Stubby, NSSA
  - IS-IS의 구조와 통신사·데이터센터가 IS-IS를 선호하는 이유
  - 빠른 수렴(BFD, LFA/TI-LFA, SPF 스로틀)과 보안
]

== 링크 상태의 발상

거리 벡터가 "이웃의 소문"을 믿는다면, 링크 상태(link-state)는 *모든 라우터가 같은 지도를 갖는다*. 각 라우터는 자기 링크(이웃과 비용)를 기술한 광고를 만들어 망 전체에 *플러딩* 한다. 모든 라우터는 이를 모아 동일한 *LSDB(Link-State Database)* 를 만들고, 각자 자신을 루트로 다익스트라 최단 경로 트리(SPF)를 계산한다. 같은 지도에서 같은 알고리즘을 돌리므로 루프가 생기지 않으며, 변화가 생기면 해당 광고만 재플러딩하면 된다.

대가는 메모리와 CPU다. 라우터 수가 수천 대로 늘면 LSDB와 SPF 계산이 부담이 된다. 그래서 링크 상태 프로토콜은 *계층화* 로 규모를 제한한다. OSPF는 에어리어, IS-IS는 레벨을 쓴다.

현대 망에서 대표적인 링크 상태 IGP는 둘이다. 기업망의 표준 OSPF, 통신사 백본과 대형 데이터센터가 선호하는 IS-IS. 두 프로토콜은 알고리즘이 같고 설계 철학이 조금 다르다.

== OSPF 기본

OSPF(Open Shortest Path First)는 IP 프로토콜 89번을 직접 쓴다. *OSPFv2(RFC 2328)* 는 IPv4용, *OSPFv3(RFC 5340)* 는 IPv6용이며 RFC 5838로 IPv4 주소 패밀리도 실을 수 있다. 멀티캐스트 224.0.0.5(AllSPFRouters), 224.0.0.6(AllDRouters)를 쓴다(v3는 ff02::5, ff02::6).

=== 메시지 유형

#table(
  columns: (auto, auto, 1fr),
  [Type], [이름], [역할],
  [1], [Hello], [이웃 발견·유지. 기본 10초(Dead 40초), NBMA 30/120초],
  [2], [Database Description(DBD)], [LSDB 요약(LSA 헤더 목록) 교환],
  [3], [Link State Request(LSR)], [없는/오래된 LSA 요청],
  [4], [Link State Update(LSU)], [LSA 전달],
  [5], [Link State Ack], [LSU 수신 확인(신뢰성 있는 플러딩)],
)

=== 이웃 상태 기계

#fig("/figures/p02/ch11-ospf-states.svg", [OSPF 이웃 상태 전이. 장애 분석은 "어디서 멈췄나"부터 본다])

이웃이 Full에 도달하지 못하고 특정 상태에 머무르면 원인을 상당히 좁힐 수 있다.

#table(
  columns: (auto, 1fr),
  [고착 상태], [대표 원인],
  [Init], [단방향 통신. 상대가 내 Hello를 못 받음(ACL, 멀티캐스트 차단)],
  [2-Way], [정상일 수 있음: 브로드캐스트망에서 DROther끼리는 2-Way에 머문다],
  [ExStart/Exchange], [*MTU 불일치*(DBD가 거부됨), 라우터 ID 중복],
  [Loading], [LSR에 대한 응답 손실, 손상된 LSA],
  [이웃 자체가 안 보임], [Hello/Dead 타이머, 에어리어 ID, 서브넷, 인증, Stub 플래그 불일치],
)

```text
R1# show ip ospf neighbor
Neighbor ID     Pri   State           Dead Time   Address         Interface
10.255.0.2        1   FULL/BDR        00:00:36    10.0.0.2        Gi0/0/0
10.255.0.3        1   EXSTART/DR      00:00:33    10.0.0.3        Gi0/0/0
R1# show ip ospf interface Gi0/0/0 | include MTU
  ... MTU mismatch detected, neighbor 10.255.0.3 MTU 9000
```

=== DR과 BDR

이더넷처럼 여러 라우터가 한 세그먼트에 있으면 모두가 서로 인접 관계(Full)를 맺을 경우 n(n−1)/2개 관계가 생긴다. OSPF는 *DR(Designated Router)* 과 *BDR* 을 선출해 모든 라우터가 DR/BDR과만 Full을 맺게 한다. DR은 그 세그먼트를 대표하는 Type 2 LSA를 만든다. 선출은 우선순위(기본 1, 0이면 불참) → 라우터 ID 순이며 *선점하지 않는다*. 즉 나중에 더 높은 우선순위 라우터가 와도 DR은 바뀌지 않는다.

현대 설계에서는 대부분의 링크가 라우터 두 대 사이의 점대점이다. 이 경우 인터페이스를 `ip ospf network point-to-point` 로 설정해 DR 선출과 Type 2 LSA를 없애는 것이 정석이다. 수렴이 빨라지고 LSDB가 작아진다.

== LSA와 에어리어

=== LSA 유형

#table(
  columns: (auto, auto, auto, 1fr),
  [Type], [이름], [생성자], [범위와 내용],
  [1], [Router], [모든 라우터], [에어리어 내. 자기 링크와 비용],
  [2], [Network], [DR], [에어리어 내. 다중 접근 세그먼트에 붙은 라우터 목록],
  [3], [Summary], [ABR], [다른 에어리어의 접두사(거리 벡터처럼 전달)],
  [4], [ASBR Summary], [ABR], [ASBR에 도달하는 방법],
  [5], [AS External], [ASBR], [AS 전체. 재분배된 외부 경로(E1/E2)],
  [7], [NSSA External], [NSSA 내 ASBR], [NSSA 안에서만. ABR이 Type 5로 변환],
  [9–11], [Opaque], [다양], [TE(RFC 3630), Segment Routing(RFC 8665) 등 확장],
)

OSPFv3에서는 주소 정보가 Type 1/2에서 분리되어 Link LSA(Type 8)와 Intra-Area-Prefix LSA(Type 9)에 실린다. 주소가 바뀌어도 토폴로지 SPF를 다시 돌릴 필요가 없도록 한 개선이다.

=== 에어리어 설계

#fig("/figures/p02/ch11-areas.svg", [OSPF 에어리어 구조. 모든 에어리어는 Area 0에 붙어야 한다])

OSPF는 2단계 계층이다. *Area 0(백본)* 이 중심이고 다른 모든 에어리어는 ABR을 통해 Area 0에 연결된다. 에어리어 간 경로는 ABR이 Type 3로 요약해 전달하므로, 한 에어리어 안의 링크 플랩은 다른 에어리어에서 SPF를 유발하지 않는다(부분 SPF만). Area 0이 물리적으로 끊어진 경우 가상 링크로 이을 수 있지만 이는 설계 실수의 응급처치다.

#table(
  columns: (auto, auto, auto, 1fr),
  [에어리어 유형], [Type 3], [Type 5], [용도],
  [일반], [O], [O], [기본],
  [Stub], [O], [X (기본 경로로 대체)], [외부 연결 없는 지점],
  [Totally Stubby], [X (기본 경로만)], [X], [단일 출구 지점, LSDB 최소],
  [NSSA (RFC 3101)], [O], [X, 대신 Type 7], [외부 연결이 있는 지점(예: 지점 인터넷 회선)],
  [Totally NSSA], [X], [X, Type 7], [위 둘의 결합],
)

에어리어 수와 크기에 대한 오래된 경험칙("에어리어당 라우터 50대")은 현대 장비에서는 의미가 없다. 단일 에어리어에 수백 대도 문제없이 운영된다. 에어리어를 나누는 실제 이유는 *장애 격리* 와 *요약 경계* 다.

=== 비용

OSPF 비용은 기본적으로 `참조 대역폭 / 인터페이스 대역폭` 이다. Cisco 기본 참조 대역폭은 100 Mbps라서 FastEthernet·1G·10G·100G가 모두 비용 1이 된다. 반드시 `auto-cost reference-bandwidth 400000`(400 Gbps) 같은 값으로 *망 전체에 동일하게* 올려야 한다. 일부만 바꾸면 비대칭 경로가 생긴다.

== IS-IS

IS-IS(Intermediate System to Intermediate System)는 OSI 프로토콜 스택용으로 ISO 10589에서 정의되었고, *RFC 1195* 가 IP 경로를 싣도록 확장했다(Integrated IS-IS). IPv6는 RFC 5308로 지원한다.

=== 구조적 특징

- *L2 위에서 직접 동작*: IP가 아니라 CLNS PDU로 이더넷 위에 바로 실린다. IP 주소 설정이 잘못되어도 인접 관계는 유지되며, IP 기반 공격으로부터 원천적으로 분리되어 있다.
- *TLV 구조*: 모든 정보가 Type-Length-Value로 인코딩된다. 새 기능(IPv6, TE, Segment Routing, Flex-Algo)을 새 TLV 추가로 넣을 수 있어 확장성이 뛰어나다. OSPF가 OSPFv3라는 별도 프로토콜을 만든 것과 대조적이다.
- *레벨*: Level 1(에어리어 내), Level 2(에어리어 간 백본), L1/L2 라우터가 경계 역할. OSPF와 달리 *에어리어 경계가 링크 위* 에 있고, 라우터 전체가 하나의 에어리어에 속한다.
- *NET 주소*: 라우터 식별자는 `49.0001.0102.5500.0001.00` 같은 NSAP 형식이다. 49는 사설 AFI, 0001은 에어리어, 다음 6바이트가 시스템 ID(흔히 루프백 IP를 변형), 마지막 00은 NSEL.

```text
router isis CORE
 net 49.0001.0102.5500.0001.00
 is-type level-2-only
 metric-style wide
 log-adjacency-changes
!
interface HundredGigE0/0/0/0
 ip router isis CORE
 isis network point-to-point
 isis metric 100
```

```text
P1# show isis neighbors
System Id      Interface        SNPA           State  Holdtime  Type IETF-NSF
P2             Hu0/0/0/0        *PtoP*         Up     27        L2   Capable
P3             Hu0/0/0/1        *PtoP*         Up     24        L2   Capable
```

=== OSPF vs IS-IS

#table(
  columns: (auto, 1fr, 1fr),
  [항목], [OSPF], [IS-IS],
  [전송], [IP(89)], [L2 직접(CLNS)],
  [IPv6], [별도 OSPFv3], [같은 인스턴스에 TLV 추가],
  [계층], [Area 0 중심 2단계, 경계는 라우터], [L1/L2, 경계는 링크],
  [확장 방식], [새 LSA 유형, Opaque LSA], [새 TLV],
  [주 사용처], [기업·캠퍼스·데이터센터 일부], [통신사 백본, 대형 DC·하이퍼스케일러],
  [운영자 친숙도], [높음(교육 자료 풍부)], [상대적으로 낮음],
)

통신사가 IS-IS를 선호하는 이유는 역사(초기 대형 ISP가 채택)와 함께, 하나의 인스턴스로 IPv4·IPv6·MPLS TE·SR을 모두 처리할 수 있다는 실용성 때문이다. 국내 대형 통신사 백본도 공개 발표 자료에서 IS-IS 기반 MPLS/SR 코어를 소개해 왔다.

== 빠른 수렴

기본 설정의 OSPF는 Dead 40초 후에야 이웃 장애를 감지한다. 현대 서비스에는 너무 길다. 수렴 시간은 감지 → 전파 → 계산 → FIB 설치의 합이며 각 단계를 줄인다.

#table(
  columns: (auto, 1fr),
  [단계], [기법],
  [감지], [*BFD(RFC 5880)*: 50 ms × 3 수준의 경량 Hello로 링크 장애 감지. 광 링크는 물리 계층 장애 즉시 통지],
  [전파], [LSA 생성·플러딩 지연 최소화, LSA 스로틀],
  [계산], [SPF 스로틀(초기 지연 수십 ms, 지수 백오프), 증분 SPF(iSPF), 부분 SPF],
  [설치], [접두사 우선순위(루프백·/32 먼저), FIB 계층화(BGP PIC)],
  [사전 계산], [*LFA(RFC 5286)*, Remote LFA(RFC 7490), *TI-LFA*: 백업 다음 홉을 미리 FIB에 넣어 50 ms 이내 로컬 복구],
)

TI-LFA(Topology Independent LFA)는 Segment Routing(4부)을 이용해 어떤 토폴로지에서도 수렴 후 경로를 따라가는 백업 경로를 미리 계산한다. 통신사 백본 장애 복구 시간 목표 50 ms는 SONET/SDH 시절(16장)의 APS 기준에서 유래했다.

#practice("데이터센터 언더레이와 캠퍼스 OSPF")[
  국내 기업 데이터센터의 스파인-리프 패브릭 언더레이는 2010년대 OSPF 단일 에어리어, 2020년대 들어서는 eBGP(RFC 7938) 또는 IS-IS가 일반적이다. OSPF를 쓰는 경우 모범 사례는 ① 모든 패브릭 링크를 point-to-point로 ② 언넘버드(unnumbered) 인터페이스로 주소 관리 단순화 ③ 참조 대역폭 상향 ④ BFD 적용 ⑤ 루프백만 광고하고 서버 대역은 오버레이(EVPN)로. 캠퍼스망에서는 건물별 에어리어를 두고 ABR에서 건물 대역을 요약하는 구조가 흔하다. 금융권 망 분리 환경에서는 업무망과 인터넷망이 물리적으로 분리되어 있으므로 각각 독립된 OSPF 프로세스(혹은 VRF)로 운영하고, 두 망 사이에 재분배가 *절대* 없도록 구성 검증을 자동화한다.
]

#security("링크 상태 프로토콜 보호")[
  - *인증*: OSPFv2는 RFC 5709의 HMAC-SHA 인증, OSPFv3는 RFC 7166 인증 트레일러(또는 IPsec)를 쓴다. 평문·MD5는 피한다. IS-IS는 RFC 5310 HMAC-SHA.
  - *LSA 위조 위험*: 인증 키를 가진 내부 라우터가 침해되면 링크 상태 프로토콜 특성상 위조 LSA가 망 전체에 퍼진다. 연구에서 보고된 "팬텀 LSA"류 공격도 이 신뢰 모델을 이용한다. 방어는 라우터 자체의 접근 통제·구성 무결성 감시가 핵심이다.
  - *passive-interface와 서브넷 경계*: 사용자 VLAN에서 OSPF Hello가 나가지 않게 한다. IS-IS는 IP와 분리되어 있어 원격 공격은 어렵지만 L2 접근이 있다면 같은 원칙을 적용한다.
  - *탐지*: LSA 생성 빈도(LSA 플래핑), 예상 밖의 라우터 ID 등장, Type 5 외부 경로 수 급증, SPF 실행 횟수를 텔레메트리로 감시한다. `show ip ospf statistics` 의 SPF 카운터 급증은 플랩이나 공격의 징후다.
  - *MaxAge·Sequence 공격 대응*: 최신 구현은 자기 LSA의 위조본을 받으면 더 높은 시퀀스로 즉시 재생성(fight-back)한다. 이것이 반복되면 LSA 폭풍이 되므로 로그 경보를 건다.
]

== SPF 계산을 손으로

다익스트라 알고리즘을 OSPF 관점에서 한 번 직접 돌려 보자. 라우터 A–E와 링크 비용이 다음과 같다.

#table(
  columns: (auto, auto, auto),
  [링크], [비용], [비고],
  [A–B], [10], [],
  [A–C], [5], [],
  [C–B], [3], [],
  [B–D], [1], [],
  [C–D], [9], [],
  [D–E], [4], [],
  [C–E], [2], [],
)

A에서 시작한다. 후보 목록(tentative)과 확정 목록(path)을 유지하며, 매 단계 후보 중 비용이 가장 작은 노드를 확정하고 그 이웃의 비용을 갱신한다.

#table(
  columns: (auto, auto, 1fr),
  [단계], [확정], [후보(비용, 다음 홉)],
  [0], [A(0)], [B(10,B), C(5,C)],
  [1], [C(5)], [B(8,C) ← 10보다 작아 갱신, D(14,C), E(7,C)],
  [2], [E(7)], [B(8,C), D(11,C)],
  [3], [B(8)], [D(9,C) ← B 경유 8+1],
  [4], [D(9)], [—],
)

결과적으로 A의 라우팅 테이블에서 B·D·E는 모두 다음 홉 C를 쓴다. 직접 연결된 B조차 C를 경유한다는 점이 흥미롭다. 이제 C–B 링크 비용을 5로 바꾸면 B까지 10으로 A–B 직접 경로와 같아져 *ECMP* 가 된다. 비용 하나를 바꾸면 트래픽 흐름 전체가 바뀔 수 있다. 그래서 OSPF 비용 변경은 시뮬레이션 후 적용한다.

실제 OSPF는 이 계산을 LSDB의 Type 1/2 LSA로 만든 그래프에서 수행하고, 그 뒤 Type 3/5 같은 접두사 정보는 거리 벡터처럼 "ABR/ASBR까지의 거리 + 광고된 비용"으로 덧붙인다(부분 SPF). 대형 망에서는 SPF 계산 시간 자체보다 *결과를 FIB에 반영하는 시간* 이 수렴을 좌우한다.

== OSPF 외부 경로와 비용 유형

ASBR이 재분배한 외부 경로는 두 유형이다.

- *E2(기본)*: 외부 비용만 고려. 내부 경로 비용과 무관하게 모든 라우터에서 같은 메트릭으로 보인다. 같은 E2 비용이면 ASBR까지의 *forwarding metric* 으로 타이브레이크.
- *E1*: 외부 비용 + ASBR까지의 내부 비용. 출구가 여러 개일 때 가장 가까운 출구를 고르게 하려면 E1을 쓴다.

경로 선호 순서는 *Intra-area(O) > Inter-area(O IA) > E1 > E2* 이며(NSSA의 N1/N2도 동일 원리), 이 순서는 비용보다 우선한다. "비용이 더 낮은데 왜 저 경로를 안 쓰나"라는 질문의 상당수가 여기서 풀린다.

```text
R1# show ip route ospf | begin Gateway
O        10.1.2.0/24 [110/20] via 10.0.12.2, 3d02h, Gi0/0/1
O IA     10.20.0.0/16 [110/31] via 10.0.12.2, 3d02h, Gi0/0/1
O E2     0.0.0.0/0 [110/1] via 10.0.13.3, 1w0d, Gi0/0/2
O N2     172.20.0.0/16 [110/20] via 10.0.13.3, 1w0d, Gi0/0/2
```

== 실습: FRR로 OSPF 에어리어 구성

10장의 containerlab 토폴로지를 확장해 r1–r2를 Area 0, r2–r3을 Area 1(NSSA)로 구성한다.

```text
! r2 (ABR)
router ospf
 ospf router-id 10.255.0.2
 auto-cost reference-bandwidth 400000
 passive-interface default
 no passive-interface eth1
 no passive-interface eth2
 area 1 nssa
 area 1 range 10.3.0.0/16
!
interface eth1
 ip ospf area 0
 ip ospf network point-to-point
 ip ospf bfd
interface eth2
 ip ospf area 1
 ip ospf network point-to-point
 ip ospf authentication message-digest
```

```text
r2# show ip ospf database summary self-originate | include Link State ID
  Link State ID: 10.3.0.0 (summary Network Number)
r1# show ip ospf route
============ OSPF network routing table ============
N IA 10.3.0.0/16           [20] area: 0.0.0.0
                           via 10.0.12.2, eth1
```

r3에 루프백 몇 개를 만들어 10.3.x.0/24로 광고해도 r1에는 요약 경로 하나만 보인다. r3에서 하나를 내렸다 올려도 r1의 SPF 카운터(`show ip ospf` 의 "SPF algorithm executed")는 변하지 않는다. 요약이 장애 격리 경계라는 것을 숫자로 확인할 수 있다. 다음으로 r2와 r3의 eth 인터페이스 MTU를 서로 다르게 설정하고 이웃이 ExStart에 머무는 것을 관찰하라(`ip ospf mtu-ignore` 는 원인 해결이 아니라 증상 은폐이므로 실무에서는 MTU를 맞춘다).

== IS-IS 심화: 레벨, 오버로드, 멀티토폴로지

IS-IS의 몇 가지 운영 기능은 OSPF보다 우아하다.

- *Overload 비트(OL)*: 라우터가 LSP에 OL 비트를 세우면 다른 라우터는 이 라우터를 *통과 경로로 쓰지 않는다*(자신에게 붙은 접두사로는 여전히 도달). 유지 보수 전 트래픽을 빼는 표준 절차이며, 부팅 직후 BGP가 수렴할 때까지 OL을 유지하는 `set-overload-bit on-startup wait-for-bgp` 는 블랙홀을 막는 모범 사례다. OSPF는 비슷한 목적에 *max-metric router-lsa*(RFC 6987 stub router)를 쓴다.
- *멀티토폴로지(MT, RFC 5120)*: IPv4와 IPv6에 서로 다른 토폴로지를 둘 수 있다. 일부 링크만 IPv6를 지원하는 전환기에 유용하다.
- *L1 → L2 경로 유출(route leaking, RFC 5302)*: 기본적으로 L1 라우터는 L1/L2 라우터의 ATT 비트를 보고 기본 경로만 쓴다. 최적 출구가 필요하면 L2 경로를 L1으로 유출한다.
- *Flex-Algo(RFC 9350)*: 지연·특정 링크 속성 기반으로 별도 SPF 알고리즘을 정의해, 같은 망에서 "저지연 평면"과 "일반 평면"을 동시에 운영한다. Segment Routing과 결합해 5G 전송망과 금융 저지연 회선에서 주목받는다.

```text
P1# show isis database detail P2.00-00 | include Metric|Hostname|Overload
  Hostname:       P2
  Metric: 100        IS-Extended P3.00
  Metric: 100        IP-Extended 10.255.0.2/32
P1# show isis database | include P4
P4.00-00          0x0000a1f3   0x7b21        1102          0/0/1     <- ATT/P/OL = 0/0/1 : 과부하 상태
```

#table(
  columns: (auto, 1fr),
  [IGP 설계 결정], [권고 요약],
  [IGP가 운반할 경로], [루프백과 인프라 링크만. 고객·서비스 경로는 BGP],
  [링크 유형], [모든 패브릭/백본 링크는 point-to-point],
  [비용 정책], [대역폭 기반 + 지연 고려, 문서화된 표준값 표],
  [유지 보수], [OL 비트 / max-metric으로 트래픽 배출 후 작업],
  [인증], [HMAC-SHA, 키 체인 롤오버 계획],
  [관측], [LSDB 크기·SPF 횟수·이웃 플랩을 텔레메트리로 수집(gNMI 스트리밍)],
)

#fig("/figures/p02/ch11-spf.svg", [SPF 예제 그래프. 초록 링크가 A를 루트로 한 최단 경로 트리], width: 86%)

== 인접 형성을 패킷 단위로 보기

=== Hello에서 반드시 맞아야 하는 것

OSPF 이웃 문제의 대부분은 Hello 필드 불일치로 설명된다. OSPFv2 Hello(IP 프로토콜 89, 224.0.0.5)를 받은 라우터는 다음을 검사하고, 하나라도 다르면 *조용히* 버린다. 로그를 켜지 않으면 아무 흔적도 남지 않는다.

#table(
  columns: (auto, auto, 1fr),
  [필드], [일치 필요], [비고],
  [Area ID], [예], [헤더의 에어리어. 한쪽만 area 0으로 잡는 실수가 흔함],
  [인증 유형·키], [예], [유형 불일치·키 불일치 모두 무응답. RFC 5709(HMAC-SHA), RFC 7474(암호 시퀀스 확장)],
  [Network Mask], [브로드캐스트·NBMA에서 예], [point-to-point 링크에서는 검사 생략],
  [HelloInterval / RouterDeadInterval], [예], [기본 10/40초(브로드캐스트), 30/120초(NBMA)],
  [Options의 E 비트], [예], [stub 에어리어 설정 불일치 탐지. N 비트는 NSSA],
  [Router ID], [*달라야* 함], [중복 RID는 LSA 덮어쓰기 경쟁(fight)을 일으킴],
  [MTU], [Hello가 아니라 DBD에서 검사], [ExStart/Exchange 고착의 원인],
)

=== DBD 교환과 Master/Slave

2-Way에 도달한 두 라우터(DR/BDR 관계가 필요한 경우 포함)는 ExStart에서 *Master/Slave* 를 정한다. 각자 I(Init)·M(More)·MS(Master) 비트를 모두 켠 빈 DBD를 보내고, Router ID가 큰 쪽이 Master가 되어 DBD 시퀀스 번호를 주도한다. 이후 Exchange 단계에서 Master가 보낸 DBD마다 Slave가 같은 시퀀스로 응답하는 *정지-대기(stop-and-wait)* 방식으로 LSA 헤더 목록을 주고받는다.

```text
# 예시 출력 — 두 FRR 라우터 사이의 인접 형성 (tcpdump -v 요약)
10.0.12.1 > 224.0.0.5: OSPFv2, Hello, length 44  Router-ID 10.255.0.1 Area 0.0.0.0
10.0.12.2 > 224.0.0.5: OSPFv2, Hello, length 48  Neighbor List: 10.255.0.1
10.0.12.1 > 10.0.12.2: OSPFv2, Database Description, MTU 1500, Options [External],
                       DD Flags [Init, More, Master], DD Sequence 0x6711a2f3
10.0.12.2 > 10.0.12.1: OSPFv2, Database Description, MTU 1500,
                       DD Flags [Init, More, Master], DD Sequence 0x2b1c0090
10.0.12.1 > 10.0.12.2: OSPFv2, Database Description, DD Flags [More],
                       DD Sequence 0x2b1c0090    # R1(RID 작음)이 Slave로 수락
  ... LSA 헤더 수십 개 ...
10.0.12.1 > 10.0.12.2: OSPFv2, LS-Request, length 36  Router LSA 10.255.0.9
10.0.12.2 > 10.0.12.1: OSPFv2, LS-Update, length 112
10.0.12.1 > 224.0.0.5: OSPFv2, LS-Ack, length 44
```

DBD에는 인터페이스 MTU가 실려 있다. 상대의 MTU가 자기보다 크면 DBD를 거부하므로 한쪽은 ExStart에, 다른 쪽은 Exchange에 머무는 비대칭 증상이 나타난다. `ip ospf mtu-ignore` 로 우회할 수 있지만, 실제로 큰 LSU가 단편화되거나 버려지는 위험은 그대로이므로 *MTU를 맞추는 것이 정답* 이다.

=== LSA의 수명 관리

모든 LSA는 생성 라우터가 30분(LSRefreshTime)마다 시퀀스 번호를 올려 다시 플러딩한다. 각 라우터는 LSA의 Age를 1초씩 올리고, 60분(MaxAge)에 도달한 LSA는 제거를 위해 MaxAge로 다시 플러딩된다. 같은 LSA의 두 사본 중 어느 것이 최신인지는 *시퀀스 번호 → 체크섬 → Age* 순서로 판단한다. 라우터를 재부팅하면 자신이 예전에 만든 LSA가 더 높은 시퀀스로 망에 남아 있을 수 있는데, 그러면 그보다 1 높은 번호로 재생성해 덮어쓴다.

```text
# 예시 출력
r1# show ip ospf database router 10.255.0.2
  LS age: 1532
  Options: 0x2  : *|-|-|-|-|-|E|-
  LS Flags: 0x6
  Flags: 0x0
  LS Type: router-LSA
  Link State ID: 10.255.0.2
  Advertising Router: 10.255.0.2
  LS Seq Number: 80000017
  Checksum: 0x3c4b
  Length: 60
   Number of Links: 3
    Link connected to: a Transit Network
     (Link ID) Designated Router address: 10.0.12.2
     (Link Data) Router Interface address: 10.0.12.2
      Number of TOS metrics: 0
       TOS 0 Metric: 10
```

Seq 0x80000017(=23번째 판), Age 1532초라면 이 라우터는 약 25분 전에 마지막으로 LSA를 갱신했다. 망 전체에서 특정 라우터의 시퀀스 번호만 비정상적으로 빠르게 증가하면 그 라우터의 링크가 플래핑하고 있다는 뜻이다. 모니터링 시스템에서 `show ip ospf database` 의 시퀀스 증가율을 추적하는 것은 값싸고 효과적인 안정성 지표다.

== IS-IS PDU와 TLV 해부

IS-IS는 고정 필드가 거의 없고 *TLV(Type-Length-Value)* 를 이어 붙이는 구조라서 확장이 쉽다. IPv6, 트래픽 엔지니어링, 세그먼트 라우팅이 모두 새 TLV나 Sub-TLV로 추가되었다.

#table(
  columns: (auto, auto, 1fr),
  [TLV], [이름], [용도],
  [1], [Area Addresses], [에어리어 주소. L1 인접에는 하나 이상 일치 필요],
  [129], [Protocols Supported], [NLPID: IPv4(0xCC), IPv6(0x8E)],
  [137], [Dynamic Hostname (RFC 5301)], [`show isis database` 에 시스템 ID 대신 이름 표시],
  [22], [Extended IS Reachability (RFC 5305)], [이웃과 24비트 와이드 메트릭, TE Sub-TLV],
  [135], [Extended IP Reachability], [IPv4 접두사와 32비트 메트릭, Up/Down 비트(누설 루프 방지)],
  [236 / 237], [IPv6 Reachability / MT IPv6 (RFC 5308, 5120)], [IPv6 접두사. 237은 멀티토폴로지],
  [242], [Router Capability (RFC 7981)], [SR 기능, Flex-Algo 정의(Sub-TLV)],
)

LSP ID는 `시스템ID.가상노드ID-조각번호` 형식이다. `0000.0000.0002.00-00` 은 라우터 2의 첫 조각, `0000.0000.0002.01-00` 은 라우터 2가 DIS로서 만든 가상 노드(pseudonode) LSP다. LSP가 최대 크기(기본 1492바이트 안팎)를 넘으면 `-01`, `-02` 조각으로 나뉜다. 조각 하나만 유실·지연되어도 일부 접두사만 사라지는 기묘한 증상이 생기므로, 대형 라우터는 LSP 크기 설정과 조각 수를 함께 점검한다.

LSDB 동기화는 OSPF의 DBD/LSR 대신 *CSNP*(전체 목록, 브로드캐스트에서는 DIS가 10초마다 송신)와 *PSNP*(부분 목록, 요청·확인용)로 한다. 브로드캐스트 링크에서 IS-IS LSP는 확인 응답 없이 멀티캐스트되고, 누락은 DIS의 주기적 CSNP로 메워진다. point-to-point 링크에서는 PSNP가 ACK 역할을 한다. 이런 차이 때문에 데이터센터와 백본은 IS-IS 링크를 모두 `point-to-point` 로 설정해 DIS 선출과 가상 노드를 없애는 것이 표준 관행이다.

=== 벤더별 IS-IS 설정 비교

```text
# Junos
set interfaces lo0 unit 0 family iso address 49.0001.0100.0255.0001.00
set protocols isis level 1 disable
set protocols isis level 2 wide-metrics-only
set protocols isis interface et-0/0/0.0 point-to-point
set protocols isis interface et-0/0/0.0 level 2 metric 100
set protocols isis interface lo0.0 passive

! IOS-XR
router isis CORE
 is-type level-2-only
 net 49.0001.0100.0255.0002.00
 address-family ipv4 unicast
  metric-style wide
 interface HundredGigE0/0/0/0
  point-to-point
  address-family ipv4 unicast
   metric 100
 interface Loopback0
  passive

! FRR
router isis CORE
 net 49.0001.0100.0255.0003.00
 is-type level-2-only
 metric-style wide
interface eth1
 ip router isis CORE
 isis network point-to-point
 isis metric 100
```

NET의 시스템 ID를 정하는 관례는 여러 가지다. 루프백 10.255.0.1을 세 자리씩 채워(010.255.000.001) 네 자리씩 끊으면 `0102.5500.0001` 이 되고, 위 예처럼 주소의 뒷부분만 읽기 쉽게 넣는 방식(`0100.0255.0001`)도 쓰인다. 규칙이 무엇이든 *망 전체에서 하나로 통일* 하는 것이 중요하다. 시스템 ID 중복은 OSPF의 RID 중복과 같은 LSP 덮어쓰기 경쟁을 일으킨다.

== 링크 상태 IGP 트러블슈팅 흐름

+ *인접이 없다*: 인터페이스가 프로토콜에 포함되었는지(`show ip ospf interface`, `show isis interface`), passive로 설정되지 않았는지, Hello 필드(에어리어·타이머·인증·네트워크 유형)가 일치하는지 디버그 로그로 확인.
+ *인접이 Full/Up이 아니다*: OSPF ExStart·Exchange 고착은 MTU, Loading 고착은 LSR에 응답하지 않는 상대(LSA 손상, 제어 평면 정책). IS-IS Initializing은 단방향 링크나 3-way 핸드셰이크(RFC 5303) 불일치.
+ *인접은 정상인데 경로가 없다*: LSDB에 해당 LSA·TLV가 있는지. 없으면 생성 라우터의 재분배·passive 설정, 있으면 SPF 결과(`show ip ospf route`, `show isis route`)와 RIB 설치 여부(관리 거리 경쟁).
+ *경로가 예상과 다르다*: 비용의 합을 직접 계산(앞의 SPF 손 계산), 참조 대역폭(`auto-cost reference-bandwidth`)이 라우터마다 다른지 확인. 일부 라우터만 기본값 100 Mbps이면 10G와 100G 링크가 같은 비용 1이 된다.
+ *간헐적 플래핑*: LSA 시퀀스 증가율, SPF 실행 횟수와 사유(`show ip ospf statistics`, `show isis spf-log`), BFD 세션 로그.

== 사례 연구: 유지 보수 중 트래픽 블랙홀

통신사 백본에서 코어 라우터 소프트웨어 업그레이드 후 재부팅하자, IGP 인접 관계가 맺어지는 즉시 해당 라우터를 경유하는 경로가 계산되었다. 그러나 BGP 세션은 아직 수렴 중이라 이 라우터는 고객 접두사를 모르는 상태였고, 수십 초간 트래픽이 블랙홀로 빠졌다. 해결책은 IS-IS의 `set-overload-bit on-startup wait-for-bgp`(OSPF는 `max-metric router-lsa on-startup wait-for-bgp`)로 BGP 수렴 전까지 이 라우터를 통과 경로에서 제외하는 것이었다. 같은 원리로 계획 작업 전에는 OL 비트나 max-metric을 먼저 설정해 트래픽을 빼고(drain), 작업 후 텔레메트리로 트래픽이 정상 복귀하는지 확인하는 절차를 표준 작업서에 넣었다.

이 사례는 "IGP가 수렴했다"와 "서비스가 복구되었다"가 다르다는 점을 보여 준다. IGP·BGP·LDP/SR·FIB 프로그래밍이 모두 끝나야 트래픽이 정상적으로 흐른다. 계층 간 *동기화(LDP-IGP sync, RFC 5443)* 도 같은 문제를 다룬다.

== 더 읽을거리: 핵심 RFC

#table(
  columns: (auto, 1fr),
  [RFC], [제목·의의],
  [2328 / 5340], [OSPFv2 / OSPFv3],
  [3101 / 6987], [NSSA / OSPF 스텁 라우터(max-metric)],
  [5709 / 7166], [OSPFv2 HMAC-SHA / OSPFv3 인증 트레일러],
  [ISO 10589, RFC 1195 / 5308], [IS-IS / IP·IPv6 지원],
  [5120 / 5302 / 5310], [IS-IS 멀티토폴로지 / 경로 유출 / HMAC-SHA],
  [5286 / 7490], [LFA / Remote LFA],
  [8665 / 8667 / 9350], [OSPF·IS-IS Segment Routing 확장 / Flex-Algo],
)

== 깊이 읽기: 플러딩과 LSDB 동기화

링크 상태 프로토콜의 정확성은 *모든 라우터의 LSDB가 같다* 는 전제에 달려 있다. 이를 보장하는 것이 신뢰성 있는 플러딩이다. OSPF의 LSA 헤더에는 세 가지 필드가 있다. *LS Sequence Number*(32비트, 0x80000001부터 증가), *LS Age*(초 단위, 플러딩되며 증가하고 MaxAge 3600초에 도달하면 제거), *LS Checksum*. 라우터는 같은 LSA의 두 사본을 받으면 순서 번호가 큰 것, 같으면 체크섬이 큰 것, 같으면 MaxAge인 것, 그 외에는 나이 차이가 15분 이상이면 더 젊은 것을 최신으로 본다. LSA를 생성한 라우터는 30분(LSRefreshTime)마다 순서 번호를 올려 다시 플러딩해 LSA가 만료되지 않게 한다.

LSU를 받은 라우터는 LSAck를 보내고, ACK가 오지 않으면 재전송한다. 이 *홉별 신뢰성* 덕분에 손실 많은 링크에서도 LSDB는 결국 동기화된다. 새 이웃과는 DBD로 서로의 LSA 헤더 목록을 교환해 차이만 LSR로 요청한다. 그래서 대규모 LSDB를 가진 라우터 둘이 처음 Full이 되기까지는 시간이 걸리고, 이때 MTU가 맞지 않으면 큰 DBD 패킷이 버려져 ExStart/Exchange에 고착된다.

IS-IS도 원리는 같지만 메커니즘이 조금 다르다. LSP는 순서 번호와 *Remaining Lifetime*(감소, 0이면 퍼지)을 가진다. 점대점 링크에서는 PSNP로 개별 확인을, 브로드캐스트 링크에서는 DIS(지정 IS)가 주기적으로 CSNP(전체 LSP 요약)를 보내 각 라우터가 스스로 누락을 확인하게 한다. OSPF의 DR이 인접 관계를 줄이는 역할이라면 IS-IS의 DIS는 *동기화 확인* 역할에 가깝다. DIS는 선점되며 백업이 없다는 점도 OSPF와 다르다.

대규모 망에서는 플러딩 자체가 부담이 된다. 링크 하나의 변화가 망의 모든 라우터에 전달되고, 각 라우터가 모든 이웃에게 다시 보내므로 메시지 수는 링크 수에 비례한다. 수천 대 규모의 하이퍼스케일 데이터센터 패브릭에서는 이것이 수렴을 늦추는 주요 원인이 되었다. IETF의 *동적 플러딩(Dynamic Flooding, RFC 9667)* 은 망 전체의 링크 중 일부만으로 플러딩 토폴로지(신장 트리와 유사)를 만들어 중복 전송을 줄인다. 데이터센터의 스파인-리프 구조처럼 링크가 매우 많은 토폴로지에서 효과가 크다. 같은 문제를 다르게 푼 것이 RIFT(Routing in Fat Trees, RFC 9692)로, 위쪽 방향으로는 링크 상태, 아래쪽 방향으로는 거리 벡터를 쓰는 하이브리드 프로토콜이다.

LSDB가 공유된다는 사실은 운영에서 강력한 도구이기도 하다. 한 라우터에서 `show ip ospf database` 나 `show isis database detail` 을 보면 망 전체의 토폴로지를 볼 수 있다. 이 정보를 *BGP-LS(RFC 9552)* 로 컨트롤러에 내보내면 SDN 컨트롤러·경로 계산 엔진(PCE)이 실시간 토폴로지를 기반으로 트래픽 엔지니어링을 할 수 있다(4부). 반대로 보안 관점에서는, 하나의 라우터에 접근한 공격자가 전체 망 구조를 얻는다는 뜻이기도 하다. 라우터 관리 접근 통제는 정찰 방어의 일부다.

마지막으로, OSPF와 IS-IS 중 무엇을 택할지는 기술보다 *조직* 의 문제인 경우가 많다. 운영팀의 경험, 기존 장비의 지원 수준, 벤더 지원, 향후 SR·Flex-Algo 계획을 함께 고려한다. 신규 대형 백본이나 SR 기반 망이라면 IS-IS, 기존 기업망 확장이라면 OSPF가 무난한 선택이다. 둘 다 잘 설계하면 충분히 빠르고 안정적이다. 나쁜 설계(요약 없음, 인증 없음, 비용 표준 없음)는 어떤 프로토콜로도 구제되지 않는다.

== 점검 질문과 해설

*Q1. OSPF 라우터 ID는 왜 명시적으로 설정해야 하나?* \
설정하지 않으면 가장 높은 루프백 또는 인터페이스 주소가 자동 선택되고, 주소 변경이나 재부팅 순서에 따라 바뀔 수 있다. 라우터 ID가 바뀌면 이웃 관계와 LSA가 재생성되고, 중복되면 LSDB가 오염된다. 루프백 주소와 같은 값으로 명시 설정하고 IPAM에 기록한다.

*Q2. OSPF Hello/Dead 타이머를 1초/3초로 줄이면 BFD가 필요 없나?* \
가능은 하지만 권장하지 않는다. Hello는 라우팅 프로세스(CPU)가 처리하므로 CPU 부하 시 지연되어 오탐 위험이 크고, 감지 시간도 BFD(수백 ms)보다 길다. 타이머는 기본값에 가깝게 두고 감지는 BFD에 맡기는 것이 일반적이다.

*Q3. 에어리어 요약을 하면 어떤 정보가 사라지나?* \
요약 범위 안의 개별 접두사와 그 비용이 사라지고, 요약 경로 하나의 비용(기본적으로 구성 요소 중 최대 비용)만 남는다. 따라서 다른 에어리어의 라우터는 요약 내부의 최적 출구를 고를 수 없어 *비최적 경로* 가 생길 수 있다. 또한 요약 범위 안의 일부 대역이 사라져도 요약은 유지되므로 블랙홀 위험이 있다. ABR에는 요약에 대한 Null0 경로가 자동으로 생겨 루프는 막지만, 다른 ABR로 우회하지는 못한다.

*Q4. IS-IS에서 L1/L2를 모두 켜 두면 안 되나?* \
기본값(L1/L2)으로 두면 모든 라우터가 두 레벨의 LSDB를 유지해 자원을 두 배로 쓰고, 설계 의도가 불분명해진다. 단일 레벨 망이라면 모두 `level-2-only` 로 설정하는 것이 일반적이다. 통신사 백본은 대부분 L2 단일 레벨이다.

*Q5. 링크 상태 프로토콜에서 비용 변경은 왜 위험한가?* \
비용 하나가 망 전체의 최단 경로 트리를 바꿔 예상치 못한 링크로 트래픽을 몰 수 있다. 변경 전 *what-if 분석*(LSDB 기반 시뮬레이션 도구, 컨트롤러의 경로 계산)과 트래픽 매트릭스를 이용한 영향 분석을 하고, 혼잡을 피하기 위해 비혼잡 시간에 단계적으로 적용한다.

== 핵심 용어

#table(
  columns: (auto, 1fr),
  [용어], [정의],
  [LSA / LSP], [OSPF / IS-IS의 링크 상태 광고 단위],
  [LSDB], [링크 상태 데이터베이스. 에어리어(레벨) 내 모든 라우터가 동일],
  [SPF], [다익스트라 최단 경로 계산],
  [DR / DIS], [다중 접근 링크의 대표 라우터(OSPF / IS-IS)],
  [ABR / ASBR], [에어리어 경계 라우터 / 외부 경로를 주입하는 라우터],
  [NSSA], [외부 경로를 Type 7로 들여올 수 있는 스텁 에어리어],
  [Overload 비트], [IS-IS에서 통과 트래픽을 피하게 하는 표시],
  [TI-LFA], [Segment Routing 기반의 토폴로지 독립 고속 재라우팅],
)

== 요약

- 링크 상태 프로토콜은 모든 라우터가 같은 LSDB를 갖고 다익스트라로 경로를 계산해 루프 없이 빠르게 수렴한다.
- OSPF 이웃 상태의 고착 지점으로 원인을 좁힌다. ExStart 고착의 1순위 원인은 MTU 불일치다.
- 점대점 링크에는 point-to-point 네트워크 유형, 참조 대역폭은 망 전체 동일하게 상향.
- 에어리어(Stub, NSSA)와 레벨은 규모보다 장애 격리와 요약을 위해 쓴다.
- IS-IS는 L2 직접 전송과 TLV 확장성 덕분에 통신사·대형 DC에서 선호된다.
- BFD, SPF 스로틀, LFA/TI-LFA로 수렴을 수십 ms 수준으로 줄이고, HMAC-SHA 인증과 텔레메트리로 보호한다.

#exercises(
  [OSPF 이웃이 EXSTART에 머무르는 원인 세 가지를 들고 각각의 확인 명령을 제시하라.],
  [지점 하나에 인터넷 회선이 있고 그 경로를 재분배해야 한다. Stub과 NSSA 중 무엇을 택하고 왜 그런가?],
  [참조 대역폭이 기본값(100 Mbps)일 때 1G와 100G 링크가 혼재한 망에서 생기는 문제를 예로 설명하라.],
  [IS-IS NET `49.0001.0102.5500.0001.00` 의 각 필드 의미를 설명하라.],
  [LFA가 보호하지 못하는 링 토폴로지 예를 그리고, TI-LFA가 이를 어떻게 해결하는지 설명하라.],
)
