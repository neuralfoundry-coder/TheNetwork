#import "/style/theme.typ": *

= NFV와 SD-WAN

#intro[
  - 전용 하드웨어 어플라이언스를 소프트웨어로 바꾸는 NFV의 동기와 ETSI 참조 구조
  - VNF에서 CNF로: 가상머신에서 컨테이너·쿠버네티스로 옮겨 간 통신사 클라우드
  - 고성능 패킷 처리 기술: SR-IOV, DPDK, CPU 피닝, NUMA, 서비스 체이닝
  - SD-WAN의 구조: 오버레이·언더레이, 컨트롤러, 애플리케이션 인지 경로 선택
  - SD-WAN에서 SASE·SSE로, 그리고 국내 망분리 정책 변화
  - 가상화된 네트워크 기능과 지점 엣지의 보안
]

== NFV의 등장

=== 어플라이언스의 시대

2010년 무렵 통신사 국사(局舍)는 기능마다 다른 상자로 가득 차 있었다. 라우터, BRAS, 방화벽, DPI, CGNAT, 로드밸런서, 세션 보더 컨트롤러, 모바일 코어의 MME·S-GW·P-GW가 각각 전용 하드웨어였다. 새 서비스를 출시하려면 장비를 구매·입고·랙 설치·케이블링하는 데만 수개월이 걸렸고, 장비마다 전력·공간·유지보수 계약이 따로 붙었다. 트래픽이 적은 새벽에도 모든 상자는 최대 용량으로 전력을 소비했다.

2012년 10월 AT&T, BT, Deutsche Telekom, Orange, Telefónica, Verizon 등 13개 통신사는 독일 SDN·OpenFlow 월드 콩그레스에서 백서 「Network Functions Virtualisation — An Introduction, Benefits, Enablers, Challenges & Call for Action」을 발표했다. 요지는 간단했다. *"x86 범용 서버의 성능이 충분해졌으니, 네트워크 기능을 소프트웨어로 만들어 가상머신에서 돌리자."* 같은 해 ETSI에 NFV ISG(Industry Specification Group)가 만들어졌다.

NFV와 SDN은 자주 함께 언급되지만 다른 개념이다. SDN은 *제어 평면을 분리* 하는 것이고, NFV는 *네트워크 기능을 범용 하드웨어 위 소프트웨어로 옮기는* 것이다. NFV는 SDN 없이도 가능하며(가상 방화벽을 기존 방식으로 설정), SDN도 NFV 없이 가능하다(하드웨어 스위치를 OpenFlow로 제어). 다만 가상 기능들을 동적으로 연결하려면 SDN이 거의 필수적이어서 둘은 상호 보완적이다.

=== ETSI NFV 참조 구조

#fig("/figures/p03/ch22-nfv-mano.svg", [ETSI NFV 참조 구조. VNF는 NFVI 위에서 실행되고, MANO(NFVO·VNFM·VIM)가 수명주기를 관리한다], width: 95%)

ETSI 참조 구조는 세 블록으로 이뤄진다.

#table(
  columns: (auto, 1fr),
  [구성 요소], [역할],
  [VNF(Virtualised Network Function)], [가상화된 네트워크 기능. 하나 이상의 VNFC(컴포넌트) VM/컨테이너로 구성],
  [NFVI(NFV Infrastructure)], [컴퓨트·스토리지·네트워크 하드웨어와 가상화 계층 전체],
  [VIM(Virtualised Infrastructure Manager)], [NFVI 자원 관리. 대개 OpenStack, 최근에는 Kubernetes],
  [VNFM(VNF Manager)], [VNF 인스턴스화·스케일링·힐링·종료 등 수명주기 관리],
  [NFVO(NFV Orchestrator)], [여러 VNF를 엮은 네트워크 서비스(NS)를 조율, 자원 승인],
  [OSS/BSS], [통신사의 운영·사업 지원 시스템. 서비스 주문을 NFVO에 전달],
)

