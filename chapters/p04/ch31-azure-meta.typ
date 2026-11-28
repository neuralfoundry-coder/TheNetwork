#import "/style/theme.typ": *

= Azure와 Meta의 네트워크

#intro[
  - Microsoft의 VL2가 제시한 "평평한 데이터센터"와 위치/식별자 분리
  - 호스트 SDN의 핵심인 VFP, 그리고 이를 FPGA로 옮긴 Accelerated Networking·Azure Boost(MANA)
  - SWAN: 소프트웨어가 운영하는 데이터센터 간 WAN
  - Meta의 데이터센터 패브릭(F16), Express Backbone, Edge Fabric
  - 2024년 SIGCOMM 논문으로 공개된 Meta의 AI 학습용 RoCE 네트워크
]

앞 장에서 살펴본 AWS와 Google은 각자 "자체 하드웨어 + 중앙 제어"라는 공통 철학을 서로 다른 방식으로 구현했다. 이 장에서 다룰 두 회사는 조금 다른 출발점을 갖는다. Microsoft는 기업용 소프트웨어 회사로 출발해 *가상 네트워크를 고객에게 판매하는 퍼블릭 클라우드* 가 핵심 사업이 되었고, 따라서 망의 지능을 *호스트* 에 두는 방향으로 진화했다. Meta는 클라우드를 판매하지 않는다. 대신 30억 명이 넘는 사용자에게 피드·메시지·동영상을 보내고, 최근에는 수만 장의 GPU를 하나의 학습 작업에 묶어야 하는 회사다. 그래서 Meta의 망은 *자사 서비스 하나를 위한 극단적 단순화와 개방형 하드웨어* 로 요약된다. 두 회사 모두 연구 논문과 엔지니어링 블로그로 설계를 상세히 공개해 왔기 때문에, 이 장의 내용은 전부 공개 자료(NSDI·SIGCOMM 논문, 공식 문서, 엔지니어링 블로그)에 근거한다.

== VL2: 데이터센터를 하나의 거대한 스위치로

2009년 SIGCOMM에 발표된 Greenberg 등의 「VL2: A Scalable and Flexible Data Center Network」는 오늘날 하이퍼스케일 데이터센터 설계의 고전이다. 당시 일반적인 데이터센터는 액세스–집선–코어의 3계층 트리였고, 상위 계층으로 갈수록 오버서브스크립션이 1:5에서 1:240까지 커졌다. 그 결과 서버를 어느 랙에 두느냐가 성능을 좌우했고, 운영자는 서비스를 특정 집선 스위치 아래에 "가두어" 배치해야 했다. 이것은 *민첩성(agility)*, 즉 어떤 서버든 어떤 서비스에 할당할 수 있는 능력을 해친다.

VL2는 세 가지 아이디어로 이 문제를 풀었다.

+ *Clos 토폴로지와 Valiant Load Balancing(VLB)*: ToR–집선–중간(Intermediate) 스위치를 촘촘한 Clos로 연결하고, 각 플로를 무작위 중간 스위치로 튕겨 보낸다. 트래픽 행렬을 예측하지 않고도 어떤 패턴이든 비차단(non-blocking)에 가깝게 처리할 수 있다는 것이 VLB의 이론적 근거다. 실제 구현은 ECMP와 애니캐스트 주소로 이루어졌다.
+ *위치 주소(LA)와 애플리케이션 주소(AA)의 분리*: 스위치는 토폴로지 기반의 LA만 라우팅하고, 서버와 애플리케이션은 이동해도 바뀌지 않는 AA를 쓴다. 호스트의 에이전트가 AA 패킷을 목적지 ToR의 LA로 IP-in-IP 캡슐화한다.
+ *디렉터리 시스템*: AA→LA 매핑을 저장하는 확장형 디렉터리. ARP 브로드캐스트를 없애고 매핑 조회로 대체한다.

이 설계의 진짜 유산은 2번이다. "스위치는 단순한 L3 라우팅만, 가상화와 정책은 호스트가 캡슐화로" 라는 분업은 이후 Azure 가상 네트워크(VNet)의 기본 구조가 되었고, AWS의 Mapping Service, Google Andromeda의 Hoverboard와도 같은 계보에 있다. 측정 결과로도 VL2 프로토타입은 이론적 최대치의 94% 수준 처리량을 달성하고, 서비스 간 성능 격리를 보였다.

#table(
  columns: (auto, 1fr, 1fr),
  [항목], [전통적 3계층 트리], [VL2],
  [토폴로지], [트리, 상위로 갈수록 오버서브스크립션], [Clos, 균일한 고용량],
  [부하 분산], [STP·정적 경로], [VLB(ECMP + 애니캐스트)],
  [주소], [IP가 위치이자 식별자], [LA(위치)/AA(식별) 분리],
  [L2 브로드캐스트], [ARP 플러딩], [디렉터리 조회로 대체],
  [서버 배치], [트래픽 지역성을 고려해야 함], [어디에 두어도 동일 성능],
)

== VFP: 호스트에 사는 가상 스위치

퍼블릭 클라우드의 "네트워크 기능"은 대부분 고객이 보는 것이다. VNet, 서브넷, NSG(네트워크 보안 그룹), 로드 밸런서, NAT, 피어링, ExpressRoute 연결이 모두 정책으로 표현되고, 이 정책은 결국 *패킷이 VM을 떠나거나 들어오는 지점* 에서 집행되어야 한다. Microsoft는 이 집행점을 Hyper-V 호스트의 가상 스위치 확장으로 만들었고, 2017년 NSDI 논문 「VFP: A Virtual Switch Platform for Host SDN in the Public Cloud」(Firestone)로 공개했다.

VFP(Virtual Filtering Platform)는 OpenFlow 스타일의 매치-액션 테이블이지만, 클라우드 운영 경험에서 나온 몇 가지 차이점이 있다.

- *레이어(Layer) 모델*: 각 SDN 컨트롤러(VNet, SLB, ACL, 미터링 등)는 자기 레이어만 소유한다. 패킷은 레이어를 차례로 통과하며, 각 레이어 안에서 그룹과 규칙이 평가된다. 여러 팀이 독립적으로 정책을 프로그래밍해도 서로 충돌하지 않는다.
- *상태 기반 규칙*: 규칙은 플로 단위 상태를 가질 수 있다. 예를 들어 아웃바운드 연결을 허용하면 역방향 트래픽은 자동으로 허용된다.
- *헤더 변환(Header Transposition, HT)*: 액션을 "어떤 필드를 꺼내고(pop), 바꾸고(modify), 붙이는가(push)"의 조합으로 표준화한다. 캡슐화·NAT·VLAN 태깅이 모두 HT로 표현된다.
- *통합 플로 테이블(Unified Flow Table, UFT)*: 첫 패킷이 모든 레이어를 통과하며 만든 HT들을 하나의 복합 액션으로 합쳐 플로 캐시에 넣는다. 이후 패킷은 5-tuple 조회 한 번으로 처리된다. 이를 *exact-match flow caching* 이라 하며, 레이어가 아무리 많아도 정상 상태 비용이 일정하다.

논문에 따르면 VFP는 당시 이미 수백만 대의 호스트에서 동작하고 있었고, Azure의 모든 VM 트래픽이 이를 통과했다. 그런데 이 구조에는 명백한 한계가 있었다. 아무리 플로 캐싱을 해도 패킷을 처리하는 것은 *호스트 CPU 코어* 다. 40G, 50G NIC 시대가 되자 VM에 판매할 수 있는 CPU 코어를 네트워크 처리에 빼앗기는 비용과, 소프트웨어 경로의 지연·지터가 감당하기 어려워졌다.

