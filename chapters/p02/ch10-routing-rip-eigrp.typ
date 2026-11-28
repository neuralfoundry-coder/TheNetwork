#import "/style/theme.typ": *

= 라우팅 기초와 RIP/EIGRP

#intro[
  - 라우팅 테이블(RIB)과 포워딩 테이블(FIB)의 구분
  - 최장 접두사 일치, 관리 거리, 메트릭, ECMP — 경로 선택의 4단계
  - 정적 라우팅, 기본 경로, 플로팅 정적 경로
  - 거리 벡터 알고리즘과 count-to-infinity, 그 대책
  - RIPv2/RIPng와 EIGRP(DUAL)의 동작, 레거시 망 운영 포인트
]

== 라우터는 무엇을 하는가

라우터의 일은 두 가지다. *제어 평면(control plane)* 은 이웃과 정보를 교환해 "어느 목적지로는 어느 방향"이라는 지도를 만든다. *데이터 평면(data plane)* 은 들어온 패킷마다 그 지도를 찾아 내보낸다. 전자는 초 단위로 느리게, 후자는 나노초 단위로 빠르게 동작한다.

제어 평면이 만든 결과물이 *RIB(Routing Information Base)* 다. 여러 라우팅 프로토콜이 각자 후보 경로를 내놓고, 라우터는 그중 최선을 RIB에 설치한다. RIB의 내용은 하드웨어가 빠르게 찾을 수 있는 형태인 *FIB(Forwarding Information Base)* 로 내려가며, 다음 홉의 L2 정보(인접성 테이블)와 결합된다. 고성능 라우터는 FIB를 TCAM이나 전용 ASIC 메모리에 올려 패킷당 한 번의 조회로 처리한다. "라우팅 테이블에는 경로가 있는데 트래픽이 안 간다"는 장애는 RIB와 FIB의 불일치에서 자주 생긴다.

```text
R1# show ip route 10.1.2.77
Routing entry for 10.1.2.0/24
  Known via "ospf 1", distance 110, metric 20, type intra area
  Last update from 10.0.12.2 on Gi0/0/1, 3d02h ago
  * 10.0.12.2, from 10.255.0.4, via GigabitEthernet0/0/1
R1# show ip cef 10.1.2.77 detail
10.1.2.0/24, epoch 2
  nexthop 10.0.12.2 GigabitEthernet0/0/1
```

== 경로 선택의 4단계

#fig("/figures/p02/ch10-lpm.svg", [최장 접두사 일치: 더 구체적인 경로가 항상 이긴다], width: 90%)

패킷 하나가 들어오면 라우터는 다음 순서로 결정한다.

+ *최장 접두사 일치(Longest Prefix Match)*: 목적지와 일치하는 경로 중 접두사가 가장 긴 것. 프로토콜이나 메트릭과 무관하게 이것이 최우선이다. /24는 /16을 이기고, /16은 기본 경로 /0을 이긴다.
+ *관리 거리(Administrative Distance)*: 같은 접두사를 여러 프로토콜이 알려 줄 때, 어느 출처를 더 믿을지. 벤더별 값이 다르다(아래 표).
+ *메트릭*: 같은 프로토콜 안에서의 비용. RIP는 홉 수, OSPF는 비용, EIGRP는 대역폭·지연 합성값.
+ *ECMP*: 메트릭까지 같으면 여러 경로에 해시로 분산한다. 흐름 단위(5-tuple) 해시가 기본이므로 한 흐름의 패킷 순서는 유지된다.

#table(
  columns: (1fr, auto, auto),
  [경로 출처], [Cisco AD], [Juniper Preference],
  [직접 연결], [0], [0],
  [정적 경로], [1], [5],
  [EIGRP 요약 / 내부], [5 / 90], [—],
  [eBGP], [20], [170],
  [OSPF 내부], [110], [10 (외부 150)],
  [IS-IS], [115], [15/18 (L1/L2)],
  [RIP], [120], [100],
  [EIGRP 외부], [170], [—],
  [iBGP], [200], [170],
)

이 표에서 보듯 벤더 간 값이 다르다. 멀티벤더 망에서 재분배를 설계할 때 이 차이가 라우팅 루프나 비최적 경로의 원인이 된다.

== 정적 라우팅

정적 경로는 가장 단순하고 가장 예측 가능하다. 소규모 지점, 스텁 네트워크, 인터넷 기본 경로에 여전히 널리 쓰인다.

```text
ip route 0.0.0.0 0.0.0.0 203.0.113.1 name ISP-A
ip route 0.0.0.0 0.0.0.0 198.51.100.1 250 name ISP-B-backup   ! 플로팅 정적 경로
ip route 10.99.0.0 255.255.0.0 Null0 name blackhole-summary
```

- *플로팅 정적 경로*: AD를 높게(250) 주어 평소에는 숨어 있다가 주 경로가 사라지면 설치된다. 단, 주 경로의 다음 홉이 인터페이스는 살아 있는데 원격이 죽은 경우(이더넷 핸드오프 뒤 장애)에는 경로가 사라지지 않는다. 그래서 *IP SLA·BFD 추적* 과 결합해야 한다.
- *Null0 경로*: 요약 경로를 광고할 때 존재하지 않는 하위 대역으로 온 패킷이 기본 경로로 되돌아가 루프를 만들지 않도록 버린다. 원격 트리거 블랙홀(RTBH, 14장)의 원리이기도 하다.
- *재귀 조회*: 다음 홉이 직접 연결이 아니면 라우터는 다음 홉 주소를 다시 조회한다. 다음 홉을 기본 경로로 해석하는 순간 루프가 생길 수 있다.

