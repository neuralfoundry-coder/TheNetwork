#import "/style/theme.typ": *

= 데이터센터 패브릭: Clos와 Spine-Leaf

#intro[
  - 3계층(Core–Aggregation–Access) 구조가 데이터센터에서 한계에 부딪힌 이유와 동서(East-West) 트래픽의 부상
  - 1953년 전화 교환망 이론인 Clos 네트워크가 어떻게 Leaf–Spine 패브릭으로 부활했는지
  - 오버서브스크립션, 포트 수 계산, 3-stage와 5-stage, Pod와 Super-Spine 설계
  - 언더레이 라우팅: eBGP(RFC 7938), IS-IS/OSPF, BGP Unnumbered, ECMP 해싱과 그 함정
  - AI/ML 학습 패브릭: Rail-optimized 토폴로지, RoCEv2, 무손실 이더넷, Ultra Ethernet(UEC 1.0), 800G
  - 장애 도메인, 운영 자동화, 그리고 패브릭을 지키는 보안 설계
]

== 왜 데이터센터는 구조를 바꿨나

2000년대 기업 데이터센터의 표준은 시스코가 정리한 *3계층 모델* 이었다. 서버가 붙는 Access, 여러 Access를 모으는 Aggregation(Distribution), 그 위의 Core. Access와 Aggregation 사이는 L2로 연결하고 STP(Spanning Tree Protocol)로 루프를 막았으며, 게이트웨이는 Aggregation 쌍이 HSRP/VRRP로 제공했다. 이 구조는 트래픽이 대부분 "클라이언트 → 서버", 즉 데이터센터 밖에서 들어와 서버에 닿고 다시 나가는 *남북(North-South)* 방향일 때 잘 작동한다.

문제는 애플리케이션이 바뀐 것이다. 웹 서버 하나가 응답을 만들기 위해 수십 개의 마이크로서비스, 캐시, DB, 검색 클러스터를 호출한다. 하둡·스파크 같은 분산 처리, 분산 스토리지(Ceph, HDFS), VM 라이브 마이그레이션, 그리고 최근의 GPU 분산 학습은 모두 서버와 서버가 대화하는 *동서(East-West)* 트래픽이다. 하이퍼스케일러들은 2010년대 중반 이미 데이터센터 내부 트래픽이 외부 트래픽의 수 배에서 수십 배에 달한다고 공개했다.

3계층 구조에서 동서 트래픽은 다음 문제를 일으킨다.

- *STP가 절반의 링크를 막는다*: 루프 방지를 위해 이중화 링크 중 하나는 Blocking 상태다. 비싼 업링크의 50%가 놀고 있다.
- *경로 길이가 일정하지 않다*: 같은 Access 아래 서버끼리는 1홉, 다른 Aggregation 블록 사이는 Core까지 올라갔다 내려온다. 지연과 대역폭이 위치에 따라 달라진다.
- *확장이 수직적이다*: 대역폭이 부족하면 Aggregation·Core 장비를 더 큰 섀시로 교체해야 한다(scale-up). 섀시 한 쌍이 장애 도메인 전체를 짊어진다.
- *L2 장애 도메인이 넓다*: 브로드캐스트 스톰, MAC 플래핑, STP 재수렴(수 초~수십 초)이 데이터센터 전체로 번진다.

해답은 "더 큰 장비"가 아니라 "더 많은 작은 장비를 규칙적으로 엮는 것", 즉 *scale-out* 이었다. 그 수학적 토대가 Clos 네트워크다.

== Clos 네트워크의 원리

=== 1953년의 전화 교환기

벨 연구소의 Charles Clos는 1953년 논문 「A Study of Non-Blocking Switching Networks」에서 큰 크로스바 스위치 하나 대신 작은 크로스바 여러 개를 3단(stage)으로 엮어도 *논블로킹(non-blocking)* 교환이 가능함을 증명했다. 입력단 스위치가 n개의 입력과 m개의 출력을 가질 때, 중간단 스위치 수 m이 `m ≥ 2n − 1` 이면 *엄격한 의미의 논블로킹(strict-sense non-blocking)*, `m ≥ n` 이면 기존 연결을 재배치하면 언제나 새 연결을 수용할 수 있는 *재배치 가능 논블로킹(rearrangeably non-blocking)* 이 된다.

패킷 네트워크는 회선을 "예약"하지 않고, 플로를 여러 경로에 해시로 흩뿌린다. 따라서 오늘날 데이터센터에서 말하는 "논블로킹"은 엄밀한 Clos 조건이 아니라 *각 단의 하향 대역폭 합과 상향 대역폭 합이 같다(1:1)* 는 뜻으로 쓰인다. 2008년 UCSD의 Al-Fares 등이 발표한 논문 「A Scalable, Commodity Data Center Network Architecture」는 범용 스위치로 *Fat-tree* (k-ary fat-tree, k포트 스위치로 `k³/4` 대의 호스트 수용)를 구성하는 방법을 제시해 이 흐름을 학계에서 촉발했다.

=== 접어 놓은 Clos = Leaf–Spine

전화 교환기의 Clos는 입력단과 출력단이 별개다. 데이터센터에서는 모든 스위치 포트가 양방향이므로 입력단과 출력단을 "접어서(folded)" 하나로 합친다. 이것이 *Folded Clos*, 우리가 부르는 *Leaf–Spine* 이다.

#fig("/figures/p03/ch19-3stage-clos.svg", [3-stage Clos(Leaf–Spine). 모든 Leaf가 모든 Spine에 연결되고, 서버 간 경로는 항상 Leaf–Spine–Leaf 3홉이다.], width: 95%)

Leaf–Spine의 규칙은 단 두 줄이다.

+ 모든 Leaf는 모든 Spine에 연결한다. Leaf끼리, Spine끼리는 연결하지 않는다.
+ 서버, 방화벽, 로드밸런서, WAN 라우터 등 *모든 엔드포인트는 Leaf에만* 붙는다. 외부 연결 전용 Leaf를 *Border Leaf* (또는 Service/Edge Leaf)라 한다.

이 규칙에서 다음 성질이 자동으로 따라 나온다.

- *일정한 홉 수*: 서로 다른 Leaf의 두 서버 사이 경로는 항상 Leaf → Spine → Leaf. 지연이 예측 가능하다.
- *Spine 수 = 등가 경로 수*: Spine이 4대면 Leaf 간 등가 경로(ECMP)가 4개다. Spine 한 대가 죽으면 용량의 1/4만 줄어든다(graceful degradation).
- *수평 확장*: 대역폭이 부족하면 Spine을 추가하고, 포트가 부족하면 Leaf를 추가한다. 상한은 Spine의 포트 수다.
- *STP 불필요*: Leaf–Spine 사이는 L3 라우팅 링크다. 모든 링크가 동시에 포워딩한다.

#table(
  columns: (auto, 1fr, 1fr),
  [항목], [3계층(Core–Agg–Access)], [Leaf–Spine(Clos)],
  [주 트래픽 가정], [남북(North-South)], [동서(East-West)],
  [루프 방지], [STP, 링크 절반 Blocking], [L3 라우팅 + ECMP, 전 링크 활성],
  [확장 방식], [Scale-up(큰 섀시 교체)], [Scale-out(박스 추가)],
  [서버 간 홉 수], [위치에 따라 1\~5홉], [항상 3홉(3-stage)],
  [장애 영향], [Agg/Core 한 쌍이 블록 전체], [Spine 1대 = 용량의 1/N],
  [장비 형태], [모듈형 섀시], [1RU/2RU 고정형 박스 중심],
  [L2 확장], [VLAN을 Agg까지 트렁크], [VXLAN 오버레이(20장)],
)

== 패브릭 용량 설계

=== 오버서브스크립션

Leaf 한 대의 *오버서브스크립션 비율* 은 서버 쪽(하향) 대역폭 합을 Spine 쪽(상향) 대역폭 합으로 나눈 값이다. 예를 들어 48×25GbE 다운링크 + 8×100GbE 업링크인 Leaf는 1,200G : 800G = *1.5:1* 이다. 48×25G + 6×100G라면 2:1이다.

