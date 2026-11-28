#import "/style/theme.typ": *

= VXLAN과 BGP EVPN

#intro[
  - L3 Clos 패브릭 위에서 왜 다시 L2가 필요한지, 그리고 VLAN의 한계
  - VXLAN 캡슐화 구조, VTEP, VNI, MTU와 ECMP 엔트로피
  - Flood-and-learn에서 BGP EVPN 제어 평면으로의 전환
  - EVPN 경로 타입(Type 1–5), Route Distinguisher와 Route Target
  - 분산 애니캐스트 게이트웨이, 대칭/비대칭 IRB, L3VNI와 VRF
  - BUM 처리(Ingress Replication·멀티캐스트), ARP 억제, MAC 이동성
  - EVPN 멀티호밍(ESI), DCI(멀티사이트), NX-OS·EOS·FRR 설정과 검증
  - 오버레이 고유의 보안 위협과 방어
]

== 왜 L3 패브릭 위에 L2인가

19장에서 Leaf–Spine 패브릭을 L3 라우팅으로 만들었다. STP가 사라지고 모든 링크가 ECMP로 활성화됐다. 그런데 애플리케이션과 운영 요구는 여전히 L2를 원한다.

- *VM·컨테이너 이동성*: VMware vMotion 같은 라이브 마이그레이션은 IP 주소를 유지한 채 다른 호스트로 옮긴다. 같은 서브넷이 여러 랙(여러 Leaf)에 걸쳐 있어야 한다.
- *레거시 클러스터*: 일부 DB·미들웨어 클러스터는 같은 L2 세그먼트의 하트비트나 가상 IP(GARP)를 가정한다.
- *멀티테넌시*: 클라우드·호스팅 사업자는 고객마다 독립된 L2/L3 공간(겹치는 IP 포함)을 제공해야 한다.
- *장비 삽입*: 방화벽·로드밸런서를 특정 세그먼트의 게이트웨이로 끼워 넣는 서비스 체이닝.

전통 방식은 VLAN을 모든 스위치에 트렁크하는 것이다. 그러나 L3 패브릭에서는 Leaf와 Spine 사이에 L2가 없다. 게다가 VLAN에는 구조적 한계가 있다.

#table(
  columns: (auto, 1fr, 1fr),
  [항목], [802.1Q VLAN], [VXLAN],
  [식별자 크기], [12 bit → 4,094개], [24 bit VNI → 약 1,677만 개],
  [전송 기반], [L2(STP 필요)], [L3 언더레이(UDP/IP), ECMP 활용],
  [장애 도메인], [브로드캐스트가 트렁크 전체로], [VNI 단위, 제어 평면으로 억제 가능],
  [확장 범위], [스위치 간 L2 연결 구간], [IP가 닿는 곳이면 어디든(DC 간 포함)],
  [MAC 학습], [데이터 평면 홍수], [Flood-and-learn 또는 BGP EVPN],
)

해법은 *L2 프레임을 L3 패킷에 실어 나르는 오버레이* 다. IETF·업계는 VXLAN, NVGRE, STT, 그리고 최근의 Geneve를 제안했고, 데이터센터 스위치 ASIC과 하이퍼바이저 모두에서 사실상 표준이 된 것이 *VXLAN(RFC 7348, 2014)* 이다.

== VXLAN 데이터 평면

=== 캡슐화 구조

#fig("/figures/p03/ch20-vxlan-header.svg", [VXLAN 캡슐화. 원래 L2 프레임 앞에 바깥 이더넷·IP·UDP·VXLAN 헤더 50바이트가 붙는다.], width: 98%)

VXLAN 터널의 양 끝점을 *VTEP(VXLAN Tunnel Endpoint)* 이라 한다. 하드웨어 VTEP은 Leaf 스위치이고, 소프트웨어 VTEP은 하이퍼바이저의 가상 스위치(VMware NSX, Open vSwitch, Linux 커널 `vxlan` 인터페이스)다. VTEP은 서버로부터 받은 프레임을 VLAN → VNI로 매핑해 캡슐화하고, 원격 VTEP의 루프백 주소로 보낸다. 언더레이는 그저 VTEP 루프백 사이의 IP 패킷을 ECMP로 전달할 뿐이다.

헤더 필드의 핵심은 세 가지다.

- *UDP 목적지 포트 4789*: IANA 할당 포트. 초기 리눅스 구현은 8472를 썼으므로 혼합 환경에서 주의한다.
- *UDP 출발지 포트*: 안쪽 프레임의 L2/L3/L4 헤더 해시로 채운다(RFC 7348 권고 범위 49152–65535). 언더레이 스위치는 바깥 5-tuple만 보므로, 이 값이 없으면 두 VTEP 사이 모든 트래픽이 하나의 ECMP 경로에 몰린다.
- *VNI 24 bit*: 세그먼트 식별자. 관례적으로 L2 세그먼트용 VNI(L2VNI, 예: 10100)와 VRF 라우팅용 VNI(L3VNI, 예: 50001)를 구분해 번호 체계를 정한다.

=== MTU

바깥 헤더가 50바이트(바깥 VLAN 태그가 있으면 54, 바깥이 IPv6이면 70) 늘어나므로 언더레이 MTU는 서버 MTU보다 그만큼 커야 한다. VXLAN 표준은 VTEP이 캡슐화된 패킷을 단편화하지 말 것을 권고하므로, MTU가 부족하면 큰 패킷이 *조용히 버려진다*. 증상은 전형적이다. ping은 되는데 SSH 로그인 후 화면이 멈추고, 웹 페이지 일부만 뜬다. 큰 패킷이 오가는 순간만 실패하기 때문이다. 실무 표준은 다음과 같다.

- 패브릭 링크(Leaf–Spine) MTU는 플랫폼 최대값(보통 9,216)으로 통일한다.
- 서버 MTU는 1,500 또는 9,000. 9,000이면 언더레이 9,216에서 여유가 있다.
- DCI·WAN 구간을 경유하면 그 구간 MTU가 1,500일 수 있으므로, 서버 MTU를 낮추거나 TCP MSS 조정, 또는 DCI 장비에서 처리한다.

```
# 언더레이 MTU 검증: DF 비트 설정 후 큰 패킷 ping (NX-OS)
leaf1# ping 10.0.1.102 source 10.0.1.101 packet-size 9000 df-bit count 3
# Linux 호스트에서 오버레이 경로 검증
$ ping -M do -s 8972 10.10.1.22      # 9000 - 20(IP) - 8(ICMP)
```

=== Flood-and-learn의 한계

초기 VXLAN(RFC 7348)에는 제어 평면이 없었다. VTEP은 VNI마다 *멀티캐스트 그룹* 을 정하고, 목적지를 모르는 프레임(BUM: Broadcast, Unknown unicast, Multicast)을 그 그룹으로 홍수시켰다. 원격 VTEP은 수신한 프레임의 안쪽 출발지 MAC과 바깥 출발지 IP를 짝지어 학습했다. 전통 스위치의 MAC 학습을 터널 위에 그대로 옮긴 것이다.

이 방식은 다음 문제를 낳는다.

- 언더레이에 *PIM 멀티캐스트* 가 필요하다. 많은 조직이 멀티캐스트 운영 경험이 부족하다.
- ARP 브로드캐스트가 VNI의 모든 VTEP에 퍼진다. 대규모 VNI에서는 무시할 수 없는 부하다.
- 학습이 데이터 평면에서 일어나므로 *누구든 위조 프레임으로 MAC 테이블을 오염* 시킬 수 있다.
- 게이트웨이·L3 라우팅, 멀티호밍, 빠른 MAC 이동 수렴 같은 고급 기능을 정의하기 어렵다.

해법은 "MAC과 IP를 라우팅 프로토콜로 광고하자"는 것이었고, 그 프로토콜이 *BGP EVPN* 이다.

== BGP EVPN 제어 평면

=== EVPN의 기원과 표준