리눅스에서도 정책 라우팅까지 같은 개념이 적용된다.

```sh
$ ip route add 10.99.0.0/16 via 10.40.8.254 metric 50
$ ip rule add from 10.40.9.0/24 table 100
$ ip route show table 100
default via 198.51.100.1 dev ens6
```

== 거리 벡터 알고리즘

#fig("/figures/p02/ch10-dv-lsdb.svg", [거리 벡터와 링크 상태 비교. 11장에서 링크 상태를 다룬다])

동적 라우팅의 첫 세대는 *거리 벡터(distance vector)* 다. 각 라우터는 "내가 아는 목적지와 그 거리" 목록을 이웃에게 주기적으로 알린다. 이웃은 받은 거리에 자기와의 링크 비용을 더해 최솟값을 고른다. 이는 분산 벨만-포드 알고리즘이다. 라우터는 망 전체 구조를 모른다. 이웃의 말만 믿는다. 흔히 "소문에 의한 라우팅"이라 부른다.

=== count-to-infinity

A–B–C가 일렬로 연결되어 있고 C 뒤에 네트워크 N이 있다고 하자. C–N 링크가 끊기면 C는 N을 잃는다. 그런데 C가 그 사실을 알리기 전에 B가 "N까지 2홉"이라고 광고하면, C는 B를 통해 N에 3홉으로 갈 수 있다고 믿는다. 이번엔 B가 C의 광고를 듣고 4홉으로 갱신하고… 거리는 무한대(RIP에서는 16)에 도달할 때까지 서서히 증가하고 그동안 패킷은 B와 C 사이를 맴돈다.

대책은 다음과 같다.

#table(
  columns: (auto, 1fr),
  [기법], [내용],
  [최대 홉 제한], [RIP는 16을 무한대로 정의. 망 지름이 15홉으로 제한되는 대가],
  [Split Horizon], [경로를 배운 인터페이스로는 그 경로를 다시 광고하지 않음],
  [Poison Reverse], [배운 인터페이스로 메트릭 16(도달 불가)으로 명시 광고],
  [Triggered Update], [변화가 생기면 주기를 기다리지 않고 즉시 전송],
  [Hold-down Timer], [경로를 잃은 뒤 일정 시간 더 나쁜 대체 경로를 무시],
)

== RIP

RIP(Routing Information Protocol)는 가장 오래된 IGP 중 하나다. RIPv1(RFC 1058)은 클래스풀이라 서브넷 마스크를 싣지 않았다. *RIPv2(RFC 2453)* 는 마스크, 다음 홉, 경로 태그, 인증을 추가했고 224.0.0.9 멀티캐스트를 쓴다. IPv6용은 *RIPng(RFC 2080)* 로 UDP 521번 포트를 쓴다(RIPv2는 520).

#table(
  columns: (auto, auto),
  [타이머], [기본값],
  [Update(주기 광고)], [30초],
  [Invalid(경로 무효)], [180초],
  [Hold-down], [180초],
  [Flush(삭제)], [240초],
)

수렴에 수 분이 걸릴 수 있고 메트릭이 홉 수뿐이라 10 Gbps 2홉보다 1 Mbps 1홉을 택한다. 그래서 새로 설계하는 망에서 RIP를 쓸 이유는 거의 없다. 그럼에도 RIP를 만나는 곳은 있다. 산업 제어망의 오래된 장비, 일부 CPE·위성 단말, 그리고 *클라우드나 서버가 라우터에 경로를 간단히 주입* 하는 용도다. 인증 없는 RIP는 같은 세그먼트의 누구든 경로를 주입할 수 있으므로, 남아 있다면 반드시 MD5(RFC 4822는 HMAC-SHA 확장) 인증과 passive-interface를 적용한다.

```text
R2# show ip rip database
10.1.2.0/24    auto-summary
10.1.2.0/24
    [1] via 10.0.23.3, 00:00:12, GigabitEthernet0/0/2
10.1.3.0/24
    [2] via 10.0.23.3, 00:00:12, GigabitEthernet0/0/2
```

== EIGRP

EIGRP(Enhanced Interior Gateway Routing Protocol)는 Cisco가 1990년대 초 개발한 *고급 거리 벡터* 프로토콜이다. 오랫동안 독점이었다가 2016년 *RFC 7868(Informational)* 로 기본 기능이 공개되었다. 국내 기업망, 특히 Cisco 중심으로 구축된 2000–2010년대 지점망에는 아직 EIGRP가 많이 남아 있다.

=== DUAL

EIGRP의 핵심은 J.J. Garcia-Luna-Aceves의 *DUAL(Diffusing Update Algorithm)* 이다. 각 목적지에 대해 다음을 유지한다.

- *Feasible Distance(FD)*: 내가 현재 쓰는 최선 경로의 총 거리.
- *Reported Distance(RD)*: 이웃이 광고한, 이웃에서 목적지까지의 거리.
- *Successor*: 최선 경로의 다음 홉.
- *Feasible Successor(FS)*: RD < 현재 FD 인 이웃. 이 조건(*feasibility condition*)을 만족하면 그 이웃은 나를 거쳐 가지 않음이 수학적으로 보장되므로 루프가 없다.

Successor가 사라지면 FS가 있는 경우 *즉시* (수십 ms 이내) 전환한다. FS가 없으면 경로를 Active 상태로 두고 이웃에게 질의(Query)를 퍼뜨린다. 이 질의가 망 전체로 퍼지다 응답이 늦으면 *SIA(Stuck In Active)* 가 되어 이웃 관계가 리셋된다. 대규모 EIGRP 망의 대표 장애다. 대책은 *요약* 과 *스텁 라우터* 설정으로 질의 범위를 줄이는 것이다.

