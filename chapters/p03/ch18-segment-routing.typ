#import "/style/theme.typ": *

= Segment Routing: SR-MPLS와 SRv6

#intro[
  - LDP·RSVP-TE의 상태 부담을 없앤 소스 라우팅 패러다임, Segment Routing의 동기
  - 세그먼트·SID의 종류(Prefix, Node, Adjacency, Anycast, BGP Peering)와 SRGB·SRLB
  - SR-MPLS: IS-IS/OSPF 확장으로 라벨을 광고하고 LDP 없이 MPLS를 운영하는 법
  - TI-LFA, Flex-Algo, SR Policy와 PCE: SR이 제공하는 보호와 트래픽 엔지니어링
  - SRv6: IPv6 주소를 명령어로 쓰는 데이터 평면, SRH와 uSID, SRv6 L3VPN
  - LDP에서 SR로의 이행 전략, 5G 백홀 사례, SRv6 도메인 경계 보안
]

== 왜 Segment Routing인가

앞 장에서 본 MPLS 코어는 두 개의 라벨 분배 프로토콜에 기대고 있었다. LDP는 단순하지만 IGP와 별개 프로토콜이라 동기화 문제와 보호 공백을 낳았고, RSVP-TE는 강력하지만 터널마다 경로상 모든 라우터에 상태를 남겼다. PE 수백 대가 풀메시 TE 터널을 만들면 코어 P 라우터 하나가 수만 개의 RSVP 세션을 유지·갱신해야 한다. 결국 대부분의 사업자는 "TE가 필요한 일부 구간에만 RSVP-TE를 쓰고 나머지는 LDP"라는 타협을 택했고, 망은 두 프로토콜과 IGP의 복잡한 상호작용 위에 놓이게 됐다.

2013년 Cisco의 Clarence Filsfils 등이 IETF에 제안한 *Segment Routing(SR)* 은 질문을 바꿨다. "경로 상태를 망에 저장하지 말고 패킷 헤더에 넣으면 어떤가?" 진입 노드는 패킷이 거쳐야 할 *세그먼트* 목록을 헤더에 넣고, 중간 노드는 맨 앞 세그먼트만 보고 처리한다. 경로별 상태는 오직 진입 노드에만 있다. 이는 1980년대 IP의 소스 라우팅 옵션(LSRR/SSRR)이나 RSVP-TE의 ERO와 아이디어는 같지만, 두 가지 점에서 실용적이다.

+ 세그먼트 식별자(SID)는 *IGP가 광고* 한다. 별도 라벨 분배 프로토콜이 사라진다.
+ 세그먼트는 "특정 링크"뿐 아니라 "특정 노드까지 ECMP 최단 경로"를 뜻할 수 있다. 따라서 긴 경로도 2–3개 SID로 압축된다.

SR 아키텍처는 RFC 8402(2018)로 표준화됐고, MPLS 데이터 평면은 RFC 8660, IPv6 데이터 평면(SRv6)은 RFC 8754(SRH)와 RFC 8986(네트워크 프로그래밍)으로 정의됐다. 2026년 현재 신규 통신사 코어와 5G 전송망 입찰에서 SR-MPLS는 사실상 기본 요구사항이며, SRv6는 중국 3대 통신사, 일본 Softbank, 인도 Bharti Airtel, 유럽 Iliad 등에서 대규모 상용 운영 중이다.

== 세그먼트와 SID

=== 세그먼트의 종류

*세그먼트* 는 노드가 수행할 명령이고, *SID(Segment ID)* 는 그 명령의 식별자다. SR-MPLS에서는 SID가 MPLS 라벨이고, SRv6에서는 IPv6 주소다.

#table(
  columns: (auto, auto, 1fr),
  [세그먼트], [범위], [의미],
  [Prefix-SID], [전역], [특정 프리픽스까지 IGP 최단 경로(ECMP 포함)로 보내라],
  [Node-SID], [전역], [루프백 /32에 붙은 Prefix-SID(N 플래그). "노드 X까지 가라"],
  [Anycast-SID], [전역], [여러 노드가 공유하는 프리픽스의 SID. 가장 가까운 노드로, 이중화·부하 분산],
  [Adjacency-SID], [로컬], [특정 링크로 내보내라. 최단 경로가 아니어도 강제],
  [BGP Peering SID (EPE)], [로컬], [특정 eBGP 피어/링크로 내보내라(RFC 9087)],
  [Binding-SID], [로컬], [하나의 SID가 SR Policy 전체(다른 SID 목록)를 대표],
)

전역 세그먼트는 도메인 전체에서 같은 의미를 갖는다. 앞 장에서 MPLS 라벨은 링크 로컬 의미라고 했다. SR은 이 원칙을 *Prefix-SID에 한해* 바꿔, 모든 노드가 같은 라벨 값으로 같은 목적지를 가리키게 한다. 이것이 운영을 극적으로 단순하게 만든다. "16006은 어느 라우터에서든 R6"이다.

=== SRGB와 SRLB

전역 라벨을 쓰려면 모든 노드가 같은 라벨 범위를 SR용으로 비워 둬야 한다. 이 범위가 *SRGB(SR Global Block)* 다. Cisco·Juniper·Nokia 등 주요 벤더가 기본값 또는 권장값으로 16000–23999를 쓴다. IGP는 Prefix-SID를 절대 라벨이 아니라 *인덱스* 로 광고하고, 각 노드는 "자기 SRGB 시작값 + 인덱스"로 라벨을 계산한다. 모든 노드의 SRGB가 같으면 라벨도 전 구간 같아지므로, 벤더 혼재 망에서는 SRGB를 반드시 통일해야 한다. SRGB가 다르면 동작은 하지만(이웃의 SRGB로 SWAP) 운영자가 라벨만 보고 목적지를 추론할 수 없게 된다.

Adjacency-SID 같은 로컬 SID는 *SRLB(SR Local Block)* 또는 동적 라벨 범위(보통 24000 이상)에서 할당한다.

#fig("/figures/p03/ch18-sr-mpls.svg", [SR-MPLS 라벨 스택 예. R1은 세 개의 SID만으로 "R3 경유, R3–R2 링크 강제, 이후 R6까지 최단 경로"를 표현한다. 중간 노드에는 이 경로에 대한 상태가 없다.])

=== 라벨 스택 처리

그림에서 R1은 `16003 | 24032 | 16006` 스택을 얹는다.

+ R1은 16003(R3의 Node-SID)을 보고 R3 방향 최단 경로로 보낸다. 직접 이웃이고 R3가 PHP를 요청했으므로 R1이 16003을 떼고 보낼 수도 있다.
+ R3는 맨 위 24032가 자신의 Adjacency-SID임을 알고 POP한 뒤 R3–R2 링크로 내보낸다.
+ R2는 16006을 보고 R6까지 최단 경로로 SWAP(전역 라벨이므로 16006 → 16006) 후 전달. 여러 최단 경로가 있으면 ECMP.
+ R6 직전 노드가 PHP로 16006을 제거, R6는 서비스 라벨이나 IP로 처리.

SWAP의 입력·출력 라벨이 같다는 점이 SR-MPLS의 특징이다. 하드웨어 입장에서 SR-MPLS는 *기존 MPLS 데이터 평면 그대로* 이며, 바뀐 것은 제어 평면뿐이다. 그래서 기존 MPLS 장비가 소프트웨어 업그레이드만으로 SR을 지원할 수 있었고, 이것이 SR-MPLS 확산이 빨랐던 이유다.

== SR-MPLS 제어 평면

=== IGP 확장