어느 정도가 적절한가? 일반 기업 가상화·웹 서비스는 3:1까지도 무난하다. 서버들이 동시에 회선 속도로 송신하는 일이 드물기 때문이다. 반면 분산 스토리지, 빅데이터 셔플, 특히 GPU 집합 통신(All-Reduce)은 모든 노드가 동시에 최대 속도로 통신하므로 *1:1 논블로킹* 이 기본이다. AI 백엔드 패브릭에서 오버서브스크립션은 곧 GPU 유휴 시간이고, GPU 한 장의 시간당 비용을 생각하면 스위치를 아끼는 것은 손해다.

=== 포트 수로 규모 계산하기

3-stage 패브릭의 최대 규모는 Spine 포트 수가 결정한다. Spine 포트 하나에 Leaf 하나가 붙으므로 *최대 Leaf 수 = Spine 포트 수* 다. 계산해 보자.

#table(
  columns: (auto, auto, auto, 1fr),
  [구성], [Leaf 사양], [Spine 사양], [최대 규모(1:1 기준)],
  [중소형], [48×25G + 8×100G], [32×100G, 8대], [Leaf 32대 × 48 = 서버 1,536대(1.5:1)],
  [대형 기업], [48×100G + 8×400G], [64×400G, 8대], [Leaf 64대, 서버 3,072포트],
  [AI 백엔드], [32×400G 다운 + 32×400G 업 (51.2T)], [64×800G (51.2T)], [Leaf 업링크를 800G로 묶으면 Leaf 64대 × 32 = GPU 2,048장],
  [초대형 AI], [64×800G 칩 기반], [102.4T(64×1.6T 또는 128×800G)], [5-stage 또는 멀티 플레인으로 수만 GPU],
)

여기서 중요한 것은 *스위치 ASIC 세대* 다. 2022년 이후 출시된 51.2Tbps 칩(Broadcom Tomahawk 5, NVIDIA Spectrum-4, Cisco Silicon One G200 등)은 단일 칩으로 64×800G를 제공한다. 2025년에는 102.4Tbps급(Broadcom Tomahawk 6, 1.6T 포트 64개 또는 800G 128개)이 발표되어 2026년 현재 대형 AI 클러스터에 도입되고 있다. 칩 용량이 두 배가 되면 같은 단수로 수용 가능한 엔드포인트가 크게 늘어나므로, 대부분의 신규 구축은 "가능하면 2-tier(3-stage)로, 안 되면 3-tier(5-stage)로"를 원칙으로 한다.

#note("Radix와 Breakout")[
  스위치의 포트 수를 *radix* 라 한다. 800G 포트 하나를 브레이크아웃 케이블로 2×400G 또는 8×100G로 쪼개면 radix가 늘어 더 많은 Leaf를 수용할 수 있다. 대역폭 총량은 같지만, 단수를 줄여 지연·비용·광모듈 수를 아끼는 핵심 기법이다. 대신 케이블링 복잡도와 광모듈 종류가 늘어난다.
]

=== 5-stage Clos와 Super-Spine

Spine 포트 수를 넘어서는 규모가 필요하면 Leaf–Spine 블록 하나를 *Pod* 로 정의하고, Pod들의 Spine을 다시 *Super-Spine* 으로 연결해 5-stage Clos를 만든다. 페이스북(현 Meta)이 2014년 공개한 *F16 이전 세대 Data Center Fabric* 이 대표적이다. 랙 스위치(RSW)–패브릭 스위치(FSW)–스파인 스위치(SSW)로 이루어지고, Pod 내 FSW k번은 Spine 평면(plane) k에만 연결된다.

#fig("/figures/p03/ch19-5stage.svg", [5-stage Clos. Pod 내부는 3-stage, Pod 간 연결은 Super-Spine 평면이 담당한다.], width: 95%)

평면(plane) 구조의 장점은 Super-Spine을 평면별로 독립 운용할 수 있다는 것이다. 평면 하나를 유지보수로 빼도 용량의 1/(평면 수)만 줄어든다. 단점은 Pod 간 홉이 5홉으로 늘고, 광모듈·케이블 수가 급증한다는 점이다. 그래서 설계자는 Pod 내부 트래픽 비율을 높이는 방향(같은 서비스의 서버를 같은 Pod에 배치)으로 워크로드를 배치하고, Pod–Super-Spine 구간에 약간의 오버서브스크립션(예: 2:1)을 허용하기도 한다.

== 언더레이 라우팅

패브릭의 *언더레이(underlay)* 는 Leaf와 Spine의 루프백 주소(VTEP 주소 포함)를 서로 도달 가능하게 만드는 IP 라우팅이다. 오버레이(VXLAN/EVPN)는 20장에서 다룬다. 언더레이 선택지는 크게 세 가지다.

#table(
  columns: (auto, 1fr, 1fr),
  [프로토콜], [장점], [고려 사항],
  [eBGP (RFC 7938)], [단일 프로토콜로 언더레이·오버레이 통일, 정책 제어가 강력, 장애 도메인이 홉 단위로 분리, 하이퍼스케일 검증], [ASN 계획 필요, 기본 타이머가 느려 BFD·튜닝 필수, AS-path 기반 루프 방지 이해 필요],
  [OSPF], [익숙함, 설정 간단, 빠른 수렴], [대규모에서 LSA 홍수, 에어리어 설계, 정책 제어 약함],
  [IS-IS], [TLV 확장성, IPv4/IPv6 단일 인스턴스, SR과 결합 용이], [운영 인력 친숙도, 일부 플랫폼 지원 편차],
)

=== eBGP 언더레이 — RFC 7938

2016년 발표된 RFC 7938 「Use of BGP for Routing in Large-Scale Data Centers」는 마이크로소프트 등의 경험을 정리한 문서로, *데이터센터 안에서도 BGP만 쓰자* 고 제안한다. 근거는 BGP가 링크 상태 홍수를 하지 않아 대규모에서 안정적이고, 정책 도구가 풍부하며, 구현이 성숙했다는 점이다.

권장 ASN 배치는 다음과 같다.

- *Spine*: 같은 계층의 Spine은 모두 *같은 ASN* (예: 65000). Spine끼리는 연결이 없으므로, Leaf에서 받은 경로가 다른 Spine을 거쳐 되돌아오는 것을 AS-path 루프 방지가 자연스럽게 막는다(Leaf A → Spine 1 → Leaf B → Spine 2 경로는 65000이 이미 path에 있어 거부).
- *Leaf*: Leaf마다 *고유 ASN*. 4바이트 사설 ASN 범위(4200000000\~4294967294)를 쓰면 수천 대도 여유 있다. MLAG/ESI 쌍의 Leaf 두 대는 같은 ASN을 쓰는 설계도 있으나, 이 경우 `allowas-in` 이 필요해질 수 있어 고유 ASN 쪽이 단순하다.
- *5-stage*: Super-Spine 하나의 ASN, Pod별 Spine ASN, Leaf별 ASN.

수렴 속도를 위해 다음을 함께 적용한다.

- *BFD*(Bidirectional Forwarding Detection, 300ms×3 수준)로 링크 장애를 1초 이내 감지. 직결 링크라면 물리 링크 다운 이벤트로 즉시 세션을 내리는 fast-external-fallover가 기본 동작이다.
- *`maximum-paths`* 로 ECMP 경로 수를 Spine 수 이상으로 설정.
- *`bestpath as-path multipath-relax`*: 서로 다른 Leaf(다른 ASN)에서 같은 프리픽스(애니캐스트 서비스 등)를 받을 때도 ECMP를 허용.
- *광고 최소화*: 루프백과 필요한 서브넷만 광고하고, Leaf–Spine 링크(P2P /31)는 광고하지 않거나 BGP Unnumbered로 아예 주소를 없앤다.