== Accelerated Networking: FPGA SmartNIC

Microsoft의 해법은 2018년 NSDI 논문 「Azure Accelerated Networking: SmartNICs in the Public Cloud」(Firestone 외)에 나온다. 핵심은 VFP의 의미론은 그대로 두고, *UFT의 패스트 패스만 하드웨어로 옮기는 것* 이다. 하드웨어 버전의 플로 테이블을 GFT(Generic Flow Table)라 부른다.

#fig("/figures/p04/ch31-vfp-accelnet.svg", [VFP 슬로 패스(첫 패킷)와 SmartNIC 패스트 패스. VM은 SR-IOV VF로 NIC에 직접 연결된다.], width: 95%)

동작 순서는 다음과 같다.

+ VM에는 SR-IOV 가상 기능(VF)이 직접 할당된다. 하이퍼바이저를 우회하므로 지연이 크게 줄어든다.
+ 새 플로의 첫 패킷은 GFT에서 미스가 나고 호스트의 VFP로 올라간다(예외 경로).
+ VFP가 모든 레이어를 평가해 복합 HT를 만들고, 이를 FPGA의 GFT에 내려 쓴다.
+ 이후 패킷은 FPGA가 직접 캡슐화·NAT·ACL을 수행하고 ToR로 내보낸다.

왜 ASIC이 아니라 FPGA였을까? 논문은 이 선택을 길게 논증한다. 클라우드 SDN 기능은 매년 바뀌는데 ASIC은 설계에서 배포까지 수년이 걸린다. 멀티코어 SoC 기반 SmartNIC은 프로그래밍은 쉽지만 고속에서 지연과 전력이 불리하다고 판단했다. FPGA는 재프로그래밍이 가능하면서도 라인 레이트 파이프라인을 만들 수 있다. Microsoft는 이미 Bing 검색 가속용으로 데이터센터에 FPGA를 대량 배치한 경험(Catapult 프로젝트)이 있었고, 이것이 결정에 큰 역할을 했다. 논문은 VM 간 지연이 소프트웨어 경로 대비 크게 줄고 지연 꼬리(tail)가 안정된 결과를 보고한다.

고객 입장에서 Accelerated Networking은 VM NIC의 옵션 하나다. 대부분의 최신 VM 크기에서 기본 활성화되며, 게스트 OS에는 합성 NIC(netvsc)와 VF(과거 Mellanox mlx4/mlx5, 현재 MANA)가 *본딩* 된 형태로 보인다. VF가 서비스 중 유지보수로 잠시 사라져도 합성 경로로 트래픽이 넘어가는 구조다.

```sh
# Azure CLI: 가속 네트워킹을 켠 NIC 생성
$ az network nic create -g rg-net -n vm1-nic \
    --vnet-name vnet-prod --subnet app \
    --accelerated-networking true

# 게스트(Linux)에서 확인: 합성 NIC + VF가 함께 보인다
$ ip -br link
eth0     UP   00:0d:3a:xx:xx:xx
enP30832s1 UP 00:0d:3a:xx:xx:xx   # VF, 같은 MAC
$ ethtool -S eth0 | grep vf_
     vf_rx_packets: 18273611
     vf_tx_packets: 17022841
```

`vf_rx_packets` 가 증가하지 않는다면 트래픽이 하드웨어 경로가 아니라 합성 경로로 흐르고 있다는 뜻이다. 성능 문제를 진단할 때 가장 먼저 볼 지표다.

== Azure Boost와 MANA

Accelerated Networking이 "네트워크 패스트 패스"만 옮겼다면, 2023년 발표된 *Azure Boost* 는 AWS Nitro와 비슷하게 *가상화 기능 전체를 호스트 밖의 전용 하드웨어로* 옮기는 방향이다. Microsoft Learn 문서에 따르면 Azure Boost는 네트워크와 스토리지 처리를 전용 오프로드 카드(FPGA와 ARM 코어 결합)로 옮기며, 그 네트워크 인터페이스가 *MANA(Microsoft Azure Network Adapter)* 다.

#table(
  columns: (auto, 1fr, 1fr),
  [구분], [Accelerated Networking (1세대)], [Azure Boost + MANA],
  [오프로드 범위], [VFP 패스트 패스(GFT)], [네트워크·스토리지·호스트 에이전트 일부],
  [게스트 드라이버], [Mellanox mlx4/mlx5 VF], [MANA 전용 드라이버(Linux 업스트림, Windows)],
  [공개 성능], [VM당 수십 Gbps], [VM당 최대 200 Gbps 네트워크(문서 기준), 원격 스토리지 IOPS 향상],
  [DPDK], [mlx 기반 PMD], [MANA PMD 지원],
)

운영자 입장에서 중요한 점은 *게스트 드라이버 의존성* 이다. MANA는 Linux 커널 5.15 이후 업스트림에 포함되었지만, 오래된 커스텀 이미지나 특정 DPDK 버전을 쓰는 NVA(네트워크 가상 어플라이언스)는 Boost 지원 VM 크기로 옮길 때 드라이버를 반드시 검증해야 한다. 드라이버가 없으면 VM은 부팅되지만 합성 경로만 사용하게 되어 성능이 크게 떨어진다.

== SWAN: 소프트웨어가 운영하는 WAN

데이터센터 사이의 WAN은 데이터센터 내부와 성격이 다르다. 대륙 간 회선은 비싸고, 증설에 몇 달에서 몇 년이 걸린다. 그런데 전통적인 MPLS-TE 기반 WAN은 각 라우터가 분산적으로 경로를 잡기 때문에 평균 이용률이 30–40%에 머무르기 일쑤였다. 2013년 SIGCOMM 논문 「Achieving High Utilization with Software-Driven WAN」(Hong 외)은 Microsoft의 해법인 SWAN을 소개했다. 같은 해 Google은 B4를 발표했는데, 두 논문은 "중앙 TE로 WAN 이용률을 끌어올린다"는 같은 문제를 거의 동시에 푼 쌍둥이라 할 만하다.

SWAN의 핵심 아이디어는 다음과 같다.

- *서비스 브로커*: 데이터센터 간 트래픽을 보내는 서비스(복제, 백업, 대화형 트래픽)는 브로커에 수요를 보고하고, 할당받은 만큼만 보낸다. 즉 *망이 호스트의 송신량을 통제* 한다.
- *우선순위 클래스*: 대화형(interactive) > 탄력적(elastic) > 백그라운드. 대화형 트래픽을 먼저 배치하고, 남은 용량에 나머지를 채운다.
- *중앙 컨트롤러의 LP 기반 할당*: 전 세계 토폴로지와 수요를 보고 경로와 비율을 계산해 라우터에 내려 보낸다.
- *혼잡 없는 업데이트(congestion-free update)*: 경로를 바꾸는 중간 상태에서 링크가 넘치지 않도록, 각 링크 용량의 일부(scratch capacity, 예: 10%)를 비워 두고 여러 단계로 나누어 전환한다.

논문은 실측 트래픽 시뮬레이션에서 SWAN이 기존 MPLS-TE 대비 처리량을 크게 높여 이론적 최적치에 근접(98% 수준)함을 보였다. 이후 Microsoft는 WAN 장애 사례, 용량 계획, 광계층 연동 등에 관한 후속 연구(예: 광 링크 용량을 신호 품질에 따라 동적으로 조절하는 RADWAN 등)를 이어서 발표했다.