VNF는 *VNFD(VNF Descriptor)* 라는 템플릿으로 기술된다. 필요한 vCPU·메모리·디스크, 내부 가상 링크, 외부 연결점, 스케일링 정책, 수명주기 훅이 들어간다. 초기에는 OASIS TOSCA YAML 기반 형식이 쓰였고, ETSI SOL001(TOSCA)·SOL006(YANG) 명세로 표준화됐다. 컴포넌트 간 인터페이스도 SOL002(VNFM↔VNF), SOL003(NFVO↔VNFM), SOL005(OSS↔NFVO) 같은 REST API로 정의돼 있다.

```yaml
# ETSI SOL001 스타일 VNFD 발췌(개념 예시)
tosca_definitions_version: tosca_simple_yaml_1_3
topology_template:
  node_templates:
    vfw_vdu:
      type: tosca.nodes.nfv.Vdu.Compute
      properties:
        name: vfw
        vdu_profile: { min_number_of_instances: 2, max_number_of_instances: 8 }
      capabilities:
        virtual_compute:
          properties:
            virtual_cpu: { num_virtual_cpu: 8 }
            virtual_memory: { virtual_mem_size: 16 GB }
            requested_additional_capabilities:
              hugepages: { requested_additional_capability_name: hugepages,
                           target_performance_parameters: { "hw:mem_page_size": "1GB" } }
    vfw_ext_cp:
      type: tosca.nodes.nfv.VduCp
      properties: { layer_protocols: [ipv4], trunk_mode: false }
      requirements: [ { virtual_binding: vfw_vdu } ]
```

오픈소스 MANO 구현으로는 ETSI가 주관하는 *OSM(Open Source MANO)*, AT&T의 ECOMP에서 출발한 Linux Foundation의 *ONAP* 이 대표적이다. ONAP은 기능이 방대하지만 그만큼 무거워, 실무에서는 일부 모듈만 쓰거나 벤더 오케스트레이터를 쓰는 경우가 많다.

== 성능: 범용 서버에서 선 속도를 내는 법

NFV 초기의 가장 큰 장애물은 성능이었다. 리눅스 커널 네트워크 스택은 범용성을 위해 설계돼 패킷당 수 마이크로초를 쓰며, 하이퍼바이저의 가상 NIC(virtio)와 가상 스위치를 거치면 손실이 더 커진다. 10 Gbps 선 속도의 64바이트 패킷은 초당 1,488만 개(14.88 Mpps)로, 패킷당 약 67 ns 안에 처리를 끝내야 한다. 3 GHz CPU라면 약 200 사이클이다. 캐시 미스 한 번이 100 ns 가까이 걸린다는 것을 생각하면 일반 스택으로는 불가능한 숫자다.

#table(
  columns: (auto, 1fr, auto),
  [기술], [원리], [효과],
  [DPDK], [사용자 공간 폴 모드 드라이버(PMD)가 NIC 링을 직접 폴링. 인터럽트·시스템 콜·복사 제거, 배치 처리], [코어당 수십 Mpps],
  [Hugepages], [2 MB/1 GB 페이지로 TLB 미스 감소], [메모리 접근 지연 감소],
  [CPU 피닝·격리], [VNF vCPU를 물리 코어에 고정, `isolcpus`로 커널 작업 배제], [지터 감소],
  [NUMA 정렬], [NIC·메모리·코어를 같은 소켓에 배치], [원격 메모리 접근 제거],
  [SR-IOV], [NIC를 여러 VF로 나눠 VM에 직접 할당(PCI 패스스루)], [vSwitch 우회, 거의 베어메탈 성능],
  [OVS-DPDK], [가상 스위치 데이터패스를 DPDK로 구동], [유연성 유지 + 성능 개선],
  [SmartNIC/DPU 오프로드], [vSwitch·암호화·터널링을 NIC 하드웨어로], [호스트 CPU 반환],
)

SR-IOV는 성능이 가장 좋지만 대가가 있다. VM이 물리 NIC의 VF에 직접 붙으므로 라이브 마이그레이션이 어렵고, vSwitch에서 하던 보안 그룹·미러링·오버레이 캡슐화를 쓸 수 없다. 그래서 통신사 NFVI는 흔히 *제어 평면 VNF는 virtio/OVS, 대용량 사용자 평면 VNF는 SR-IOV* 로 나눠 설계한다.