SID는 IS-IS(RFC 8667)와 OSPFv2(RFC 8665), OSPFv3(RFC 8666)의 TLV 확장으로 광고된다. IS-IS의 경우 Router Capability TLV에 SRGB와 지원 알고리즘을, 확장 IP 도달성 TLV 하위에 Prefix-SID를, 확장 IS 도달성 TLV 하위에 Adjacency-SID를 싣는다. LDP 세션, Targeted Hello, LDP-IGP 동기화 같은 개념은 모두 사라진다. IGP가 수렴하면 라벨도 수렴한 것이다.

Inter-domain이나 데이터센터 패브릭처럼 IGP가 없는 곳에서는 BGP가 Prefix-SID를 광고한다(BGP Labeled Unicast + Prefix-SID 속성, RFC 8669). 대형 데이터센터에서 BGP-only 패브릭에 SR을 얹는 설계가 이 방식이다.

=== SR과 LDP의 공존: Mapping Server

모든 노드를 한 번에 SR로 바꿀 수는 없다. SR 노드와 LDP 전용 노드가 섞인 구간에서는 *SR Mapping Server(RFC 8661)* 가 LDP 전용 노드의 루프백에 대신 Prefix-SID를 광고해 주고, 경계 노드가 LDP 라벨과 SR 라벨을 이어 붙인다(SR-to-LDP, LDP-to-SR 스티칭). 이행 기간에는 노드마다 LDP와 SR을 모두 켜고 `sr-prefer` 로 SR 라벨을 우선 사용하게 한 뒤, 문제가 없으면 LDP를 끄는 방식이 표준 절차다.

=== IOS-XR 구성

```
segment-routing
 global-block 16000 23999
!
router isis CORE
 is-type level-2-only
 net 49.0001.0100.0000.0001.00
 address-family ipv4 unicast
  metric-style wide
  segment-routing mpls sr-prefer
 !
 interface Loopback0
  passive
  address-family ipv4 unicast
   prefix-sid index 1
 !
 interface HundredGigE0/0/0/0
  point-to-point
  address-family ipv4 unicast
   fast-reroute per-prefix
   fast-reroute per-prefix ti-lfa
```

=== Junos 구성

```
protocols {
    isis {
        source-packet-routing {
            srgb start-label 16000 index-range 8000;
            node-segment ipv4-index 6;
        }
        interface et-0/0/0.0 {
            point-to-point;
            level 2 {
                post-convergence-lfa;
            }
        }
        backup-spf-options use-post-convergence-lfa;
    }
    mpls { interface et-0/0/0.0; }
}
```

=== FRR 구성

FRR은 `isisd` 와 `ospfd` 에서 SR-MPLS를 지원하며(리눅스 커널 MPLS 전달 사용), 실험실에서 벤더 장비 없이 SR을 학습하기 좋다.

```
router isis CORE
 net 49.0001.0000.0000.0009.00
 is-type level-2-only
 segment-routing on
 segment-routing global-block 16000 23999
 segment-routing node-msd 8
 segment-routing prefix 10.0.0.9/32 index 9
 fast-reroute ti-lfa level-2
```

=== 점검

```
RP/0/RP0/CPU0:R1# show isis segment-routing label table
Label         Prefix/Interface
----------    ----------------
16001         Loopback0
16002         10.0.0.2/32
16006         10.0.0.6/32
RP/0/RP0/CPU0:R1# show mpls forwarding labels 16006
Local  Outgoing  Prefix        Outgoing   Next Hop     Bytes
Label  Label     or ID         Interface               Switched
------ --------- ------------- ---------- ------------ --------
16006  16006     SR Pfx (idx 6) Hu0/0/0/0 10.1.12.2    1922044
       16006     SR Pfx (idx 6) Hu0/0/0/1 10.1.13.3    1877120  (ECMP)
RP/0/RP0/CPU0:R1# show isis fast-reroute 10.0.0.6/32 detail
```

== TI-LFA: 토폴로지 독립 보호

앞 장에서 LFA와 Remote LFA는 토폴로지에 따라 보호하지 못하는 구간이 생긴다고 했다. *TI-LFA(Topology Independent LFA, RFC 9855, 2025년 10월)* 는 SR의 소스 라우팅 능력을 이용해 이 공백을 없앤다.

원리는 간단하다. 각 노드는 보호 대상 링크(또는 노드, SRLG)가 실패했다고 가정하고 *수렴 후 경로(post-convergence path)* 를 미리 계산한다. 그 경로가 루프 없이 성립하도록 필요한 SID 목록(보통 0–2개)을 백업 경로로 FIB에 설치해 둔다. 실제 장애가 나면 하드웨어가 즉시 백업 라벨 스택으로 전환한다(50 ms 이내). 장점은 세 가지다.

- *100% 커버리지*: 이론적으로 연결성이 남아 있는 모든 토폴로지에서 보호 경로가 존재한다.
- *수렴 후 경로와 같음*: 백업 경로가 IGP가 결국 수렴할 경로와 같으므로, 수렴 과정에서 경로가 두 번 바뀌지 않고 미세 루프도 줄어든다.
- *추가 프로토콜 없음*: RSVP bypass 터널도, Targeted LDP도 필요 없다.

=== TI-LFA 계산 예

앞 그림의 토폴로지에서 R1이 R6로 가는 1차 경로가 R1–R2–R4–R6이고, 링크 비용이 모두 10이며 R2–R3 링크만 비용 30이라고 하자. 보호 대상은 R1–R2 링크다.

+ R1은 "R1–R2 링크가 사라진 토폴로지"에서 R6까지의 SPF를 미리 돌린다. 수렴 후 경로는 R1–R3–R5–R6(비용 30)이다.
+ 이 경로를 패킷에 강제하려면 무엇이 필요한가? R3는 이미 장애 전 토폴로지에서도 R6로 가는 최단 경로가 R3–R5–R6(비용 30, R2 경유보다 짧음)이므로, R1은 패킷을 R3 링크로 보내기만 하면 된다. 이 경우 추가 SID가 필요 없다(= 고전적 LFA와 같음).
+ 만약 R3의 장애 전 최단 경로가 R2를 통과한다면(예: R3–R5 비용이 큰 경우) R3에게 "R5로 가라"고 시켜야 하므로 백업 스택은 `[16005 | 16006]` 이 된다. 극단적인 경우에는 특정 링크를 강제하는 Adj-SID가 포함된다.

RFC 9855는 이 계산을 P-space(보호 노드가 장애 링크를 거치지 않고 도달할 수 있는 노드 집합)와 Q-space(장애 링크를 거치지 않고 목적지에 도달할 수 있는 노드 집합)로 설명한다. P와 Q가 겹치면 SID 하나, 인접한 P–Q 노드 쌍이 있으면 Node-SID와 Adj-SID 두 개로 충분하다. 실제 통신사 토폴로지에서 백업 스택은 대부분 0–2개 SID로 끝나며, 이것이 MSD가 작은 장비에서도 TI-LFA가 실용적인 이유다.

여기에 *마이크로루프 회피(microloop avoidance)* 를 더하면, 장애 복구 후 노드마다 FIB 갱신 시점이 달라서 생기는 일시적 루프도 일정 시간 SR 경로로 고정해 방지한다.

#table(
  columns: (auto, auto, auto, auto),
  [보호 기술], [커버리지], [추가 신호], [백업 경로 품질],
  [LFA], [토폴로지 의존], [없음], [임의(수렴 후와 다를 수 있음)],
  [Remote LFA], [높음, 100% 아님], [Targeted LDP], [임의],
  [RSVP-TE FRR], [설계에 따라 100%], [bypass 터널], [운영자 설계],
  [TI-LFA], [100%], [없음], [수렴 후 경로와 동일],
)