=== 메트릭

클래식 메트릭은 K 값으로 가중된 대역폭(경로상 최소)과 지연(경로상 합)이다. 기본 K1=K3=1이므로 사실상 다음과 같다.

```text
metric = 256 × ( 10^7 / 최소대역폭(kbps) + 지연합(10µs 단위) )
```

10 Gbps 이상 링크에서는 이 공식이 구별력을 잃어, 새 버전은 64비트 *wide metric* 과 처리량·지연을 피코초 단위로 다룬다. 메트릭을 조정할 때는 대역폭이 아니라 *지연(delay)* 값을 바꾸는 것이 관례다. 대역폭은 QoS 등 다른 기능에도 쓰이기 때문이다.

```text
R1# show ip eigrp topology 10.1.2.0/24
EIGRP-IPv4 Topology Entry for AS(100)/ID(10.255.0.1) for 10.1.2.0/24
  State is Passive, Query origin flag is 1, 1 Successor(s), FD is 3072
  Descriptor Blocks:
  10.0.12.2 (Gi0/0/1), from 10.0.12.2, Send flag is 0x0
      Composite metric is (3072/2816), route is Internal
  10.0.13.3 (Gi0/0/2), from 10.0.13.3, Send flag is 0x0
      Composite metric is (3328/2560), route is Internal    <- FS (2560 < 3072)
```

=== EIGRP 운영 요점

- 이웃은 Hello(224.0.0.10, IP 프로토콜 88)로 맺고, 갱신은 신뢰성 있는 전송(RTP, 실시간 RTP와 다름)으로 *변화분만* 보낸다. 주기 광고가 없어 대역폭 효율이 좋다.
- AS 번호와 K 값이 일치해야 이웃이 된다.
- 비동일 비용 부하 분산(`variance`)을 지원하는 거의 유일한 IGP다.
- 지점이 많은 허브-스포크 구조에서는 스포크를 `eigrp stub` 으로 설정해 질의 대상에서 제외한다. DMVPN 위 EIGRP의 표준 설계다.

== 재분배와 경로 루프

여러 프로토콜이 공존하면 *재분배(redistribution)* 가 필요하다. 예를 들어 EIGRP 지점망을 OSPF 본사망에 연결하는 경계 라우터가 두 대라면, 한쪽에서 OSPF로 넣은 경로가 다른 쪽에서 다시 EIGRP로 들어오는 *상호 재분배 루프* 가 생길 수 있다. AD 차이(EIGRP 외부 170 vs OSPF 110)로 인해 원래 출처보다 재분배된 경로가 선호되는 경우도 있다. 정석 대책은 *경로 태그* 다. 재분배할 때 태그를 붙이고 반대 방향 재분배에서 그 태그를 거부한다.

```text
route-map EIGRP-TO-OSPF deny 10
 match tag 110
route-map EIGRP-TO-OSPF permit 20
 set tag 90
```

#practice("레거시 EIGRP 지점망의 OSPF·SD-WAN 이전")[
  국내 유통·제조 기업의 수백 개 지점망은 2000년대에 Cisco 라우터와 EIGRP로 구축된 경우가 많다. 최근 SD-WAN과 멀티벤더 장비 도입으로 EIGRP를 걷어내는 프로젝트가 흔하다. 일반적인 단계는 ① 본사 경계에서 EIGRP↔OSPF(또는 BGP) 양방향 재분배를 태그와 함께 구성 ② 지점을 묶음 단위로 SD-WAN 오버레이(내부적으로 BGP나 OMP 같은 벤더 프로토콜)로 전환 ③ 전환된 지점의 EIGRP 경로가 OSPF/BGP 경로로 대체되는지 AD 비교 검증 ④ 마지막 지점 전환 후 재분배 제거. 이 과정에서 가장 흔한 장애는 AD 차이로 인한 비대칭 라우팅과 그로 인한 *상태 기반 방화벽의 세션 드롭* 이다. 전환 대상 지점마다 왕복 경로를 traceroute로 양방향 확인하는 절차를 넣는다.
]

#security("라우팅 프로토콜 보안의 기초")[
  - *인증은 필수*: RIP·EIGRP·OSPF 모두 키 기반 인증을 지원한다. EIGRP는 MD5와 HMAC-SHA-256을 지원하므로 SHA를 쓴다. 키 체인에 유효 기간을 두고 주기적으로 교체한다.
  - *passive-interface default*: 사용자·서버 VLAN에는 라우팅 Hello를 보내지 않는다. 그렇지 않으면 그 VLAN의 누구든 라우터와 이웃을 맺고 경로를 주입할 수 있다.
  - *경로 필터*: 지점에서 올라오는 경로는 그 지점 대역만 받는다(prefix-list). 지점 하나의 실수로 기본 경로가 광고되면 전사 트래픽이 그 지점으로 몰리는 사고가 실제로 반복된다.
  - *탐지*: 라우팅 테이블 크기·기본 경로 출처·이웃 수 변화를 SNMP/텔레메트리로 수집해 기준선과 비교한다. 예상 밖의 새 이웃이나 기본 경로 출처 변경은 즉시 경보 대상이다.
  - *제어 평면 보호(CoPP)*: 라우팅 프로토콜 패킷을 신뢰 출처로 제한하고 속도를 제한한다.
]

== 장애 감지와 수렴 시간 계산

라우팅 프로토콜을 평가하는 가장 실무적인 질문은 "링크가 끊기면 몇 초 만에 복구되는가"다. 수렴 시간은 다음의 합이다.