```sh
# OpenStack: 1 GB hugepage, 전용 코어, NUMA 1노드, SR-IOV 포트를 쓰는 플레이버
$ openstack flavor create vnf.dp.large --vcpus 16 --ram 32768 --disk 40 \
    --property hw:cpu_policy=dedicated \
    --property hw:cpu_thread_policy=require \
    --property hw:mem_page_size=1GB \
    --property hw:numa_nodes=1
$ openstack port create --network provider-sriov --vnic-type direct upf-n3-port
$ openstack server create --flavor vnf.dp.large --image upf-23.4 \
    --nic port-id=upf-n3-port --nic net-id=oam-net upf-01
```

=== 서비스 기능 체이닝

여러 VNF를 순서대로 통과시키는 것을 *서비스 기능 체이닝(SFC)* 이라 한다. 예를 들어 기업 고객 트래픽을 "vFW → IPS → URL 필터 → CGNAT" 순으로 보내야 할 때, 물리 시대에는 케이블 연결 순서가 곧 체인이었다. 가상 환경에서는 트래픽 분류기가 패킷에 경로 정보를 붙이고, 각 포워더가 이를 보고 다음 기능으로 넘겨야 한다. IETF는 이를 위해 *NSH(Network Service Header, RFC 8300)* 를 정의했다. NSH는 서비스 경로 ID(SPI)와 서비스 인덱스(SI)를 담고, 각 기능을 지날 때마다 SI를 1씩 줄인다. 현재는 NSH 대신 *SRv6 세그먼트 리스트* 로 체인을 표현하는 방식(SRv6 서비스 프로그래밍)도 확산되고 있다(18장).

== VNF에서 CNF로

=== 가상머신 NFV의 한계

2015~2020년 통신사들은 OpenStack 기반 NFVI를 대규모로 구축했다. 그러나 기대만큼의 민첩성은 오지 않았다. 많은 VNF가 기존 어플라이언스 소프트웨어를 VM 이미지로 포장한 "Lift & Shift" 수준이었고, VM 한 대가 하나의 거대한 모놀리스였다. 업그레이드는 여전히 야간 작업 창에서 수동으로 이뤄졌고, 벤더마다 요구하는 NFVI 조건(커널 버전, 드라이버, 플레이버)이 달라 "벤더별 사일로 클라우드"가 생기기도 했다.

=== 클라우드 네이티브 네트워크 기능

5G 코어(27장)의 서비스 기반 구조(SBA)는 처음부터 마이크로서비스를 전제로 설계됐다. 이에 맞춰 네트워크 기능도 컨테이너 기반 *CNF(Cloud-native Network Function)* 로 옮겨 갔고, VIM은 OpenStack에서 Kubernetes로 바뀌고 있다. CNF는 무상태 처리 로직과 상태 저장소를 분리하고, 헬름 차트·오퍼레이터로 배포되며, 롤링 업데이트와 오토스케일링을 쿠버네티스에 맡긴다.

그러나 쿠버네티스는 원래 웹 서비스용으로 설계돼 통신 기능에 필요한 것이 빠져 있었다. 이를 메우는 기술이 다음과 같다.

- *Multus CNI* — 파드에 여러 네트워크 인터페이스를 붙인다. 관리용 기본 인터페이스 외에 N3·N6·N9 같은 사용자 평면 인터페이스를 별도로 둔다.
- *SR-IOV Network Device Plugin* — VF를 파드에 직접 할당.
- *CPU Manager·Topology Manager* — `static` 정책으로 Guaranteed 파드에 전용 코어를 주고 NUMA 정렬을 보장.
- *Hugepages 리소스* — `hugepages-1Gi` 를 파드 리소스로 요청.