EVPN(Ethernet VPN)은 원래 MPLS 사업자망에서 VPLS를 대체하기 위해 만들어졌다(*RFC 7432*, 2015). BGP 새 주소 패밀리 *L2VPN EVPN(AFI 25, SAFI 70)* 으로 MAC 주소를 경로처럼 광고하는 것이 핵심이다. 이후 *RFC 8365* (2018)가 VXLAN 같은 NVO(Network Virtualization Overlay) 캡슐화에 EVPN을 적용하는 방법을 정의했고, *RFC 9135* (IRB, 라우팅 통합)와 *RFC 9136* (IP 프리픽스 광고, Type-5)이 2021년 발표되며 데이터센터 오버레이의 완성형이 됐다.

#fig("/figures/p03/ch20-evpn-flow.svg", [EVPN에 의한 MAC/IP 학습 흐름. 로컬 학습 → BGP Type-2 광고 → 원격 VTEP 설치 → VXLAN 전달.], width: 95%)

동작 흐름은 다음과 같다.

+ VM-A가 GARP 또는 ARP를 보낸다. Leaf1은 로컬 포트에서 MAC-A와 IP-A를 학습한다(로컬 학습은 여전히 데이터 평면에서 일어난다).
+ Leaf1은 이를 *EVPN Type-2(MAC/IP Advertisement)* 경로로 BGP에 광고한다. 경로에는 MAC, IP, L2VNI, 다음 홉(Leaf1 VTEP 주소), Route Target, 캡슐화 확장 커뮤니티(VXLAN)가 담긴다.
+ Spine(Route Reflector 또는 eBGP 중계)이 경로를 다른 Leaf에 전달한다.
+ Leaf2는 Route Target이 자기 VNI와 일치하면 경로를 수입(import)해, "MAC-A는 VTEP 10.0.1.101 뒤에 있다"를 MAC 테이블에 설치하고, IP-A↔MAC-A를 ARP 억제 캐시에 넣는다.
+ 이후 VM-B가 VM-A로 보내는 트래픽은 홍수 없이 곧바로 VXLAN 유니캐스트 터널로 간다.

=== EVPN 경로 타입

#table(
  columns: (auto, auto, 1fr),
  [Type], [이름], [용도],
  [1], [Ethernet Auto-Discovery (EAD)], [멀티호밍: ESI별 도달성, 빠른 수렴(mass withdraw), 별칭(aliasing)에 사용],
  [2], [MAC/IP Advertisement], [호스트의 MAC(선택적으로 IP) 광고. 데이터센터 오버레이의 주력 경로],
  [3], [Inclusive Multicast Ethernet Tag (IMET)], [VNI별 BUM 수신 의사 표명. Ingress Replication 목록 또는 멀티캐스트 그룹 정보],
  [4], [Ethernet Segment], [같은 ES를 공유하는 VTEP 발견과 DF(Designated Forwarder) 선출],
  [5], [IP Prefix], [호스트가 아닌 서브넷·외부 경로를 VRF 안에서 광고(RFC 9136)],
  [6–8], [SMET, IGMP Join/Leave Sync], [멀티캐스트 최적화(RFC 9251)],
)

=== Route Distinguisher와 Route Target

16장(MPLS L3VPN)에서 본 개념이 그대로 쓰인다.

- *RD(Route Distinguisher)*: 같은 MAC/프리픽스가 여러 테넌트에서 겹쳐도 BGP에서 서로 다른 경로로 구분하게 하는 8바이트 접두어. 보통 `루프백IP:VNI인덱스` 형태로 VTEP·VNI마다 고유하게 자동 생성한다.
- *RT(Route Target)*: 어느 VNI/VRF가 이 경로를 수입할지 정하는 확장 커뮤니티. 자동 생성 시 `ASN:VNI` 형태가 흔하다. eBGP 언더레이에서 Leaf마다 ASN이 다르면 자동 RT가 Leaf마다 달라져 수입되지 않는 문제가 생기므로, RT를 수동 지정하거나 플랫폼의 "rewrite-evpn-rt-asn" 같은 기능을 쓴다.

=== 오버레이 BGP 세션 설계

#table(
  columns: (auto, 1fr, 1fr),
  [설계], [구조], [특징],
  [iBGP + RR], [IGP 언더레이, 오버레이 iBGP. Spine을 RR로, Leaf는 RR 클라이언트], [가장 흔한 기업 설계. ASN 하나, next-hop 불변, RT 자동 생성 용이],
  [eBGP 언더레이 + eBGP 오버레이], [언더레이 세션(물리 링크)과 별도로 루프백 간 EVPN eBGP multihop 세션], [RFC 7938 패브릭과 일관. Spine은 next-hop-unchanged 필수],
  [eBGP 단일 세션], [물리 링크 세션 하나에 IPv4 + EVPN 주소 패밀리 동시 운반], [설정 최소화(FRR/Cumulus 기본). 장애 도메인 분리는 약함],
)

eBGP 오버레이에서 Spine이 EVPN 경로의 next-hop을 자신으로 바꾸면 모든 VXLAN 터널이 Spine에서 끝나 버린다. Spine은 VTEP이 아니므로 트래픽이 블랙홀이 된다. 따라서 Spine에서는 *next-hop-unchanged* (NX-OS는 route-map으로 `set ip next-hop unchanged`, EOS는 `next-hop-unchanged`)를 반드시 설정한다. 또한 Spine에 해당 VNI가 없으므로 RT 기반 필터링으로 경로를 버리지 않도록 `retain route-target all` 같은 설정이 필요할 수 있다.

== 게이트웨이와 라우팅: IRB

=== 분산 애니캐스트 게이트웨이

과거에는 서브넷의 게이트웨이(SVI)가 Aggregation 스위치 한 쌍에 있었다. Leaf–Spine에서 이를 Border Leaf에만 두면 모든 서브넷 간 트래픽이 Border Leaf까지 왕복하는 *헤어핀* 이 생긴다. EVPN은 *모든 Leaf가 같은 게이트웨이 IP와 같은 가상 MAC* 을 갖는 *분산 애니캐스트 게이트웨이* 를 표준 모델로 한다. 서버는 어느 Leaf에 붙든 첫 홉에서 라우팅되고, VM이 다른 랙으로 이동해도 게이트웨이 ARP 캐시를 바꿀 필요가 없다.

```
! NX-OS: 분산 애니캐스트 게이트웨이
fabric forwarding anycast-gateway-mac 0000.2222.3333
interface Vlan100
  vrf member TENANT-A
  ip address 10.10.1.1/24
  fabric forwarding mode anycast-gateway
  no shutdown
```

```
! Arista EOS
ip virtual-router mac-address 00:00:22:22:33:33
interface Vlan100
   vrf TENANT-A
   ip address virtual 10.10.1.1/24
```

=== 비대칭 IRB와 대칭 IRB

서로 다른 서브넷의 호스트가 서로 다른 Leaf에 있을 때 라우팅을 어디서 하느냐에 따라 두 모델이 있다(RFC 9135).

#table(
  columns: (auto, 1fr, 1fr),
  [항목], [비대칭(Asymmetric) IRB], [대칭(Symmetric) IRB],
  [라우팅 위치], [입구 Leaf에서 라우팅 + 브리징, 출구 Leaf는 브리징만], [입구 Leaf와 출구 Leaf 양쪽에서 라우팅],
  [사용 VNI], [목적지 서브넷의 L2VNI], [VRF 전용 L3VNI(트랜짓 VNI)],
  [Leaf 요구사항], [*모든 Leaf에 모든 VLAN/VNI와 SVI* 를 설정해야 함], [Leaf에는 로컬 서브넷 VNI + VRF의 L3VNI만 있으면 됨],
  [ARP/MAC 상태], [전체 테넌트의 ARP·MAC을 모든 Leaf가 보유], [원격 호스트는 /32 호스트 경로(Type-2 IP)로만 보유],
  [확장성], [소규모에 적합], [대규모·멀티테넌트 표준],
  [대표 사용], [일부 초기 구현, 단순 환경], [NX-OS, EOS, Junos, SONiC, Cumulus 기본 권장],
)

대칭 IRB의 패킷 경로를 따라가 보자. VM-A(10.10.1.11, VLAN 100)가 VM-C(10.20.1.33, VLAN 200, Leaf2)에게 보낸다.