#fig("/figures/p04/ch31-swan-ebb.svg", [중앙 TE 컨트롤러가 수요(SWAN의 브로커)와 토폴로지(EBB의 Open/R)를 받아 여러 경로에 비율로 트래픽을 배분하는 공통 구조], width: 95%)

#note("B4와 SWAN의 차이")[
  두 시스템 모두 중앙 TE를 쓰지만, B4는 OpenFlow 기반 자체 스위치와 사이트 단위 집계를 강조했고, SWAN은 *호스트 송신량까지 브로커로 제어* 하는 점과 *혼잡 없는 업데이트 절차* 를 정형화한 점이 특징이다. 시험에 자주 나오는 비교 포인트다.
]

== Azure 고객이 보는 네트워크

내부 구조는 결국 고객이 쓰는 기능으로 드러난다. 앞의 계층을 고객 API에 대응시키면 다음과 같다.

#table(
  columns: (auto, 1fr, auto),
  [고객 기능], [내부 구현 계층], [비고],
  [VNet·서브넷], [VFP VNET 레이어 캡슐화(VXLAN 계열)], [주소 공간은 고객 소유],
  [NSG], [VFP ACL 레이어, 상태 기반], [첫 패킷에서 평가],
  [Azure Load Balancer], [Ananta 계열 SLB + 호스트 NAT(DSR)], [SIGCOMM 2013 Ananta 논문],
  [Virtual WAN·ExpressRoute], [MSEE 엣지 라우터, 백본], [BGP 피어링],
  [Accelerated Networking], [GFT/MANA 하드웨어 패스트 패스], [VM 옵션],
)

Azure Load Balancer의 뿌리인 Ananta(SIGCOMM 2013, Patel 외)도 같은 철학이다. 전용 하드웨어 로드밸런서 대신 수평 확장되는 Mux 풀이 인바운드 패킷을 받아 캡슐화해 호스트로 보내고, 응답은 호스트 에이전트가 직접 클라이언트로 돌려보낸다(Direct Server Return). 아웃바운드 SNAT도 호스트에서 처리해 Mux 부하를 줄인다. "호스트를 최대한 일하게 하라"는 VL2 이후의 일관된 원칙이다.

```sh
# 유효 보안 규칙: VFP ACL 레이어에 실제로 프로그래밍된 결과를 보는 창구
$ az network nic list-effective-nsg -g rg-net -n vm1-nic -o table
# 유효 경로: 사용자 정의 경로(UDR)·BGP·시스템 경로의 최종 결합
$ az network nic show-effective-route-table -g rg-net -n vm1-nic -o table
```

=== Ananta 패킷 흐름 따라가기

#fig("/figures/p04/ch31-ananta.svg", [Ananta 계열 L4 로드밸런서: 라우터 ECMP가 VIP 트래픽을 Mux 풀에 뿌리고, Mux는 IP-in-IP로 DIP 호스트에 전달, 응답은 호스트 에이전트가 DSR로 직접 반환], width: 95%)

Ananta의 동작을 단계별로 보면 "어디서 상태를 가지는가"가 분명해진다.

+ *VIP 광고*: Mux들은 BGP로 같은 VIP(/32)를 라우터에 광고한다. 라우터는 ECMP로 패킷을 Mux들에 해시 분산한다. Mux 하나가 죽으면 BGP 세션이 끊겨 자동으로 빠진다.
+ *DIP 선택*: Mux는 5-튜플 해시로 백엔드 DIP를 고르고, 해당 연결을 플로 테이블에 기록한다. 백엔드 집합이 바뀌어도 기존 연결은 같은 DIP로 간다.
+ *캡슐화*: Mux는 원 패킷을 IP-in-IP로 감싸 DIP가 있는 호스트로 보낸다. 바깥 헤더 목적지는 호스트, 안쪽은 그대로 VIP다.
+ *호스트 에이전트*: 호스트(오늘날의 VFP)가 캡슐을 벗기고 VIP→DIP NAT를 수행해 VM에 넘긴다.
+ *DSR 반환*: VM의 응답은 호스트에서 DIP→VIP 역 NAT를 거쳐 Mux를 *거치지 않고* 라우터로 바로 나간다. 응답 트래픽이 요청보다 훨씬 큰 웹 서비스에서 Mux 용량을 크게 아낀다.
+ *SNAT*: 아웃바운드 연결은 호스트가 Ananta 관리자에게 포트 범위를 미리 할당받아 처리한다. 이 "포트 할당" 개념이 오늘날 Azure SNAT 포트 고갈 문제의 뿌리다.

논문에 따르면 이 설계로 Mux는 패킷의 일부(인바운드)만 처리하고, 상태 대부분은 수만 대 호스트에 흩어진다. 수평 확장과 장애 격리는 쉬워지지만, 연결 추적이 Mux와 호스트 양쪽에 걸쳐 있어 Mux 풀 변경 시 일부 연결이 다른 Mux로 해시되는 문제가 남는다. 이를 줄이려 Mux 간 플로 상태 공유와 일관 해싱이 쓰인다. 같은 문제와 해법은 Meta의 Katran, Google의 Maglev에서도 반복된다(35장 참조).

== Azure 가상망을 코드로 다루기

Azure의 내부 계층을 이해했다면 이제 고객 측 구성을 코드로 표현해 보자. 다음은 국내 서비스에서 흔한 "허브-스포크 + NAT Gateway + Private Endpoint" 구성을 Terraform(azurerm 4.x)으로 축약한 것이다.

```hcl
resource "azurerm_virtual_network" "hub" {
  name                = "vnet-hub-krc"
  location            = "koreacentral"
  resource_group_name = azurerm_resource_group.net.name
  address_space       = ["10.0.0.0/20"]
}

resource "azurerm_subnet" "app" {
  name                 = "snet-app"
  resource_group_name  = azurerm_resource_group.net.name
  virtual_network_name = azurerm_virtual_network.hub.name
  address_prefixes     = ["10.0.1.0/24"]
  private_endpoint_network_policies = "Enabled"   # PE에도 NSG/UDR 적용
}

# 아웃바운드 SNAT를 LB 대신 NAT Gateway로: 공인 IP당 64,512 포트
resource "azurerm_nat_gateway" "egress" {
  name                    = "ng-app"
  location                = "koreacentral"
  resource_group_name     = azurerm_resource_group.net.name
  sku_name                = "Standard"
  idle_timeout_in_minutes = 4
}
resource "azurerm_subnet_nat_gateway_association" "app" {
  subnet_id      = azurerm_subnet.app.id
  nat_gateway_id = azurerm_nat_gateway.egress.id
}

resource "azurerm_network_security_group" "app" {
  name                = "nsg-app"
  location            = "koreacentral"
  resource_group_name = azurerm_resource_group.net.name
  security_rule {
    name                       = "allow-https-from-agw"
    priority                   = 100
    direction                  = "Inbound"
    access                     = "Allow"
    protocol                   = "Tcp"
    source_address_prefix      = "10.0.2.0/24"   # Application Gateway 서브넷
    source_port_range          = "*"
    destination_address_prefix = "*"
    destination_port_range     = "443"
  }
}

# 스토리지를 공용 엔드포인트 대신 VNet 사설 IP로
resource "azurerm_private_endpoint" "blob" {
  name                = "pe-st-blob"
  location            = "koreacentral"
  resource_group_name = azurerm_resource_group.net.name
  subnet_id           = azurerm_subnet.app.id
  private_service_connection {
    name                           = "psc-blob"
    private_connection_resource_id = azurerm_storage_account.data.id
    subresource_names              = ["blob"]
    is_manual_connection           = false
  }
  private_dns_zone_group {
    name                 = "default"
    private_dns_zone_ids = [azurerm_private_dns_zone.blob.id]
  }
}
```