```yaml
apiVersion: k8s.cni.cncf.io/v1
kind: NetworkAttachmentDefinition
metadata:
  name: n3-sriov
  annotations: { k8s.v1.cni.cncf.io/resourceName: intel.com/sriov_n3 }
spec:
  config: '{ "cniVersion": "0.3.1", "type": "sriov", "vlan": 310,
             "ipam": { "type": "static" } }'
---
apiVersion: v1
kind: Pod
metadata:
  name: upf-0
  annotations:
    k8s.v1.cni.cncf.io/networks: '[{"name":"n3-sriov","ips":["10.31.0.11/24"]}]'
spec:
  containers:
  - name: upf
    image: registry.example/upf:24.2
    resources:
      requests: { cpu: "8", memory: 16Gi, hugepages-1Gi: 8Gi, intel.com/sriov_n3: "1" }
      limits:   { cpu: "8", memory: 16Gi, hugepages-1Gi: 8Gi, intel.com/sriov_n3: "1" }
```

ETSI NFV도 Release 4 이후 컨테이너 기반 VNF와 CaaS(Container-as-a-Service) 관리를 명세에 포함했고, Linux Foundation의 *Nephio* 프로젝트는 쿠버네티스 선언형 모델(KRM)과 GitOps로 대규모 분산 통신 인프라를 자동화하는 방법을 제시한다. 통신사가 퍼블릭 클라우드 위에서 5G 코어를 운영하는 사례(예: 미국 DISH의 AWS 기반 5G 코어)도 등장했다.

#note("NFV가 주는 진짜 이득")[
  NFV의 비용 절감은 생각보다 작았다는 평가가 많다. 범용 서버에서 고성능을 내려면 결국 SmartNIC, 고사양 CPU, 정교한 튜닝이 필요하기 때문이다. NFV의 진짜 이득은 *속도와 자동화* 다. 새 기능을 소프트웨어 배포로 출시하고, 장애 시 자동 재기동·재배치하며, 트래픽에 따라 스케일링할 수 있다는 점이다. 이 이득은 운영 조직이 CI/CD와 선언형 운영을 받아들일 때만 실현된다.
]

== SD-WAN

=== 기업 WAN의 문제

전통적 기업 WAN은 본사·데이터센터와 수십~수천 개 지점을 통신사 *MPLS VPN*(17장)으로 연결하는 허브 앤 스포크 구조였다. MPLS VPN은 품질(SLA)이 보장되지만 비싸고, 회선 개통에 수주가 걸린다. 그런데 2010년대 중반부터 상황이 바뀌었다.

- 업무 애플리케이션이 데이터센터에서 SaaS(Microsoft 365, Salesforce, Zoom)로 이동했다. 지점 트래픽을 MPLS로 본사까지 끌고 와 인터넷으로 내보내는 *백홀(backhaul)* 은 지연과 비용 낭비가 됐다.
- 인터넷 광대역 회선은 MPLS 대비 Mbps당 수분의 일 가격이 됐고, 품질도 크게 좋아졌다.
- LTE/5G가 즉시 개통 가능한 백업 회선이 됐다.

SD-WAN(Software-Defined WAN)은 이 여러 종류의 회선을 하나의 논리적 WAN으로 묶는다.

=== 구조

#fig("/figures/p03/ch22-sdwan.svg", [SD-WAN 구조. 중앙 컨트롤러가 정책과 키를 배포하고, 엣지 장비는 여러 언더레이 위에 IPsec 오버레이를 만들어 애플리케이션별로 경로를 고른다], width: 95%)

SD-WAN은 세 평면으로 나뉜다. 업체별 명칭은 다르지만(예: Cisco Catalyst SD-WAN의 vManage·vSmart·vBond, VMware VeloCloud의 Orchestrator·Gateway, Fortinet의 FortiManager) 기능은 비슷하다.

#table(
  columns: (auto, 1fr),
  [구성 요소], [역할],
  [관리 평면(오케스트레이터)], [GUI/API, 템플릿 기반 설정, 제로터치 프로비저닝(ZTP), 모니터링],
  [제어 평면(컨트롤러)], [엣지 간 경로·TLOC(전송 위치) 정보 교환, 토폴로지 정책, IPsec 키 배포. BGP와 비슷한 사설 프로토콜(예: Cisco OMP)],
  [오케스트레이션/인증(Orchestrator·bond)], [신규 엣지의 최초 인증과 NAT 통과 지원],
  [데이터 평면(엣지)], [지점·DC의 CPE. 오버레이 터널 종단, 애플리케이션 식별(DPI), 경로 선택, 로컬 브레이크아웃],
  [클라우드 게이트웨이], [SaaS·IaaS 근처 PoP에 놓인 가상 엣지. 클라우드로 가는 최적 경로 제공],
)