+ VM-A는 게이트웨이 10.10.1.1(Leaf1의 애니캐스트 SVI)로 보낸다.
+ Leaf1은 TENANT-A VRF 라우팅 테이블을 본다. 10.20.1.33/32는 Type-2 경로로 학습돼 있고, 다음 홉은 Leaf2 VTEP, 캡슐화 VNI는 L3VNI 50001, 그리고 *라우터 MAC* (Leaf2의 시스템 MAC, Router's MAC 확장 커뮤니티로 전달)이다.
+ Leaf1은 안쪽 목적지 MAC을 Leaf2의 라우터 MAC으로 바꾸고 VNI 50001로 캡슐화해 보낸다.
+ Leaf2는 VNI 50001을 TENANT-A VRF로 매핑해 다시 라우팅하고, 로컬 VLAN 200으로 VM-C에게 전달한다.

=== Type-5와 외부 연결

호스트 단위(/32) 경로만으로는 부족하다. 서브넷 자체(어느 Leaf에도 호스트가 없는 서브넷 포함), 방화벽 뒤의 네트워크, 기본 경로(0.0.0.0/0), 다른 DC의 프리픽스는 *Type-5* 로 광고한다. 일반적으로 Border Leaf가 외부 라우터·방화벽과 VRF별 eBGP(또는 OSPF)로 경로를 교환하고, 이를 EVPN Type-5로 재분배해 패브릭 전체에 알린다. 반대로 패브릭의 서브넷도 Type-5에서 외부로 요약 광고한다.

== BUM 트래픽 처리

EVPN이 있어도 브로드캐스트(예: DHCP Discover), 알 수 없는 유니캐스트, 멀티캐스트는 남는다. 이를 같은 VNI의 원격 VTEP들에 복제하는 방식이 두 가지다.

#table(
  columns: (auto, 1fr, 1fr),
  [방식], [Ingress Replication(헤드엔드 복제)], [언더레이 멀티캐스트],
  [동작], [입구 VTEP이 Type-3로 알게 된 원격 VTEP 목록 각각에 유니캐스트 사본 전송], [VNI별 멀티캐스트 그룹으로 한 번 전송, 언더레이 PIM(보통 PIM-SM + 애니캐스트 RP 또는 Bidir)이 복제],
  [장점], [언더레이 멀티캐스트 불필요, 단순], [대역폭 효율, VTEP 수가 많아도 입구 부하 일정],
  [단점], [VTEP 수 × 패킷만큼 업링크 대역폭 소모], [PIM 설계·운영 부담, 장애 분석 복잡],
  [적합], [중소규모, BUM이 적은 환경(대부분)], [대규모 VNI, 멀티캐스트 애플리케이션(금융 시세 등)],
)

BUM 자체를 줄이는 기법이 더 중요하다.

- *ARP 억제(ARP suppression)*: Leaf가 Type-2로 알고 있는 IP에 대한 ARP 요청에는 로컬에서 대리 응답하고, 홍수하지 않는다. IPv6에서는 ND 억제.
- *Unknown unicast 홍수 차단*: 모든 호스트를 EVPN으로 알 수 있는 환경이라면 알 수 없는 유니캐스트는 드롭해도 된다(사일런트 호스트가 있으면 주의).
- *DHCP 릴레이*: 분산 게이트웨이에서 DHCP 브로드캐스트를 로컬 Leaf가 릴레이로 처리한다. 모든 Leaf가 같은 게이트웨이 IP를 가지므로 릴레이 출발지는 고유 루프백으로 설정하고 Option 82(링크 선택·서버 ID 오버라이드)를 사용한다.
- *IGMP/MLD 스누핑과 SMET*: 멀티캐스트 수신자가 있는 VTEP으로만 복제한다.

== MAC 이동성과 중복 탐지

VM이 Leaf1에서 Leaf3로 이동하면, 이동 후 VM이 GARP를 보내고 Leaf3가 같은 MAC을 Type-2로 광고한다. 두 경로가 공존하면 누가 최신인지 판단해야 하므로 RFC 7432는 *MAC Mobility 확장 커뮤니티* 의 순서 번호를 정의한다. 새로 광고하는 VTEP은 기존 번호보다 1 큰 값을 싣고, 모든 VTEP은 번호가 큰 경로를 선택한다. 이전 Leaf는 자신의 로컬 엔트리를 지우고 경로를 철회한다.

같은 MAC이 짧은 시간에 반복적으로 이동하면(예: 180초 내 5회) 루프나 MAC 충돌(오설정, 공격)이 의심된다. 이때 *중복 MAC 탐지* 가 해당 MAC을 일정 시간 동결하고 경고를 남긴다. 같은 IP가 서로 다른 MAC으로 광고되는 *중복 IP 탐지* 도 같은 원리다. 이 기능은 운영 장애 탐지이자 보안 기능이므로 기본값을 끄지 말고, 경보를 모니터링 시스템에 연동한다.

== EVPN 멀티호밍

=== MLAG의 대안

서버를 Leaf 두 대에 이중 연결하는 전통 방식은 MLAG(vPC)다. MLAG는 검증된 기술이지만, 두 Leaf 사이 피어 링크와 피어 keepalive, 상태 동기화 프로토콜이 벤더 독자 방식이고, 피어 링크 장애 시 split-brain 처리, 업그레이드 시 버전 호환 제약이 있다. *EVPN 멀티호밍(ESI multihoming)* 은 이를 BGP 제어 평면으로 대체한다.

- 서버에 연결된 링크 묶음을 *Ethernet Segment(ES)* 라 하고 10바이트 *ESI* 로 식별한다. 같은 ES에 연결된 Leaf들은 같은 ESI와 같은 LACP 시스템 ID를 설정해, 서버에게는 하나의 LACP 파트너로 보인다.
- *Type-4* 로 같은 ES의 Leaf를 서로 발견하고 VLAN별 *DF(Designated Forwarder)* 를 선출한다. BUM 트래픽은 DF만 서버로 내려보내 중복을 막는다.
- *Split horizon*: 같은 ES의 다른 Leaf에서 받은 BUM은 그 ES로 다시 내려보내지 않는다(VXLAN에서는 출발지 VTEP IP로 판단).
- *Type-1(EAD)* 의 *aliasing*: 원격 Leaf는 MAC이 한 Leaf에서만 학습됐어도 같은 ES의 모든 Leaf로 ECMP 전송할 수 있다.
- *Mass withdraw*: 링크 장애 시 ES 단위 Type-1 하나를 철회하면 원격 Leaf는 그 ES 뒤의 수천 MAC을 한 번에 다른 Leaf로 전환한다. MAC을 하나씩 철회하는 것보다 수렴이 훨씬 빠르다.

```
! Arista EOS: EVPN all-active 멀티호밍 (Leaf1, Leaf2 동일 설정)
interface Port-Channel10
   switchport trunk allowed vlan 100,200
   switchport mode trunk
   evpn ethernet-segment
      identifier 0000:0000:0001:0010:0010
      route-target import 00:01:00:10:00:10
   lacp system-id 0000.0001.0010
```

#table(
  columns: (auto, 1fr, 1fr),
  [항목], [MLAG / vPC], [EVPN ESI 멀티호밍],
  [표준], [벤더 독자], [RFC 7432 / 8365],
  [피어 링크], [필요], [불필요],
  [최대 Leaf 수], [2], [2 이상(구현에 따라 최대 4 등)],
  [성숙도], [매우 높음, 운영 경험 풍부], [2020년 이후 주요 벤더 상용화, 확산 중],
  [멀티벤더], [불가], [이론상 가능(상호운용 검증 필요)],
)

== 설정 예시

다음은 대칭 IRB, Ingress Replication, iBGP 오버레이(NX-OS) 또는 eBGP 오버레이(EOS, FRR)를 기준으로 한 Leaf 설정이다. 주소와 번호는 예시다.

=== Cisco NX-OS