#table(
  columns: (auto, auto, auto, auto),
  [단계], [정적+IP SLA], [RIPv2 기본], [EIGRP 기본],
  [장애 감지], [SLA 주기 × 실패 횟수 (예: 5초 × 3)], [최대 180초(Invalid) — 직접 연결은 즉시], [Hold 15초 — 직접 연결은 즉시],
  [정보 전파], [해당 없음], [Triggered Update 수 초], [즉시(변화분 전송)],
  [경로 재계산], [즉시], [Hold-down 최대 180초], [FS 있으면 즉시, 없으면 질의 대기],
  [대략적 총합], [수 초–십수 초], [수십 초–수 분], [수십 ms–수 초(FS 유무)],
)

"직접 연결 링크의 장애는 즉시 감지된다"는 말에는 함정이 있다. 라우터 사이에 L2 스위치나 통신사 이더넷 장비가 있으면 한쪽 라우터의 포트는 *계속 Up* 이다. 그래서 프로토콜 Hello 타이머 만료까지 기다려야 한다. 이 구간을 메우는 것이 *BFD(RFC 5880)* 다. 라우팅 프로토콜은 BFD 세션 다운 이벤트를 받는 즉시 이웃을 제거한다.

```text
interface GigabitEthernet0/0/1
 bfd interval 100 min_rx 100 multiplier 3     ! 300 ms 내 감지
router eigrp 100
 bfd all-interfaces
!
ip sla 10
 icmp-echo 203.0.113.1 source-interface Gi0/0/0
 frequency 5
ip sla schedule 10 life forever start-time now
track 10 ip sla 10 reachability
ip route 0.0.0.0 0.0.0.0 203.0.113.1 track 10
```

BFD 타이머를 지나치게 공격적으로(10 ms 등) 잡으면 CPU 부하나 일시적 지터에도 이웃이 끊어져 오히려 불안정해진다. 소프트웨어 BFD는 수백 ms, 하드웨어 오프로드 BFD는 수십 ms가 현실적인 하한이다. *댐프닝* (불안정한 인터페이스·경로를 일정 시간 억제)과 함께 설계한다.

== 실습: FRRouting으로 RIP와 정적 경로 관찰

오픈소스 라우팅 스위트 *FRRouting(FRR)* 은 리눅스에서 RIP·OSPF·IS-IS·BGP·EIGRP(제한적)를 지원하며, Cisco와 유사한 `vtysh` CLI를 제공한다. 컨테이너 기반 랩 도구 *containerlab* 과 결합하면 수십 대 라우터의 토폴로지를 YAML 하나로 띄울 수 있다.

```yaml
# lab-rip.clab.yml — 3대 일렬 토폴로지 (r1 - r2 - r3)
name: rip
topology:
  nodes:
    r1: { kind: linux, image: quay.io/frrouting/frr:10.2.1 }
    r2: { kind: linux, image: quay.io/frrouting/frr:10.2.1 }
    r3: { kind: linux, image: quay.io/frrouting/frr:10.2.1 }
  links:
    - endpoints: ["r1:eth1", "r2:eth1"]
    - endpoints: ["r2:eth2", "r3:eth1"]
```

각 라우터에서 RIP를 켜고(`router rip` / `network eth1` / `version 2`) r3에 루프백 10.3.3.3/32를 재분배한 뒤 r1에서 경로를 확인한다.

```text
r1# show ip rip
Codes: R - RIP, C - connected, S - Static
     Network            Next Hop         Metric From            Tag Time
C(i) 10.0.12.0/24       0.0.0.0               1 self              0
R(n) 10.0.23.0/24       10.0.12.2             2 10.0.12.2         0 02:51
R(r) 10.3.3.3/32        10.0.12.2             3 10.0.12.2         0 02:51
```

이제 r2–r3 링크를 끊고(`ip link set eth2 down` on r2) r1에서 `debug rip events` 로 메트릭이 16으로 바뀌는(poison) 과정과 시간을 측정해 보자. 이어서 r2에서 `no ip rip split-horizon` 을 설정하고 같은 실험을 반복하면 count-to-infinity가 다시 나타나는지 관찰할 수 있다(Triggered Update 때문에 교과서처럼 극적이지는 않을 수 있다 — 그 이유를 생각해 보는 것도 좋은 연습이다).

== ECMP와 해싱

메트릭이 같은 경로가 여러 개면 라우터는 트래픽을 나눈다. 패킷 단위로 번갈아 보내면 순서가 뒤바뀌어 TCP 성능이 떨어지므로(12장), 실제로는 *흐름 단위 해시* 를 쓴다.

#table(
  columns: (auto, 1fr),
  [해시 입력], [특징],
  [L3(출발지·목적지 IP)], [단순, 같은 호스트 쌍은 항상 같은 경로 → 편중 가능],
  [L3+L4(5-tuple)], [가장 일반적. 흐름이 많으면 고르게 분산],
  [+IPv6 Flow Label], [터널 안쪽을 보지 않고도 분산(8장)],
  [터널 외부 UDP 출발지 포트 엔트로피], [VXLAN·GENEVE는 내부 흐름 해시를 외부 UDP 포트에 넣음(RFC 7348)],
)

ECMP 해싱에는 두 가지 고전적 문제가 있다. *편광(polarization)* 은 여러 단계의 라우터가 같은 해시 함수를 쓰면 첫 단계에서 나뉜 트래픽이 다음 단계에서 다시 한쪽으로 몰리는 현상이다. 라우터별 해시 시드를 다르게 설정해 해결한다. *재해싱(rehash)* 은 경로 하나가 추가·삭제될 때 기존 흐름들이 다른 경로로 재배치되는 문제다. 상태 기반 장비(방화벽, L4 LB)가 뒤에 있으면 세션이 끊긴다. *일관 해싱(resilient hashing)* 을 지원하는 장비는 제거된 경로의 흐름만 옮긴다.