=== 오버레이와 언더레이

엣지 장비는 각 언더레이 회선(MPLS, 인터넷, LTE)에서 자신의 공인 IP와 포트를 *TLOC* 또는 전송 인터페이스로 광고한다. 컨트롤러는 이 정보를 다른 엣지에 배포하고, 엣지들은 회선 조합마다 IPsec(대개 ESP over UDP) 터널을 만든다. 지점 10개가 각각 2개 회선을 가진다면 풀메시 터널은 $binom(20, 2)$ 에 가까운 수가 되므로, 실제로는 지역 허브를 두거나 트래픽이 있을 때만 지점 간 터널을 만드는 *동적 온디맨드 터널* 을 쓴다.

=== 애플리케이션 인지 라우팅

SD-WAN의 핵심 가치는 *경로 선택을 목적지 주소가 아니라 애플리케이션과 실시간 품질에 따라* 한다는 데 있다.

+ 엣지는 모든 터널에 BFD 유사 프로브를 주기적으로 보내 지연·손실·지터를 측정한다.
+ 첫 패킷(또는 몇 개 패킷)을 DPI·SNI·DNS 정보로 분류해 애플리케이션을 식별한다.
+ 애플리케이션별 SLA 클래스(예: 음성은 지연 150 ms·손실 1%·지터 30 ms 이하)를 만족하는 경로 중 선호 경로를 고른다.
+ 측정값이 SLA를 벗어나면 세션을 다른 터널로 옮긴다. 일부 제품은 FEC(전방 오류 정정)나 패킷 복제로 손실이 큰 회선에서도 음성 품질을 유지한다.

```text
! Cisco Catalyst SD-WAN 스타일 AAR(애플리케이션 인지 라우팅) 정책 개념 예
policy
 sla-class VOICE
  loss 1
  latency 150
  jitter 30
 !
 app-route-policy BRANCH-AAR
  vpn-list CORP
   sequence 10
    match app-list VOICE-APPS
    action sla-class VOICE preferred-color mpls fallback-to-best-path
   sequence 20
    match app-list M365
    action sla-class BUSINESS preferred-color biz-internet
   sequence 30
    match app-list BULK
    action sla-class BEST-EFFORT preferred-color public-internet lte
```

=== 제로터치 프로비저닝

수백 개 지점에 네트워크 엔지니어를 보낼 수는 없다. SD-WAN의 실제 운영 가치는 *ZTP(Zero Touch Provisioning)* 에서 나온다. 전형적인 흐름은 다음과 같다.

+ 장비는 공장에서 일련번호와 하드웨어 인증서(TPM 등 보안 칩에 저장)를 가진 채 출고된다. 운영자는 오케스트레이터에 일련번호를 미리 등록하고 지점 템플릿(주소, 회선, 세그먼트, 정책)을 연결한다.
+ 현장 직원은 장비를 회선에 꽂고 전원만 켠다. 장비는 DHCP(또는 LTE)로 인터넷에 붙어 벤더의 클라우드 리디렉트 서비스나 미리 정의된 FQDN에 접속한다.
+ 장비 인증서로 상호 인증한 뒤, 오케스트레이터 주소를 받아 설정과 소프트웨어 이미지를 내려받는다.
+ 컨트롤러와 제어 채널(DTLS/TLS)을 맺고, 다른 엣지들과 IPsec 키를 교환해 오버레이에 합류한다.

이 과정의 보안은 전적으로 *장비 신원* 에 달려 있다. 등록되지 않은 일련번호, 인증서가 폐기된 장비, 예상하지 않은 국가에서 접속하는 장비는 거부해야 한다. 분실·도난 장비는 즉시 오케스트레이터에서 무효화한다.

=== 제품별 특징 비교