== SR 트래픽 엔지니어링

=== SR Policy

SR-TE의 기본 단위는 *SR Policy(RFC 9256)* 다. SR Policy는 세 요소로 식별된다.

- *Head-end*: 정책을 적용하는 진입 노드
- *Color*: 의도(intent)를 나타내는 32비트 값. 예: 100 = 저지연, 200 = 고대역폭, 300 = 경로 분리
- *Endpoint*: 목적지 노드 주소

각 정책은 하나 이상의 *후보 경로(candidate path)* 를 갖고, 각 후보 경로는 명시 SID 목록 또는 동적 계산(제약 조건: 지연 최소화, 특정 링크 제외, 대역폭) 방식이다. 가장 우선순위가 높은 유효 후보 경로가 활성 경로가 된다.

SR Policy의 강력한 점은 *자동 스티어링* 이다. 출구 PE가 VPN 경로를 광고할 때 BGP Color 확장 커뮤니티(예: `color:100`)를 붙이면, 진입 PE는 그 경로의 트래픽을 자동으로 "(color 100, endpoint=출구 PE)" 정책으로 보낸다. 정책이 없으면 ODN(On-Demand Next-hop)으로 즉석 생성한다. 이것으로 "음성 VRF는 저지연 경로, 백업 VRF는 저비용 경로" 같은 서비스별 경로 제어가 터널 수백 개를 미리 만들지 않고 구현된다.

```
segment-routing
 traffic-eng
  on-demand color 100
   dynamic
    metric
     type latency
  !
  policy LOW-LAT-TO-PE6
   color 100 end-point ipv4 10.0.0.6
   candidate-paths
    preference 200
     explicit segment-list VIA-R3
    preference 100
     dynamic
      metric type latency
!
  segment-list VIA-R3
   index 10 mpls label 16003
   index 20 mpls label 16006
```

=== PCE와 중앙 제어

Head-end가 혼자서 계산하기 어려운 경우가 있다. 다른 IGP 도메인에 걸친 경로, 두 정책 사이의 완전한 경로 분리(disjoint), 망 전체 대역폭 최적화 등이다. 이때 *PCE(Path Computation Element)* 가 BGP-LS(RFC 9552)로 전체 토폴로지와 SID를 수집하고, *PCEP(RFC 5440, SR 확장 RFC 8664)* 로 head-end에 SID 목록을 내려준다. 상용 제품으로 Cisco Crosswork Optimization Engine, Juniper Paragon Pathfinder, Nokia NSP가 있으며, 오픈소스로는 OpenDaylight 계열과 실험적 PCE 구현이 있다. 21장에서 다룰 SDN 컨트롤러의 통신사판이라고 볼 수 있다.

=== Flexible Algorithm

모든 TE 요구가 명시 경로를 필요로 하지는 않는다. "지연 기준 최단 경로", "암호화 링크만 쓰는 최단 경로"처럼 *메트릭이나 제약만 다른 최단 경로* 라면 *Flex-Algo(RFC 9350)* 가 더 간단하다. 운영자는 알고리즘 번호 128–255에 정의(메트릭 유형: IGP·지연·TE, 포함·제외할 링크 색상)를 부여해 IGP로 광고하고, 참여 노드는 알고리즘별로 별도 SPF를 돌려 알고리즘마다 다른 Prefix-SID를 할당한다.

예를 들어 Flex-Algo 128을 "지연 메트릭"으로 정의하고 R6가 algo 0용 16006, algo 128용 17006을 광고하면, R1은 라벨 하나(17006)만 얹어 R6까지의 저지연 경로를 탄다. 라벨 스택이 짧고, TI-LFA 보호도 알고리즘별로 자동 적용된다. 링크 지연은 TWAMP-Light(RFC 8762) 같은 성능 측정 프로토콜로 자동 측정해 IGP로 광고한다(RFC 8570).

#table(
  columns: (auto, 1fr, auto),
  [방식], [적합한 요구], [상태 위치],
  [Flex-Algo], [망 전체에 같은 기준을 적용하는 평면 분리(저지연 평면, 이중 평면)], [IGP(분산)],
  [SR Policy (동적, head-end)], [서비스별 제약, 단일 도메인], [head-end],
  [SR Policy (PCE)], [다중 도메인, 경로 분리, 대역폭 최적화], [PCE + head-end],
  [SR Policy (명시)], [특정 경로 고정(규제, 시험)], [head-end],
)

== SRv6: IPv6 데이터 평면

=== 개념: 주소가 곧 명령

SR-MPLS는 기존 MPLS를 그대로 쓰는 대신 MPLS의 한계(라벨 스택 깊이, 별도 데이터 평면, IP와의 이원화)를 물려받는다. *SRv6* 는 세그먼트를 IPv6 주소로 표현해 MPLS 없이 IPv6 전달만으로 SR을 구현한다. RFC 8986은 이를 *네트워크 프로그래밍* 이라 부른다. SID 하나가 "어느 노드에서(Locator) 무엇을 할지(Function) 어떤 인자로(Argument)"를 담은 명령어이기 때문이다.

#fig("/figures/p03/ch18-srv6-sid.svg", [SRv6 SID 구조와 uSID 압축. Locator는 일반 IPv6 프리픽스로 라우팅되므로, SRv6를 모르는 중간 라우터도 그대로 전달한다.])

=== 주요 Endpoint 동작

#table(
  columns: (auto, 1fr, auto),
  [동작], [의미], [MPLS 대응],
  [End], [자기 SID: 다음 세그먼트로 진행(Node-SID)], [Prefix/Node-SID],
  [End.X], [특정 L3 인접으로 내보냄], [Adj-SID],
  [End.DT4 / End.DT6 / End.DT46], [캡슐을 풀고 지정 VRF 테이블에서 IPv4/IPv6 룩업], [L3VPN per-VRF 라벨],
  [End.DX4 / End.DX6], [캡슐을 풀고 지정 넥스트홉(CE)으로 전달], [per-CE 라벨],
  [End.DT2U / End.DX2], [L2 프레임 전달(EVPN)], [EVPN/VPWS 라벨],
  [End.B6.Encaps], [Binding SID: 새 SR Policy로 재캡슐화], [Binding-SID],
  [H.Encaps / H.Encaps.Red], [진입 노드: 바깥 IPv6 헤더(+SRH)로 캡슐화], [라벨 PUSH],
)

=== SRH와 그 비용

여러 세그먼트를 넣을 때는 IPv6 라우팅 헤더 타입 4인 *SRH(Segment Routing Header, RFC 8754)* 를 쓴다. SRH에는 SID 목록(역순)과 Segments Left 카운터가 있고, 각 SR 노드는 카운터를 줄이며 다음 SID를 바깥 IPv6 목적지 주소로 복사한다.

문제는 크기다. SID 하나가 16바이트이므로 SID 5개면 SRH만 88바이트, 바깥 IPv6 헤더까지 128바이트의 오버헤드가 생긴다. MPLS 라벨 5개(20바이트)와 비교하면 MTU와 하드웨어 파싱 깊이 모두에 부담이다. 일부 ASIC은 일정 깊이 이상의 헤더를 라인레이트로 처리하지 못한다. 이 문제에 대한 업계의 답이 SID 압축이다.

=== uSID(압축 SID)