=== BGP Unnumbered

Leaf 64대, Spine 8대면 P2P 링크가 512개다. 각 링크에 /31을 배정하고 양쪽 설정에 이웃 IP를 적는 것은 실수의 온상이다. *BGP Unnumbered* 는 인터페이스에 IPv4 주소를 주지 않고, IPv6 링크-로컬 주소와 Router Advertisement로 이웃을 자동 발견해 BGP 세션을 맺는다. IPv4 프리픽스는 *RFC 8950* (구 RFC 5549, IPv6 next-hop을 갖는 IPv4 NLRI)으로 광고된다. FRRouting(Cumulus Linux, SONiC)이 대중화했고, 현재는 NX-OS, EOS, Junos 모두 지원한다.

```
! FRRouting / SONiC Leaf 예시 (BGP Unnumbered)
router bgp 4200000101
 bgp router-id 10.0.0.101
 bgp bestpath as-path multipath-relax
 neighbor FABRIC peer-group
 neighbor FABRIC remote-as external
 neighbor FABRIC bfd
 neighbor swp51 interface peer-group FABRIC
 neighbor swp52 interface peer-group FABRIC
 neighbor swp53 interface peer-group FABRIC
 neighbor swp54 interface peer-group FABRIC
 address-family ipv4 unicast
  redistribute connected route-map LOOPBACKS
  maximum-paths 64
 exit-address-family
!
route-map LOOPBACKS permit 10
 match interface lo
```

`remote-as external` 은 "상대 ASN이 무엇이든 나와 다르면 수락"이라는 뜻이다. Leaf 설정을 템플릿 하나로 찍어낼 수 있어 자동화에 유리하다. 다만 아무 장비나 케이블만 꽂으면 세션이 맺어진다는 뜻이기도 하므로, 보안 절에서 다룰 통제(인증, 프리픽스 필터)를 반드시 병행한다.

=== NX-OS와 EOS의 숫자 기반(numbered) eBGP

```
! Cisco NX-OS Spine (ASN 65000)
feature bgp
feature bfd
router bgp 65000
  router-id 10.0.0.1
  bestpath as-path multipath-relax
  address-family ipv4 unicast
    maximum-paths 64
  template peer LEAF
    bfd
    password 3 <암호화된 키>
    address-family ipv4 unicast
      route-map RM-LEAF-IN in
      maximum-prefix 2000 90 warning-only
  neighbor 10.1.1.1
    inherit peer LEAF
    remote-as 4200000101
  neighbor 10.1.1.3
    inherit peer LEAF
    remote-as 4200000102
```

```
! Arista EOS Leaf
router bgp 4200000101
   router-id 10.0.0.101
   maximum-paths 8 ecmp 8
   bgp bestpath as-path multipath-relax
   neighbor SPINE peer group
   neighbor SPINE remote-as 65000
   neighbor SPINE bfd
   neighbor SPINE password 7 <암호화된 키>
   neighbor SPINE send-community
   neighbor 10.1.1.0 peer group SPINE
   neighbor 10.1.2.0 peer group SPINE
   network 10.0.0.101/32
   network 10.0.1.101/32
```

EOS의 Leaf는 동적 피어(`bgp listen range`)를 Spine 쪽에 설정해 새 Leaf가 붙을 때 Spine 설정을 고치지 않는 방식도 자주 쓰인다. 편리하지만 수락 범위를 좁은 링크 대역과 피어 필터(peer-filter, 허용 ASN 범위)로 제한해야 한다.

=== IGP 언더레이를 택하는 경우

수백 대 이하의 기업 패브릭에서는 OSPF(point-to-point 네트워크 타입, 단일 Area 0) 또는 IS-IS(Level-2 only)로 언더레이를 만들고, 오버레이만 iBGP EVPN(Spine을 Route Reflector로)으로 운영하는 설계가 여전히 많다. 운영팀이 익숙하고 설정이 짧다는 장점이 크다. 판단 기준은 규모보다는 *운영 모델* 이다. 패브릭을 완전히 코드로 생성·검증한다면 eBGP의 정책 표현력이 유리하고, 소수 인원이 CLI로 관리한다면 IGP + iBGP가 실수 여지가 적다.

== ECMP: 경로를 나누는 기술과 그 함정

=== 해시 기반 분산

ECMP는 패킷마다 경로를 고르면 순서가 뒤섞이므로(TCP 재전송 유발) *플로 단위* 로 경로를 고정한다. 스위치는 5-tuple(출발지/목적지 IP, 프로토콜, 출발지/목적지 포트)을 해시해 다음 홉을 선택한다. VXLAN은 바깥 UDP 출발지 포트를 안쪽 패킷 해시로 채워 언더레이 ECMP 엔트로피를 확보한다(20장).

해시 기반 분산에는 고질적인 문제가 있다.

- *해시 편극(polarization)*: 모든 계층의 스위치가 같은 해시 함수·같은 시드를 쓰면, Leaf에서 Spine 1로 간 플로들이 다음 계층에서도 같은 하위 집합으로만 몰린다. 계층별로 해시 시드(hash seed/offset)를 다르게 설정해 방지한다.
- *엘리펀트 플로(elephant flow)*: 해시는 플로의 개수를 고르게 나눌 뿐 크기는 모른다. 수십 GB짜리 백업 플로 두 개가 같은 링크에 걸리면 그 링크만 혼잡해진다.
- *낮은 엔트로피*: GPU 집합 통신은 소수의 거대한 플로(RoCEv2 QP)로 이루어진다. 플로 수가 적으면 해시 충돌 확률이 급격히 커져, 링크 사용률이 이론치의 60\~70%에 머무는 일이 흔하다.
- *링크 장애 시 재해싱*: 경로 하나가 빠지면 전체 플로의 해시 버킷이 재배치될 수 있다. *Resilient hashing* (일관 해싱)은 죽은 경로의 플로만 다른 경로로 옮겨 나머지 플로의 순서를 보존한다. 스테이트풀 방화벽·로드밸런서 클러스터 앞에서 특히 중요하다.

=== 해시를 넘어서: 적응형 라우팅과 패킷 스프레이

AI 패브릭이 등장하면서 해시 ECMP를 보완하는 기법이 빠르게 상용화됐다.

#table(
  columns: (auto, 1fr, auto),
  [기법], [동작], [대표 구현],
  [Flowlet switching], [플로 내부에 일정 시간 이상 간격(gap)이 생기면 그 지점에서 경로를 바꿔도 순서가 뒤바뀌지 않는다는 점을 이용], [CONGA(학계), 다수 ASIC의 DLB],
  [Dynamic Load Balancing], [링크 큐 깊이·사용률을 측정해 새 플로/플로렛을 덜 붐비는 링크로], [Broadcom DLB, Cisco/Arista 구현],
  [Adaptive Routing + 재정렬], [패킷 단위로 경로를 고르고, 수신 NIC가 순서를 복원], [NVIDIA Spectrum-X(+BlueField/SuperNIC)],
  [Packet spraying], [패킷을 모든 경로에 분산, 전송 계층이 비순서 도착을 허용], [Ultra Ethernet Transport, AWS SRD],
  [Cognitive/글로벌 부하 정보], [원격 혼잡 정보를 Leaf에 전파해 경로 선택에 반영], [Broadcom Tomahawk 5/6, Jericho3-AI],
)

핵심 아이디어는 "순서 보장을 네트워크가 아니라 종단(NIC)이 책임지면, 네트워크는 패킷을 마음껏 흩뿌릴 수 있다"는 것이다. 이는 12장에서 본 종단 간 원칙의 현대적 재해석이기도 하다.

== AI/ML 학습 패브릭

=== 프런트엔드와 백엔드의 분리

GPU 서버 한 대(예: 8-GPU 노드)는 보통 세 종류 이상의 네트워크에 붙는다.