#table(
  columns: (auto, 1fr, 1fr),
  [제품군], [제어 평면 특징], [강점],
  [Cisco Catalyst SD-WAN(구 Viptela)], [OMP(Overlay Management Protocol)로 경로·TLOC·서비스 광고, vSmart 컨트롤러], [대규모 엔터프라이즈, 세분화된 정책],
  [VeloCloud(VMware→Broadcom, 2025년 Arista가 인수 발표)], [클라우드 게이트웨이 중심, DMPO(동적 다중경로 최적화)], [패킷 단위 경로 분산, 손실 회선 보정],
  [Fortinet Secure SD-WAN], [FortiGate NGFW에 SD-WAN 통합, ADVPN 온디맨드 터널], [보안 기능 일체형, 비용],
  [Palo Alto Prisma SD-WAN(구 CloudGenix)], [애플리케이션 중심 정책, Prisma Access와 통합], [SASE 통합],
  [HPE Aruba EdgeConnect(구 Silver Peak)], [경로 조건화(FEC, 패킷 순서 재조립), WAN 최적화], [품질 낮은 회선 보정],
)

=== 운영과 문제 해결

SD-WAN은 "회선 품질이 나빠도 알아서 피해 간다"는 장점 때문에 오히려 문제를 감추기도 한다. 한 회선의 손실이 계속 높아도 사용자는 체감하지 못하다가, 다른 회선마저 품질이 떨어지는 날 대규모 장애로 드러난다. 따라서 운영 지표는 다음 세 층으로 관리한다.

- *언더레이 지표*: 회선별 지연·손실·지터·가용성, ISP별 추세. 동일 ISP를 쓰는 지점들이 동시에 나빠지면 ISP 측 문제다.
- *오버레이 지표*: 터널 수, BFD 플랩 횟수, 경로 전환 횟수, 암호화 처리량.
- *애플리케이션 지표*: 애플리케이션별 응답 시간, SLA 위반 시간 비율, 브레이크아웃 비율.

```sh
# Cisco Catalyst SD-WAN 엣지에서 터널 품질과 경로 확인(예)
Router# show sdwan bfd sessions
SYSTEM IP   SITE ID  STATE  SOURCE TLOC  REMOTE TLOC  DST PUBLIC IP   UPTIME
10.255.0.1  100      up     mpls         mpls         172.16.0.1      12:04:33
10.255.0.1  100      up     biz-internet biz-internet 203.0.113.10    12:04:31
Router# show sdwan app-route statistics remote-system-ip 10.255.0.1
 ... mean-loss 0.2  mean-latency 18  mean-jitter 2   (mpls)
 ... mean-loss 1.8  mean-latency 31  mean-jitter 9   (biz-internet)
```

문제 해결에서 흔히 놓치는 항목이 *MTU* 다. IPsec ESP와 UDP 캡슐화, 경우에 따라 GRE까지 더해지면 오버헤드가 60~80바이트에 이른다. 엣지에서 TCP MSS 클램핑(예: 1350)을 하지 않으면 PMTUD가 막힌 인터넷 경로에서 특정 웹사이트만 열리지 않는 기이한 증상이 생긴다(2부 IP 단편화 참조).

=== 로컬 브레이크아웃과 클라우드 연결

SaaS 트래픽은 지점에서 바로 인터넷으로 내보내는 *DIA(Direct Internet Access)* 가 지연 면에서 최선이다. 그러나 이렇게 하면 본사 방화벽·프록시를 거치지 않으므로 보안 정책 집행 지점이 사라진다. 이 문제가 SD-WAN을 SASE로 이끈 직접적 동기다.

== SD-WAN에서 SASE로

=== SASE와 SSE

Gartner는 2019년 *SASE(Secure Access Service Edge)* 개념을 제시했다. 네트워크(SD-WAN)와 보안 기능을 클라우드 PoP에서 서비스로 결합해, 사용자·지점이 어디에 있든 가장 가까운 PoP에서 일관된 정책을 적용받게 하자는 것이다. 2021년에는 보안 부분만 떼어 *SSE(Security Service Edge)* 라는 범주를 따로 정의했다.