```sh
$ ip route add 10.99.0.0/16 nexthop via 10.0.1.1 weight 1 nexthop via 10.0.2.1 weight 1
$ sysctl -w net.ipv4.fib_multipath_hash_policy=1   # 0=L3, 1=L4, 2=L3 내부(터널), 3=사용자 정의
$ ip route get 10.99.5.5 sport 40000 dport 443 ipproto tcp
10.99.5.5 via 10.0.2.1 dev eth2 src 10.0.2.7
```

== 정책 기반 라우팅과 VRF

목적지만으로 경로를 고르는 것이 한계에 부딪히면 두 가지 도구를 쓴다.

- *PBR(Policy-Based Routing)*: 출발지·포트·DSCP 등 조건으로 다음 홉을 지정. 예: 게스트 Wi-Fi 대역은 별도 인터넷 회선으로. 하드웨어 처리 가능 여부와 장애 시 동작(다음 홉 다운 시 일반 라우팅으로 복귀하는지)을 반드시 확인한다.
- *VRF(Virtual Routing and Forwarding)*: 라우터 하나에 독립된 라우팅 테이블 여러 개. 망 분리, 고객별 MPLS VPN(4부), 관리망 분리의 기본 도구다. 리눅스도 `ip link add vrf-mgmt type vrf table 10` 으로 VRF를 지원한다.

금융권 망 분리 환경에서는 업무망·인터넷망·관리망을 물리 장비로 분리하는 것이 원칙이지만, 같은 장비 안 VRF로 논리 분리를 허용하는 범위는 관련 규정과 감독 기준의 해석을 따른다. 설계 전에 컴플라이언스 담당과 기준을 확인해야 하는 이유다.

== DUAL 따라가기: 질의와 응답의 전파

앞의 `show ip eigrp topology` 출력을 확장해 Feasible Successor가 *없는* 상황을 숫자로 따라가 보자. 그림의 R1은 목적지 N(10.1.2.0/24)에 대해 R2·R3·R4 세 이웃을 가진다. 값은 설명을 위해 단순화한 메트릭이다.

#fig("/figures/p02/ch10-dual.svg", [DUAL의 Feasibility Condition. RD가 현재 FD보다 작은 이웃만 Feasible Successor가 된다], width: 92%)

#table(
  columns: (auto, auto, auto, auto, 1fr),
  [이웃], [RD (이웃→N)], [링크 비용], [총 거리], [판정 (FD = 20)],
  [R2], [10], [10], [20], [Successor (FD 20)],
  [R3], [15], [20], [35], [RD 15 < FD 20 → *Feasible Successor*],
  [R4], [25], [5], [30], [RD 25 ≥ FD 20 → FS 아님 (R1을 거쳐 갈 가능성 배제 불가)],
)

*경우 1 — R2 링크 장애, FS 존재.* R1은 R3를 즉시 Successor로 승격하고 FD를 35로 갱신한다. 질의는 보내지 않는다. 이 전환은 토폴로지 테이블 조회 한 번이므로 수 ms 단위다. R4는 총 거리 30으로 R3(35)보다 짧지만 FS가 아니었으므로 이 순간에는 선택되지 않는다. 이후 갱신 과정에서 R4의 경로가 루프 없음이 확인되면 그때 반영된다.

*경우 2 — R2와 R3가 동시에 사라짐, FS 없음.* R1은 N을 *Active* 로 바꾸고 R4를 포함한 모든 이웃에게 Query를 보낸다. R4는 자신의 경로가 R1을 거치지 않으면 RD 25로 Reply하고, 자기도 대안이 없으면 다시 *자기 이웃에게* Query를 퍼뜨린다. R1은 *모든* Reply를 받은 뒤에야 Passive로 돌아와 최선 경로를 고른다. 이 "모든 응답 대기"가 확산 계산(diffusing computation)의 본질이며, 망 끝의 느린 라우터 하나가 전체 수렴을 붙잡는 이유다.

```text
# 예시 출력 — Active 상태와 SIA 징후
R1# show ip eigrp topology active
EIGRP-IPv4 Topology Table for AS(100)/ID(10.255.0.1)
A 10.1.2.0/24, 0 successors, FD is Inaccessible, Q
    1 replies, active 00:01:12, query-origin: Local origin
         via 10.0.14.4 (Infinity/Infinity), r, Gi0/0/3, serno 4411
    Remaining replies:
         via 10.0.15.5, r, Gi0/0/4
R1# show logging | include SIA
%DUAL-3-SIA: Route 10.1.2.0/24 stuck-in-active state in IP-EIGRP(0) 100.
  Cleaning up
```

현대 EIGRP는 Active 타이머(기본 3분)의 절반이 지나면 응답 없는 이웃에게 *SIA-Query* 를 보내고, 이웃이 *SIA-Reply* 로 "아직 계산 중"이라고 답하면 관계를 유지한다. 그래도 끝내 응답이 없으면 그 이웃과의 관계만 리셋한다. 근본 대책은 여전히 질의 범위를 줄이는 것이다. 요약 경계에서는 요약에 포함된 개별 접두사를 아는 라우터가 없으므로 Query가 즉시 "모름"으로 응답되고, 스텁 라우터에는 Query 자체가 가지 않는다.

== RIB와 FIB를 직접 들여다보기