```
feature nv overlay
feature vn-segment-vlan-based
feature interface-vlan
nv overlay evpn

vlan 100
  vn-segment 10100
vlan 3901
  vn-segment 50001                 ! L3VNI 용 트랜짓 VLAN

vrf context TENANT-A
  vni 50001
  rd auto
  address-family ipv4 unicast
    route-target both auto evpn

interface Vlan3901
  vrf member TENANT-A
  ip forward                       ! L3VNI SVI, 주소 없음
  no shutdown

interface nve1
  host-reachability protocol bgp
  source-interface loopback1       ! VTEP 주소
  member vni 10100
    suppress-arp
    ingress-replication protocol bgp
  member vni 50001 associate-vrf

router bgp 65001
  neighbor 10.0.0.1                ! Spine RR
    remote-as 65001
    update-source loopback0
    address-family l2vpn evpn
      send-community extended
evpn
  vni 10100 l2
    rd auto
    route-target import auto
    route-target export auto
```

=== Arista EOS

```
vlan 100
   name WEB
interface Vxlan1
   vxlan source-interface Loopback1
   vxlan udp-port 4789
   vxlan vlan 100 vni 10100
   vxlan vrf TENANT-A vni 50001
!
vrf instance TENANT-A
ip routing vrf TENANT-A
!
router bgp 4200000101
   neighbor EVPN-OVERLAY peer group
   neighbor EVPN-OVERLAY remote-as 65000
   neighbor EVPN-OVERLAY update-source Loopback0
   neighbor EVPN-OVERLAY ebgp-multihop 3
   neighbor EVPN-OVERLAY send-community extended
   neighbor 10.0.0.1 peer group EVPN-OVERLAY
   neighbor 10.0.0.2 peer group EVPN-OVERLAY
   !
   vlan 100
      rd 10.0.0.101:10100
      route-target both 10100:10100
      redistribute learned
   !
   address-family evpn
      neighbor EVPN-OVERLAY activate
   !
   vrf TENANT-A
      rd 10.0.0.101:50001
      route-target import evpn 50001:50001
      route-target export evpn 50001:50001
      redistribute connected
```

Spine(EOS) 쪽에는 `neighbor EVPN-OVERLAY next-hop-unchanged` 를 반드시 넣는다. 위 예에서 RT를 `VNI:VNI` 로 수동 지정한 것은 Leaf마다 ASN이 다른 eBGP 설계에서 자동 RT가 어긋나는 문제를 피하기 위해서다.

=== FRRouting / SONiC

FRR에서는 리눅스 커널이 데이터 평면이다. VXLAN 인터페이스와 브리지를 커널(또는 SONiC의 `config` 명령)로 만들고, FRR은 제어 평면만 담당한다.

```
# 커널 데이터 평면 (Linux, 단일 VXLAN 디바이스 방식)
ip link add vxlan100 type vxlan id 10100 local 10.0.1.101 dstport 4789 nolearning
ip link add br100 type bridge
ip link set vxlan100 master br100
ip link set vxlan100 type bridge_slave neigh_suppress on learning off
ip link set br100 up; ip link set vxlan100 up
```

```
! FRR (eBGP 단일 세션: 언더레이 + EVPN)
router bgp 4200000101
 neighbor FABRIC peer-group
 neighbor FABRIC remote-as external
 neighbor swp51 interface peer-group FABRIC
 neighbor swp52 interface peer-group FABRIC
 address-family ipv4 unicast
  redistribute connected route-map LOOPBACKS
 exit-address-family
 address-family l2vpn evpn
  neighbor FABRIC activate
  advertise-all-vni
 exit-address-family
!
vrf TENANT-A
 vni 50001
!
router bgp 4200000101 vrf TENANT-A
 address-family l2vpn evpn
  advertise ipv4 unicast
```

```
# SONiC CLI 개념 예
admin@sonic:~$ sudo config vxlan add vtep 10.0.1.101
admin@sonic:~$ sudo config vxlan evpn_nvo add nvo vtep
admin@sonic:~$ sudo config vxlan map add vtep 100 10100
admin@sonic:~$ sudo config vrf add_vrf_vni_map Vrf01 50001
```

== 검증과 장애 분석

EVPN 문제의 대부분은 다음 순서로 좁혀진다: *언더레이 도달성 → 오버레이 BGP 세션 → 경로 수신·수입(RT) → 데이터 평면 프로그래밍 → MTU*.

#table(
  columns: (auto, 1fr),
  [명령(NX-OS / EOS 예)], [확인 내용],
  [`show nve peers` / `show vxlan vtep`], [원격 VTEP이 발견됐는지(Type-3 또는 Type-2 수신 결과)],
  [`show bgp l2vpn evpn summary`], [오버레이 세션 Established, 수신 경로 수],
  [`show bgp l2vpn evpn route-type 2`], [특정 MAC/IP의 경로, RD·RT·next-hop·라우터 MAC 확인],
  [`show l2route evpn mac all` / `show vxlan address-table`], [EVPN으로 학습된 원격 MAC이 하드웨어에 설치됐는지],
  [`show ip route vrf TENANT-A`], [Type-2 /32와 Type-5 프리픽스가 VRF에 있는지],
  [`show nve vni` / `show interface vxlan1`], [VNI–VLAN–VRF 매핑, L3VNI 상태(Up/Down)],
  [`show l2route evpn mac-ip all detail`], [MAC Mobility 순서 번호, 중복 탐지 상태],
)

```
leaf1# show bgp l2vpn evpn 10.20.1.33
Route Distinguisher: 10.0.0.102:3    (L3VNI 50001)
*>i[2]:[0]:[0]:[48]:[5254.00aa.0033]:[32]:[10.20.1.33]/272
      10.0.1.102 (VTEP)    100   0 i
      Extcommunity: RT:65001:50001 RT:65001:10200 ENCAP:8
                    Router MAC:5000.0002.0007
```

흔한 장애 패턴을 정리하면 다음과 같다.

- *같은 서브넷은 되고 다른 서브넷만 안 된다*: L3VNI 미설정, L3VNI용 VLAN/SVI 다운, VRF RT 불일치, Router MAC 미전달.
- *원격 MAC은 보이는데 통신이 안 된다*: VTEP 루프백 도달성(언더레이 광고 누락), NVE 소스 인터페이스 오류, UDP 4789 ACL 차단.
- *작은 패킷만 된다*: MTU. 앞서 본 DF ping으로 확인.
- *경로가 수신은 되는데 설치가 안 된다*: RT 불일치(특히 eBGP 자동 RT), Spine의 next-hop 변경.
- *간헐적 통신 단절*: MAC 플래핑(중복 MAC 탐지 로그), 멀티호밍 ESI·LACP 시스템 ID 불일치.

== 패킷 워크스루: 같은 서브넷, 다른 Leaf

이론을 한 번에 엮기 위해, 처음 부팅한 VM-B(10.10.1.22, Leaf2)가 같은 서브넷의 VM-A(10.10.1.11, Leaf1)에게 처음으로 통신하는 과정을 끝까지 따라가 보자. 두 Leaf 모두 VLAN 100 ↔ L2VNI 10100, ARP 억제, Ingress Replication이 설정돼 있고, VM-A는 이미 Type-2로 광고된 상태다.

+ *ARP 요청*: VM-B는 10.10.1.11의 MAC을 모르므로 ARP 브로드캐스트를 보낸다. Leaf2는 이 요청을 받으며 VM-B의 MAC·IP를 로컬 학습하고, 곧바로 Type-2(MAC-B, IP-B)를 광고한다.
+ *ARP 억제*: Leaf2의 억제 캐시에는 이미 IP-A↔MAC-A가 있다. Leaf2는 브로드캐스트를 패브릭에 홍수하지 않고 VM-B에게 대리 응답한다. 캐시에 없었다면 Type-3로 만든 VTEP 목록(VNI 10100을 가진 모든 Leaf)에 헤드엔드 복제로 보냈을 것이다.
+ *데이터 전송*: VM-B는 목적지 MAC-A로 프레임을 보낸다. Leaf2의 MAC 테이블에서 MAC-A는 "원격, VTEP 10.0.1.101, VNI 10100"이다.
+ *캡슐화*: Leaf2는 바깥 IP 출발지 10.0.1.102, 목적지 10.0.1.101, UDP 목적지 4789, 출발지는 안쪽 해시값, VNI 10100으로 감싼다. 바깥 목적지 MAC은 언더레이 다음 홉(선택된 Spine)의 MAC이다.
+ *언더레이 전달*: Spine은 VXLAN을 모른다. 바깥 IP 10.0.1.101/32 경로를 보고 Leaf1로 라우팅할 뿐이다.
+ *역캡슐화*: Leaf1은 목적지가 자기 VTEP 주소이고 UDP 4789이므로 헤더를 벗기고, VNI 10100 → VLAN 100의 브리지 도메인에서 MAC-A의 로컬 포트로 전달한다.
+ *응답*: VM-A의 응답은 반대 방향으로 같은 과정을 거친다. 이 시점에 양쪽 Leaf 모두 홍수 학습 없이 상대 MAC을 제어 평면으로 알고 있다.