#table(
  columns: (auto, 1fr),
  [SSE 구성 요소], [기능],
  [SWG(Secure Web Gateway)], [URL 필터링, 악성코드 검사, TLS 검사],
  [CASB], [SaaS 사용 가시화, 데이터 유출 통제, 섀도 IT 탐지],
  [ZTNA(Zero Trust Network Access)], [VPN 대신 사용자·기기 신원과 상태에 따라 애플리케이션 단위 접근 허용],
  [FWaaS], [클라우드 방화벽, IPS],
  [DLP], [민감정보 탐지·차단],
)

SASE의 아키텍처 핵심은 *PoP 밀도와 성능* 이다. 모든 트래픽이 보안 PoP를 지나므로, 국내 PoP가 없으면 서울 사용자의 트래픽이 도쿄·홍콩을 왕복하게 된다. SASE 업체를 평가할 때 국내 PoP 위치와 피어링 상태, TLS 검사 처리 용량을 반드시 확인해야 하는 이유다. ZTNA의 원리는 7부 제로 트러스트 장에서 자세히 다룬다.

=== 단일 벤더 SASE와 듀얼 벤더

SASE는 SD-WAN과 SSE를 한 벤더가 통합 제공하는 단일 벤더 방식과, 기존 SD-WAN에 다른 업체의 SSE를 IPsec·GRE 터널로 연결하는 듀얼 벤더 방식이 있다. 단일 벤더는 정책·로그가 통합되는 장점이, 듀얼 벤더는 각 분야 최적 제품을 고르고 벤더 종속을 줄이는 장점이 있다. 2024~2025년 시장 조사에서는 단일 벤더 SASE의 비중이 빠르게 늘고 있다.

#practice("국내 망분리 정책 변화와 SD-WAN·SASE")[
  한국의 공공·금융 부문은 오랫동안 업무망과 인터넷망을 물리적·논리적으로 분리하는 *망분리* 를 의무화해 왔다. 이 구조에서는 SaaS·클라우드 이용이 크게 제한됐고, 지점에서의 로컬 브레이크아웃도 사실상 불가능했다.

  2024년 이후 정책이 바뀌고 있다. 금융위원회는 2024년 8월 「금융분야 망분리 개선 로드맵」을 발표해 샌드박스를 통해 생성형 AI·SaaS 이용을 단계적으로 허용하고, 장기적으로 *목표·원칙 중심 규제* 로 전환하겠다고 밝혔다. 국가정보원은 2025년 공공 부문에 *국가 망 보안체계(N2SF, National Network Security Framework)* 를 도입해, 업무 정보를 기밀(C)·민감(S)·공개(O) 등급으로 분류하고 등급에 따라 차등 보안 통제를 적용하는 방향을 제시했다.

  실무적 의미는 다음과 같다(공개 자료 기반 일반 모델).

  - 공개(O) 등급 업무부터 인터넷·SaaS 연계가 열리면서, 지점·기관의 WAN 설계에 *애플리케이션별 경로 분리* 가 필요해진다. SD-WAN의 애플리케이션 인지 라우팅이 이 요구에 맞는다.
  - 데이터 등급별 통제를 네트워크 경계가 아니라 *사용자·애플리케이션 단위* 로 집행해야 하므로 ZTNA·SWG·DLP(SSE)가 함께 검토된다.
  - 공공·금융 분야는 클라우드 보안 인증(CSAP)·전자금융감독규정 등 별도 요건이 있어, 해외 SASE PoP를 그대로 쓰기 어렵다. 국내 PoP와 국내 데이터 처리 보장이 요구사항이 된다.
  - KT·SK브로드밴드·LG유플러스 등 통신사는 관리형 SD-WAN 서비스를 제공하고 있어, 중소 기관은 직접 구축 대신 관리형 서비스를 택하는 경우가 많다.
]

== 보안