2025년 RFC 9800으로 표준화된 *Compressed SRv6 SID(C-SID)* 는 두 가지 방식을 정의한다. 그중 실무에서 널리 쓰이는 *NEXT-C-SID* 방식, 흔히 *uSID* 는 32비트 블록(예: `fcbb:bb00`)과 16비트 마이크로 SID 여러 개를 하나의 128비트 주소에 담는다. 각 노드는 자기 uSID를 처리한 뒤 주소의 나머지를 16비트 왼쪽으로 시프트해 다음 uSID를 활성화한다. 주소 하나로 최대 6개 세그먼트를 표현하므로 대부분의 경로가 SRH 없이 바깥 IPv6 헤더 40바이트만으로 끝난다. SRH 없는 패킷은 중간의 일반 IPv6 라우터가 단순 목적지 기반으로 전달할 수 있어 호환성도 좋다.

#note("SID 주소 계획")[
  SRv6 도입의 첫 단계는 Locator 주소 계획이다. 일반적으로 사업자 할당 IPv6 대역의 일부나 uSID 블록으로 권장되는 `fcbb:bb00::/32` 같은 ULA 범위를 쓴다. Locator는 노드당 /48(uSID) 또는 /64가 흔하다. 이 대역은 인터넷에 광고하지 않고 도메인 경계에서 필터링해야 한다(보안 절 참고). IANA는 2024년 SRv6 SID 전용 블록 `5f00::/16` 을 할당했으므로(RFC 9602), 신규 설계에서는 이 범위도 검토한다.
]

=== SRv6 L3VPN

SRv6 L3VPN에서 출구 PE는 VPN 경로를 광고할 때 MPLS VPN 라벨 대신 *SRv6 Service SID*(예: End.DT4 SID)를 BGP Prefix-SID 속성에 실어 보낸다(RFC 9252). 진입 PE는 고객 패킷을 `바깥 IPv6(목적지 = 출구 PE의 End.DT4 SID) | 고객 IPv4` 로 캡슐화한다. 코어는 IPv6 라우팅만 하면 되고, 출구 PE는 목적지 SID가 자신의 End.DT4임을 알고 캡슐을 벗겨 해당 VRF에서 룩업한다. MPLS 라벨이 전혀 없다. 코어에 LDP도, 라벨 테이블도 없이 VPN이 동작한다는 점이 SRv6 지지자들이 말하는 "단일 데이터 평면"의 의미다.

```
segment-routing
 srv6
  encapsulation
   source-address fcbb:bb00:1::1
  locators
   locator MAIN
    micro-segment behavior unode psp-usd
    prefix fcbb:bb00:1::/48
!
router isis CORE
 address-family ipv6 unicast
  segment-routing srv6
   locator MAIN
!
router bgp 65000
 address-family vpnv4 unicast
 neighbor fcbb:bb00:100::1
  remote-as 65000
  address-family vpnv4 unicast
 vrf BANK-A
  rd auto
  address-family ipv4 unicast
   segment-routing srv6
    locator MAIN
    alloc mode per-vrf
```

리눅스 커널은 4.10부터 SRv6 캡슐화와 End 동작을 지원하며, `ip -6 route` 로 직접 SID를 설치할 수 있다. FRR(`zebra`·`bgpd`·`isisd`)도 SRv6 L3VPN과 uSID를 지원해 실험실 검증에 쓸 수 있다.

```
# ip -6 route add fcbb:bb00:9:e001::/64 encap seg6local \
    action End.DT4 vrftable 100 dev vrf-banka
# ip route add 10.20.0.0/16 vrf vrf-banka encap seg6 mode encap \
    segs fcbb:bb00:6:e001:: dev eth1
```

== SRv6 패킷의 일생

SRv6 L3VPN에서 고객 패킷이 어떻게 처리되는지 uSID 기준으로 따라가 보자. PE1(Locator `fcbb:bb00:1::/48`)에서 PE6(Locator `fcbb:bb00:6::/48`)로 가는 VRF BANK-A 트래픽이며, PE6는 VRF BANK-A에 End.DT4 uSID `e001`을 할당해 BGP로 광고했다고 하자.

+ *진입(H.Encaps.Red)*: PE1은 VRF BANK-A에서 10.20.1.5를 룩업한다. 결과는 "BGP 넥스트홉 PE6, Service SID `fcbb:bb00:6:e001::`". 정책상 최단 경로면 PE1은 바깥 IPv6 헤더(출발지 `fcbb:bb00:1::1`, 목적지 `fcbb:bb00:6:e001::`)만 붙인다. SRH는 없다.
+ *중간 노드*: P 라우터들은 목적지 주소를 일반 IPv6 LPM으로 룩업한다. `fcbb:bb00:6::/48` 은 IS-IS가 광고한 PE6의 Locator이므로 최단 경로(ECMP)로 전달된다. SRv6를 전혀 모르는 IPv6 라우터도 이 단계는 처리할 수 있다.
+ *TE가 필요한 경우*: 저지연 정책이 R2와 R5를 경유해야 한다면 PE1은 목적지를 `fcbb:bb00:2:5:6:e001::` 로 만든다. R2는 자기 uSID `0002`를 확인하고 주소를 시프트해 `fcbb:bb00:5:6:e001::` 로 바꿔 R5로 보낸다. R5도 같은 동작을 반복한다. 바깥 헤더 하나로 3개 세그먼트와 서비스 SID를 표현했다.
+ *출구(End.DT4)*: PE6는 목적지 `fcbb:bb00:6:e001::` 에서 `e001` 이 BANK-A용 End.DT4임을 확인하고 바깥 헤더를 제거한 뒤 VRF BANK-A 테이블에서 10.20.1.5를 룩업해 CE로 보낸다.

ECMP 해싱에 대해서도 짚어 둘 점이 있다. 바깥 헤더의 출발지·목적지는 PE 쌍마다 고정이라 해시 엔트로피가 부족하다. SRv6에서는 진입 PE가 고객 패킷의 5-tuple 해시를 바깥 IPv6 헤더의 *Flow Label* 에 넣어(RFC 6437) 코어 ECMP가 흐름별로 분산되게 한다. SR-MPLS에서는 같은 목적으로 엔트로피 라벨(RFC 6790)을 쓴다.

== SR OAM과 운영 가시성

경로 상태가 망에 없다는 것은 장점이지만, 운영자 입장에서는 "이 패킷이 실제로 어느 경로로 갔는가"를 알기 어렵다는 뜻이기도 하다. SR 운영 도구는 이 문제를 다음과 같이 다룬다.

#table(
  columns: (auto, 1fr, auto),
  [도구], [용도], [표준],
  [LSP Ping/Traceroute (SR 확장)], [SR-MPLS Prefix-SID·Adj-SID 경로 검증, FEC 일치 확인], [RFC 8287, 8029],
  [SRv6 ping/traceroute], [SID까지 ICMPv6 기반 도달성 확인, O-flag로 세그먼트별 확인], [RFC 9259],
  [TWAMP-Light / STAMP], [링크·경로 지연, 손실 측정. Flex-Algo 지연 메트릭의 입력], [RFC 8762, 8972],
  [BGP-LS], [토폴로지·SID·TE 정보를 컨트롤러로 내보냄], [RFC 9552, 9085],
  [Path Tracing], [패킷마다 경유 노드·인터페이스·지연을 IPv6 확장 헤더에 압축 기록], [IETF 초안, 일부 상용 구현],
  [스트리밍 텔레메트리(gNMI)], [SR Policy 상태, 카운터를 초 단위로 수집], [OpenConfig],
)

현업에서 자주 만나는 SR 장애 유형과 점검 포인트는 다음과 같다.