다른 서브넷이었다면 3단계에서 목적지 MAC이 애니캐스트 게이트웨이 MAC이 되고, Leaf2가 VRF 라우팅 후 L3VNI 50001과 Leaf1의 Router MAC으로 캡슐화하는 대칭 IRB 경로를 탄다는 점만 다르다.

== EVPN 경로의 형식

`show` 출력에 나타나는 `[2]:[0]:[0]:[48]:[MAC]:[32]:[IP]` 같은 표기는 경로의 NLRI 필드를 순서대로 나열한 것이다. 이를 읽을 줄 알면 장애 분석 속도가 크게 빨라진다.

#table(
  columns: (auto, 1fr),
  [경로], [NLRI 구성(괄호 순서)],
  [Type-1], [RD, ESI, Ethernet Tag(ES 단위면 MAX-ET 0xFFFFFFFF), MPLS Label/VNI],
  [Type-2], [RD, ESI, Ethernet Tag, MAC 길이(48), MAC, IP 길이(0/32/128), IP, Label1(L2VNI), Label2(L3VNI)],
  [Type-3], [RD, Ethernet Tag, IP 길이, 발신 라우터 IP(VTEP) + PMSI Tunnel 속성(IR 또는 멀티캐스트 그룹)],
  [Type-4], [RD, ESI, IP 길이, 발신 라우터 IP],
  [Type-5], [RD, ESI, Ethernet Tag, IP 프리픽스 길이, 프리픽스, 게이트웨이 IP, Label(L3VNI)],
)

함께 붙는 확장 커뮤니티도 중요하다.

- *Route Target*: 수입 대상 결정.
- *Encapsulation(값 8 = VXLAN)*: 데이터 평면 캡슐화 종류(RFC 9012).
- *Router's MAC*: 대칭 IRB에서 안쪽 목적지 MAC으로 쓸 원격 Leaf의 MAC.
- *MAC Mobility*: 순서 번호와 sticky(고정 MAC) 플래그.
- *ESI Label / ES-Import RT*: 멀티호밍의 all-active/single-active 모드와 Type-4 수입 범위.
- *Default Gateway*: 해당 MAC/IP가 게이트웨이임을 표시.

Type-2에서 IP 길이가 0인 경로(MAC만)와 32인 경로(MAC+IP)가 같은 MAC에 대해 각각 존재할 수 있다. 앞의 것은 브리징용, 뒤의 것은 ARP 억제와 대칭 IRB 호스트 경로용이다. L3VNI(Label2)가 붙어 있는 Type-2 경로만 원격 VRF 라우팅 테이블에 /32로 설치된다.

== 규모와 하드웨어 제약

오버레이 설계는 결국 스위치 ASIC의 테이블 크기와 싸움이다. 데이터시트의 "최대 MAC 수"만 보지 말고 다음 항목을 함께 확인한다.

#table(
  columns: (auto, 1fr),
  [자원], [고려 사항],
  [MAC 테이블], [로컬 + 원격 MAC 합. 비대칭 IRB에서는 모든 테넌트 MAC이 모든 Leaf에 들어간다],
  [호스트 경로(/32, /128)], [대칭 IRB의 Type-2 IP 경로. VRF 수 × 호스트 수로 빠르게 증가],
  [LPM(프리픽스)], [Type-5와 외부 경로. 기본 경로만 받는 Leaf와 전체 경로를 받는 Border Leaf를 구분],
  [VTEP 피어 수], [Ingress Replication 목록과 터널 수. 수백 VTEP 이상이면 플랫폼 한계 확인],
  [VNI·VRF 수], [Leaf에 설정 가능한 L2VNI·L3VNI 상한, VLAN ID 공간(4,094)의 로컬 재사용 여부],
  [ARP/ND 억제 엔트리], [억제 캐시 크기, 하드웨어 vs 소프트웨어 처리],
  [제어 평면 CPU], [RR의 EVPN 경로 수(수십만~수백만), 대량 이동 시 BGP 처리량],
)

확장성을 위한 실무 기법은 다음과 같다.

- *Leaf별 VNI 프루닝*: 서버가 없는 Leaf에는 해당 VNI를 설정하지 않는다. Type-3가 생성되지 않아 BUM 복제 대상에서도 빠진다.
- *RT 기반 제한 분배(RT Constraint, RFC 4684)*: RR이 Leaf가 수입하지 않을 경로를 아예 보내지 않게 한다.
- *Type-5 요약*: Border에서 외부 경로를 요약하거나 기본 경로만 내린다.
- *호스트 경로 억제*: 서브넷이 한 Leaf 쌍에만 존재한다면 /32 대신 Type-5 서브넷 경로만으로 충분하다.

== 데이터센터 간 연결(DCI)과 멀티사이트

두 데이터센터에 같은 서브넷을 확장하는 요구(재해 복구, 액티브–액티브)는 흔하다. 단순히 EVPN 도메인을 하나로 합치면 한쪽 DC의 장애(MAC 플래핑, BUM 폭주)가 다른 DC로 번지고, 모든 VTEP이 서로 터널을 맺어 규모가 커진다. 그래서 다음 구조가 쓰인다.

- *EVPN Multi-Site(BGW)*: 각 DC의 Border Gateway가 DC 내부 VXLAN을 종단하고, DC 간에는 BGW끼리만 다시 VXLAN으로 연결(재발신, re-origination)한다. 장애 도메인이 DC 단위로 분리되고, 내부 VTEP 수가 DC 밖에 노출되지 않는다. Cisco NX-OS Multi-Site, 그리고 IETF의 *EVPN Interconnect(RFC 9014)* 가 이 개념이다.
- *Type-5 기반 L3 DCI*: L2 확장 없이 프리픽스만 교환한다. 장애 격리 측면에서 가장 바람직하며, "L2 확장은 꼭 필요한 VLAN만"이 원칙이다.
- *MPLS/SR 기반 DCI*: WAN이 MPLS(16장)라면 EVPN-MPLS 또는 SRv6와 연동해 DC 게이트웨이에서 캡슐화를 전환한다.

L2를 DC 간에 확장할 때는 게이트웨이 위치에 따른 트롬본(tromboning) 현상, 분할 상황에서의 이중 액티브, 스토리지 복제 지연 같은 애플리케이션 측 제약을 함께 검토해야 한다.

== 오버레이 생태계와 최신 동향

- *하이퍼바이저 VTEP과의 공존*: VMware NSX는 Geneve(RFC 8926)를 쓰며, 물리 패브릭의 EVPN과는 Edge·게이트웨이에서 연동한다. 쿠버네티스 CNI(Calico, Cilium)는 VXLAN 또는 BGP 기반 라우팅 모드를 제공하고, 최근에는 서버에서 FRR로 직접 EVPN에 참여하는 *호스트 기반 EVPN* 도 늘고 있다.
- *Geneve*: 가변 길이 TLV 옵션으로 메타데이터를 실을 수 있어 소프트웨어 오버레이에서 확산됐다. 하드웨어 스위치는 여전히 VXLAN이 주류다.
- *SRv6 기반 오버레이*: 통신사와 일부 클라우드는 EVPN over SRv6(RFC 9252)로 DC와 WAN을 하나의 캡슐화로 통일하는 방향을 시험·도입하고 있다.
- *AI 패브릭과의 관계*: GPU 백엔드 패브릭(19장)은 대부분 오버레이 없이 순수 L3로 운영해 지연과 헤더 오버헤드를 줄인다. 다만 GPU 클라우드처럼 멀티테넌트가 필요한 경우 프런트엔드는 물론 백엔드에도 VXLAN/EVPN 기반 테넌트 격리를 적용하는 사례가 늘고 있으며, NIC(DPU/SuperNIC)에서 VTEP 기능을 수행하기도 한다.
- *운영 자동화*: EVPN은 설정 항목(VLAN–VNI–VRF–RT 매핑)이 많아 손 설정의 오류가 잦다. 19장에서 본 Source of Truth 기반 생성·검증 파이프라인이 사실상 필수다.