#security("가상화된 기능과 지점 엣지 지키기")[
  *NFV 측면*
  - *하이퍼바이저·컨테이너 경계*: 서로 다른 고객·보안 등급의 VNF가 같은 호스트를 공유하면 사이드 채널(Spectre류)·VM 탈출 위험이 생긴다. 등급별 호스트 풀 분리(anti-affinity, 전용 노드)를 기본으로 한다.
  - *이미지 공급망*: VNF/CNF 이미지는 서명(cosign 등)과 SBOM을 요구하고, 레지스트리에서 서명 검증된 이미지만 배포한다.
  - *MANO 권한*: NFVO·VIM API는 전체 망을 재구성할 수 있는 권한이다. 관리망 분리, MFA, 변경 승인, 감사 로그를 적용한다.
  - *SR-IOV의 함정*: VF를 직접 할당하면 vSwitch 보안 그룹이 우회된다. VF에 스푸핑 체크(`spoofchk on`)와 VLAN 고정을 반드시 설정한다.

  *SD-WAN 측면*
  - *엣지 장비 노출*: 지점 엣지는 인터넷에 직접 노출된다. 관리 인터페이스를 인터넷 쪽에 열지 않고, 펌웨어를 신속히 패치한다. 2023~2025년 여러 SD-WAN·VPN 장비의 원격 코드 실행 취약점이 대규모로 악용된 바 있으므로 CISA KEV 목록을 주기적으로 확인한다.
  - *ZTP 인증*: 신규 장비는 공장 탑재 인증서(일련번호 기반)로 오케스트레이터에 인증하게 하고, 등록되지 않은 장비가 오버레이에 합류하지 못하게 한다.
  - *세그먼트*: 결제·POS, 사내 업무, 게스트, IoT를 별도 VPN(VRF) 세그먼트로 분리하고, 세그먼트 간 통신은 방화벽 정책을 거치게 한다.
  - *로컬 브레이크아웃 보호*: DIA를 쓸 때는 SSE·클라우드 방화벽으로 트래픽을 보내거나, 최소한 엣지의 DNS 보안과 URL 필터를 켠다.
]

== 요약

- NFV는 전용 어플라이언스를 범용 서버 위 소프트웨어로 옮기는 접근이며, ETSI는 VNF·NFVI·MANO(NFVO·VNFM·VIM) 참조 구조를 정의했다.
- 범용 서버에서 선 속도를 내려면 DPDK, hugepages, CPU 피닝, NUMA 정렬, SR-IOV, SmartNIC 오프로드가 필요하다.
- VM 기반 VNF는 기대만큼의 민첩성을 주지 못했고, 5G를 계기로 쿠버네티스 기반 CNF로 이동하고 있다. Multus·SR-IOV 플러그인·Topology Manager가 그 간극을 메운다.
- SD-WAN은 MPLS·인터넷·LTE/5G를 오버레이로 묶어 애플리케이션 인지 경로 선택과 제로터치 운영을 제공한다.
- 로컬 브레이크아웃의 보안 공백은 SASE/SSE로 이어졌고, 국내에서는 금융 망분리 개선과 공공 N2SF가 이 흐름을 가속하고 있다.
- 가상화 경계, 이미지 공급망, 엣지 장비 노출, MANO·오케스트레이터 권한이 핵심 보안 관리 대상이다.

#exercises(
  [10 Gbps 회선에서 64바이트 프레임의 최대 초당 패킷 수가 14.88 Mpps인 이유를 이더넷 프리앰블·IFG를 포함해 계산하라. 100 Gbps에서는 얼마인가?],
  [SR-IOV와 OVS-DPDK의 장단점을 성능·이동성·보안 정책 적용 측면에서 비교하고, 5G UPF와 가상 방화벽에 각각 어떤 방식을 택할지 근거를 들어라.],
  [VNF를 Lift & Shift로 VM에 옮긴 것만으로 클라우드 네이티브라 할 수 없는 이유를 세 가지 들어라.],
  [지점 300개, 회선 2개씩인 SD-WAN에서 풀메시 IPsec 터널 수를 계산하고, 이를 줄이는 설계 방법 두 가지를 제시하라.],
  [음성 트래픽이 MPLS 회선에서 지연 180 ms를 기록할 때, 위 AAR 정책에 따른 엣지의 동작을 단계별로 설명하라.],
  [국내 공공기관이 N2SF 공개(O) 등급 업무에 SaaS를 도입하려 한다. 네트워크·보안 아키텍처 관점의 검토 항목 다섯 가지를 제시하라.],
)