- *프런트엔드 네트워크*: 사용자 요청, 스토리지 접근, 관리. 일반 Leaf–Spine + VXLAN/EVPN, 노드당 100\~400G.
- *백엔드(스케일아웃) 네트워크*: GPU 간 집합 통신 전용. GPU당 NIC 1개(400G 또는 800G), 1:1 논블로킹, RoCEv2 또는 InfiniBand.
- *스케일업 네트워크*: 노드(또는 랙) 안의 GPU를 메모리 수준으로 묶는 NVLink/NVSwitch, AMD Infinity Fabric, 그리고 개방형 표준을 지향하는 UALink(200G 1.0 규격 2025년 4월 발표, 최대 1,024 가속기), 이더넷 기반 Broadcom SUE 등.
- 그 외 BMC/OOB 관리망.

이 장의 Clos 설계가 가장 극단적으로 적용되는 곳이 백엔드 네트워크다.

=== Rail-optimized 토폴로지

8-GPU 노드에서 GPU 0번은 NIC 0번, GPU 1번은 NIC 1번을 쓴다. *Rail-optimized* 설계는 모든 노드의 NIC 0번을 Leaf 0(Rail 0)에, NIC 1번을 Leaf 1(Rail 1)에 연결한다. 집합 통신 라이브러리(NCCL/RCCL)는 같은 번호의 GPU끼리 통신하는 패턴이 많으므로, 대부분의 트래픽이 Rail 내부에서 Leaf 1홉으로 끝난다. 다른 Rail 간 통신은 노드 내부 NVLink로 먼저 옮긴 뒤(PXN) 같은 Rail에서 보내도록 최적화된다. Spine은 Rail 간 및 Leaf 용량을 넘는 규모의 통신을 담당한다.

=== 무손실 이더넷과 RoCEv2

RDMA over Converged Ethernet v2(RoCEv2)는 InfiniBand 전송 계층을 UDP(목적지 포트 4791)/IP 위에 얹은 것이다. 전통적인 RoCEv2는 Go-back-N 재전송을 쓰므로 패킷 손실에 극도로 취약하다. 손실 1%만으로 처리량이 급락한다. 그래서 다음 기술을 조합해 *무손실(lossless)* 에 가까운 패브릭을 만든다.

#table(
  columns: (auto, 1fr),
  [기술], [역할],
  [PFC (IEEE 802.1Qbb)], [우선순위(트래픽 클래스)별 PAUSE. 버퍼가 차면 상류에 해당 클래스만 멈추라고 신호],
  [ECN (RFC 3168)], [큐가 임계치를 넘으면 IP 헤더에 CE 표시. 수신자가 CNP를 보내 송신자를 감속],
  [DCQCN], [ECN 기반 RoCE 혼잡 제어(Microsoft·Mellanox, 2015). 송신 NIC가 레이트를 조절],
  [DSCP 기반 분류], [RoCE 트래픽(예: DSCP 26)과 CNP(예: DSCP 48)를 별도 큐에, PFC는 RoCE 큐에만],
  [PFC Watchdog], [PFC 폭풍·데드락 감지 시 해당 큐를 일시적으로 드롭 모드로 전환],
)

PFC는 양날의 검이다. 혼잡이 상류로 전파되는 *head-of-line blocking*, 순환 의존이 생기면 패브릭 전체가 멈추는 *PFC 데드락*, 고장 난 NIC 하나가 PAUSE를 끝없이 보내는 *PFC 폭풍* 이 실제 대형 장애 사례로 보고됐다. 그래서 설계 원칙은 "ECN으로 먼저 감속시키고, PFC는 최후의 안전망으로만"이다. ECN 임계치(Kmin/Kmax)는 PFC 임계치(xoff)보다 충분히 낮게 둔다.

```
! SONiC: RoCE 무손실 큐 설정 개념 (config_db.json 일부)
"PORT_QOS_MAP": { "Ethernet0": { "pfc_enable": "3",
   "dscp_to_tc_map": "AZURE", "tc_to_queue_map": "AZURE" } },
"WRED_PROFILE": { "AZURE_LOSSLESS": { "ecn": "ecn_all",
   "green_min_threshold": "250000", "green_max_threshold": "2097152",
   "green_drop_probability": "5" } },
"PFC_WD": { "Ethernet0": { "action": "drop",
   "detection_time": "200", "restoration_time": "400" } }
```

=== Ultra Ethernet과 800G 시대

2023년 AMD, Arista, Broadcom, Cisco, HPE, Intel, Meta, Microsoft 등이 결성한 *Ultra Ethernet Consortium(UEC)* 은 2025년 6월 *UEC Specification 1.0* 을 공개했다. 핵심은 RoCEv2의 한계를 전송 계층부터 다시 설계한 *Ultra Ethernet Transport(UET)* 다.

- *패킷 스프레이 + 비순서 전달 허용*: 네트워크가 모든 경로를 쓰고, 순서 문제는 종단이 해결한다.
- *선택적 재전송*: Go-back-N 대신 잃어버린 패킷만 다시 보낸다. 무손실(PFC) 의존을 줄여 일반 손실 허용(lossy) 패브릭에서도 동작한다.
- *새 혼잡 제어*: 송신 측 윈도우 기반 제어와 수신 측 크레딧 기반 제어, 그리고 스위치 지원 시 패킷 트리밍(혼잡 시 페이로드를 잘라 헤더만 전달해 빠른 손실 통지).
- *링크 계층 선택 기능*: Link Level Retry(LLR), Credit-based Flow Control(CBFC) 등.
- *보안 내장*: 작업(Job) 단위 암호화·인증을 전송 계층에 정의.

물리 계층에서는 *800GbE* 가 2024–2025년 AI 백엔드의 주력이 됐다. IEEE 802.3df(2024년 승인)가 레인당 100G 기반 800G를 표준화했고, 레인당 200G 기반 200G–1.6T는 IEEE P802.3dj가 표준화하고 있다. P802.3dj는 2026년 2월 IEEE-SA 스폰서 투표에 들어가 6월 첫 재순환 투표를 통과했지만, 2026년 7월 회의 기준으로는 초안 수정과 일정 연장 요청이 이어져 최종 승인 전이었다(최신 상태는 IEEE 802.3 작업반 페이지에서 확인). 그럼에도 200G/레인 SerDes와 1.6T 광모듈은 초안 기준으로 이미 출하되고 있다. 51.2T 스위치는 64×800G, 102.4T 스위치는 64×1.6T 또는 128×800G를 제공한다. 광모듈 전력이 패브릭 전력의 큰 비중을 차지하게 되면서, 리니어 구동 광학(LPO/LRO)과 스위치 칩과 광엔진을 한 패키지에 넣는 *CPO(Co-Packaged Optics)* 가 상용 단계에 들어섰다.

#note("InfiniBand인가, 이더넷인가")[
  2023년까지 대규모 학습 클러스터의 다수는 InfiniBand(NVIDIA Quantum)였다. 이후 Meta가 24K GPU 클러스터 두 개를 하나는 RoCE, 하나는 InfiniBand로 구축해 비교를 공개했고(2024), xAI 등 초대형 클러스터가 이더넷(Spectrum-X)을 택하면서 이더넷의 비중이 빠르게 늘고 있다. 판단 요소는 성능보다 *운영 일원화, 멀티벤더 조달, 프런트엔드와의 기술 통일* 인 경우가 많다.
]

== 장애 도메인과 운영

=== 이중화 단위

Leaf–Spine에서 이중화의 단위는 박스다. Spine은 N대 중 한두 대가 죽어도 용량만 줄어든다. Leaf는 서버 접속점이므로, 서버를 Leaf 두 대에 듀얼 홈으로 연결해 보호한다. 방식은 두 가지다.

- *MLAG(Multi-Chassis LAG)*: 두 Leaf가 피어 링크로 상태를 동기화해 서버에게 하나의 LACP 파트너로 보인다. Cisco vPC, Arista MLAG가 대표적. 벤더 독자 방식이고 피어 링크·Split-brain 관리가 필요하다.
- *EVPN Multihoming(ESI-LAG)*: 표준(RFC 7432) 기반으로, 피어 링크 없이 EVPN 제어 평면이 동기화한다. 20장에서 자세히 본다.