각 리소스가 내부 어디에 대응하는지 정리하면 다음과 같다.

#table(
  columns: (auto, 1fr, 1fr),
  [리소스], [내부 구현(앞 절 대응)], [흔한 실수],
  [VNet 피어링], [VFP VNET 레이어 매핑 테이블 확장], [주소 중복, 전이 라우팅 기대(피어링은 비전이)],
  [NSG], [VFP ACL 레이어], [서비스 태그 대신 IP 하드코딩],
  [UDR], [VFP 라우팅 레이어], [0.0.0.0/0을 NVA로 보내며 대칭성 깨짐],
  [NAT Gateway], [호스트 SNAT의 전용 공인 IP 풀], [LB 아웃바운드 규칙과 혼용],
  [Private Endpoint], [VNet 안 NIC + 서비스 측 Private Link 매핑], [사설 DNS 영역 미연결로 공인 IP 해석],
)

마지막 행은 국내 현장에서 특히 자주 만나는 문제다. Private Endpoint를 만들어도 `privatelink.blob.core.windows.net` 사설 DNS 영역이 VNet(또는 온프레미스 DNS 전달자)에 연결되지 않으면 클라이언트는 여전히 공인 IP를 받는다. 트래픽이 사설 경로로 갈 거라 믿고 스토리지 방화벽에서 공용 접근을 막는 순간 장애가 난다.

=== Network Watcher로 진단하기

```sh
# 1) VM에서 목적지까지 다음 홉: UDR·피어링·게이트웨이 중 무엇이 선택되는가
$ az network watcher show-next-hop -g rg-net --vm vm1 \
    --source-ip 10.0.1.4 --dest-ip 10.20.0.10 -o table

# 2) IP 흐름 검증: 이 5-튜플을 어떤 NSG 규칙이 허용/거부하는가
$ az network watcher test-ip-flow -g rg-net --vm vm1 --direction Outbound \
    --protocol TCP --local 10.0.1.4:50000 --remote 10.20.0.10:443

# 3) 연결 문제 해결: 홉별 지연과 실패 지점
$ az network watcher test-connectivity -g rg-net --source-resource vm1 \
    --dest-address st-data.blob.core.windows.net --dest-port 443

# 4) Private Endpoint DNS 확인: privatelink CNAME과 사설 IP가 보여야 정상
$ nslookup st-data.blob.core.windows.net
```

`show-next-hop` 은 VFP 라우팅 레이어의 결정을, `test-ip-flow` 는 ACL 레이어의 결정을 그대로 보여 주는 창구라고 생각하면 된다. 문제를 계층별로 쪼개 "주소 해석 → 경로 → 정책 → 목적지" 순으로 확인하는 습관이 진단 시간을 줄인다.

== Meta 데이터센터 패브릭

Meta(당시 Facebook)는 2014년 엔지니어링 블로그 「Introducing data center fabric」(Andreyev)에서 클러스터 중심 설계를 버리고 *Pod 기반 패브릭* 으로 옮긴다고 발표했다. 이전에는 수백 개 랙을 대형 섀시 클러스터 스위치 몇 대로 묶었는데, 클러스터 스위치가 커질수록 공급사가 제한되고 장애 영향 범위가 커졌다.

새 구조는 다음과 같다.

- *Pod*: 48개 랙의 ToR과 4대의 패브릭 스위치로 구성된 작은 단위. 각 ToR은 4×40G 업링크를 가진다.
- *스파인 플레인*: 4개 플레인, 각 플레인당 최대 48대 스파인 스위치. 각 Pod의 n번째 패브릭 스위치는 n번째 플레인의 모든 스파인에 연결된다.
- *엣지 Pod*: 외부(백본) 연결 전용 Pod를 분리해 남북 트래픽 용량을 독립적으로 증설한다.
- *BGP 전용 L3*: 모든 계층이 BGP로 라우팅하고, 중앙 컨트롤러는 필요할 때 경로를 덮어쓰는(override) 역할만 한다.

2019년에는 400G 시대를 대비한 *F16* 패브릭과 *Minipack* 스위치를 공개했다. F16은 플레인 수를 16개로 늘리고, 각 랙이 4×100G가 아닌 16×100G 단위로 연결되도록 했다. 대형 섀시 대신 단일 칩(12.8T급) 기반의 작은 스위치를 대량으로 쓰는 것이 핵심이다. 같은 해 데이터센터 간 연결을 위해 공개한 *Fabric Aggregator* 역시 대형 섀시 대신 Wedge 100S 같은 작은 스위치를 여러 대 묶어 분산 집선 노드를 만든다. Meta는 이 하드웨어 설계를 OCP(Open Compute Project)에 기여했고, 스위치 OS로는 자체 개발한 FBOSS를, 라우팅에는 자체 링크 상태 프로토콜 데몬 *Open/R* 을 사용한다.

#table(
  columns: (auto, auto, 1fr),
  [세대], [공개 연도], [특징],
  [클러스터(4-post)], [\~2013], [대형 섀시 클러스터 스위치, 장애 반경 큼],
  [데이터센터 패브릭], [2014], [Pod(48랙) + 4 스파인 플레인, 40G],
  [F16 + Minipack], [2019], [16 플레인, 100G 링크, 단일 칩 스위치],
  [Fabric Aggregator], [2018–2019], [분산형 DC 간 집선, 소형 스위치 조합],
  [AI 백엔드 패브릭], [2022–2024], [GPU 전용 RoCE 2단 Clos, 프론트엔드와 분리],
)

== Express Backbone과 Edge Fabric

Meta는 2017년 「Building Express Backbone」 글에서 *데이터센터 간 트래픽(EBB)* 과 *사용자 대상 트래픽(클래식 백본)* 을 물리적으로 분리했다고 밝혔다. 데이터센터 간 복제·캐시 채우기 트래픽이 폭증하면서 사용자 트래픽과 같은 망에서 경쟁하는 것이 위험해졌기 때문이다. EBB는 다음 요소로 구성된다.

- *Open/R* 이 각 라우터에서 IGP 역할(토폴로지·링크 상태 배포)을 한다.
- 중앙 *TE 컨트롤러* 가 수요 행렬과 토폴로지로 경로를 계산하고, MPLS 기반 LSP를 각 라우터의 에이전트를 통해 설치한다.
- 트래픽을 우선순위 클래스(gold/silver/bronze 등)로 나누고, 장애 시 하위 클래스부터 희생한다.
- 컨트롤러가 죽어도 분산 경로(Open/R 기반 최단 경로)로 계속 동작하는 *하이브리드* 구조. 중앙 제어의 효율과 분산 제어의 생존성을 동시에 잡는다.

반대편 끝, 즉 인터넷과 맞닿은 지점에는 *Edge Fabric* 이 있다. 2017년 SIGCOMM 논문 「Engineering Egress with Edge Fabric」(Schlinker 외)에 따르면 Meta의 PoP는 수많은 ISP·IXP와 피어링하는데, BGP는 *용량과 성능을 모른다*. BGP 최선 경로(대개 사설 피어링)가 포화돼도 BGP는 계속 그 경로를 고른다. Edge Fabric은 각 PoP에서 다음을 반복한다.

+ BMP로 라우터의 모든 BGP 경로를, sFlow/IPFIX로 프리픽스별 트래픽량을 수집한다.
+ 프리픽스별 예상 트래픽을 최선 경로에 배치했을 때 넘치는 인터페이스를 찾는다.
+ 넘치는 트래픽 일부를 차선 경로로 옮기도록, *BGP 주입(높은 LOCAL_PREF를 가진 경로 광고)* 으로 라우터의 결정을 덮어쓴다.
+ 측정용 트래픽 일부를 다른 경로로 보내 실제 성능(RTT·처리량)을 비교하고 결과를 반영한다.