== EVPN과 다른 오버레이 모델의 비교

표준 EVPN-VXLAN만이 데이터센터 오버레이를 만드는 방법은 아니다. 벤더 SDN 패브릭과 소프트웨어 오버레이도 같은 문제를 다른 방식으로 푼다.

#table(
  columns: (auto, 1fr, 1fr),
  [모델], [제어 평면], [특징과 선택 기준],
  [BGP EVPN-VXLAN(표준)], [BGP L2VPN EVPN], [멀티벤더, 투명한 표준 동작, 자동화 도구 풍부. 설계·운영 역량이 조직에 있어야 함],
  [Cisco ACI], [APIC 컨트롤러 + 내부 COOP/MP-BGP], [정책(EPG·Contract) 중심, 화이트리스트 기반 세분화. 벤더 종속, 학습 곡선],
  [VMware NSX], [NSX Manager/Controller, Geneve], [하이퍼바이저 단 분산 방화벽·라우팅. 물리 패브릭은 단순 L3로 충분, 베어메탈 연동은 Edge 필요],
  [Juniper Apstra 등 인텐트 기반], [표준 EVPN을 인텐트 모델로 생성·검증], [멀티벤더 EVPN을 컨트롤러가 관리. 표준성과 자동화의 절충],
  [클라우드 VPC], [사업자 자체 매핑 서비스(예: AWS Nitro, Azure VFP)], [하이퍼스케일러 내부 구현, 사용자는 추상화된 VPC만 봄],
)

공통점은 모두 "언더레이는 단순한 L3 Clos, 지능은 가장자리(Leaf 또는 호스트)"라는 원칙을 따른다는 것이다. 차이는 매핑 정보를 누가 어떻게 배포하느냐(BGP, 컨트롤러, 매핑 DB)뿐이다. 따라서 이 장의 개념, 즉 VTEP, VNI, 분산 게이트웨이, BUM 처리, 멀티호밍은 어느 플랫폼을 쓰든 그대로 통한다.

== 오버레이 보안

#security("VXLAN은 인증도 암호화도 없다")[
  VXLAN 헤더에는 인증 필드가 없다. UDP 4789로 VTEP 주소에 도달할 수 있는 누구든 임의 VNI에 프레임을 주입할 수 있다. 실제로 인터넷에 노출된 VXLAN 엔드포인트를 이용한 VNI 주입·내부망 침투 가능성이 보안 연구(예: 2020년대 다수 발표)에서 반복 지적됐다. 방어는 다음과 같다.

  - *VTEP 주소 공간 격리*: VTEP 루프백 대역은 패브릭 언더레이 안에서만 라우팅하고, Border Leaf·방화벽에서 외부로 광고하지 않는다. 경계에서 UDP 4789(및 8472)의 유입을 차단한다.
  - *VTEP 출발지 검증*: EVPN 환경에서 VTEP은 BGP로 알게 된 원격 VTEP으로부터 온 VXLAN 패킷만 수락하도록 설정한다(플랫폼별 "VTEP peer 필터"·uRPF·ACL). Flood-and-learn 정적 피어도 목록으로 제한한다.
  - *제어 평면 보호*: 오버레이 BGP 세션 인증(TCP-AO/MD5), RR에서 Leaf별 수신 경로 필터와 maximum-prefix, Type-5 재분배 시 route-map으로 허용 프리픽스만. 잘못된 Type-5 기본 경로 하나가 테넌트 전체 트래픽을 끌어갈 수 있다.
  - *테넌트 격리*: VRF/L3VNI 간 RT import를 최소화하고, VRF 간 통신(route leaking)은 방화벽을 통과하도록 설계한다. RT 오설정은 곧 테넌트 간 정보 유출이다.
  - *L2 위협 완화*: 중복 MAC/IP 탐지 활성화, ARP 억제로 ARP 스푸핑 영향 축소, 서버 포트에 포트 보안·DHCP 스누핑·Dynamic ARP Inspection·IPv6 RA Guard 적용. EVPN은 호스트를 *믿고* 광고하므로 입구에서 위조를 막아야 한다.
  - *암호화*: DC 간 또는 신뢰할 수 없는 구간을 지나는 오버레이는 MACsec(링크 단위, 802.1AE), IPsec, 또는 플랫폼의 VXLAN 암호화 기능(예: 일부 벤더의 VXLAN-over-IPsec, Cisco CloudSec)으로 보호한다.
  - *가시성*: 오버레이 트래픽은 기존 IDS가 VNI 안쪽을 보지 못할 수 있다. 미러링·텔레메트리에서 VXLAN 디캡슐레이션을 지원하는 수집 장비를 사용하고, VNI별 플로 로그를 남긴다.
]

== 설계 체크리스트

EVPN-VXLAN 패브릭을 설계하거나 인수할 때 다음 항목을 문서로 확정해 두면 운영 중 대부분의 혼란을 예방할 수 있다.

#table(
  columns: (auto, 1fr),
  [영역], [확정할 내용],
  [번호 체계], [VLAN ↔ L2VNI 규칙(예: 10000 + VLAN), VRF ↔ L3VNI(예: 50000 + 테넌트 번호), L3VNI용 트랜짓 VLAN 범위],
  [RD/RT], [자동 또는 수동 규칙, eBGP 설계 시 ASN 독립 RT, 테넌트 간 공유 RT(공용 서비스 VRF) 목록],
  [주소], [Router ID 루프백, VTEP 루프백(멀티호밍 쌍이면 애니캐스트 VTEP 여부), 애니캐스트 게이트웨이 MAC],
  [BGP], [오버레이 세션 형태(iBGP+RR / eBGP multihop / 단일 세션), 인증 키, maximum-prefix, RT Constraint],
  [BUM], [Ingress Replication 또는 멀티캐스트 그룹 할당, ARP/ND 억제, unknown unicast 정책],
  [MTU], [언더레이 9,216, 서버 MTU, DCI 구간 MTU와 MSS 정책],
  [이중화], [MLAG 또는 ESI, ESI·LACP 시스템 ID 규칙, DF 선출 알고리즘(modulo / preference)],
  [외부 연결], [Border Leaf VRF별 피어링, Type-5 재분배 필터, 기본 경로 주입 위치],
  [보안], [VTEP 대역 경계 차단, 서버 포트 L2 보안, VRF 간 방화벽 경유 정책, 구간 암호화],
  [운영], [Source of Truth, 생성·검증 파이프라인, 변경 후 자동 상태 검증 항목],
)

특히 번호 체계는 한 번 정하면 바꾸기 어렵다. VNI 번호에서 VLAN과 테넌트를 바로 읽을 수 있게 만들면, 장애 상황에서 `show` 출력만으로 어느 서비스가 영향을 받는지 즉시 판단할 수 있다. 반대로 Leaf마다 VLAN ID를 다르게 쓰는 로컬 VLAN 재사용은 VLAN 4,094개 한계를 넘는 대규모 멀티테넌트에서만 신중히 도입한다.

== 국내 적용 사례