- *SRGB 불일치*: 한 벤더 장비만 SRGB를 다르게 써서 그 노드를 지나는 SR LSP가 끊긴다. `show isis segment-routing` 계열 명령으로 이웃의 SRGB를 확인한다.
- *Prefix-SID 인덱스 충돌*: 두 노드가 같은 인덱스를 광고하면 한쪽이 무시된다(RFC 8660의 충돌 해결 규칙). 인덱스 할당 대장은 IP 주소 대장과 같은 수준으로 관리하고 자동 검증한다.
- *MSD 초과*: 장비가 지원하는 최대 SID 깊이(MSD)보다 긴 SID 목록을 PCE가 계산하면 정책이 설치되지 않는다. IGP가 MSD를 광고하므로(RFC 8491) PCE가 이를 반영하는지 확인한다.
- *TI-LFA 미설치*: 보호 대상 프리픽스에 백업 경로가 설치됐는지 `show ... fast-reroute` 로 확인. SRLG 설정 누락으로 같은 광케이블을 공유하는 경로가 백업으로 잡히는 경우가 흔하다.
- *SRv6 MTU*: 캡슐화 오버헤드(최소 40바이트, SRH 포함 시 그 이상)로 큰 패킷이 드롭된다. 코어 MTU를 9000 이상으로, 고객 MTU는 보장값을 명확히.

#note("텔레메트리와 AI 운영")[
  SR Policy는 수천 개가 동적으로 생성·변경되므로 사람이 CLI로 추적하기 어렵다. 최근 통신사 운영 플랫폼은 BGP-LS 토폴로지, 스트리밍 텔레메트리, 성능 측정 데이터를 한 데이터 레이크에 모아 경로 변화와 SLA 위반을 자동 상관 분석한다. 이런 AIOps 접근은 8부에서 다시 다룬다. 다만 자동화가 경로를 바꿀 수 있는 권한을 가진다면 그 자체가 큰 공격 표면이므로, 변경 승인 단계와 롤백 정책을 반드시 둔다.
]

== 데이터센터와 SR

SR은 통신사 WAN만의 기술이 아니다. 대형 데이터센터는 다음 두 방식으로 SR을 쓴다.

=== BGP-only 패브릭의 SR-MPLS

RFC 7938이 제안한 BGP-only Clos 패브릭에서는 IGP가 없으므로 BGP Labeled Unicast에 Prefix-SID 속성을 붙여 SID를 광고한다(RFC 8670은 이 설계를 다룬다). 모든 스위치가 같은 SRGB를 쓰면 서버나 ToR이 라벨 하나로 목적지 랙을, 라벨 두 개로 "특정 스파인 경유 목적지"를 지정할 수 있다. 특정 스파인을 점검하려고 트래픽을 빼거나, 대용량 흐름을 덜 혼잡한 평면으로 보내는 등 패브릭 TE에 쓰인다.

=== SRv6와 호스트 네트워킹

SRv6는 IPv6만 있으면 되므로 서버의 리눅스 커널이나 SmartNIC/DPU가 직접 SRv6 캡슐화를 할 수 있다. 데이터센터 안의 가상머신·컨테이너 트래픽이 호스트에서 곧바로 SRv6 SID 목록을 달고 출발해 WAN 경로까지 지정하는 *end-to-end SR* 이 가능해진다. 쿠버네티스 CNI 중에도 SRv6를 오버레이로 쓰는 구현이 있다(Cilium의 SRv6 L3VPN 기능 등). VXLAN과 비교하면 별도의 UDP 오버레이 없이 IPv6 라우팅만으로 테넌트 분리와 경로 제어를 동시에 얻는다는 점이 장점이고, 아직 운영 도구와 하드웨어 오프로드 생태계가 VXLAN만큼 넓지 않다는 점이 단점이다(19장 비교 참고).

== BGP EPE와 인터넷 출구 제어

통신사나 콘텐츠 사업자가 여러 해외 트랜짓·피어링 링크를 가질 때, 어떤 트래픽을 어느 피어로 내보낼지는 BGP 최선 경로 선택에 맡겨져 왔다. *BGP EPE(Egress Peer Engineering, RFC 9087)* 는 ASBR이 각 eBGP 피어와 링크에 *Peer SID* 를 할당해 BGP-LS로 컨트롤러에 알리고, 진입 노드나 서버가 `[출구 ASBR의 Node-SID | Peer SID]` 를 얹어 출구 링크를 직접 지정하게 한다. 대형 CDN이나 클라우드가 실시간 지연·비용 측정 결과로 출구를 고르는 방식의 기반 기술이다. 국내에서도 해외 회선 비용이 큰 사업자에게는 EPE 기반 출구 최적화가 비용 절감 수단으로 검토된다.

== 네트워크 슬라이싱

5G가 요구하는 *네트워크 슬라이스* 는 하나의 물리 망을 서비스별로 논리 분리하되, 각 슬라이스에 지연·대역폭·격리 수준을 보장하는 개념이다. IETF는 이를 "IETF Network Slice"(RFC 9543)로 정의하고, 전송망에서의 구현을 다음 요소의 조합으로 본다.

#table(
  columns: (auto, 1fr),
  [요소], [SR에서의 구현],
  [경로 분리], [슬라이스별 Flex-Algo 평면, 또는 Color 기반 SR Policy],
  [자원 보장], [슬라이스별 QoS 큐, 일부 구현은 NRP(Network Resource Partition) 단위 대역폭 할당],
  [서비스 분리], [슬라이스별 VRF(L3VPN) 또는 EVPN 인스턴스],
  [보호], [평면별 TI-LFA, 평면 간 SRLG 분리],
  [관측], [슬라이스별 성능 측정과 텔레메트리],
  [오케스트레이션], [IETF Network Slice Service YANG 모델, PCE·컨트롤러],
)

현실에서는 "슬라이스마다 완전히 독립된 자원"을 보장하기보다는 소수의 Flex-Algo 평면(예: 일반·저지연·고신뢰)과 QoS 등급을 조합해 수십 개의 슬라이스 서비스를 매핑하는 방식이 주류다. 국내 통신사들도 5G SA와 기업 전용 5G(이음5G 등)에서 슬라이싱 시연과 시범 서비스를 공개해 왔으나, 전송망 슬라이싱의 상용 SLA 상품화는 2026년 현재에도 진행 중인 영역이다.

== 설계 체크리스트

SR 도입을 검토하는 설계자가 확인할 항목을 정리한다.

#table(
  columns: (auto, 1fr),
  [항목], [확인 내용],
  [SRGB/SRLB], [전 장비 동일 범위, 기존 동적 라벨과 비중첩, 확장 여유(노드 수 × 알고리즘 수)],
  [인덱스 계획], [노드 인덱스 = 루프백 끝자리 등 규칙화, Flex-Algo별 오프셋(예: algo 128은 +1000)],
  [MSD], [최소 MSD 장비 기준으로 정책 설계, PCE가 MSD 반영],
  [TI-LFA], [link/node/SRLG 보호 범위, SRLG 데이터 정확성(광케이블 경로 정보)],
  [마이크로루프 회피], [활성화 여부, RIB 업데이트 지연 타이머],
  [Flex-Algo], [평면 정의(메트릭·제외 색상), 참여 노드, 평면당 연결성 보장],
  [성능 측정], [TWAMP-Light/STAMP 주기, 지연 광고 임계값(과도한 IGP 플러딩 방지)],
  [SRv6 주소], [Locator 블록(ULA 또는 5f00::/16 검토), 노드당 크기, uSID 사용 여부],
  [경계 보안], [MPLS 비활성 인터페이스, SID 블록·SRH 필터, BGP 광고 필터],
  [OAM], [LSP Ping, SRv6 OAM, 텔레메트리 수집 체계],
  [이행], [LDP 병행 기간, Mapping Server, 롤백 절차],
)