라우터를 교체하지 않고, 표준 BGP만으로 SDN 효과를 낸 점이 Edge Fabric의 영리함이다. 33장에서 다룰 피어링 경제학과도 직결된다. Google의 Espresso(30장)는 같은 문제를 패킷 처리를 호스트로 옮기는 방식으로 풀었다는 점과 비교해 보자.

```text
# Edge Fabric식 경로 주입 개념(표준 BGP 광고, 개념 예시)
neighbor 10.0.0.1 (PoP 라우터)  ← 컨트롤러가 iBGP로 광고
  prefix 203.0.113.0/24  next-hop 198.51.100.9 (Transit-B)
  local-preference 900     # 최선 경로(PNI-A, LP 100)보다 높게
  community 65000:999      # "컨트롤러 주입" 표식, 감사·회수용
```

== AI 학습을 위한 RoCE 네트워크

2024년 SIGCOMM에서 Meta는 「RDMA over Ethernet for Distributed AI Training at Meta Scale」(Gangidi 외)을 발표했다. Llama 3 학습에 쓰인 두 개의 24K GPU 클러스터 중 하나는 RoCE, 하나는 InfiniBand로 구축되었고, 대형 모델 학습에서 두 방식 모두 비슷한 성능을 낼 수 있다는 것이 Meta의 발표 내용이다. 이 논문은 이더넷이 AI 백엔드망의 표준으로 자리 잡는 과정에서 가장 많이 인용되는 실무 문서다.

#fig("/figures/p04/ch31-meta-ai-fabric.svg", [Meta AI Zone 구조(SIGCOMM 2024 논문 기반 개념도). 랙 스위치(RTSW)와 클러스터 스위치(CTSW)의 2단 Clos, 존 간에는 ATSW.], width: 95%)

=== 프론트엔드와 백엔드의 분리

GPU 서버는 두 개의 망에 연결된다. *프론트엔드망* 은 일반 데이터센터 패브릭으로 데이터 로딩, 체크포인트, 로깅을 담당한다. *백엔드망* 은 GPU 간 집합 통신(AllReduce, AllGather 등) 전용으로, GPU당 400G NIC 하나가 연결된다. 백엔드는 RTSW(랙)–CTSW(클러스터)의 2단 Clos로 구성된 *AI Zone* 을 기본 단위로 하고, 여러 존을 ATSW(Aggregator Training Switch) 계층으로 엮어 더 큰 작업을 수용한다. 존을 넘는 통신은 오버서브스크립션이 있기 때문에 스케줄러가 작업을 가급적 한 존에 배치하도록 *토폴로지 인지 스케줄링* 을 한다.

=== 라우팅: ECMP의 한계와 개선

AI 트래픽은 *엘리펀트 플로가 적고 크다*. 수천 개의 짧은 플로를 가정한 ECMP 해싱은 소수의 큰 플로가 같은 링크에 몰리면 극심한 불균형을 낳는다. 논문은 단계적 개선을 설명한다.

#table(
  columns: (auto, 1fr, auto),
  [단계], [방식], [효과·문제],
  [기본 ECMP], [5-tuple 해시], [엔트로피 부족으로 충돌, 성능 편차 큼],
  [경로 고정(path pinning)], [목적지 슬라이스별 고정 경로], [부분 랙 할당·장애 시 불균형],
  [E-ECMP + QP 확장], [RoCE 헤더의 QP(큐 페어) 필드를 해시에 포함, 집합 통신 라이브러리가 QP를 여러 개 사용], [큰 개선, 작업에 따라 튜닝 필요],
)

=== 혼잡 제어: DCQCN을 끄다

가장 놀라운 결과는 혼잡 제어다. RoCE의 표준적인 혼잡 제어는 ECN 기반 DCQCN인데, Meta는 400G 배포에서 *DCQCN을 사용하지 않고* PFC(우선순위 흐름제어)와 *집합 통신 라이브러리(NCCL) 수준의 수신자 주도 흐름 제어* 에 의존한다고 밝혔다. 수신 측이 버퍼가 준비되었을 때만 송신 측에 전송 허가(CTS)를 보내는 방식이라 망으로 들어가는 트래픽 자체가 제한된다. 여기에 스위치의 깊은 버퍼를 활용해 일시적 혼잡을 흡수한다. 이는 일반적인 데이터센터 교과서 설명과 다른, 특정 워크로드(대형 학습)에 최적화된 선택임을 유의해야 한다.

```text
# RoCE 백엔드 스위치 설정에서 점검할 일반 항목(벤더 중립 개념 예시)
qos:
  roce_traffic_class: 3        # RoCE 데이터
  pfc: enabled on TC3          # 무손실 클래스
  pfc_watchdog: enabled        # PFC 데드락·폭풍 감지 시 큐 드롭
  ecn: marking on TC3 (모니터링용 유지 가능)
  buffer: lossless pool 비중 확대
ecmp:
  hash_fields: [src_ip, dst_ip, udp_sport, roce_dest_qp]
```

#practice("국내 GPU 클러스터와 이더넷 백엔드")[
  국내에서도 대형 언어 모델 학습용 GPU 클러스터 구축이 활발하다. 네이버는 HyperCLOVA X 학습 인프라를, KT·SK텔레콤 등은 GPU 클라우드와 AI 데이터센터 사업을 공개적으로 발표해 왔다. 개별 기업의 내부 설계는 공개되지 않았지만, 공개 발표와 장비사 사례에서 반복되는 실무 교훈은 Meta 논문과 일치한다. (1) 백엔드망을 프론트엔드와 물리적으로 분리하고, (2) 랙 단위가 아니라 *작업 단위* 로 성능을 측정하며(NCCL 테스트의 busbw), (3) PFC 워치독과 링크 플랩 감시를 반드시 켠다. 특히 수백 개 링크 중 *하나의 불량 광모듈* 이 전체 학습 작업을 느리게 만드는 "꼬리 링크" 문제가 흔하므로, 광 수신 전력(DOM)과 FEC 정정 카운터를 수집해 선제 교체하는 운영 체계가 중요하다.
]


== SONiC: 스위치 OS의 개방

Microsoft의 또 다른 큰 기여는 스위치 소프트웨어다. 2016년 OCP에 공개된 *SONiC(Software for Open Networking in the Cloud)* 은 Debian Linux 위에서 각 기능(BGP, LLDP, SNMP, 동기화 에이전트)을 컨테이너로 돌리고, 모든 상태를 Redis 기반 데이터베이스에 모으는 구조다. 하드웨어 차이는 *SAI(Switch Abstraction Interface)* 라는 표준 API가 흡수한다. 칩 벤더가 SAI 구현을 제공하면 같은 SONiC 이미지가 여러 벤더의 ASIC에서 동작한다. 2022년 SONiC은 Linux Foundation 프로젝트가 되었고, 현재 Azure의 대부분 데이터센터 스위치와 많은 통신사·클라우드가 이를 사용한다.

#table(
  columns: (auto, 1fr),
  [구성 요소], [역할],
  [CONFIG_DB], [운영자 의도(포트, VLAN, BGP 이웃 등) 저장],
  [APPL_DB], [라우팅 데몬(FRR) 등이 계산한 애플리케이션 상태],
  [ASIC_DB], [SAI 객체로 변환된 하드웨어 프로그래밍 상태],
  [orchagent], [APPL_DB → ASIC_DB 변환 오케스트레이터],
  [syncd], [ASIC_DB를 SAI 호출로 칩에 반영],
  [bgp 컨테이너], [FRRouting 기반 BGP],
)