=== 무중단 유지보수

Spine 소프트웨어 업그레이드 전에는 해당 Spine을 트래픽에서 *우아하게 배제(drain)* 해야 한다. BGP에서는 AS-path prepend 또는 `graceful-shutdown` 커뮤니티(RFC 8326)로 경로 선호도를 낮추고, IS-IS에서는 overload bit, OSPF에서는 max-metric(stub router)을 사용한다. 트래픽이 빠진 것을 카운터로 확인한 뒤 작업하고, 복구 후에는 역순으로 되돌린다. 이 절차를 사람 손이 아니라 자동화 파이프라인에 넣는 것이 대형 사업자의 공통점이다.

```
! NX-OS: Spine 유지보수 모드 (GIR, Graceful Insertion and Removal)
switch# system mode maintenance
! → BGP isolate, IS-IS/OSPF overload 를 자동 적용
switch# show system mode
System Mode: Maintenance
switch# system mode maintenance off
```

=== 수렴 시간 분석

패브릭 링크 하나가 끊겼을 때 트래픽이 복구되는 시간은 여러 단계의 합이다. 각 단계를 이해해야 어디를 튜닝할지 알 수 있다.

#table(
  columns: (auto, auto, 1fr),
  [단계], [일반적 시간], [단축 방법],
  [장애 감지], [수 ms(광 신호 손실) ~ 수 초(BGP hold timer)], [링크 다운 즉시 감지, BFD(수백 ms), 짧은 debounce 타이머],
  [로컬 복구], [수 ms ~ 수십 ms], [ECMP 그룹에서 죽은 경로만 하드웨어가 즉시 제거(prefix-independent convergence)],
  [제어 평면 전파], [수십 ms ~ 수 초], [BGP update 그룹화, MRAI(advertisement interval) 0으로],
  [하드웨어 재프로그래밍], [경로 수에 비례], [계층형 FIB(next-hop 그룹 공유)로 프리픽스 수와 무관하게],
)

Leaf–Spine에서 링크가 끊기면 양쪽 장비가 즉시 그 링크를 ECMP 그룹에서 제거하므로, 대부분의 트래픽은 제어 평면 수렴 전에 이미 남은 경로로 흐른다. 문제는 *회색 장애(gray failure)* 다. 링크가 올라와 있지만 일부 패킷만 손실되거나(광모듈 열화, CRC 오류), 스위치 하나가 특정 해시 버킷만 블랙홀로 만드는 경우다. 이는 라우팅 프로토콜이 감지하지 못하므로, 오류 카운터 임계치 기반 자동 격리와 전 경로 프로빙이 필요하다. 하이퍼스케일러들이 공개한 장애 분석에서도 상당수의 장시간 장애는 완전 단절이 아니라 이런 부분 장애였다.

=== 관측성

수천 개 링크의 상태를 SNMP 5분 폴링으로 보는 것은 의미가 없다. 현대 패브릭은 gNMI 스트리밍 텔레메트리(초 단위 이하 카운터), 큐 깊이·마이크로버스트 감지, In-band Network Telemetry(INT)나 IFA 같은 패킷 단위 경로 추적, 그리고 모든 링크에 대한 주기적 프로빙(Pingmesh 방식)을 결합한다. AI 패브릭에서는 NCCL 테스트의 버스 대역폭과 스위치의 PFC/ECN 카운터를 함께 봐야 "느린 학습"의 원인을 GPU·NIC·링크·광모듈 중 어디인지 좁힐 수 있다.

#table(
  columns: (auto, 1fr),
  [점검 명령], [확인 내용],
  [`show bgp ipv4 unicast summary`], [모든 Spine/Leaf 세션 Established 및 수신 프리픽스 수],
  [`show ip route 10.0.0.102/32`], [원격 Leaf 루프백에 대한 ECMP 다음 홉 개수 = Spine 수인지],
  [`show interface counters errors`], [CRC/FEC 오류 증가 링크(광모듈·케이블 불량 징후)],
  [`show queuing interface` / `show qos ... pfc`], [PFC PAUSE 송수신 수, ECN 표시 수, 드롭],
  [`show bfd neighbors`], [BFD 세션 상태와 협상 간격],
)

== Clos의 변형과 대안 토폴로지

=== 하이퍼스케일러의 진화

공개 논문을 따라가면 대형 사업자들의 패브릭은 모두 Clos에서 출발해 각자의 방향으로 진화했다.

- *Google*: 2015년 SIGCOMM 논문 「Jupiter Rising」에서 10년간 다섯 세대의 자체 Clos 패브릭(Firehose → Watchtower → Saturn → Jupiter)을 공개했다. 2022년에는 Spine 계층을 광회로 스위치(OCS, MEMS 미러 기반)로 대체해 토폴로지를 소프트웨어로 재구성하는 *Jupiter Evolving* 을 발표했다. 전기 Spine을 없애 전력과 업그레이드 비용을 크게 줄였다.
- *Meta*: 2014년 Data Center Fabric(Pod + Spine 평면), 2019년 더 큰 칩 기반의 F16, 그리고 AI용으로 RoCE 기반의 별도 백엔드 패브릭을 운영한다. 2024년에는 24K GPU 클러스터 두 개의 구축 경험을, 이후 더 큰 규모의 멀티 빌딩 학습 클러스터를 공개했다.
- *Microsoft*: RFC 7938의 eBGP 언더레이와 SONiC의 출발점이다. SONiC은 현재 Linux Foundation 프로젝트로 다수 사업자가 사용한다.
- *AWS*: 자체 스위치와 자체 전송 프로토콜 SRD(Scalable Reliable Datagram)를 EFA에 적용해, 다중 경로 스프레이와 비순서 전달을 일찍이 상용화했다.

=== 2-tier와 3-tier의 선택

#table(
  columns: (auto, 1fr, 1fr),
  [항목], [2-tier(3-stage)], [3-tier(5-stage)],
  [최대 규모], [Spine radix로 제한(수천 포트)], [수만~수십만 포트],
  [홉 수(Pod 간)], [3], [5],
  [광모듈 수], [적음], [많음(Super-Spine 구간 추가)],
  [증설 단위], [Leaf·Spine 개별], [Pod 단위],
  [장애 도메인], [패브릭 전체가 하나], [Pod별로 격리 가능],
  [적합 환경], [기업 DC, 단일 AI 클러스터(수천 GPU)], [하이퍼스케일, 수만 GPU, 멀티 홀],
)

=== Clos가 아닌 토폴로지

Clos가 유일한 답은 아니다. HPC 분야에서는 *Dragonfly* (그룹 내부는 완전 연결, 그룹 간은 전역 링크로 직접 연결)가 장거리 광링크 수를 줄여 슈퍼컴퓨터에 쓰인다(HPE Slingshot). *Torus* 는 구글 TPU Pod 내부처럼 이웃끼리 직접 연결해 스위치를 거의 없앤다. 또한 대형 AI 백엔드에서는 하나의 거대한 Clos 대신, 서로 독립된 여러 개의 Clos *평면(multi-plane)* 을 두고 NIC 포트를 평면별로 나눠 꽂는 설계가 확산되고 있다. 평면 하나의 장애가 다른 평면에 전파되지 않고, 같은 스위치 radix로 더 많은 GPU를 2-tier에 수용할 수 있다.

#note("Disaggregated Chassis")[
  큰 모듈형 섀시의 라인카드·패브릭 모듈을 각각 독립된 박스로 분리하고 케이블로 엮은 것도 사실상 Clos다. AT&T가 주도한 DDC(Distributed Disaggregated Chassis)와 Broadcom Jericho/Ramon 기반 셀 스위칭 패브릭이 대표적이며, 셀 단위 스프레이로 해시 불균형이 없다는 장점 때문에 AI 백엔드 후보로도 거론된다.
]