#practice("금융권 망분리와 공공·클라우드의 EVPN 참조 모델")[
  국내 금융기관은 전자금융감독규정에 따른 망분리(업무망·인터넷망 분리)를 지켜야 하며, 2024년 이후 금융위원회의 망분리 규제 합리화 로드맵으로 SaaS·생성형 AI 활용 등이 단계적으로 허용되고 있다. 공개 세미나·벤더 사례 발표를 일반화한 *참조 모델* 은 다음과 같다(특정 기관의 실제 구성이 아니다).

  - *물리 분리가 필요한 영역*: 인터넷망과 업무망은 별도 패브릭(또는 최소한 별도 Spine·Leaf)으로 구성하고, 망 간 연동은 망연계 솔루션과 방화벽을 거친다. 같은 장비에서 VRF로만 나누는 방식은 감독 기준과 내부 보안 정책에 따라 허용 여부를 반드시 확인한다.
  - *업무망 내부 세분화*: 계정계·정보계·채널계·개발/테스트를 VRF(L3VNI)로 분리하고, VRF 간 트래픽은 Border Leaf의 서비스 방화벽을 통과시킨다. 서브넷별 L2VNI, 분산 애니캐스트 게이트웨이, 대칭 IRB.
  - *이중화 센터*: 주 센터–재해복구 센터 간에는 Type-5 중심 L3 DCI를 원칙으로 하고, L2 확장은 클러스터 하트비트 등 꼭 필요한 VNI만 Multi-Site BGW를 통해 허용한다. 구간 암호화(MACsec 등)를 적용한다.
  - *공공·클라우드*: 공공기관 클라우드 전환과 CSAP 인증 클라우드에서는 테넌트(기관)별 VRF와 VNI를 할당하고, 자동화 포털이 VNI·RT를 발급한다. 국내 클라우드 사업자들은 하드웨어 VTEP(Leaf)과 하이퍼바이저 오버레이를 Border에서 연동하는 하이브리드 구조를 공개 발표 자료에서 소개해 왔다.
  - *운영 포인트*: 망 구성 변경이 감사 대상이므로 VNI·VRF·RT 할당표를 Source of Truth로 관리하고 변경 이력을 남긴다. 분기별로 VRF 간 도달성(허용되지 않은 경로가 없는지)을 자동 검증하면 감사 대응과 보안을 동시에 충족한다.
]

== 경로 타입 워크스루: 1부터 5까지

경로 타입 표만으로는 각 경로가 *언제, 누구에 의해, 왜* 생기는지 감이 오지 않는다. 다음 랩 토폴로지를 기준으로 Leaf가 부팅해서 테넌트 트래픽이 흐르기까지 생겨나는 EVPN 경로를 순서대로 따라가 보자. 출력은 FRR 형식이며 주소·번호는 예시다.

- Leaf1(VTEP 10.0.1.101), Leaf2(10.0.1.102)는 서버 S1에 LACP 번들로 멀티호밍(ESI `00:11:11:11:11:11:11:11:11:11`).
- Leaf3(10.0.1.103)에는 VM-C가 단일 연결.
- L2VNI 10100(VLAN 100), L3VNI 50001(VRF TENANT-A), Border Leaf4가 외부 경로를 VRF로 받는다.

#fig("/figures/p03/ch20-route-types.svg", [Leaf 부팅부터 테넌트 통신까지 EVPN 경로가 생성되는 순서. 멀티호밍(Type-4·1), BUM 목록(Type-3), 호스트(Type-2), 외부 프리픽스(Type-5)], width: 95%)

=== 1단계: Type-4 — 같은 세그먼트를 가진 동료 찾기

Leaf1·Leaf2에 ESI가 설정되면 각자 Type-4(Ethernet Segment) 경로를 광고한다. 이 경로는 *ES-Import RT*(ESI에서 자동 도출) 만 달고 다니므로, 같은 ESI를 가진 Leaf만 수입한다. 두 Leaf는 서로의 Type-4를 보고 "이 세그먼트에 나 말고 Leaf2(또는 Leaf1)도 있다"를 알게 되며, 기본 DF 선출 알고리즘(RFC 7432의 modulo 방식: VLAN 번호 mod Leaf 수, 주소 순 정렬)으로 VLAN별 BUM 전달 담당(DF)을 정한다.

```
leaf1# show bgp l2vpn evpn route type es
   Network          Next Hop            Metric LocPrf Weight Path
Route Distinguisher: 10.0.0.101:2
*> [4]:[00:11:11:11:11:11:11:11:11:11]:[32]:[10.0.1.101]
                    10.0.1.101                     32768 i
                    ET:8 ES-Import-RT:11:11:11:11:11:11
Route Distinguisher: 10.0.0.102:2
*> [4]:[00:11:11:11:11:11:11:11:11:11]:[32]:[10.0.1.102]
                    10.0.1.102                         0 65000 4200000102 i
                    ET:8 ES-Import-RT:11:11:11:11:11:11

leaf1# show evpn es detail
ESI: 00:11:11:11:11:11:11:11:11:11
 Type: Local,Remote
 Interface: bond1
 State: up
 Ready for BGP: yes
 VNI Count: 1
 DF status: df
 DF preference: 32767
 Nexthops: 10.0.1.102
```

FRR은 기본 modulo 대신 RFC 8584의 *DF preference* 방식을 쓰므로 출력에 preference 값이 보인다. 두 Leaf가 서로 다른 DF 알고리즘을 쓰면 둘 다 DF가 되거나 아무도 DF가 아니게 되어 BUM 중복·유실이 발생한다. 혼합 벤더 멀티호밍에서 가장 먼저 맞춰야 할 항목이다.

=== 2단계: Type-1 — 세그먼트 단위 도달성과 별칭

이어서 각 Leaf는 Type-1(EAD) 경로를 두 종류로 광고한다.

- *EAD per ES*: Ethernet Tag 값이 MAX-ET(0xFFFFFFFF). "나는 이 ESI에 붙어 있다"를 세그먼트 단위로 알린다. ESI Label 확장 커뮤니티에 all-active/single-active 모드가 실린다. 링크가 끊기면 이 경로 하나를 철회해 *그 ESI 뒤의 모든 MAC* 을 한꺼번에 무효화(mass withdraw)한다.
- *EAD per EVI*: VNI별로 광고하며, 원격 Leaf가 *별칭(aliasing)* 을 하게 한다. S1의 MAC을 Leaf1만 학습해 Type-2로 광고했더라도, Leaf3는 같은 ESI에 대한 Leaf2의 EAD per EVI를 보고 Leaf1·Leaf2 양쪽으로 ECMP를 건다.

```
leaf3# show bgp l2vpn evpn route type ead
Route Distinguisher: 10.0.0.101:3
*> [1]:[0]:[00:11:11:11:11:11:11:11:11:11]:[128]:[0.0.0.0]:[0]
                    10.0.1.101                         0 65000 4200000101 i
                    RT:65001:10100 ET:8
Route Distinguisher: 10.0.0.101:2
*> [1]:[4294967295]:[00:11:11:11:11:11:11:11:11:11]:[128]:[0.0.0.0]:[0]
                    10.0.1.101                         0 65000 4200000101 i
                    RT:65001:10100 ET:8 ESI-label-Rt:AA
```

`[4294967295]` 가 MAX-ET, `ESI-label-Rt:AA` 가 all-active 모드다. Type-1을 놓치면 멀티호밍이 "동작은 하지만" 한쪽 Leaf로만 트래픽이 몰리고, 링크 장애 시 MAC 하나하나가 철회될 때까지 수 초간 블랙홀이 생긴다.

=== 3단계: Type-3 — BUM을 받을 VTEP 목록

VNI 10100이 활성화되는 순간 Leaf1·2·3은 각각 Type-3(IMET) 경로를 광고한다. PMSI Tunnel 속성의 터널 타입이 *Ingress Replication(6)* 이면 "이 VNI의 BUM을 내 VTEP 주소로 유니캐스트 복제해 보내라"는 뜻이다. 각 Leaf는 수신한 Type-3를 모아 VNI별 *헤드엔드 복제 목록(flood list)* 을 만든다.

```
leaf1# show bgp l2vpn evpn route type multicast
Route Distinguisher: 10.0.0.103:3
*> [3]:[0]:[32]:[10.0.1.103]
                    10.0.1.103                         0 65000 4200000103 i
                    RT:65001:10100 ET:8

leaf1# show evpn vni 10100 detail
VNI: 10100
 Type: L2
 Tenant VRF: TENANT-A
 VxLAN interface: vxlan100
 Local VTEP IP: 10.0.1.101
 Remote VTEPs for this VNI:
  10.0.1.102 flood: HER
  10.0.1.103 flood: HER
 Number of MACs (local and remote) known for this VNI: 3
 Number of ARPs (IPv4 and IPv6, local and remote) known for this VNI: 3
```