데이터베이스 중심 구조는 운영 자동화에 유리하다. 장애가 나면 "의도(CONFIG_DB) → 계산(APPL_DB) → 하드웨어(ASIC_DB)" 중 어디서 어긋났는지를 단계별로 비교할 수 있다.

```sh
# SONiC CLI 예시
admin@sonic:~$ show interfaces status | head -5
admin@sonic:~$ show ip bgp summary
admin@sonic:~$ sonic-db-cli APPL_DB keys "ROUTE_TABLE:10.1.*"
admin@sonic:~$ sudo config bgp shutdown neighbor 10.0.0.57   # 유지보수 전 트래픽 배출
```

Meta의 FBOSS도 비슷한 문제를 다른 방식으로 푼다. FBOSS는 단일 에이전트(wedge_agent)가 칩 SDK를 직접 다루고, 설정은 중앙 시스템이 생성한 전체 상태를 통째로 적용하는 방식이다. Meta는 2018년 SIGCOMM 논문 「FBOSS: Building Switch Software at Scale」에서 스위치를 "서버처럼" 운영하는 문화, 즉 잦은 배포와 자동화된 테스트, 대규모 단계적 롤아웃을 강조했다.

== Open/R과 Meta의 라우팅 운영

Open/R은 Meta가 2017년 공개하고 오픈소스로 발표한 라우팅 플랫폼이다. 전통적인 OSPF·IS-IS와 같은 링크 상태 방식이지만, 프로토콜 확장이 필요할 때 표준화 과정을 기다리지 않도록 *키-값 저장소(KvStore)* 위에 구현했다. 각 노드가 인접 정보와 프리픽스를 KvStore에 게시하면 그것이 전 망에 플러딩되고, 각 노드가 SPF를 계산해 FIB를 프로그래밍한다. 링크 지표에 RTT를 쓰거나, 임의의 키(예: 노드의 배출 상태)를 함께 배포하는 식의 확장이 쉽다.

```text
# Open/R 운영 CLI(breeze) 개념 예시
$ breeze kvstore adj          # 인접 노드와 지표
$ breeze decision routes      # 계산된 경로
$ breeze fib list             # FIB에 설치된 결과
$ breeze kvstore keys --prefix "prefix:"
```

Meta는 이러한 도구 위에 *배출(drain)* 을 일상 운영의 기본 동작으로 둔다. 스위치나 링크를 고치기 전 지표를 올려 트래픽을 빼고, 작업 후 검증 단계를 거쳐 복귀시키는 과정이 자동화되어 있다. 2021년 10월 4일 Meta 전 서비스가 약 6시간 중단된 사건은 이 운영 체계의 반대면을 보여 준다. Meta의 공식 사후 분석에 따르면, 백본 용량 점검을 위한 명령이 의도치 않게 전 세계 백본 연결을 끊었고, 감사 도구의 버그가 이를 막지 못했다. 백본이 끊기자 DNS 서버가 데이터센터와 통신할 수 없다고 판단해 BGP 광고를 철회했고, 외부에서 Meta의 DNS에 도달할 수 없게 되었다. 원격 관리망마저 같은 인프라에 의존한 탓에 엔지니어들이 데이터센터에 물리적으로 출입해 복구해야 했다.

#note("2021년 Meta 장애의 교훈")[
  (1) 변경 감사 도구 자체도 테스트 대상이다. (2) 건강 검사에 따라 자동으로 BGP를 철회하는 로직은 "전부가 동시에 건강하지 않은" 상황을 고려해야 한다. (3) 대역 외(out-of-band) 관리망은 운영망과 독립된 경로·인증 체계를 가져야 한다. (4) 물리 보안 절차가 비상 복구 시간을 늘릴 수 있으므로 비상 출입 절차를 미리 훈련해 둔다.
]

== Azure 글로벌 망과 엣지

Azure는 공식 문서에서 자사 WAN을 60개 이상의 리전과 190개 이상의 엣지 PoP를 잇는 대규모 사설망으로 소개한다(수치는 문서 시점마다 갱신된다). 고객 관점에서 이 백본을 쓰는 방식은 크게 세 가지다.

#table(
  columns: (auto, 1fr, 1fr),
  [방식], [설명], [국내 사용 시 고려],
  [ExpressRoute], [고객 망과 MSEE 라우터를 전용회선으로 연결, BGP로 사설·Microsoft 피어링], [국내 피어링 위치(서울·부산)와 통신사 파트너 선택],
  [라우팅 기본 설정(Microsoft 네트워크)], [인터넷 트래픽을 가장 가까운 PoP에서 받아 백본으로 운반], [Cold-potato 라우팅, 해외 리전 접속 지연 개선],
  [Azure Front Door], [글로벌 L7 애니캐스트 엣지, WAF·캐시], [국내 사용자 대상 서비스의 엣지 종단],
)

ExpressRoute의 *Microsoft 피어링* 과 *사설 피어링* 을 구분하는 것은 설계 문제의 단골이다. 사설 피어링은 VNet의 사설 주소로, Microsoft 피어링은 Microsoft 365 같은 공용 서비스의 공인 프리픽스로 연결된다. 두 피어링 모두 BGP 커뮤니티로 리전·서비스별 프리픽스를 구분할 수 있으므로, 고객 측 라우터에서 필요한 커뮤니티만 수용하도록 필터링하는 것이 정석이다.

```text
! 고객 라우터 측 ExpressRoute Microsoft 피어링: 한국 중부 리전 프리픽스만 수용(개념 예시)
ip community-list standard AZ-KR-CENTRAL permit 12076:51060
route-map FROM-MSFT permit 10
 match community AZ-KR-CENTRAL
route-map FROM-MSFT deny 100
router bgp 65010
 neighbor 192.0.2.2 remote-as 12076
 neighbor 192.0.2.2 route-map FROM-MSFT in
 neighbor 192.0.2.2 maximum-prefix 4000 90
```

(커뮤니티 값은 Microsoft 문서의 리전별 BGP 커뮤니티 표에서 최신 값을 확인해야 한다. 위 값은 형식을 보여 주는 예시다.)

=== ExpressRoute 회선 설계 패턴

ExpressRoute 회선 하나는 이미 *두 개의 BGP 세션* (MSEE 기본·보조 라우터)으로 구성된다. 그러나 이 이중화는 같은 피어링 위치, 대개 같은 통신사 회선 안에서의 이중화다. 국내 기업이 흔히 겪는 문제는 "회선은 두 개인데 장애는 동시에 난다"는 것이다.

#table(
  columns: (auto, 1fr, 1fr),
  [패턴], [구성], [보호하는 장애],
  [단일 회선(기본·보조 세션)], [한 피어링 위치, 두 MSEE], [라우터 1대 장애],
  [두 피어링 위치], [서울·부산 등 서로 다른 위치의 회선 2개], [피어링 위치·통신사 국사 장애],
  [ExpressRoute + VPN 백업], [VPN Gateway를 낮은 우선순위로 공존], [전용회선 전체 장애(대역은 감소)],
  [Global Reach], [두 ExpressRoute 회선을 Microsoft 백본으로 연결], [온프레미스 사이트 간 경로를 Azure 백본으로],
  [FastPath], [게이트웨이를 우회해 VM으로 직접 전달], [게이트웨이 처리량 병목(장애 보호는 아님)],
)