라우팅 프로토콜이 계산한 결과는 RIB(Routing Information Base)에 모이고, 포워딩에 실제로 쓰이는 것은 FIB다(앞의 RIB·FIB 그림 참조). 리눅스 기반 라우팅 데몬에서는 이 경계가 명령으로 분명하게 드러난다.

=== FRR: 데몬과 zebra

FRRouting은 프로토콜별 데몬(`ripd`, `ospfd`, `bgpd`, `isisd`, `eigrpd` 등)이 각자 경로를 계산해 *zebra* 에 넘기고, zebra가 관리 거리로 최선 경로를 골라 netlink로 커널 FIB에 설치하는 구조다.

```text
# 예시 출력
r1# show ip route 10.1.2.0/24
Routing entry for 10.1.2.0/24
  Known via "ospf", distance 110, metric 20, best
  Last update 00:12:40 ago
  * 10.0.12.2, via eth1, weight 1
Routing entry for 10.1.2.0/24
  Known via "rip", distance 120, metric 2
    10.0.13.3, via eth2 inactive
r1# show ip route summary
Route Source         Routes               FIB  (vrf default)
connected            4                    4
static               2                    2
ospf                 38                   35
rip                  12                   0
Totals               56                   41
$ ip route show 10.1.2.0/24
10.1.2.0/24 nhid 31 via 10.0.12.2 dev eth1 proto ospf metric 20
```

`summary` 출력에서 RIP 경로 12개가 RIB에는 있지만 FIB에는 0개다. 같은 접두사를 관리 거리가 낮은 OSPF도 알고 있기 때문이다. OSPF 경로 38개 중 35개만 FIB에 있는 것은 3개가 연결 경로(거리 0)와 겹치기 때문이다. 커널 쪽 `proto ospf` 와 `nhid` 는 zebra가 넥스트홉 그룹(nexthop group) 객체로 설치했다는 표시로, 수천 개의 경로가 같은 넥스트홉을 공유할 때 넥스트홉 하나만 바꾸면 모든 경로가 한 번에 전환된다(prefix-independent convergence의 리눅스판).

=== BIRD: 테이블과 프로토콜의 명시적 연결

BIRD(2.x, 3.x)는 다른 발상을 쓴다. 모든 것이 *프로토콜* 이고, 프로토콜은 *테이블* 에 경로를 import/export하며, 커널 FIB도 `kernel` 프로토콜 하나일 뿐이다.

```text
# /etc/bird.conf (BIRD 2) — 정적 경로 + RIP, 커널로 내보내기
router id 10.255.0.1;
protocol device { }
protocol kernel { ipv4 { export where source ~ [ RTS_STATIC, RTS_RIP ]; }; }
protocol static { ipv4; route 10.99.0.0/16 via 10.0.12.2 bfd; }
protocol bfd { interface "eth*" { min rx interval 100 ms; multiplier 3; }; }
protocol rip { ipv4 { import all; export where source = RTS_STATIC; };
  interface "eth1" { version 2; authentication cryptographic;
    password "s3cret" { algorithm hmac sha256; }; }; }

$ birdc show route 10.99.0.0/16            # 예시 출력
Table master4:
10.99.0.0/16         unicast [static1 10:02:11.314] * (200)
	via 10.0.12.2 on eth1
```

export 필터를 명시하지 않으면 아무것도 커널로 가지 않는다는 점이 FRR과 다른 BIRD의 안전한 기본값이다. 대형 IX의 라우트 서버에서 BIRD가 널리 쓰이는 이유도 이 명시적 필터 모델에 있다(14장).

=== 상용 장비의 정적 경로와 BFD

```text
# Junos — 정적 경로를 BFD로 감시, 실패 시 대체 경로(qualified-next-hop)
set routing-options static route 0.0.0.0/0 next-hop 203.0.113.1
set routing-options static route 0.0.0.0/0 bfd-liveness-detection minimum-interval 300
set routing-options static route 0.0.0.0/0 qualified-next-hop 198.51.100.1 preference 10

! IOS-XR — 정적 경로 BFD
router static
 address-family ipv4 unicast
  0.0.0.0/0 203.0.113.1 bfd fast-detect minimum-interval 300 multiplier 3
  0.0.0.0/0 198.51.100.1 10
```

== 라우팅 장애 트러블슈팅 흐름

+ *증상 고정*: 어떤 출발지에서 어떤 목적지로, 언제부터, 전부인지 일부인지. ECMP가 있으면 "일부"가 흔하다.
+ *FIB 확인*: 출발 라우터에서 `show ip route <목적지>` 와 하드웨어 FIB(`show ip cef <목적지>`, `show route forwarding-table destination <목적지>`)가 같은지.
+ *홉 단위 추적*: 다음 홉 라우터로 이동해 같은 명령을 반복. 루프면 두 라우터가 서로를 다음 홉으로 가리킨다.
+ *출처 확인*: 경로가 왜 그 모양인지 — 어떤 프로토콜, 어떤 관리 거리, 재분배 여부(태그 확인).
+ *이웃 상태*: `show ip eigrp neighbors`, `show ip rip database`, BFD 세션. Uptime이 짧으면 플래핑.
+ *역방향*: 목적지 측 라우터에서 출발지로 가는 경로도 확인. 비대칭 + 상태 기반 방화벽은 단방향 장애의 단골 원인이다.

== 사례 연구: 지점의 기본 경로 광고 사고

#fig("/figures/p02/ch10-rib-fib.svg", [여러 프로토콜의 후보 경로가 RIB를 거쳐 FIB로 내려가는 구조])