Type-3는 VTEP 발견의 사실상 유일한 수단이다. 어떤 Leaf가 `show nve peers` 에 나타나지 않는다면 대개 그 Leaf의 Type-3가 RT 불일치로 수입되지 않은 것이다. Leaf3가 VNI를 삭제하면 Type-3를 철회하고, 다른 Leaf들은 복제 목록에서 10.0.1.103을 뺀다.

=== 4단계: Type-2 — 호스트가 말을 걸면

VM-C가 GARP나 첫 패킷을 보내면 Leaf3는 로컬 학습 후 Type-2를 *두 개* 광고한다. MAC만 있는 경로(브리징용)와 MAC+IP 경로(ARP 억제·대칭 IRB용)다.

```
leaf1# show bgp l2vpn evpn route type macip
Route Distinguisher: 10.0.0.103:3
*> [2]:[0]:[48]:[52:54:00:cc:00:03]
                    10.0.1.103                         0 65000 4200000103 i
                    RT:65001:10100 ET:8
*> [2]:[0]:[48]:[52:54:00:cc:00:03]:[32]:[10.10.1.33]
                    10.0.1.103                         0 65000 4200000103 i
                    RT:65001:10100 RT:65001:50001 ET:8
                    Rmac:50:00:00:03:00:07
Route Distinguisher: 10.0.0.101:3
*> [2]:[00:11:11:11:11:11:11:11:11:11]:[48]:[52:54:00:aa:00:01]
                    10.0.1.101                     32768 i
                    ESI:00:11:11:11:11:11:11:11:11:11 RT:65001:10100 ET:8
```

세 번째 경로처럼 멀티호밍 서버 S1의 MAC은 ESI 필드에 0이 아닌 값이 들어간다. 원격 Leaf는 이 MAC의 next-hop을 *개별 VTEP이 아니라 ESI* 로 해석하고, 2단계의 Type-1로 만든 VTEP 집합(Leaf1, Leaf2)에 ECMP를 건다. `RT:65001:50001` 과 `Rmac` 이 붙은 MAC+IP 경로만 VRF TENANT-A에 /32 호스트 경로로 설치된다.

```
leaf1# show ip route vrf TENANT-A 10.10.1.33
B>* 10.10.1.33/32 [20/0] via 10.0.1.103, vlan4001 onlink, weight 1, 00:03:12
```

=== 5단계: Type-5 — 외부와 서브넷

마지막으로 Border Leaf4가 방화벽에서 받은 기본 경로(0.0.0.0/0)와 사내 망 프리픽스를 VRF TENANT-A에 재분배하면, 이를 Type-5로 광고한다. 또한 서버가 없는 Leaf에서도 서브넷 단위 도달성을 주기 위해 각 Leaf가 자신의 SVI 서브넷을 Type-5로 광고하도록 설정할 수 있다(호스트 경로를 줄이는 효과).

```
! Border Leaf4 (FRR)
router bgp 4200000104 vrf TENANT-A
 address-family ipv4 unicast
  redistribute static
 exit-address-family
 address-family l2vpn evpn
  advertise ipv4 unicast route-map RM-EXPORT-T5
 exit-address-family

leaf1# show bgp l2vpn evpn route type prefix
Route Distinguisher: 10.0.0.104:5
*> [5]:[0]:[0]:[0.0.0.0]
                    10.0.1.104                         0 65000 4200000104 i
                    RT:65001:50001 ET:8 Rmac:50:00:00:04:00:07
*> [5]:[0]:[16]:[172.16.0.0]
                    10.0.1.104                         0 65000 4200000104 i
                    RT:65001:50001 ET:8 Rmac:50:00:00:04:00:07
```

Type-5에는 L2VNI RT가 없고 L3VNI RT(50001)만 붙는다. 이 경로는 브리징과 무관하고 VRF 라우팅에만 쓰이기 때문이다. 흔한 실수는 Border Leaf에서 `advertise ipv4 unicast` 를 route-map 없이 켜, 수입한 Type-2 호스트 경로나 연결 경로 전체를 Type-5로 다시 광고하는 것이다. 이렇게 되면 같은 호스트가 /32 Type-2와 /32 Type-5로 이중 광고되고, 다른 사이트로 넘어가면 루프·플래핑의 씨앗이 된다.

=== 정리: 경로 타입별 생애 주기

#table(
  columns: (auto, auto, auto, 1fr),
  [타입], [생성 시점], [철회 시점], [놓쳤을 때 증상],
  [4], [ESI 설정·링크 업], [ESI 제거·링크 다운], [DF 이중 선출 → BUM 중복, 또는 DF 없음 → BUM 유실],
  [1], [ESI 링크 업(ES·EVI별)], [링크 다운 즉시], [별칭 실패(한쪽 쏠림), 장애 시 느린 수렴],
  [3], [VNI 활성화], [VNI 삭제], [VTEP 미발견, ARP·브로드캐스트 유실],
  [2], [호스트 학습], [MAC 에이징·이동], [원격 MAC 미설치, 플러딩으로 통신은 되지만 비효율],
  [5], [VRF 재분배·SVI 서브넷], [원천 경로 철회], [외부·타 서브넷 불통, 이중 광고 시 루프],
)


== 요약

- L3 Clos 위에서도 VM 이동성·멀티테넌시를 위해 L2 확장이 필요하며, VXLAN(RFC 7348)은 L2 프레임을 UDP 4789로 캡슐화해 24비트 VNI로 1,600만 개 세그먼트를 제공한다.
- 바깥 헤더 50바이트만큼 언더레이 MTU를 키워야 하며, UDP 출발지 포트 해시가 ECMP 엔트로피를 만든다.
- BGP EVPN(RFC 7432/8365)은 MAC/IP를 BGP 경로로 광고해 홍수 학습을 없앴다. 핵심 경로는 Type-2(MAC/IP), Type-3(BUM), Type-5(프리픽스), 멀티호밍용 Type-1/4다.
- 분산 애니캐스트 게이트웨이와 대칭 IRB(L3VNI)가 확장성 있는 오버레이 라우팅의 표준이다.
- BUM은 Ingress Replication 또는 멀티캐스트로 처리하고, ARP 억제로 최소화한다. MAC Mobility 순서 번호와 중복 탐지가 이동과 충돌을 관리한다.
- EVPN 멀티호밍(ESI)은 피어 링크 없는 표준 이중화로, aliasing과 mass withdraw로 빠른 수렴을 제공한다.
- VXLAN은 인증이 없으므로 VTEP 공간 격리, 출발지 검증, 제어 평면 필터, 테넌트 RT 관리, 입구 L2 보안, 구간 암호화가 필수다.

#exercises(
  [VLAN 대비 VXLAN의 장점을 식별자 크기, 전송 기반, 장애 도메인 관점에서 설명하라.],
  [서버 MTU가 9,000일 때 IPv4 언더레이와 IPv6 언더레이에서 필요한 최소 MTU를 각각 계산하라. MTU 부족의 전형적인 증상은 무엇인가?],
  [VXLAN에서 UDP 출발지 포트를 안쪽 프레임 해시로 채우는 이유를 19장의 ECMP와 연결해 설명하라.],
  [Flood-and-learn 방식의 문제점 세 가지를 들고, BGP EVPN이 이를 어떻게 해결하는지 서술하라.],
  [EVPN Type-2, Type-3, Type-5 경로가 각각 언제 생성되고 무엇에 쓰이는지 표로 정리하라.],
  [eBGP 언더레이에서 Leaf마다 ASN이 다를 때 자동 RT가 문제가 되는 이유와 해결 방법 두 가지를 제시하라.],
  [비대칭 IRB와 대칭 IRB의 차이를 사용 VNI와 Leaf 설정 요구사항 중심으로 비교하고, 대칭 IRB에서 Router MAC 확장 커뮤니티의 역할을 설명하라.],
  [eBGP 오버레이에서 Spine에 next-hop-unchanged를 설정하지 않으면 어떤 일이 일어나는가?],
  [EVPN 멀티호밍에서 DF 선출, split horizon, aliasing, mass withdraw의 역할을 각각 설명하라.],
  [인터넷에서 VTEP 주소로 UDP 4789 패킷이 도달 가능할 때의 위험과, 이를 막기 위한 방어 조치를 네 가지 이상 제시하라.],
)