능동-능동 이중 회선에서는 BFD로 장애 감지 시간을 줄이고, AS-path prepend로 주 경로를 지정한다. Azure 측에서 들어오는 경로의 선호도는 Connection weight로, 나가는 경로는 고객 측 광고 조작으로 제어한다.

```text
! 고객 라우터: 서울 회선을 주, 부산 회선을 보조로 (사설 피어링)
router bgp 65010
 neighbor 10.255.0.1 remote-as 12076         ! 서울 MSEE 기본
 neighbor 10.255.0.1 fall-over bfd
 neighbor 10.255.1.1 remote-as 12076         ! 부산 MSEE 기본
 neighbor 10.255.1.1 fall-over bfd
 address-family ipv4
  neighbor 10.255.0.1 route-map PRIMARY-OUT out
  neighbor 10.255.1.1 route-map BACKUP-OUT out
  neighbor 10.255.1.1 route-map BACKUP-IN in
!
route-map PRIMARY-OUT permit 10
 match ip address prefix-list ONPREM
route-map BACKUP-OUT permit 10
 match ip address prefix-list ONPREM
 set as-path prepend 65010 65010 65010      ! Azure → 온프레미스는 서울 선호
route-map BACKUP-IN permit 10
 set local-preference 90                     ! 온프레미스 → Azure도 서울 선호
```

```sh
# Azure 측: 회선이 학습한 경로와 각 피어링 상태 확인
$ az network express-route list-route-tables -g rg-er -n er-seoul \
    --path primary --peering-name AzurePrivatePeering -o table
$ az network express-route get-stats -g rg-er -n er-seoul -o table
```

주의할 점은 비대칭이다. 방화벽 같은 상태 기반 장비가 경로 중간에 있으면 요청은 서울, 응답은 부산으로 흘러 세션이 끊긴다. 양방향 선호도를 *같은 회선* 으로 맞추는 것이 위 설정의 목적이다.

=== Azure의 AI 망: 고객이 받는 백엔드

Meta가 자체 AI 백엔드를 짓는다면, Azure는 그 백엔드를 VM 형태로 판다. 공식 문서에 따르면 ND H100 v5 시리즈는 VM당 GPU 8개와 GPU당 400 Gb/s NVIDIA Quantum-2 InfiniBand, 합계 3.2 Tb/s의 백엔드 대역을 제공한다. 프런트엔드(VNet) 트래픽은 앞 절의 VFP/MANA 경로를, GPU 간 집합 통신은 별도의 InfiniBand 패브릭을 쓴다. 즉 Meta 논문의 "프런트엔드·백엔드 분리"가 클라우드 상품 구조에도 그대로 드러난다.

#table(
  columns: (auto, 1fr, 1fr),
  [구분], [프런트엔드], [백엔드],
  [물리 망], [Clos 이더넷, VFP·MANA], [InfiniBand(ND 시리즈) 또는 RoCE],
  [트래픽], [스토리지·API·데이터 적재], [all-reduce 등 집합 통신],
  [격리 단위], [VNet·NSG], [IB 파티션(P_Key), 테넌트별 할당],
  [고객 확인 도구], [Network Watcher, 플로 로그], [NCCL 테스트, `ibstat`, `ibv_devinfo`],
)

```sh
# ND 계열 VM 안에서 백엔드 상태 점검(개념 예)
$ ibstat | grep -E "State|Rate"          # 8개 포트 모두 Active, 400 Gb/s 확인
$ all_reduce_perf -b 1G -e 8G -f 2 -g 8   # 노드 내 NCCL busbw 기준선
$ mpirun -np 16 -H vm1:8,vm2:8 all_reduce_perf -b 8G -e 8G -g 1   # 노드 간
```

여기서도 앞의 운영 교훈이 적용된다. 노드 간 busbw가 기준선보다 낮으면 포트 하나가 낮은 속도로 협상되었거나 링크 오류가 있는지부터 본다. 대규모 학습 작업은 가장 느린 링크 하나에 묶인다.

== 운영 지표와 문제 진단

두 회사의 설계를 공부하는 이유는 결국 자기 환경을 진단하기 위해서다. 클라우드 이용자와 자체 GPU 클러스터 운영자가 공통적으로 봐야 할 지표를 정리하면 다음과 같다.

#table(
  columns: (auto, 1fr, 1fr),
  [영역], [지표], [의미],
  [VM NIC], [`vf_*` 카운터, 합성 경로 패킷 비율], [하드웨어 패스트 패스 사용 여부],
  [VM NIC], [플로 수·신규 연결률], [VFP/GFT 첫 패킷 비용, 연결 폭증 시 지연],
  [SNAT], [포트 사용률, SNAT 고갈 이벤트], [아웃바운드 연결 실패의 흔한 원인],
  [WAN], [리전 간 RTT·손실(Connection Monitor)], [백본 경로 변화 감지],
  [AI 백엔드], [NCCL busbw, PFC pause 프레임 수, ECN 마킹], [작업 단위 성능과 혼잡],
  [광 계층], [DOM 수신 전력, FEC 정정/비정정 카운트], [꼬리 링크 선제 교체],
)

Azure에서 아웃바운드 연결 실패가 간헐적으로 발생하면 가장 먼저 SNAT 포트 고갈을 의심한다. 로드 밸런서 뒤 VM이 공인 IP 없이 외부로 나갈 때 소수의 프런트엔드 IP를 공유하기 때문이다. NAT Gateway를 붙이거나 아웃바운드 규칙에서 프런트엔드 IP를 늘리고, 애플리케이션 측에서 연결을 재사용(keep-alive, 커넥션 풀)하는 것이 해법이다. 이 역시 VFP의 SNAT가 *호스트에서* 수행된다는 구조를 알면 이해가 쉽다.

#practice("국내 사례: 데이터센터 단위 장애와 망 설계")[
  2022년 10월 판교 데이터센터 화재로 카카오의 주요 서비스가 장시간 중단된 사건은, 국내에서 "데이터센터 하나가 통째로 사라지는" 장애 도메인을 현실로 보여 주었다. 카카오가 이후 공개한 원인 분석과 재발 방지 대책(2022년 12월 발표, if(kakao) 컨퍼런스 발표)의 핵심은 서비스·데이터·운영 도구를 여러 데이터센터에 다중화하고, 장애 대응 도구 자체가 단일 데이터센터에 의존하지 않게 하는 것이었다. 이 장의 관점에서 보면 Meta의 2021년 장애와 같은 교훈이다. 관리·복구 경로(대역 외 관리망, 인증, 내부 DNS)가 서비스망과 같은 장애 도메인에 있으면 복구가 지연된다. 한편 네이버 계열 LY Corporation(舊 LINE)은 사내 프라이빗 클라우드 Verda의 데이터센터 망에 SRv6 기반 멀티테넌시를 도입한 사례를 JANOG 등 공개 행사와 기술 블로그에서 소개했는데, 호스트·스위치 경계에서 테넌트 정보를 캡슐화하는 접근이라는 점에서 VFP·VL2와 같은 계보에 있다. 두 사례 모두 "하이퍼스케일러의 원칙은 수천 대 규모에서도 그대로 적용된다"는 점을 보여 준다.
]

=== 공개 장애 사례로 보는 운영 위험

두 회사의 대형 장애는 대부분 *소프트웨어로 제어되는 망의 변경 작업* 에서 비롯되었다. 공개된 사후 분석을 요약한다.