== 물리 설계: 케이블, 광모듈, 랙

토폴로지 그림에서는 선 하나지만 현장에서는 그 선마다 광모듈 두 개와 케이블 하나, 패치 패널 포트 몇 개가 들어간다. Leaf 64대와 Spine 8대 패브릭이면 업링크 512개, 광모듈 1,024개다. 패브릭 비용에서 광학이 스위치 본체만큼 또는 그 이상을 차지하는 일이 흔하다.

#table(
  columns: (auto, auto, 1fr),
  [매체], [도달 거리], [용도와 특징],
  [DAC(구리 직결)], [약 2–3 m(400G/800G)], [랙 내부 서버–ToR. 가장 싸고 전력이 거의 없다. 굵고 무겁다],
  [AEC(능동 구리)], [약 5–7 m], [인접 랙까지. 리타이머 내장, DAC보다 가늘다],
  [AOC(능동 광)], [수십 m], [모듈 일체형 광케이블. 교체 시 케이블 전체 교체],
  [SR(멀티모드)], [50–100 m], [같은 홀 내 Leaf–Spine. MPO 케이블],
  [DR/FR(싱글모드)], [500 m–2 km], [홀 간, 대형 캠퍼스 Spine–Super-Spine],
  [LPO/CPO], [수십–수백 m], [DSP를 제거하거나 칩 옆에 광엔진을 두어 전력 절감],
)

설계 순서는 대체로 이렇다. 먼저 랙 열(row) 배치를 정하고, 각 열 끝 또는 중앙에 Spine 랙을 둘지(End-of-Row/Middle-of-Row), 홀마다 Spine을 분산할지 결정한다. 그 다음 Leaf–Spine 최장 거리를 재고 매체를 고른다. 거리가 조금만 늘어도 DAC에서 광으로 바뀌어 비용과 전력이 크게 오르므로, AI 클러스터에서는 "GPU 랙 바로 옆에 Leaf, Leaf 열 가운데에 Spine"이 일반적이다. 마지막으로 FEC(Forward Error Correction) 방식(RS-544 등)과 브레이크아웃 매핑을 장비 양쪽에서 일치시킨다. FEC 불일치는 링크가 올라오지 않는 가장 흔한 원인 중 하나다.

케이블링 오류는 Clos에서 특히 치명적이다. Leaf 하나의 업링크 두 개가 같은 Spine에 꽂히면 ECMP 경로가 비대칭이 되고, 어느 Spine에는 연결이 없어 그 Spine을 거치는 해시 버킷이 블랙홀이 된다. 그래서 모든 패브릭은 LLDP 이웃 정보를 *설계 케이블 맵과 자동 대조* 한다. Cumulus의 PTM(Prescriptive Topology Manager), 벤더 패브릭 매니저, 또는 직접 만든 스크립트가 그 역할을 하며, 불일치 포트는 라우팅 세션을 올리지 않도록 막는다.

```
# LLDP 이웃과 설계 맵 대조 예 (Linux/SONiC, 의사 코드 수준의 셸)
$ show lldp table | awk 'NR>3 {print $1, $2, $4}' > actual.txt
$ diff <(sort design/leaf101.txt) <(sort actual.txt)
< Ethernet248 spine03 Ethernet12
> Ethernet248 spine02 Ethernet12      # 잘못 꽂힌 케이블
```

== 설계 워크플로와 예제

=== 요구사항에서 BOM까지

실무에서 패브릭 설계는 다음 질문에 순서대로 답하는 과정이다.

+ *엔드포인트 수와 속도*: 서버 몇 대, NIC 몇 포트, 몇 G인가? 3년 후 증설 계획은?
+ *트래픽 성격*: 일반 업무(오버서브스크립션 허용)인가, 스토리지·AI(1:1)인가?
+ *이중화*: 서버를 Leaf 두 대에 듀얼 홈할 것인가? 그렇다면 Leaf 수는 두 배가 된다.
+ *Leaf 모델 결정*: 다운링크 수와 업링크 수·속도로 오버서브스크립션을 맞춘다.
+ *Spine 수와 모델*: Spine 수 = Leaf 업링크 수(업링크당 Spine 하나). Spine 포트 수 ≥ Leaf 수 × 증설 여유.
+ *단수 결정*: Spine 포트가 모자라면 5-stage 또는 브레이크아웃.
+ *주소·ASN 계획*: 루프백 /32, VTEP 루프백, P2P /31(또는 Unnumbered), Leaf별 ASN.
+ *자재 명세(BOM)*: 스위치, 광모듈 종류·수량, 케이블 길이별 수량, 예비품(보통 5–10%).

=== 계산 예: 서버 1,000대 업무 패브릭

조건: 서버 1,000대, 서버당 2×25G(Leaf 두 대에 듀얼 홈), 오버서브스크립션 3:1 이하, 2년 내 50% 증설.

- 증설 포함 서버 1,500대 → 25G 포트 3,000개. 48포트 Leaf면 63대, 쌍으로 맞춰 *64대(32쌍)*.
- Leaf당 다운링크 48×25G = 1,200G. 3:1 이하이려면 업링크 ≥ 400G. 4×100G면 정확히 3:1, 여유를 두어 *6×100G(2:1)* 를 택한다.
- Spine 수 = 업링크 수 = *6대*. Spine 포트 ≥ Leaf 64대 → *64×100G Spine* 이면 딱 맞으므로, 증설 여유를 원하면 128포트급(또는 32×400G를 4×100G 브레이크아웃) 모델을 고른다.
- 광모듈: 업링크 64×6 = 384링크 → 768개(+예비).
- 주소: 루프백 64+6 = 70개, VTEP 32개(쌍당 애니캐스트 1개 설계 시), Unnumbered면 P2P 주소 0개.

이 결과는 "Leaf 64, Spine 6, 2-tier, 2:1" 한 줄로 요약되며, 이후 VXLAN/EVPN 설계(20장)의 VNI·VRF 계획과 결합된다.

=== 코드로 패브릭 만들기

규칙적인 토폴로지는 자동화에 최적이다. 같은 규칙으로 생성된 수십 대의 설정을 사람이 손으로 작성할 이유가 없다. 일반적인 흐름은 다음과 같다.

- *Source of Truth*: NetBox 같은 DCIM/IPAM에 장비, 포트, 케이블, IP, ASN을 기록한다.
- *생성*: Jinja2 템플릿 또는 Arista AVD, Cisco NDFC/Nexus Dashboard, Juniper Apstra, SONiC용 도구가 데이터를 읽어 장비별 설정을 생성한다.
- *검증*: Batfish 같은 설정 분석 도구로 배포 전에 도달성, ECMP 경로 수, ACL 효과를 시뮬레이션한다. containerlab으로 가상 패브릭을 띄워 실제 OS로 테스트하기도 한다.
- *배포와 확인*: Ansible·Nornir·gNMI로 배포하고, 배포 후 상태 검증(BGP 세션 수, 경로 수, LLDP 일치)을 자동으로 수행해 실패 시 롤백한다.

```yaml
# 단순화한 패브릭 데이터 모델 예 (AVD 스타일 개념)
fabric_name: DC1
spine:
  defaults: { bgp_as: 65000, loopback_pool: 10.0.0.0/27 }
  nodes:
    - { name: spine01, id: 1 }
    - { name: spine02, id: 2 }
l3leaf:
  defaults:
    bgp_as: 4200000100      # id 를 더해 Leaf 별 고유 ASN
    uplink_switches: [spine01, spine02]
    uplink_interfaces: [Ethernet49/1, Ethernet50/1]
  nodes:
    - { name: leaf101, id: 1, uplink_switch_interfaces: [Ethernet1/1, Ethernet1/1] }
    - { name: leaf102, id: 2, uplink_switch_interfaces: [Ethernet2/1, Ethernet2/1] }
```

=== 네트워크 OS 선택지