== SR-MPLS와 SRv6 비교

#table(
  columns: (auto, 1fr, 1fr),
  [항목], [SR-MPLS], [SRv6 (uSID)],
  [데이터 평면], [기존 MPLS], [IPv6],
  [SID 크기], [4바이트 라벨], [16바이트 주소(uSID는 16비트 단위 압축)],
  [하드웨어 요구], [기존 MPLS ASIC으로 충분], [SRv6·uSID 지원 ASIC 필요],
  [서비스 연동], [L3VPN·EVPN 기존 라벨 방식 재사용], [BGP Prefix-SID로 Service SID, MPLS 불필요],
  [도메인 경계 통과], [라벨 스티칭 필요], [IPv6 라우팅만 되면 통과(데이터센터·호스트까지 연장 가능)],
  [가시성·도구], [성숙(LSP Ping 등)], [IPv6 도구 + SRv6 OAM, 개선 중],
  [보안 경계], [MPLS 미활성 인터페이스로 자연 차단], [IPv6 필터링으로 명시 차단 필요],
  [도입 현황(2026)], [통신사 코어 주류], [아시아 통신사·일부 클라우드에서 대규모 운영, 확산 중],
)

실무 결론은 "어느 쪽이 우월한가"가 아니라 *기존 자산과 목표* 다. MPLS 장비와 운영 도구가 성숙한 사업자는 SR-MPLS로 LDP/RSVP를 걷어내는 것만으로 큰 이득을 얻는다. 신규 망, 5G 전송망, 데이터센터–WAN 통합(호스트까지 SR 연장)을 노리는 경우 SRv6 uSID가 유리하다. 많은 사업자가 SR-MPLS를 먼저 도입하고, 장비 교체 주기에 맞춰 SRv6로 넘어가는 2단계 전략을 택한다.

== 표준과 생태계의 흐름

#table(
  columns: (auto, 1fr),
  [연도], [주요 사건],
  [2013], [IETF SPRING 워킹그룹 결성, SR 초안 제출],
  [2016–2017], [주요 벤더 SR-MPLS 상용 지원, 대형 사업자(유럽·북미) 초기 도입],
  [2018], [RFC 8402 (SR 아키텍처)],
  [2019], [RFC 8660 (SR-MPLS 데이터 평면), RFC 8667 (IS-IS SR 확장, 2019년 12월)],
  [2020], [RFC 8754 (SRH)],
  [2021], [RFC 8986 (SRv6 네트워크 프로그래밍), RFC 9087 (EPE)],
  [2022], [RFC 9252 (SRv6 BGP 서비스), RFC 9256 (SR Policy 아키텍처)],
  [2023], [RFC 9350 (Flex-Algo)],
  [2024], [RFC 9602 (SRv6 SID 블록 5f00::/16), RFC 9543 (Network Slice)],
  [2025], [RFC 9800 (Compressed SRv6 SID), RFC 9855 (TI-LFA)],
)

SR의 표준화가 빨랐던 이유 중 하나는 사업자의 강한 요구였다. 초기 초안 저자 목록에 벤더뿐 아니라 Bell Canada, Orange, Deutsche Telekom, Comcast, Facebook 같은 운영자가 다수 참여했다. 상호운용성은 매년 EANTC(유럽 고급 네트워크 시험 센터)의 멀티벤더 시험에서 공개 검증되며, 그 보고서는 어떤 기능이 벤더 간에 실제로 맞물려 동작하는지 확인하는 좋은 1차 자료다.

== SR-MPLS와 SRv6의 연동

대부분의 사업자는 한동안 SR-MPLS 구간과 SRv6 구간이 공존하는 망을 운영하게 된다. 연동 방식은 크게 세 가지다.

- *서비스 게이트웨이*: 경계 PE가 SR-MPLS 쪽에서는 VPN 라벨로, SRv6 쪽에서는 Service SID로 같은 VRF 경로를 재광고한다. Inter-AS 옵션 B와 비슷한 구조로, 가장 단순하고 널리 쓰인다.
- *Binding SID 연결*: SR-MPLS 도메인의 정책이 SRv6 도메인을 통과하는 구간을 Binding SID 하나로 대표하게 해 end-to-end 경로를 이어 붙인다.
- *이중 데이터 평면*: 경계 노드가 SR-MPLS와 SRv6를 모두 지원하고, 서비스별로 어느 평면을 쓸지 정책으로 결정한다.

IETF에서는 SR-MPLS와 SRv6를 자연스럽게 연결하는 연동 메커니즘이 여전히 논의 중이므로, 이 영역은 벤더별 구현 차이를 반드시 시험으로 확인해야 한다.

== 이행 전략

LDP/RSVP-TE 망을 SR로 옮기는 일반적 순서는 다음과 같다.

+ *준비*: 장비 소프트웨어 버전과 SR 기능(SRGB, TI-LFA, 최대 SID 깊이 MSD) 확인. SRGB 범위가 기존 동적 라벨과 겹치지 않는지 점검.
+ *SR 활성화(병행)*: 모든 노드에 SR과 Prefix-SID를 설정하되 LDP를 유지. 이 단계에서 LDP 라벨이 계속 쓰이므로 트래픽 영향이 없다.
+ *검증*: SR 라벨 테이블, `traceroute mpls` 로 SR LSP 확인. LDP 전용 장비가 남아 있으면 Mapping Server 구성.
+ *전환*: `sr-prefer` 로 SR 라벨을 우선 사용. TI-LFA 활성화.
+ *정리*: 일정 기간 관찰 후 LDP 비활성화, RSVP-TE 터널을 SR Policy 또는 Flex-Algo로 대체.
+ *고도화*: Color 기반 자동 스티어링, PCE, 성능 측정 기반 지연 TE.

#practice("5G 전송망과 SR — 공개 자료 기반 참조 모델")[
  5G 기지국 연결을 위한 모바일 백홀·미드홀 망은 수만 개의 셀 사이트 라우터(CSR)를 수용해야 하고, 위상 동기와 저지연, 빠른 복구가 필요하다. 국내 통신 3사 모두 5G 도입 이후 전송망 고도화 과정에서 SR 계열 기술을 도입·검증해 왔다고 공개 발표·보도자료로 밝힌 바 있으며, 해외 사업자 사례와 벤더 참조 설계(Cisco Converged SDN Transport, Juniper Metro Fabric, Nokia 참조 아키텍처)도 대체로 같은 구조를 따른다.

  일반적 참조 모델은 다음과 같다. (1) 액세스–애그리게이션–코어로 IGP 도메인을 나누고 각 도메인은 IS-IS + SR-MPLS(또는 SRv6), (2) 도메인 간 연결은 BGP-LU 대신 SR-PCE 또는 ODN으로 end-to-end 경로 계산, (3) 모든 링크 TI-LFA, (4) 5G 슬라이스(eMBB·URLLC 등)를 Flex-Algo 평면과 Color로 매핑, (5) 기지국 서비스는 L3VPN(EVPN 포함)으로 운반. 이 구조는 수만 개 노드에서도 코어에 경로별 상태가 없다는 SR의 장점을 그대로 활용한다. 구체적 구성은 사업자별 비공개이므로 벤더 공개 설계 가이드를 참조하자.
]

== 실습: containerlab으로 SR 망 만들기

벤더 장비 없이도 SR을 익힐 수 있다. *containerlab* 은 컨테이너 기반 네트워크 OS(FRR, Nokia SR Linux, Arista cEOS, Cisco XRd, Juniper cRPD 등)로 토폴로지를 YAML 한 장에 정의해 띄우는 오픈소스 도구다. 아래는 FRR 노드 4대로 IS-IS SR-MPLS 사각형 토폴로지를 만드는 예다(Docker 데이터는 외장 볼륨에 둔다).