#table(
  columns: (auto, 1fr, 1fr),
  [사건], [보고된 원인], [교훈],
  [Meta 2021년 10월 4일], [백본 용량 점검 명령이 DC 간 연결을 모두 끊고, DNS 서버가 BGP 광고를 철회], [감사 도구의 버그 방지, 대역 외 복구 경로],
  [Azure 2023년 1월 25일], [WAN 라우터 IP 변경 명령이 다수 라우터의 재계산을 유발해 전역 연결 장애], [변경의 폭발 반경 제한, 단계 배포],
  [Azure Front Door 2025년 10월], [잘못된 구성 변경이 전역 엣지에 배포], [구성 검증과 자동 롤백, 엣지 의존 서비스의 대체 경로],
)

공통 패턴은 "한 번의 명령이 전역으로 퍼진다"는 것이다. 중앙 컨트롤러와 전역 구성 배포는 효율을 주지만 장애 반경도 전역이 된다. 그래서 두 회사 모두 변경을 지역·링 단위로 나눠 배포하고, 이전 상태로 되돌리는 경로를 변경 시스템과 독립적으로 유지하는 방향을 강조한다. 이용자 입장에서는 Front Door·DNS 같은 전역 엣지 서비스에 대해서도 대체 진입 경로(다른 CDN, 리전 직접 엔드포인트)를 준비하는 것이 같은 원칙의 적용이다.

== 두 회사의 설계 철학 비교

#table(
  columns: (auto, 1fr, 1fr),
  [관점], [Microsoft Azure], [Meta],
  [주 고객], [외부 테넌트(가상망 판매)], [자사 서비스·AI 학습],
  [지능의 위치], [호스트(VFP) → SmartNIC(FPGA/MANA)], [스위치 소프트웨어(FBOSS, Open/R)·중앙 컨트롤러],
  [하드웨어 전략], [FPGA 기반 오프로드, 자체 NIC], [OCP 개방형 스위치, 단일 칩 대량 사용],
  [WAN], [SWAN(중앙 TE + 서비스 브로커)], [EBB(Open/R + 중앙 TE, MPLS LSP)],
  [인터넷 엣지], [MSEE·글로벌 PoP, Front Door], [Edge Fabric(BGP 주입)],
  [AI 망], [InfiniBand·이더넷 혼용(공식 VM 시리즈)], [RoCE/IB 24K 클러스터, DCQCN 없는 RoCE],
)

공통점도 분명하다. 둘 다 (1) 대형 섀시를 버리고 *소형 스위치의 Clos* 를 택했으며, (2) WAN에서 *중앙 TE와 분산 프로토콜의 하이브리드* 를 썼고, (3) 설계 결과를 논문·오픈소스로 공개해 업계 표준을 이끌었다. SONiC(Microsoft가 시작해 현재 Linux Foundation 프로젝트)과 FBOSS, OCP 하드웨어는 오늘날 많은 통신사와 클라우드가 쓰는 화이트박스 생태계의 기반이 되었다.

#security("호스트 SDN 시대의 방어 포인트")[
  - *정책 집행점이 호스트·NIC에 있다*: NSG·방화벽 규칙은 VM 밖(VFP/SmartNIC)에서 집행되므로 게스트가 장악되어도 우회할 수 없다. 반대로 게스트 내부 방화벽만 믿고 NSG를 열어 두는 것은 위험하다. 계층별 방어를 유지하라.
  - *유효 규칙 확인*: `list-effective-nsg` 와 NSG 플로 로그(또는 VNet 플로 로그)로 실제 적용 결과를 감사한다. 2025년 이후 Microsoft는 NSG 플로 로그를 VNet 플로 로그로 대체하는 방향을 공지했으니 마이그레이션 계획을 세운다.
  - *BGP 주입 시스템의 오남용*: Edge Fabric 같은 경로 주입 컨트롤러는 잘못되면 대규모 트래픽을 엉뚱한 곳으로 보낼 수 있다. 주입 경로에 전용 커뮤니티를 붙이고, 주입량 상한·자동 회수(withdraw)·변경 감사를 둔다.
  - *RoCE 망의 신뢰 경계*: RDMA는 원격 메모리 접근이다. 백엔드망은 반드시 테넌트별로 격리하고(물리 분리 또는 파티션), 관리망과 분리하며, PFC 폭풍이 DoS로 악용되지 않도록 워치독을 켠다.
  - *펌웨어 공급망*: SmartNIC·FPGA 이미지와 스위치 OS는 서명 검증과 단계적 배포(카나리)를 거친다. 오프로드 하드웨어의 결함은 수많은 호스트에 동시에 영향을 준다.
]

== 요약

- VL2는 Clos + VLB, 그리고 위치/식별 주소 분리로 "어디에 두어도 같은 성능"의 데이터센터를 제시했고, 이 분업이 Azure VNet의 뼈대가 되었다.
- VFP는 레이어 모델, 헤더 변환, 통합 플로 테이블로 수많은 SDN 정책을 첫 패킷에서 합성한다. Accelerated Networking은 그 패스트 패스를 FPGA(GFT)로 옮겼고, Azure Boost·MANA는 오프로드 범위를 넓혔다.
- SWAN은 서비스 브로커, 우선순위 클래스, 혼잡 없는 업데이트로 WAN 이용률을 최적치 가까이 끌어올렸다.
- Meta는 Pod·플레인 기반 패브릭(F16), DC 간 전용 EBB, BGP 주입으로 엣지 출구를 제어하는 Edge Fabric을 운영한다.
- Meta의 AI 백엔드는 프론트엔드와 분리된 RoCE 2단 Clos이며, QP 기반 ECMP 개선과 DCQCN 대신 수신자 주도 흐름제어를 택했다.

#exercises(
  [VL2에서 LA와 AA를 분리하지 않고 VM 이동을 지원하려면 어떤 문제가 생기는가? ARP와 라우팅 테이블 크기 관점에서 설명하라.],
  [VFP의 통합 플로 테이블이 레이어 수에 무관하게 정상 상태 성능을 일정하게 유지하는 이유는 무엇이며, 어떤 트래픽 패턴(예: 짧은 연결이 매우 많은 경우)에서 약점이 드러나는가?],
  [Accelerated Networking이 켜진 Linux VM에서 `vf_rx_packets` 카운터가 0으로 유지될 때 가능한 원인 세 가지를 들어라.],
  [SWAN의 혼잡 없는 업데이트에서 scratch capacity를 10%로 두면 최대 몇 단계 안에 임의의 전환을 끝낼 수 있는지 논문의 결과를 바탕으로 설명하라.],
  [Edge Fabric이 높은 LOCAL_PREF 경로를 주입하는 방식의 장점과, 컨트롤러가 오동작했을 때의 위험을 비교하라.],
  [SONiC의 CONFIG_DB·APPL_DB·ASIC_DB 구조가 경로 미설치 장애의 원인 위치를 좁히는 데 어떻게 도움이 되는지 설명하라.],
  [2021년 10월 Meta 장애에서 DNS 서버의 자동 BGP 철회가 피해를 키운 메커니즘을 설명하고, 대안 설계를 제시하라.],
  [Ananta에서 응답 트래픽이 Mux를 거치지 않는 DSR 구조가 Mux 용량 산정에 주는 영향을, 요청 1 KB·응답 100 KB 웹 서비스로 계산하라.],
  [Private Endpoint를 만든 뒤에도 클라이언트가 공인 IP로 접속하는 원인을 DNS 관점에서 설명하고 확인 명령을 제시하라.],
  [Meta가 AI 백엔드에서 DCQCN을 쓰지 않을 수 있었던 전제 조건은 무엇인가? 같은 선택을 범용 멀티테넌트 클라우드에 적용하면 어떤 문제가 생기겠는가?],
)