#table(
  columns: (auto, 1fr),
  [NOS], [특징],
  [Cisco NX-OS], [기업 데이터센터 점유율 최상위. vPC, Nexus Dashboard 통합, ACI 모드와 별개의 standalone 모드],
  [Arista EOS], [단일 이미지·Linux 기반·풍부한 API. 클라우드 사업자와 AI 패브릭에서 강세, CloudVision·AVD],
  [Juniper Junos], [정교한 정책 언어, Apstra 기반 인텐트 운영],
  [SONiC], [Microsoft가 시작한 오픈소스 NOS, Linux Foundation 산하. SAI로 ASIC 추상화, 하이퍼스케일러·AI 클러스터에서 확산],
  [Cumulus Linux / FRR], [NVIDIA 소유. 순수 Linux 네트워킹 모델, FRRouting 라우팅 스택],
)

== 패브릭 보안

#security("언더레이는 신뢰 경계가 아니다")[
  Leaf–Spine 패브릭은 대개 "내부망"으로 여겨 방어가 느슨하다. 그러나 패브릭 장비 하나를 장악하거나 서버 포트에서 라우팅 프로토콜을 주입할 수 있으면 데이터센터 전체 트래픽을 우회·도청할 수 있다. 방어 원칙은 다음과 같다.

  - *라우팅 프로토콜은 패브릭 링크에서만*: 서버 포트(호스트 대면 인터페이스)에서는 BGP/OSPF 수신을 금지하고, 패시브 인터페이스·ACL로 179/89번을 막는다. BGP Unnumbered·동적 피어는 허용 인터페이스와 ASN 범위를 명시적으로 제한한다.
  - *세션 인증*: BGP는 TCP-MD5 또는 TCP-AO(RFC 5925), IS-IS/OSPF는 HMAC-SHA 인증. 키는 자동화 시스템의 비밀 저장소에서 관리하고 정기 교체한다.
  - *프리픽스 필터와 상한*: Spine은 각 Leaf로부터 그 Leaf에 할당된 루프백·서브넷만 수신한다(route-map/prefix-list). `maximum-prefix` 로 오설정·공격 시 테이블 폭주를 차단한다.
  - *컨트롤 플레인 보호(CoPP)*: BGP·BFD·LACP·ARP 등 프로토콜별로 CPU행 트래픽 속도를 제한해 스위치 CPU를 마비시키는 공격을 막는다.
  - *관리 평면 분리*: 관리 인터페이스는 별도 OOB 망과 관리 VRF에, 접근은 Bastion·TACACS+/RADIUS·MFA로. 2023–2024년 다수 네트워크 장비 OS의 웹 UI·관리 서비스 취약점이 실제 대규모 공격에 악용됐으므로, 관리 서비스는 인터넷은 물론 서비스망에서도 닿지 않게 한다.
  - *AI 패브릭 고유 위험*: RoCEv2는 기본적으로 인증·암호화가 없다. 백엔드 망을 물리적으로 분리하고, 멀티테넌트 GPU 클라우드라면 테넌트별 VRF/파티션과 NIC 단의 격리, 그리고 UEC처럼 전송 계층 보안을 지원하는 기술을 검토한다. PFC 폭풍은 악의든 고장이든 가용성 공격이 되므로 PFC Watchdog을 반드시 켠다.
  - *구성 무결성*: 설정은 Git에서 생성·검토·배포하고, 장비의 실제 설정과 원본을 주기적으로 비교(drift 탐지)한다. 서명된 이미지와 Secure Boot로 펌웨어 변조를 막는다.
]

== 국내 적용 사례

#practice("국내 대형 IDC와 AI 데이터센터의 패브릭 기준 모델")[
  국내 통신 3사·클라우드 사업자(네이버클라우드, KT Cloud, NHN Cloud, 삼성SDS 등)와 대형 금융 그룹의 신규 데이터센터는 공개 발표 자료와 기술 블로그 기준으로 대부분 *Leaf–Spine + VXLAN/EVPN* 을 표준으로 채택했다. 2024년 이후에는 정부의 AI 컴퓨팅 인프라 확충 정책과 맞물려 GPU 클러스터용 별도 백엔드 패브릭 구축이 늘고 있다. 공개 자료를 바탕으로 일반화한 *참조 모델* 은 다음과 같다(특정 기업의 실제 설정이 아니다).

  - *프런트엔드 패브릭*: 25/100G Leaf, 400G Spine, 3:1 이하 오버서브스크립션. Border Leaf 쌍에 인터넷·대외계·전용회선 라우터와 방화벽을 연결. 금융권은 망분리 규제에 따라 업무망·인터넷망·개발망 패브릭을 물리 또는 VRF 단위로 분리하고, 망 간 연동은 방화벽·망연계 솔루션을 거친다.
  - *GPU 백엔드 패브릭*: 노드당 8×400G(또는 800G) NIC, Rail-optimized 2-tier, 1:1. RoCEv2 + ECN/PFC 또는 InfiniBand. 스토리지 네트워크는 별도 분리.
  - *언더레이*: 소규모는 OSPF/IS-IS + iBGP EVPN, 대규모·자동화 성숙 조직은 eBGP(RFC 7938) + BGP Unnumbered.
  - *운영 고려*: 국내 IDC는 상면·전력이 비싸고 GPU 랙은 랙당 수십 kW를 넘으므로, 랙 배치와 케이블 길이(구리 DAC 수 m 한계, AOC·광모듈 비용)가 토폴로지를 사실상 결정한다. 설계 초기에 전력·냉각 팀과 함께 Rail과 Spine 위치를 정하는 것이 비용을 크게 좌우한다.
]

== 구성 예 확장: Junos와 EOS의 Unnumbered 언더레이

=== Junos eBGP 언더레이

Junos는 BGP Unnumbered를 IPv6 링크-로컬 자동 발견(`dynamic-neighbor` + `peer-auto-discovery`)으로 구현한다. Leaf 쪽 설정은 다음과 같다.

```
protocols {
    router-advertisement {
        interface et-0/0/48.0;
        interface et-0/0/49.0;
    }
    bgp {
        group FABRIC {
            type external;
            family inet {
                unicast {
                    extended-nexthop;
                }
            }
            family inet6 unicast;
            export EXPORT-LO;
            multipath multiple-as;
            bfd-liveness-detection {
                minimum-interval 300;
                multiplier 3;
            }
            dynamic-neighbor FABRIC-PEERS {
                peer-auto-discovery {
                    family inet6 {
                        ipv6-nd;
                    }
                    interface et-0/0/48.0;
                    interface et-0/0/49.0;
                }
            }
            peer-as-list SPINE-AS;
        }
    }
}
routing-options {
    autonomous-system 4200000101;
    forwarding-table {
        export ECMP;
    }
}
policy-options {
    as-list SPINE-AS members 65000;
    policy-statement ECMP {
        then {
            load-balance per-packet;
        }
    }
    policy-statement EXPORT-LO {
        term lo { from interface lo0.0; then accept; }
        term rest { then reject; }
    }
}
```

`extended-nexthop` 가 RFC 8950을 켜는 스위치다. `load-balance per-packet` 은 이름과 달리 Junos PFE에서는 *플로 단위* 해시 ECMP를 뜻하며, 역사적 이름이 남은 대표적인 함정이다. 이 정책이 없으면 BGP가 멀티패스를 선택해도 FIB에는 경로 하나만 설치된다. `peer-as-list` 로 Spine ASN만 허용해 "아무 장비나 붙으면 세션이 맺어지는" 문제를 줄인다.

=== EOS의 Unnumbered 피어링

EOS는 `neighbor interface` 구문으로 IPv6 링크-로컬 기반 동적 피어를 지원한다.