```yaml
name: sr-lab
topology:
  kinds:
    linux:
      image: quay.io/frrouting/frr:10.2.1
  nodes:
    r1: { kind: linux, binds: [r1/frr.conf:/etc/frr/frr.conf] }
    r2: { kind: linux, binds: [r2/frr.conf:/etc/frr/frr.conf] }
    r3: { kind: linux, binds: [r3/frr.conf:/etc/frr/frr.conf] }
    r4: { kind: linux, binds: [r4/frr.conf:/etc/frr/frr.conf] }
  links:
    - endpoints: ["r1:eth1", "r2:eth1"]
    - endpoints: ["r2:eth2", "r4:eth1"]
    - endpoints: ["r1:eth2", "r3:eth1"]
    - endpoints: ["r3:eth2", "r4:eth2"]
```

실습 순서는 다음과 같다.

+ 각 노드에서 `sysctl net.mpls.platform_labels` 와 인터페이스별 `net.mpls.conf.ethX.input=1` 을 설정하고, FRR 설정에 앞 절의 `segment-routing` 블록을 넣는다(인덱스 1–4).
+ `vtysh -c "show isis segment-routing node"` 로 모든 노드의 SRGB·SID가 보이는지 확인한다.
+ `ip -M route` 로 커널 MPLS 테이블에 16002–16004가 설치됐는지 확인한다.
+ r1에서 `show isis fast-reroute summary` 로 TI-LFA 백업이 설치됐는지 본다.
+ r1–r2 링크를 내리고(`ip link set eth1 down`) r4로의 ping 손실을 관찰한다. 백업 경로 덕에 손실이 매우 짧아야 한다.
+ 같은 토폴로지를 SRv6 Locator로 바꿔 End.DT4 기반 VRF 통신까지 확장해 본다.

== Segment Routing의 보안

SR은 경로 정보를 패킷에 싣는다. 이는 곧 *패킷을 만들 수 있는 사람은 경로를 조작할 수 있다* 는 뜻이다. RFC 8402와 RFC 8754는 SR 도메인을 *신뢰 도메인(trusted domain)* 으로 정의하고, 그 경계에서 외부의 SR 패킷을 차단하는 것을 보안 모델의 전제로 삼는다.

#security("SR 도메인 경계 방어")[
  - *SR-MPLS*: 도메인 밖을 향한 인터페이스(고객, 인터넷 피어링)에서 MPLS를 비활성화해 라벨 붙은 패킷을 받지 않는다. 전역 Prefix-SID는 추측이 쉬우므로(16000 + 인덱스) 외부 라벨 수용은 곧 코어 경로 조작으로 이어진다.
  - *SRv6*: SRv6는 평범한 IPv6 패킷이어서 인터페이스 설정만으로는 막히지 않는다. 도메인 경계에서 (1) 목적지가 내부 SID 블록(Locator 대역)인 외부 패킷 차단, (2) SRH(Routing Header Type 4)를 포함한 외부 패킷 차단, (3) 내부 SID 블록이 외부로 광고되지 않도록 BGP 필터를 적용한다. RFC 8754 5.1절은 이를 명시적으로 요구한다.
  - *SRH HMAC*: 도메인 간 SRH를 허용해야 한다면 SRH의 HMAC TLV(RFC 8754)로 무결성을 검증할 수 있다. 다만 하드웨어 지원이 제한적이라 경계 필터링이 1차 방어다.
  - *제어 평면*: SID는 IGP와 BGP-LS로 광고되므로 IS-IS 인증(HMAC-SHA, RFC 5310), PCEP over TLS(RFC 8253), BGP TCP-AO로 보호한다. 악의적 PCE나 탈취된 head-end는 정책 하나로 트래픽 전체를 우회시킬 수 있으므로 컨트롤러 계정·API 접근통제는 라우터 접근통제와 같은 수준으로 관리한다.
  - *가시성*: SRv6 패킷은 바깥 헤더만 보면 출발·목적지 PE만 보인다. 보안 관제(NDR, 방화벽)가 내부 고객 트래픽을 보려면 캡슐 해제 지점에서 분석하거나 SRv6 인식 장비를 써야 한다.
]

=== SRv6 공격 시나리오와 대응

SRv6에 대해 학계와 IETF에서 분석된 대표적 위협을 정리하면 다음과 같다(RFC 8754·8986의 보안 고려사항과 IETF SRv6 보안 관련 초안 참조).

#table(
  columns: (auto, 1fr, 1fr),
  [위협], [시나리오], [대응],
  [SID 주입], [외부에서 내부 SID를 목적지로 하는 패킷을 보내 VRF에 직접 진입(End.DT4 악용)], [경계에서 SID 블록 목적지 차단, Locator 미광고],
  [경로 조작], [SRH를 단 패킷으로 방화벽·스크러빙 장비를 우회하는 경로 강제], [외부 유입 SRH 차단, 내부 SR 노드는 신뢰 출발지만 처리],
  [증폭·루프], [SID 목록에 같은 노드를 반복 넣어 링크 대역폭 소모], [SRH 처리 노드에서 SID 수 제한, 레이트 리밋],
  [정보 노출], [SID 주소 체계로 내부 토폴로지와 서비스 구조 추론], [SID 블록 비공개, ICMPv6 응답 제한],
  [제어 평면 탈취], [PCE·컨트롤러 계정 탈취로 SR Policy 변경], [MFA, 변경 승인, PCEP TLS, 정책 변경 감사 로그],
)

정리하면 SRv6는 "IPv6 패킷이 곧 명령"이라는 강력함 때문에, IPv6 필터링을 소홀히 하는 순간 망 내부가 외부에 그대로 열린다. SR-MPLS의 "MPLS를 켜지 않은 인터페이스는 자동으로 경계"라는 성질을 SRv6에서는 명시적 ACL로 다시 만들어야 한다는 점을 기억하자.

```
! IOS-XR: SRv6 도메인 경계 인터페이스 필터 예
ipv6 access-list SRV6-EDGE-IN
 10 deny ipv6 any fcbb:bb00::/32
 20 deny ipv6 any 5f00::/16
 30 deny ipv6 any any routing-type 4
 40 permit ipv6 any any
interface HundredGigE0/0/0/9
 description TRANSIT-PEER
 ipv6 access-group SRV6-EDGE-IN ingress
```

== 구성 예 확장: EOS·FRR·Junos로 보는 SR 운영

=== Arista EOS SR-MPLS와 TI-LFA

EOS는 IS-IS 기반 SR-MPLS를 지원하며, 데이터센터 경계나 메트로 집선망에서 LDP 없이 SR만으로 코어를 구성할 때 쓰인다.

```
! Arista EOS (노드 인덱스 3)
mpls ip
!
interface Loopback0
   ip address 10.0.0.3/32
   node-segment ipv4 index 3
   isis enable CORE
!
interface Ethernet1
   no switchport
   ip address 10.1.13.1/31
   isis enable CORE
   isis network point-to-point
!
router isis CORE
   net 49.0001.0100.0000.0003.00
   is-type level-2
   !
   address-family ipv4 unicast
      fast-reroute ti-lfa mode link-protection
   !
   segment-routing mpls
      no shutdown
      global-block label-index 16000 size 8000
```