수백 개 지점을 EIGRP로 운영하는 한 기업에서, 한 지점에 로컬 인터넷 회선을 추가하며 담당자가 정적 기본 경로를 EIGRP로 재분배했다. 몇 분 뒤 본사와 다른 지점의 인터넷 트래픽 일부가 그 지점으로 몰렸다. 본사 경계 라우터는 인터넷 기본 경로를 *외부 EIGRP(AD 170)* 로 받고 있었는데, 지점이 재분배한 기본 경로도 외부 EIGRP였고 메트릭이 더 좋았기 때문이다.

재발 방지책은 다층으로 적용되었다.

#table(
  columns: (auto, 1fr),
  [계층], [조치],
  [허브 수신 필터], [지점에서 오는 경로는 `prefix-list BRANCH-<지점> permit 10.x.y.0/22 le 32` 만 허용, 0.0.0.0/0 명시 거부],
  [스텁 설정], [지점을 `eigrp stub connected summary` 로 설정해 재분배 경로 광고 자체를 차단],
  [변경 관리], [재분배 설정은 승인 대상으로 분류, 사전 검증(설정 분석 도구)],
  [모니터링], [기본 경로의 출처(next-hop)가 바뀌면 즉시 경보],
)

라우팅 사고의 대부분은 프로토콜 결함이 아니라 *필터가 없는 신뢰* 에서 나온다. 이는 14장 BGP 유출 사고와 정확히 같은 구조다.

== 더 읽을거리: 핵심 RFC와 문헌

#table(
  columns: (auto, 1fr),
  [문서], [제목·의의],
  [RFC 1058 / 2453 / 2080], [RIPv1 / RIPv2 / RIPng],
  [RFC 4822], [RIPv2 암호 인증],
  [RFC 7868], [EIGRP(Informational)],
  [RFC 5880 / 5881], [BFD / 단일 홉 BFD],
  [RFC 2992], [ECMP 해시 분석],
  [RFC 7938], [데이터센터 BGP 라우팅(IGP 대체 설계)],
  [Garcia-Luna-Aceves, 1993], [「Loop-Free Routing Using Diffusing Computations」 — DUAL 원논문],
)

== 깊이 읽기: 라우팅 알고리즘의 이론적 배경

라우팅 문제는 그래프 이론의 *최단 경로 문제* 다. 노드는 라우터, 간선은 링크, 가중치는 비용이다. 이 문제를 푸는 두 고전 알고리즘이 거리 벡터와 링크 상태의 뿌리다.

*벨만-포드 알고리즘* 은 모든 간선을 반복적으로 "완화(relax)"한다. 노드 v까지의 거리 추정치 d(v)를 이웃 u를 통해 d(u) + w(u,v)로 줄일 수 있으면 줄인다. 노드 수가 n이면 n−1번 반복 후 최단 거리가 확정된다. 이 알고리즘의 장점은 *분산 실행이 자연스럽다* 는 점이다. 각 노드가 이웃의 d 값만 알면 되므로, 라우터가 이웃에게 자기 거리표를 보내는 것만으로 구현된다. 단점은 링크 비용이 *증가* 하거나 링크가 사라질 때 "나쁜 소식이 느리게 퍼지는" 특성이다. 좋은 소식(더 짧은 경로)은 한 번의 교환으로 퍼지지만, 나쁜 소식은 이웃이 낡은 정보를 되돌려 주기 때문에 서서히 증가하며 퍼진다. 이것이 count-to-infinity의 수학적 본질이다.

*다익스트라 알고리즘* 은 전체 그래프를 알고 있다는 전제에서, 출발점에서 가까운 노드부터 하나씩 확정해 나간다. 음수 가중치가 없으면 한 번 확정된 거리는 바뀌지 않으므로 루프가 생길 수 없다. 우선순위 큐를 쓰면 O((V+E) log V)의 시간이 든다. 링크 상태 프로토콜이 LSDB 플러딩으로 "전체 그래프"를 먼저 동기화하는 이유가 바로 다익스트라를 쓰기 위해서다(11장).

EIGRP의 DUAL은 이 둘 사이 어딘가에 있다. 거리 벡터처럼 이웃의 정보만 쓰지만, *feasibility condition* 이라는 충분 조건을 이용해 루프가 없는 대체 경로를 미리 식별한다. 이웃의 보고 거리(RD)가 내 현재 최선 거리(FD)보다 작다면, 그 이웃의 경로는 나를 거쳐 오지 않음이 보장된다. 만약 그 이웃이 나를 거친다면 그의 거리는 적어도 내 거리보다 커야 하기 때문이다. 조건을 만족하는 이웃이 없을 때만 *확산 계산(diffusing computation)* 으로 망 전체에 질의를 퍼뜨린다. 이 설계는 루프 자유를 보장하면서도 대부분의 장애를 지역적으로 처리하는 우아한 해법이지만, 질의가 큰 망 전체로 확산될 때의 비용(SIA)이라는 대가를 남겼다.

경로 벡터(path vector)는 BGP의 방식이다(14장). 거리 대신 *경로 전체(AS_PATH)* 를 전달하므로, 받은 경로에 자기 AS가 있으면 즉시 루프를 감지할 수 있다. count-to-infinity를 근본적으로 피하는 대신 메시지가 크다. 또한 경로 벡터는 "최단"이 아니라 "정책상 선호"를 선택할 수 있다는 점에서 IGP와 목적이 다르다. 정책 기반 선택은 수학적으로 수렴이 보장되지 않을 수 있다는 것이 1990년대 말 Griffin과 Wilfong의 연구로 밝혀졌다. 서로의 경로를 선호하는 AS들이 순환적인 선호를 가지면 BGP는 영원히 진동할 수 있다(*BGP 와글(wedgie)*, *분산 진동*). 현실 인터넷이 대체로 안정적인 것은 앞서 본 Gao–Rexford 경제 규칙이 이런 순환을 막아 주기 때문이다.