```
! Arista EOS Leaf (BGP Unnumbered)
ipv6 unicast-routing
ip routing ipv6 interfaces
!
interface Ethernet49/1
   mtu 9214
   no switchport
   ipv6 enable
!
router bgp 4200000101
   router-id 10.0.0.101
   maximum-paths 8 ecmp 8
   bgp bestpath as-path multipath-relax
   neighbor SPINE peer group
   neighbor SPINE bfd
   neighbor interface Et49/1-52/1 peer-group SPINE remote-as 65000
   !
   address-family ipv4
      neighbor SPINE activate
      neighbor SPINE next-hop address-family ipv6 originate
      network 10.0.0.101/32
```

`ip routing ipv6 interfaces` 는 IPv4 주소가 없는 인터페이스로도 IPv4 패킷을 라우팅하게 하고, `next-hop address-family ipv6 originate` 가 RFC 8950 광고를 켠다. 문법은 벤더마다 다르지만 개념 요소는 같다. *IPv6 링크-로컬 이웃 발견, 확장 next-hop 기능 협상, 허용 ASN 제한, BFD, 루프백만 광고* 다.

=== 패브릭이 올바르게 섰는지 확인하기

FRR Leaf에서 Spine 4대와 세션이 맺어지고 원격 Leaf 루프백이 4-way ECMP로 설치됐는지 다음과 같이 확인한다.

```
leaf01# show bgp summary
IPv4 Unicast Summary:
BGP router identifier 10.0.0.101, local AS number 4200000101
Neighbor        V    AS   MsgRcvd MsgSent Up/Down State/PfxRcd PfxSnt
spine01(swp51)  4 65000      8124    8090 2d01h          130    132
spine02(swp52)  4 65000      8120    8091 2d01h          130    132
spine03(swp53)  4 65000      8119    8088 2d01h          130    132
spine04(swp54)  4 65000      8125    8092 2d01h          130    132

leaf01# show ip route 10.0.0.164/32
B>* 10.0.0.164/32 [20/0] via fe80::4638:39ff:fe00:51, swp51, 2d01h
  *                      via fe80::4638:39ff:fe00:52, swp52, 2d01h
  *                      via fe80::4638:39ff:fe00:53, swp53, 2d01h
  *                      via fe80::4638:39ff:fe00:54, swp54, 2d01h
```

IPv4 경로의 next-hop이 `fe80::` 링크-로컬 주소로 표시되는 것이 RFC 8950의 흔적이다. 커널 FIB에는 `ip route show 10.0.0.164` 로 보면 `nexthop via inet6 fe80::...` 형태로 들어간다. 점검 포인트는 세 가지다.

- *PfxRcd 가 모든 Spine에서 같은가*: 한 Spine만 적다면 그 Spine의 다른 Leaf 세션이 끊겼거나 필터가 다르다.
- *ECMP 경로 수가 Spine 수와 같은가*: 적다면 `multipath-relax`(Leaf마다 ASN이 다를 때 필수) 또는 `maximum-paths` 누락이다.
- *PfxSnt 가 기대값인가*: Leaf가 루프백 외의 경로(관리망, 서버 서브넷 전체)를 실수로 재분배하고 있지 않은지 본다.

=== 언더레이 수렴을 수치로 검증하기

설계 문서의 "링크 장애 시 1초 이내 수렴" 같은 목표는 실험으로 확인해야 한다. 흔한 방법은 서버 두 대 사이에 고정 속도의 UDP 흐름(예: `iperf3 -u -b 1G -l 1000`, 초당 약 12만 5천 패킷)을 보내 놓고 Spine 링크 하나를 끊은 뒤, 수신 측에서 잃어버린 패킷 수를 속도로 나누는 것이다. 손실 12,500개면 약 100 ms가 끊긴 셈이다. 이때 해시에 따라 끊긴 링크를 타지 않은 흐름은 손실이 0이므로, 흐름을 수십 개(출발지 포트를 바꿔) 동시에 보내 최악값을 봐야 한다.

#table(
  columns: (auto, auto, 1fr),
  [장애 감지 수단], [전형적 소요], [비고],
  [광 신호 손실(LoS) → 인터페이스 다운], [수 ms – 수십 ms], [carrier-delay·debounce 타이머 확인],
  [BFD 300 ms × 3], [약 900 ms], [링크는 살아 있지만 상대 CPU가 멈춘 경우 대비],
  [BGP hold timer 기본값], [90 – 180초], [BFD 없이 쓰면 안 되는 이유],
  [FIB 갱신(ECMP 멤버 제거)], [수 ms – 수백 ms], [경로 수와 ASIC 프로그래밍 방식에 따라 다름],
)

ECMP 그룹을 하드웨어에서 공유 객체로 관리하는 ASIC은 next-hop 하나를 빼는 동작이 경로 수와 무관하게 빠르다(BGP PIC와 같은 원리). 반대로 경로마다 next-hop을 따로 프로그래밍하면 Leaf 수천 대 규모에서 수 초가 걸릴 수 있으므로, 장비 선정 시 이 항목을 반드시 시험한다.


== 요약

- 동서 트래픽 증가와 STP의 한계가 3계층 구조를 Leaf–Spine으로 대체했다. 원리는 1953년 Clos 네트워크의 "작은 스위치를 여러 단으로" 아이디어다.
- Leaf–Spine의 규칙: 모든 Leaf는 모든 Spine에, 엔드포인트는 Leaf에만. 결과는 일정한 홉 수, Spine 수만큼의 ECMP, 수평 확장이다.
- 규모는 Spine radix가 정한다. 넘어서면 Pod와 Super-Spine 평면으로 5-stage를 만든다.
- 언더레이는 eBGP(RFC 7938, Spine 공통 ASN·Leaf 고유 ASN)가 대세이며, BGP Unnumbered(RFC 8950)로 링크 주소 관리를 없앤다. IGP + iBGP도 여전히 유효하다.
- 해시 ECMP는 엘리펀트 플로·낮은 엔트로피에 약하다. AI 패브릭은 DLB, 적응형 라우팅, 패킷 스프레이로 넘어가고 있다.
- AI 백엔드는 1:1 Rail-optimized, RoCEv2 + ECN/PFC가 현재의 표준이고, UEC 1.0과 800G/1.6T, CPO가 다음 세대를 이끈다.
- 패브릭 보안은 라우팅 인증·필터, CoPP, 관리 평면 분리, 구성 무결성이 기본이다.

#exercises(
  [3계층 구조에서 STP가 동서 트래픽 대역폭을 제한하는 이유를 설명하고, Leaf–Spine이 이를 어떻게 해결하는지 서술하라.],
  [Leaf가 48×25G 다운링크와 6×100G 업링크를 가질 때 오버서브스크립션 비율은? 1:1로 만들려면 업링크를 어떻게 바꿔야 하는가?],
  [64포트 Spine 4대로 구성한 3-stage 패브릭에서 Leaf의 업링크가 Spine당 1개일 때, 최대 Leaf 수와 Spine 1대 장애 시 남는 용량 비율을 구하라.],
  [RFC 7938에서 Spine들에 같은 ASN을 부여하는 이유를 AS-path 루프 방지 관점에서 설명하라.],
  [BGP Unnumbered가 IPv4 프리픽스를 IPv6 링크-로컬 next-hop으로 광고하는 원리(RFC 8950)를 설명하고, 보안상 추가로 필요한 통제를 두 가지 제시하라.],
  [해시 편극과 엘리펀트 플로 문제를 각각 정의하고 완화 기법을 하나씩 제시하라.],
  [RoCEv2 패브릭에서 ECN 임계치를 PFC 임계치보다 낮게 설정해야 하는 이유는? PFC 폭풍과 데드락의 차이도 설명하라.],
  [Rail-optimized 토폴로지가 일반 Leaf–Spine 대비 GPU 집합 통신에 유리한 이유를 설명하라.],
  [UEC 1.0의 전송 계층(UET)이 기존 RoCEv2와 다른 점을 세 가지 이상 설명하라.],
  [Spine 한 대의 OS 업그레이드를 무중단으로 수행하는 절차를 BGP 언더레이 기준으로 단계별로 작성하라.],
)