`node-segment` 를 루프백 인터페이스 아래에 두는 점, 인접 SID(Adj-SID)가 자동 할당된다는 점은 다른 벤더와 같다. SRGB를 망 전체에 같은 값(16000–23999)으로 맞추는 원칙을 EOS에서도 지켜야 라벨 값이 홉마다 바뀌지 않는다.

=== FRR SRv6 L3VPN과 점검 출력

FRR 9 이후 버전은 SRv6 로케이터를 IS-IS로 광고하고, BGP VRF에서 End.DT4/End.DT6/End.DT46 서비스 SID를 할당할 수 있다.

```
segment-routing
 srv6
  locators
   locator MAIN
    prefix fcbb:bb00:9::/48 block-len 32 node-len 16
    behavior usid
!
router isis CORE
 segment-routing srv6
  locator MAIN
!
router bgp 65000
 neighbor fcbb:bb00:100::1 remote-as internal
 neighbor fcbb:bb00:100::1 update-source lo
 segment-routing srv6
  locator MAIN
 address-family ipv4 vpn
  neighbor fcbb:bb00:100::1 activate
!
router bgp 65000 vrf BANK-A
 address-family ipv4 unicast
  sid vpn export auto
  rd vpn export 10.0.0.9:100
  rt vpn both 65000:100
  export vpn
  import vpn
```

점검은 로케이터 → SID 할당 → BGP 경로 → 커널 경로 순으로 한다.

```
pe9# show segment-routing srv6 locator
Locator:
Name                 ID      Prefix                   Status
-------------------- ------- ------------------------ -------
MAIN                       1 fcbb:bb00:9::/48         Up

pe9# show bgp ipv4 vpn 10.10.1.0/24
  Route Distinguisher: 10.0.0.1:100
  65000
    fcbb:bb00:1::1 from fcbb:bb00:100::1
      Origin incomplete, localpref 100, valid, internal, best
      Extended Community: RT:65000:100
      Remote label: 16
      Remote SID: fcbb:bb00:1::

pe9# ip route show vrf vrf-banka 10.10.1.0/24
10.10.1.0/24 nhid 52  encap seg6 mode encap segs 1 [ fcbb:bb00:1:10:: ] \
    via inet6 fe80::a8c1:abff:fe12:3401 dev eth1 proto bgp metric 20
```

`Remote SID` 와 `Remote label` 이 함께 보이는 것은 RFC 9252의 *Transposition* 기법 때문이다. 서비스 SID의 기능(function) 비트 일부를 MPLS 라벨 필드에 옮겨 실어 BGP 업데이트를 압축하고, 수신 측이 둘을 다시 합쳐 최종 SID(`fcbb:bb00:1:10::`)를 만든다. 벤더 간 연동 시험에서 가장 자주 어긋나는 부분이 이 transposition 길이·오프셋이므로, 상호운용 테스트 계획서에 반드시 포함한다.

=== Junos SR-TE: 컬러 기반 자동 경로

Junos에서는 BGP 경로에 붙은 *Color 확장 커뮤니티* 와 엔드포인트로 SR Policy를 자동 선택(IOS-XR의 ODN에 해당)한다.

```
protocols {
    source-packet-routing {
        compute-profile LOW-LAT {
            metric-type delay;
        }
        source-routing-path-template LOW-LAT-TPL {
            primary {
                DYN {
                    compute LOW-LAT;
                }
            }
        }
        source-routing-path-template-map COLOR-100 {
            color 100 {
                template LOW-LAT-TPL;
            }
        }
    }
}
policy-options {
    policy-statement VPN-COLOR {
        term voice {
            from community VOICE;
            then {
                community add COLOR-100;
                accept;
            }
        }
    }
    community COLOR-100 members color:0:100;
}
```

수신 PE는 `color:0:100` 이 붙은 VPN 경로의 next-hop(출구 PE)으로 가는 지연 최적 SR 경로를 계산하고, 그 경로를 BGP 서비스 경로의 전달 수단으로 연결(automated steering)한다. 같은 출구 PE로 가는 일반 데이터 경로는 IGP 최단 경로를 그대로 쓴다. 이 구조 덕분에 "음성 VRF만 저지연 경로" 같은 정책을 프리픽스마다 터널을 만들지 않고 커뮤니티 하나로 표현할 수 있다.

=== 운영 체크: SR 라벨 충돌과 SID 계획

SR 운영 사고의 상당수는 프로토콜이 아니라 *번호 계획* 에서 나온다.

#table(
  columns: (auto, 1fr),
  [증상], [원인과 대응],
  [특정 노드로 가는 트래픽만 블랙홀], [두 노드에 같은 Prefix-SID 인덱스 부여(충돌). 대부분의 구현은 충돌 시 양쪽 모두 무시하므로, IPAM에서 인덱스를 노드 ID와 1:1로 묶어 자동 할당한다],
  [일부 장비만 라벨 값이 다름], [SRGB 불일치. 동작은 하지만 트러블슈팅 시 라벨이 홉마다 바뀌어 혼란. 전망 통일이 원칙],
  [SRv6 SID로 ping은 되는데 VPN 불통], [로케이터 경로는 광고됐지만 서비스 SID 미할당 또는 transposition 불일치],
  [TI-LFA 백업 경로 라벨 수 초과], [하드웨어 MSD(최대 SID 깊이) 부족. 백업 경로가 MSD를 넘으면 보호 안 됨. `node-msd` 와 실제 ASIC 한계 확인],
)


== 요약

- Segment Routing은 경로 상태를 망이 아닌 패킷 헤더에 둔다. 상태는 진입 노드에만 있다.
- SID는 IGP(또는 BGP)가 광고하므로 LDP가 필요 없다. Prefix-SID는 SRGB 기반 전역 라벨이며, 모든 노드의 SRGB를 통일하는 것이 운영의 기본이다.
- SR-MPLS는 기존 MPLS 데이터 평면을 그대로 쓰며 소프트웨어 업그레이드로 도입할 수 있다.
- TI-LFA는 추가 신호 없이 100% 커버리지의 50 ms 보호를 제공하고, 백업 경로가 수렴 후 경로와 같다.
- SR-TE는 SR Policy(Color, Endpoint, 후보 경로), PCE, Flex-Algo로 서비스별 경로를 제어한다.
- SRv6는 IPv6 주소를 명령어(Locator·Function·Argument)로 쓰며, uSID(RFC 9800)로 헤더 오버헤드 문제를 해결했다.
- SR 보안의 핵심은 도메인 경계다. SR-MPLS는 라벨 수용 차단, SRv6는 SID 블록·SRH 필터링이 필수다.

#exercises(
  [SRGB가 노드마다 다를 때 R1이 R6로 보내는 패킷의 라벨이 각 홉에서 어떻게 바뀌는지 예를 들어 설명하라.],
  [LDP의 LDP-IGP 동기화 문제가 SR-MPLS에서는 왜 발생하지 않는지 설명하라.],
  [TI-LFA의 백업 경로가 "수렴 후 경로"와 같다는 것이 운영상 어떤 이점을 주는지 논하라.],
  [Flex-Algo와 SR Policy(PCE 계산)를 비교하고, 5G URLLC 슬라이스에 저지연 경로를 제공하려면 어느 쪽을 택할지 근거와 함께 제시하라.],
  [SRv6 SID 5개를 SRH로 표현할 때와 uSID로 표현할 때의 헤더 오버헤드를 바이트 단위로 계산하라.],
  [SRv6 도메인 경계 라우터에 적용할 IPv6 필터 정책(허용·차단 조건)을 작성하라.],
  [LDP 기반 L3VPN 망을 SR-MPLS로 무중단 이행하는 절차를 단계별로 기술하고 각 단계의 롤백 방법을 제시하라.],
)