이론을 아는 것은 실무에서도 도움이 된다. 예컨대 "왜 이 OSPF 망은 비용을 바꿨더니 엉뚱한 곳 트래픽이 변했나"는 다익스트라 트리의 재구성으로, "왜 이 EIGRP 망은 링크 하나가 끊겼는데 전체가 흔들리나"는 확산 계산의 범위로 설명된다. 프로토콜의 동작을 알고리즘 수준에서 이해하면, 설정 명령을 외우는 것보다 훨씬 빠르게 원인을 추론할 수 있다.

== 점검 질문과 해설

*Q1. 정적 경로와 동적 라우팅 중 무엇이 더 안전한가?* \
정적 경로는 외부에서 주입될 수 없다는 점에서 안전하지만, 장애에 스스로 대응하지 못하고 사람의 실수가 그대로 남는다. 동적 라우팅은 인증·필터가 있다면 충분히 안전하고 장애 복구가 자동이다. 경계(인터넷 기본 경로, 스텁 지점)는 정적, 내부 백본은 동적이라는 조합이 일반적이다.

*Q2. AD가 같은 두 프로토콜이 같은 접두사를 주면?* \
프로토콜별 AD 기본값은 서로 다르게 정해져 있어 이런 일은 드물지만, 운영자가 AD를 수동 조정했다면 생길 수 있다. 이때 동작은 구현에 따라 다르므로(먼저 설치된 경로 유지 등) *의도적으로 AD를 같게 만들지 않는다*.

*Q3. 기본 경로를 IGP로 광고할 때 주의할 점은?* \
기본 경로의 출처가 여러 개면 가장 가까운 출구로 트래픽이 가는데, 그 출구의 인터넷 연결이 실제로 살아 있는지와 무관하게 광고될 수 있다. OSPF `default-information originate` 에 조건(특정 경로 존재 시에만 광고)을 걸거나, IP SLA 추적과 연결해 업스트림 장애 시 광고를 철회해야 한다.

*Q4. RIP를 지금 써도 되는 경우가 있나?* \
아주 작은 망이나 레거시 장비 연동, 또는 서버가 라우터에 경로를 간단히 알려야 하는 경우 정도다. 이 경우에도 인증, passive-interface, 경로 필터를 반드시 적용하고, 가능하면 BGP(서버의 경로 광고에는 BGP가 훨씬 일반적이다)로 대체한다.

*Q5. EIGRP SIA를 근본적으로 줄이려면?* \
질의 범위를 줄이는 것이 핵심이다. 지점 라우터를 스텁으로, 분배 계층에서 요약, 거대한 단일 AS 대신 계층적 설계를 적용한다. 그 외에 불안정한 링크(무선 백홀, 혼잡한 WAN)에서 질의 응답이 늦어지지 않도록 대역폭(`bandwidth-percent`)과 BFD를 조정한다.

== 핵심 용어

#table(
  columns: (auto, 1fr),
  [용어], [정의],
  [RIB / FIB], [제어 평면의 경로 테이블 / 데이터 평면의 포워딩 테이블],
  [관리 거리(AD)], [경로 출처의 신뢰도. 낮을수록 선호],
  [최장 접두사 일치], [목적지와 일치하는 가장 긴 접두사를 선택하는 규칙],
  [플로팅 정적 경로], [AD를 높여 백업으로 쓰는 정적 경로],
  [Split Horizon], [경로를 배운 인터페이스로 다시 광고하지 않는 규칙],
  [Feasible Successor], [EIGRP에서 루프 없음이 보장된 백업 다음 홉],
  [SIA], [EIGRP 질의 응답이 오지 않아 경로가 Active에 고착된 상태],
  [재분배], [한 라우팅 프로토콜의 경로를 다른 프로토콜로 넘기는 것],
)

== 요약

- RIB는 제어 평면의 결과, FIB는 데이터 평면이 쓰는 형태다. 둘의 불일치는 장애 원인이다.
- 경로 선택은 최장 접두사 → 관리 거리 → 메트릭 → ECMP 순서다. AD는 벤더마다 다르다.
- 정적 경로는 단순하지만 장애 감지를 위해 IP SLA·BFD와 결합한다. 요약에는 Null0를 둔다.
- 거리 벡터는 count-to-infinity 문제를 split horizon·poison reverse·hold-down으로 완화한다.
- RIP는 레거시이며, EIGRP는 DUAL의 Feasible Successor로 빠른 수렴을 얻지만 SIA를 피하려면 요약과 스텁이 필수다.
- 재분배에는 태그, 모든 라우팅 프로토콜에는 인증과 passive-interface, 경로 필터를 적용한다.

#exercises(
  [목적지 10.1.2.77에 대해 10.0.0.0/8(OSPF), 10.1.0.0/16(정적), 10.1.2.0/25(RIP)가 있을 때 어떤 경로가 선택되는가? 이유를 단계별로 설명하라.],
  [A–B–C–N 토폴로지에서 split horizon이 없을 때 count-to-infinity가 진행되는 과정을 표로 그려라.],
  [EIGRP 토폴로지에서 FD=3000이고 이웃 X(RD 2500, 총 4000), 이웃 Y(RD 3200, 총 3500)가 있다. FS는 누구인가?],
  [플로팅 정적 경로가 장애를 감지하지 못하는 시나리오와 BFD로 해결하는 구성을 제시하라.],
  [두 경계 라우터에서 EIGRP↔OSPF 상호 재분배 시 루프가 생기는 과정을 설명하고 태그로 막는 route-map을 작성하라.],
)
