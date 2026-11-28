#import "/style/theme.typ": *

= AWS 네트워크: VPC, Transit Gateway, Nitro

#intro[
  - 리전·가용 영역(AZ)·엣지 로케이션으로 이루어진 AWS 물리 구조
  - VPC가 "가상"이면서도 선 속도로 동작하는 이유: Nitro 카드와 매핑 서비스
  - Hyperplane이 만든 NLB·NAT Gateway·PrivateLink의 공통 기반
  - SRD와 ENA Express, EFA — TCP를 대신하는 데이터센터 전송
  - Transit Gateway, Cloud WAN, Direct Connect로 짜는 하이브리드·멀티 VPC 망
  - VPC 보안 설계: 보안 그룹, NACL, Network Firewall, Flow Logs
]

== 하이퍼스케일 클라우드의 물리 구조

AWS 인프라의 기본 단위는 *리전(Region)* 이다. 2026년 기준 AWS는 30개가 넘는 리전을 운영하며, 서울 리전(ap-northeast-2)은 2016년 1월 개설되어 현재 4개의 가용 영역을 가진다. 리전은 다시 *가용 영역(Availability Zone, AZ)* 으로 나뉜다. AZ는 하나 이상의 독립된 데이터센터 묶음으로, 전력·냉각·물리 보안을 따로 갖는다. AWS가 공개한 설계 원칙에 따르면 같은 리전의 AZ들은 홍수·화재 같은 국지 재해를 함께 겪지 않을 만큼 수 km 이상 떨어져 있지만, 왕복 지연은 대체로 1\~2 ms 이내로 유지되어 동기 복제가 가능하다. AZ 사이는 다중의 전용 메트로 광섬유로 연결되고, 리전 사이는 AWS가 직접 운영하는 글로벌 백본으로 이어진다. 이 백본은 AWS가 지분을 가진 해저케이블(예: 태평양 횡단 Hawaiki, JUPITER, Bifrost 등)을 포함하며, 리전 간 트래픽은 공용 인터넷을 거치지 않는다.

여기에 600개가 넘는 CloudFront 엣지 로케이션과 Direct Connect 로케이션, 그리고 Local Zone·Wavelength Zone(이동통신사 5G 망 안의 소형 거점)이 더해진다. 네트워크 엔지니어 입장에서 중요한 사실은 "논리 개념이 물리 장애 영역과 정확히 대응한다"는 점이다. 서브넷은 반드시 하나의 AZ에 속하고, NAT Gateway·Transit Gateway 어태치먼트·로드밸런서 노드도 AZ 단위로 배치된다. 따라서 가용성 설계는 곧 AZ 단위 대칭 설계다.

#table(
  columns: (auto, 1fr, auto),
  [계층], [의미], [장애 영역],
  [리전], [독립된 지리적 영역, 서비스·API 엔드포인트 단위], [리전 전체],
  [가용 영역], [독립 전력·냉각의 데이터센터 묶음, 서브넷이 속함], [AZ],
  [Local Zone], [대도시 근접 소형 거점, 부모 리전에 종속], [LZ],
  [엣지 로케이션], [CloudFront·Route 53·Global Accelerator 진입점], [PoP],
  [DX 로케이션], [고객 전용회선과 AWS 백본이 만나는 코로케이션], [시설·장비],
)

== VPC: 소프트웨어로 정의된 사설망

*VPC(Virtual Private Cloud)* 는 고객이 지정한 IPv4 CIDR(/16\~/28)과 선택적 IPv6 /56 블록으로 정의되는 격리된 네트워크다. 사용자는 서브넷, 라우팅 테이블, 인터넷 게이트웨이(IGW), NAT Gateway, 보안 그룹을 API로 만든다. 그러나 그 밑에 "VPC 전용 스위치"는 없다. VPC는 물리 망 위의 *오버레이* 이며, 모든 패킷은 출발 호스트에서 캡슐화되어 목적 호스트에서 해제된다.

몇 가지 동작은 전통 L2 망과 다르므로 반드시 기억해야 한다.

- *브로드캐스트·멀티캐스트가 없다.* ARP 요청은 호스트의 Nitro 카드가 직접 응답한다(Transit Gateway 멀티캐스트는 별도 기능이다). 그래서 gratuitous ARP 기반의 전통적 VIP 페일오버(예: keepalived VRRP)는 그대로 동작하지 않고, API로 보조 IP나 라우팅 테이블을 바꿔야 한다.
- *서브넷마다 5개 주소가 예약된다.* 네트워크 주소, `.1`(VPC 라우터), `.2`(DNS, Route 53 Resolver), `.3`(예약), 브로드캐스트 주소다. /28 서브넷에서 실제 쓸 수 있는 주소는 11개뿐이다.
- *라우터는 보이지 않는다.* 각 서브넷의 `.1`은 분산 구현된 가상 라우터이며 TTL을 감소시키지 않는다. traceroute에 VPC 내부 홉이 찍히지 않는 이유다.
- *출발지/목적지 검사(source/dest check).* 기본적으로 ENI는 자기 주소가 아닌 패킷을 보내거나 받지 못한다. NAT 인스턴스나 가상 방화벽 어플라이언스를 쓰려면 이 검사를 꺼야 한다.

=== VPC 패킷의 일생: 출구별 경로

같은 "인터넷으로 나가는 패킷"이라도 VPC 안에서 지나는 경로는 출구에 따라 완전히 다르다. 라우팅 테이블의 목적지 항목 하나가 바뀌면 지연, 비용, 보안 통제 지점이 모두 바뀐다. 아래는 서브넷 라우팅 테이블에 등장할 수 있는 대표 타깃과 그 의미다.

#table(
  columns: (auto, 1fr, auto, auto),
  [라우팅 타깃], [동작], [상태 유지], [과금 지점],
  [`local`], [VPC CIDR 내부, Nitro 카드 간 직접 캡슐화], [없음(SG만)], [AZ 간 전송],
  [`igw-…`], [퍼블릭 IP ↔ 사설 IP 1:1 정적 변환], [없음], [인터넷 송신],
  [`nat-…`], [Hyperplane 기반 다대일 SNAT], [있음], [NAT 처리 GB + 송신],
  [`vpce-…`(게이트웨이)], [S3·DynamoDB 접두사 목록으로 직접 전달], [없음], [무료],
  [`eni-…`/인터페이스 엔드포인트], [PrivateLink 경유, ENI 사설 IP로 접근], [있음], [시간 + GB],
  [`tgw-…`], [Transit Gateway 어태치먼트로 전달], [어플라이언스 모드 선택], [TGW 처리 GB],
  [`pcx-…`], [VPC 피어링, 비전이적], [없음], [AZ 간 전송],
  [`vpce-…`(GWLB)], [GWLB 엔드포인트, GENEVE로 방화벽 삽입], [있음], [시간 + GB],
)

여기서 자주 오해되는 것이 *IGW* 다. IGW는 NAT 장비가 아니라, 인스턴스 ENI에 연결된 퍼블릭 IP(또는 EIP)와 사설 IP 사이의 *무상태 1:1 변환* 을 수행하는 논리 구성 요소다. 인스턴스 OS는 자기 퍼블릭 IP를 전혀 모르고(`ip addr`에 사설 IP만 보인다), 변환은 매핑 서비스 수준에서 이루어진다. 그래서 IGW에는 대역폭 한도나 가용성 설정이 없으며, 고가용성은 "AZ마다 퍼블릭 서브넷을 둔다"는 설계로 얻는다.

반면 *NAT Gateway* 는 AZ에 속한 상태 기반 장치다. AZ-a의 NAT Gateway 하나를 세 AZ의 프라이빗 서브넷이 함께 쓰면 두 가지 비용을 치른다. AZ-a가 장애를 겪으면 다른 AZ의 출구도 함께 끊기고, AZ-b·c에서 AZ-a로 넘어가는 트래픽에 *AZ 간 전송 요금* 이 추가된다. 원칙은 "AZ마다 NAT Gateway 하나, 프라이빗 서브넷의 기본 경로는 같은 AZ의 NAT"다.

#fig("/figures/p04/ch29-vpc-egress.svg", [VPC 출구 경로 비교. 같은 S3 요청도 NAT, 게이트웨이 엔드포인트, 인터페이스 엔드포인트에 따라 경로와 비용이 다르다], width: 95%)

S3로 가는 트래픽은 대표적인 함정이다. 대용량 로그·백업을 S3에 올리는 배치가 NAT Gateway를 거치면 GB당 처리 요금이 그대로 붙는다. *게이트웨이 엔드포인트* 는 라우팅 테이블에 S3 접두사 목록(`pl-…`)을 타깃으로 추가하는 방식이라 무료이고 대역폭 한도도 없다. 다만 같은 리전 S3에만 쓸 수 있고, 온프레미스나 다른 리전에서 DX·TGW를 거쳐 접근할 수는 없다. 그런 경우에는 *인터페이스 엔드포인트* 를 만들어 사설 IP로 노출해야 한다.

```hcl
# S3 게이트웨이 엔드포인트 + 정책: 우리 조직의 버킷만 허용
resource "aws_vpc_endpoint" "s3" {
  vpc_id            = aws_vpc.main.id
  service_name      = "com.amazonaws.ap-northeast-2.s3"
  vpc_endpoint_type = "Gateway"
  route_table_ids   = aws_route_table.private[*].id
  policy = jsonencode({
    Statement = [{
      Effect    = "Allow", Principal = "*", Action = "s3:*", Resource = "*"
      Condition = { StringEquals = { "aws:ResourceOrgID" = "o-abc123xyz" } }
    }]
  })
}

# STS 인터페이스 엔드포인트 (프라이빗 DNS로 기본 엔드포인트 이름을 가로챔)
resource "aws_vpc_endpoint" "sts" {
  vpc_id              = aws_vpc.main.id
  service_name        = "com.amazonaws.ap-northeast-2.sts"
  vpc_endpoint_type   = "Interface"
  subnet_ids          = aws_subnet.private[*].id
  security_group_ids  = [aws_security_group.endpoints.id]
  private_dns_enabled = true
}
```

`private_dns_enabled`를 켜면 VPC 안에서 `sts.ap-northeast-2.amazonaws.com`이 엔드포인트 ENI의 사설 IP로 해석된다. 애플리케이션 코드를 고치지 않고 경로만 바꿀 수 있지만, 같은 서비스에 대해 공유 서비스 VPC에 엔드포인트를 모아 두고 다른 VPC가 TGW로 접근하게 하는 "중앙 엔드포인트" 패턴에서는 프라이빗 DNS를 끄고 Route 53 프라이빗 호스팅 영역을 직접 만들어 각 VPC에 연결해야 한다. 엔드포인트 하나가 AZ당 시간 요금을 받으므로, 수백 개 VPC에서 수십 개 서비스 엔드포인트를 각각 만드는 비용과 TGW 처리 요금을 비교해 결정한다.

=== 보안 그룹과 NACL의 평가 모델

보안 그룹(SG)과 네트워크 ACL(NACL)은 둘 다 "방화벽 규칙"처럼 보이지만 평가 모델이 다르다.

#table(
  columns: (auto, 1fr, 1fr),
  [항목], [보안 그룹], [NACL],
  [적용 지점], [ENI(인스턴스·엔드포인트·LB 노드)], [서브넷 경계],
  [상태], [상태 기반: 응답 자동 허용], [무상태: 응답 방향 규칙 필요],
  [규칙 종류], [허용만], [허용·거부, 번호 순서 평가],
  [평가 방식], [모든 규칙의 합집합], [가장 낮은 번호부터 첫 일치],
  [소스 지정], [CIDR, 접두사 목록, 다른 SG ID], [CIDR만],
  [기본 할당량], [SG당 인바운드·아웃바운드 각 60개, ENI당 SG 5개], [NACL당 규칙 20개(최대 40)],
)

SG 규칙 수 할당량은 "ENI당 SG 수 × SG당 규칙 수"의 곱이 1,000을 넘지 못하도록 묶여 있다. 규칙이 많아지는 조직이라면 CIDR 나열 대신 *관리형 접두사 목록* 으로 묶고, SG 참조를 적극적으로 써야 한다. 접두사 목록은 RAM으로 다른 계정과 공유할 수 있어 "사내 IDC 대역"처럼 조직 공통으로 쓰는 값을 한 곳에서 관리한다.

SG는 상태 기반이므로 연결이 열린 뒤 규칙을 지워도 *이미 추적 중인 연결은 끊기지 않는다*. 침해 대응에서 "SG에서 공격자 IP를 막았는데 세션이 계속 살아 있다"는 현상이 바로 이것이다. 즉시 차단하려면 NACL 거부 규칙을 쓴다. NACL은 무상태라 다음 패킷부터 바로 막힌다. 반대로 NACL을 설계할 때는 클라이언트 임시 포트(Linux 32768–60999, Windows 49152–65535, NAT Gateway 1024–65535) 방향의 응답 허용을 빠뜨리지 않아야 한다.

=== 매핑 서비스와 캡슐화

AWS는 2015년 re:Invent "A Day in the Life of a Billion Packets"에서 VPC 데이터 경로의 원리를 공개했다. 송신 호스트는 목적지 VPC 주소를 보고 *매핑 서비스(Mapping Service)* 에 "이 VPC의 10.0.2.15는 지금 어느 물리 호스트에 있는가"를 질의한다. 결과는 호스트에 캐시되고, 패킷은 VPC 식별자를 담은 자체 캡슐화 헤더로 감싸져 물리 망(기판 망, substrate)으로 나간다. 수신 호스트는 다시 매핑 서비스로 출발지 정보를 검증해 *스푸핑* 을 막는다. 이 "양쪽 끝에서의 검증"은 VPC 격리의 핵심이다. 물리 망 스위치는 VPC를 전혀 모르며, 단지 호스트 간 IP 패킷을 ECMP로 나를 뿐이다.

이 구조 덕분에 VPC 생성은 수 초 만에 끝나고, 하나의 물리 망 위에 수백만 개의 VPC가 겹치는 CIDR로 공존할 수 있다. 동시에 제약도 생긴다. 패킷당 처리 비용이 호스트에 있으므로 인스턴스 유형별로 *PPS(초당 패킷) 한도* , *흐름 수 한도(conntrack)* , *대역폭 한도* 가 존재한다. ENA 드라이버의 `ethtool -S` 출력에 보이는 `bw_in_allowance_exceeded`, `pps_allowance_exceeded`, `conntrack_allowance_exceeded`, `linklocal_allowance_exceeded` 카운터가 바로 이 한도에 걸린 패킷 수다. "망은 멀쩡한데 가끔 패킷이 사라진다"는 장애의 상당수는 이 카운터로 설명된다.

```sh
$ ethtool -S eth0 | grep allowance
     bw_in_allowance_exceeded: 0
     bw_out_allowance_exceeded: 18234
     pps_allowance_exceeded: 0
     conntrack_allowance_exceeded: 412
     linklocal_allowance_exceeded: 9071
```

위 예에서 `linklocal_allowance_exceeded`가 크다면 인스턴스 메타데이터(169.254.169.254)나 Route 53 Resolver(VPC+2)에 대한 질의가 ENI당 초당 1,024패킷 한도를 넘었다는 뜻이다. 대규모 컨테이너 노드에서 DNS 캐시(NodeLocal DNSCache 등)를 두어야 하는 이유가 여기 있다.

== Nitro System: 네트워크를 카드로 내리다

초기 EC2는 Xen 하이퍼바이저와 dom0가 네트워크·스토리지 I/O를 소프트웨어로 처리했다. 호스트 CPU의 상당 부분이 I/O 에뮬레이션에 쓰였고 지터도 컸다. AWS는 2013년 C3 인스턴스에서 SR-IOV 기반 "향상된 네트워킹"을 시작했고, 2015년 이스라엘의 칩 설계사 *Annapurna Labs* 를 인수한 뒤 I/O 기능을 전용 하드웨어로 옮기는 *Nitro System* 을 완성했다. 2017년 C5가 Nitro 하이퍼바이저를 처음 사용했으며, 이후 출시되는 모든 인스턴스는 Nitro 기반이다.

#fig("/figures/p04/ch29-nitro.svg", [Nitro System의 구성. 네트워크·스토리지·보안 기능이 호스트 CPU에서 전용 카드로 내려간다], width: 92%)

Nitro는 세 부분으로 이루어진다.

+ *Nitro Card* — PCIe 카드 형태의 전용 ASIC. VPC 카드는 게스트에 ENA(Elastic Network Adapter) 장치를 SR-IOV 가상 기능으로 노출하고, 캡슐화·매핑 캐시·보안 그룹 평가·흐름 추적·대역폭 셰이핑을 하드웨어에서 수행한다. EBS 카드는 원격 블록 스토리지를 NVMe 장치로 보이게 한다.
+ *Nitro Security Chip* — 메인보드에 붙어 하드웨어 자원과 펌웨어 쓰기를 통제하고, 부팅 시 펌웨어 무결성을 측정한다.
+ *Nitro Hypervisor* — KVM 기반이지만 CPU·메모리 할당만 맡는 얇은 계층. 네트워크 스택이나 셸이 없다.

네트워크 관점의 의미는 분명하다. 보안 그룹은 "가상 방화벽 장비"가 아니라 *모든 호스트의 NIC에서 동시에 집행되는 분산 방화벽* 이다. 그래서 보안 그룹은 처리량 병목이 되지 않으며, 같은 서브넷 내 통신에도 적용된다. 반대로 상태 기반(stateful)이라 흐름 추적 테이블을 소비한다. 모든 트래픽을 허용하는 0.0.0.0/0 규칙은 추적이 생략되는(untracked) 경우가 있지만, 특정 포트만 허용하면 모든 연결이 추적되어 conntrack 한도에 영향을 준다. 고성능 UDP 서비스(DNS, 게임 서버)에서 이 차이가 체감된다.

AWS가 2022년 공개한 백서 「The Security Design of the AWS Nitro System」은 *운영자 접근 부재* 를 강조한다. Nitro 호스트에는 AWS 직원이 로그인할 수 있는 SSH나 대화형 셸이 존재하지 않고, 모든 운영 작업은 인증·기록되는 제한된 API로만 이루어진다. 이 주장은 2023년 NCC Group의 독립 검토 보고서에서도 확인되었다. 같은 기반 위에 메모리 암호화와 원격 증명을 제공하는 *Nitro Enclaves* 가 있다.

#table(
  columns: (auto, 1fr, auto),
  [세대/기능], [특징], [대략 시기],
  [Enhanced Networking (ixgbevf)], [SR-IOV, 최대 10 Gbps], [2013],
  [ENA], [자체 NIC 드라이버, 최대 100 Gbps 이상, 멀티 큐], [2016],
  [Nitro 하이퍼바이저], [C5부터, 하드웨어 오프로드 일체화], [2017],
  [EFA], [OS 바이패스(libfabric), HPC·ML 집단 통신], [2018],
  [ENA Express], [TCP/UDP 흐름을 SRD로 운반], [2022],
  [Nitro v5\~v6], [인스턴스당 200\~400 Gbps 이상, P5/Trn2의 3.2 Tbps EFA], [2023–2025],
)

== Hyperplane: 상태 기반 서비스를 수평 확장하는 법

NAT Gateway, Network Load Balancer(NLB), PrivateLink, Gateway Load Balancer, EFS의 마운트 타깃은 공통점이 있다. 모두 *대규모 연결 상태* 를 다루면서도 사용자에게 "용량 계획"을 요구하지 않는다는 것이다. 이 서비스들은 AWS 내부 플랫폼 *Hyperplane* 위에 구축되었다(re:Invent 2017 "Another Day, Another Billion Flows" 등에서 공개).

Hyperplane의 원리는 다음과 같다. 수많은 Nitro 기반 노드가 하나의 거대한 분산 상태 머신을 이룬다. 각 흐름의 상태(예: NAT 변환 쌍)는 *셔플 샤딩(shuffle sharding)* 으로 고른 소수의 노드에 복제된다. 고객마다 서로 다른 노드 조합을 배정하므로, 한 고객의 비정상 트래픽이 다른 고객 대부분과 같은 노드 조합을 공유할 확률은 극히 낮다. 노드 하나가 죽어도 흐름 상태는 다른 복제본에 남는다. 이것이 NLB가 수백만 RPS 규모로 "사전 워밍(pre-warming)" 없이 확장되고, NAT Gateway가 AZ당 최대 100 Gbps까지 자동 확장되는 이유다.

#note("NAT Gateway의 함정")[
  NAT Gateway는 목적지 IP·포트 조합당 최대 55,000개의 동시 연결을 지원한다. 하나의 외부 API 엔드포인트로 수만 개의 연결을 여는 워크로드는 `ErrorPortAllocation` 메트릭이 오른다. 보조 퍼블릭 IP를 NAT Gateway에 추가하거나(2023년 지원), 커넥션 풀을 쓰고, AWS 서비스는 VPC 엔드포인트로 우회하자. NAT Gateway의 GB당 데이터 처리 요금도 이 결정의 중요한 근거다.
]

PrivateLink는 Hyperplane의 대표 응용이다. 서비스 제공자는 NLB 뒤에 서비스를 두고 *엔드포인트 서비스* 를 만든다. 소비자는 자기 VPC 서브넷에 *인터페이스 엔드포인트(ENI)* 를 만든다. 두 VPC의 CIDR이 겹쳐도 되고, 라우팅을 섞지 않으며, 트래픽은 항상 소비자에서 제공자 방향으로만 개시된다. 금융권 SaaS 연동, 사내 플랫폼 팀의 내부 API 제공에서 VPC 피어링 대신 PrivateLink를 쓰는 이유는 이 *단방향성과 최소 노출* 이다.

== SRD와 ENA Express: TCP 너머의 전송

대규모 데이터센터에서 TCP는 두 가지 약점이 있다. 하나의 흐름이 하나의 ECMP 경로에 고정되어 경로 하나가 혼잡하면 꼬리 지연이 폭증하고, 손실 복구가 밀리초 단위 RTO에 묶인다. AWS는 2020년 IEEE Micro 논문 「A Cloud-Optimized Transport Protocol for Elastic and Scalable HPC」(Shalev 외)에서 Nitro 카드에 구현한 *SRD(Scalable Reliable Datagram)* 를 공개했다.

#fig("/figures/p04/ch29-srd.svg", [SRD의 다중 경로 분산. 하나의 흐름의 패킷을 여러 스파인 경로로 보내고 혼잡 경로를 피한다], width: 92%)

SRD의 설계 선택은 TCP와 정반대에 가깝다.

- *순서를 보장하지 않는다.* 패킷 순서 복원은 상위 계층(EFA의 경우 libfabric, ENA Express의 경우 수신 Nitro 카드)에 맡긴다. 순서 보장을 포기하면 다중 경로 분산이 자유로워진다.
- *다중 경로 분산(packet spraying).* 캡슐화 헤더의 엔트로피 값(UDP 소스 포트 등)을 바꿔 ECMP가 서로 다른 경로를 고르게 한다. 한 흐름이 최대 수십\~수백 개의 경로를 동시에 쓴다.
- *빠른 재전송.* RTT가 수십 μs 수준이므로 재전송 타이머도 μs 단위다. 커널 TCP의 최소 RTO(Linux 기본 200 ms)와 비교하면 몇 자릿수가 작다.
- *경로별 혼잡 제어.* 경로마다 RTT를 측정해 지연이 커진 경로를 회피하고 송신 속도를 조정한다.

*ENA Express* (2022년 11월 발표)는 이 SRD를 일반 TCP/UDP 트래픽에 투명하게 적용한다. 같은 AZ 안의 지원 인스턴스끼리 ENA Express를 켜면, 애플리케이션은 평범한 TCP 소켓을 쓰지만 Nitro 카드 사이 구간은 SRD로 운반된다. AWS 발표 기준으로 단일 흐름 대역폭이 5 Gbps에서 25 Gbps로 늘고, P99.9 꼬리 지연이 최대 85% 줄어든다. 단점도 있다. SRD 헤더 때문에 MTU가 8,900바이트로 약간 줄고, 다른 AZ나 Transit Gateway를 거치는 트래픽에는 적용되지 않는다.

```sh
# ENA Express 활성화 (CLI)
$ aws ec2 modify-network-interface-attribute \
    --network-interface-id eni-0abc1234def567890 \
    --ena-srd-specification \
      'EnaSrdEnabled=true,EnaSrdUdpSpecification={EnaSrdUdpEnabled=true}'
# 실제로 SRD로 나간 패킷 확인
$ ethtool -S eth0 | grep ena_srd
     ena_srd_tx_pkts: 9381211
     ena_srd_eligible_tx_pkts: 9402003
```

ML 학습 클러스터에서 쓰이는 *EFA(Elastic Fabric Adapter)* 는 같은 SRD를 OS 바이패스 형태로 제공한다. NCCL의 aws-ofi-nccl 플러그인을 통해 GPU 간 all-reduce가 EFA 위에서 수행되며, P5 인스턴스는 인스턴스당 3,200 Gbps의 EFA 대역폭을 갖는다. 이 클러스터들은 *UltraCluster* 라는 이름의 비차단(non-blocking) 페타비트급 패브릭에 배치된다. 30장에서 다룰 Google의 Falcon, 9부의 RoCE·Ultra Ethernet과 비교해 보면, AWS는 "무손실 이더넷(PFC) 대신 손실을 허용하고 전송 계층을 하드웨어에서 고친다"는 노선을 일찍 택했다는 점이 특징이다.

== 멀티 VPC 연결: 피어링에서 Cloud WAN까지

조직이 커지면 계정과 VPC가 수십\~수천 개가 된다. 연결 방식은 규모에 따라 진화한다.

#table(
  columns: (auto, 1fr, 1fr),
  [방식], [장점], [한계],
  [VPC 피어링], [추가 홉 없음, 데이터 처리 요금 없음(동일 AZ)], [비전이적(non-transitive), n(n−1)/2 메시 폭증, CIDR 중복 불가],
  [Transit Gateway], [허브-앤-스포크, 라우팅 테이블로 세그먼트 분리, DX·VPN 집선], [GB당 처리 요금, 추가 홉, 리전 단위],
  [PrivateLink], [서비스 단위 단방향 노출, CIDR 중복 허용], [L4(TCP/UDP) 서비스 단위, 양방향 망 연결 아님],
  [VPC Lattice], [L7 서비스 네트워크, IAM 인증 정책], [HTTP/gRPC·TCP 중심, 비교적 신규],
  [Cloud WAN], [정책(JSON) 기반 글로벌 망, 세그먼트 자동 전파], [추상화 비용, 학습 곡선],
)

=== Transit Gateway

*Transit Gateway(TGW)* 는 2018년 출시된 리전 단위 분산 라우터다. VPC, VPN, Direct Connect Gateway, 다른 리전 TGW(피어링), SD-WAN 어플라이언스(Connect 어태치먼트, GRE+BGP)를 *어태치먼트* 로 붙인다. 내부적으로 역시 Hyperplane 위에서 구현되며, VPC 어태치먼트당 AZ별 최대 100 Gbps·750만 PPS의 대역폭을 제공한다(과거 문서는 50 Gbps로 안내했다).

TGW의 힘은 *여러 개의 라우팅 테이블* 에 있다. 각 어태치먼트는 하나의 테이블에 *연결(association)* 되고, 여러 테이블에 자기 경로를 *전파(propagation)* 할 수 있다. 연결은 "이 어태치먼트에서 들어온 패킷이 어느 테이블을 조회하는가", 전파는 "이 어태치먼트의 CIDR을 어느 테이블에 광고하는가"다. 이 둘을 분리하면 운영·개발 VPC 간 직접 통신은 막으면서 둘 다 공유 서비스 VPC에는 닿게 하는 *VRF식 세그먼트* 를 만들 수 있다.

#fig("/figures/p04/ch29-tgw.svg", [TGW 허브-앤-스포크. 검사 VPC로 트래픽을 끌어들이고 Direct Connect로 온프레미스와 연결한다], width: 92%)

*중앙 검사(inspection) VPC* 패턴은 금융·공공 클라우드의 표준이다. 스포크 VPC의 기본 경로(0.0.0.0/0)를 TGW로 보내고, TGW의 스포크용 테이블은 모든 트래픽을 검사 VPC 어태치먼트로 보낸다. 검사 VPC에는 AWS Network Firewall(Suricata 호환 규칙 엔진)이나 *Gateway Load Balancer(GWLB)* 뒤의 서드파티 방화벽이 있다. GWLB는 GENEVE(UDP 6081)로 원 패킷을 그대로 감싸 방화벽 어플라이언스에 전달하고, 5-tuple 해시로 흐름 대칭성을 보장한다. 이때 TGW 어태치먼트에 *어플라이언스 모드* 를 켜야 한다. 끄면 왕복 트래픽이 서로 다른 AZ의 방화벽으로 가서 상태 기반 방화벽이 응답 패킷을 버린다. 실무에서 가장 흔한 "TGW 비대칭 라우팅" 장애다.

```hcl
# Terraform: 세그먼트 분리용 TGW 라우팅 테이블
resource "aws_ec2_transit_gateway" "hub" {
  amazon_side_asn                 = 64512
  default_route_table_association = "disable"
  default_route_table_propagation = "disable"
}
resource "aws_ec2_transit_gateway_route_table" "spoke" {
  transit_gateway_id = aws_ec2_transit_gateway.hub.id
}
resource "aws_ec2_transit_gateway_route" "to_inspection" {
  destination_cidr_block         = "0.0.0.0/0"
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.spoke.id
  transit_gateway_attachment_id  = aws_ec2_transit_gateway_vpc_attachment.inspection.id
}
resource "aws_ec2_transit_gateway_vpc_attachment" "inspection" {
  transit_gateway_id     = aws_ec2_transit_gateway.hub.id
  vpc_id                 = aws_vpc.inspection.id
  subnet_ids             = aws_subnet.inspection_tgw[*].id
  appliance_mode_support = "enable"   # 흐름 대칭 보장
}
```

기본 연결·전파를 끄는 첫 두 줄이 중요하다. 기본값을 켜 두면 새 VPC가 붙는 순간 모든 VPC와 통신 가능한 평면(flat) 망이 된다.

TGW를 설계할 때 반드시 알아야 할 할당량은 다음과 같다(2026년 공식 문서 기준).

#table(
  columns: (auto, auto, 1fr),
  [항목], [기본값], [비고],
  [VPC 어태치먼트 대역폭], [AZ당 최대 100 Gbps], [Service Quotas로 조정 불가, SA/TAM 상담],
  [VPC 어태치먼트 패킷 처리], [AZ당 최대 750만 PPS], [DX Gateway·피어링 어태치먼트도 동일 기준],
  [Connect 어태치먼트], [GRE 피어당 최대 5 Gbps, 어태치먼트당 4피어·20 Gbps], [SD-WAN 연동],
  [VPN 터널], [Standard 1.25 Gbps / Large 5 Gbps], [Large는 2025년 11월 도입],
  [TGW당 어태치먼트], [5,000개], [],
  [TGW당 라우팅 테이블], [20개], [조정 가능],
  [라우팅 테이블당 경로], [10,000개], [정적+전파 합계],
  [MTU], [8,500바이트(VPC·DX·피어링)], [VPN은 1,500],
)

마지막 행이 자주 놓쳐진다. VPC 내부는 9,001바이트 점보 프레임이지만 TGW를 지나면 8,500바이트로 줄어든다. TGW는 TCP SYN에 MSS 클램핑을 적용해 TCP는 대부분 보정되지만, 이보다 큰 UDP·ICMP 패킷은 버린다. 터널·UDP 기반 워크로드에서는 PMTUD가 동작하도록 ICMP Type 3 Code 4를 허용하거나 MTU를 직접 낮춰야 한다.

TGW의 경로 선택은 일반 라우터처럼 *최장 접두사 일치* 가 우선이다. 같은 접두사가 여러 출처에서 오면 정적 경로 > 전파된 VPC 경로 > DX Gateway 경로 > Connect(BGP) 경로 > VPN 경로 순으로 고른다. 현장에서 "VPN으로 백업을 걸었는데 DX가 살아 있을 때도 VPN으로 나간다"는 장애는 대개 VPN 쪽이 더 긴 접두사를 광고했기 때문이다. 문제가 생기면 CLI로 실제 테이블을 조회한다.

```sh
# 특정 목적지가 어느 어태치먼트로 가는지 확인
$ aws ec2 search-transit-gateway-routes \
    --transit-gateway-route-table-id tgw-rtb-0a1b2c3d \
    --filters "Name=route-search.longest-prefix-match,Values=172.16.40.10"
# 어태치먼트별 연결·전파 상태 확인
$ aws ec2 get-transit-gateway-route-table-associations \
    --transit-gateway-route-table-id tgw-rtb-0a1b2c3d
$ aws ec2 get-transit-gateway-route-table-propagations \
    --transit-gateway-route-table-id tgw-rtb-0a1b2c3d
# 블랙홀 경로(어태치먼트 삭제 후 남은 정적 경로) 찾기
$ aws ec2 search-transit-gateway-routes \
    --transit-gateway-route-table-id tgw-rtb-0a1b2c3d \
    --filters "Name=state,Values=blackhole"
```

TGW는 *TGW Flow Logs* 를 별도로 제공한다. VPC Flow Logs가 ENI 관점이라면 TGW Flow Logs는 어태치먼트 관점이라, 어떤 VPC 쌍 사이에 트래픽이 많은지(비용 배분), 어떤 어태치먼트에서 패킷이 `blackhole`이나 `no-route`로 버려지는지를 볼 수 있다. 계정이 수백 개인 조직은 TGW Flow Logs를 Athena로 조회해 "AZ 간·VPC 간 트래픽 상위 20쌍" 대시보드를 만들어 두면 비용 이상 징후를 빨리 찾는다.

=== 리전 간 연결과 TGW 피어링

TGW는 리전 단위이므로 리전이 둘 이상이면 *TGW 피어링 어태치먼트* 로 잇는다. 피어링은 AWS 글로벌 백본을 쓰고 자동 암호화되지만 *동적 경로 전파가 없다*. 상대 리전 CIDR을 정적 경로로 넣어야 하며, 피어링은 전이적이지 않으므로 서울–도쿄–싱가포르를 이으려면 메시가 필요하다. 2024년부터 Cloud WAN과 TGW 사이 피어링에서도 정적 관리 부담을 줄이는 방향으로 기능이 추가되고 있으나, 세 리전 이상을 운영한다면 처음부터 Cloud WAN을 검토하는 편이 낫다.


=== Cloud WAN

리전이 여럿이면 TGW 피어링 메시와 정적 경로 관리가 다시 복잡해진다. 2022년 7월 GA된 *AWS Cloud WAN* 은 "코어 네트워크 정책"이라는 JSON 문서로 글로벌 망을 선언한다. 엣지 로케이션(리전), 세그먼트(prod, dev, shared), 어태치먼트 태그에 따른 자동 세그먼트 배정, 세그먼트 간 공유 규칙을 정의하면 AWS가 리전 간 BGP 전파와 라우팅 테이블을 생성한다. 내부적으로는 TGW와 같은 기술을 쓰는 *Core Network Edge(CNE)* 가 리전마다 배치된다.

```json
{
  "version": "2021.12",
  "core-network-configuration": {
    "asn-ranges": ["64520-64530"],
    "edge-locations": [{"location": "ap-northeast-2"}, {"location": "ap-northeast-1"}]
  },
  "segments": [
    {"name": "prod", "require-attachment-acceptance": true},
    {"name": "dev",  "isolate-attachments": false}
  ],
  "attachment-policies": [{
    "rule-number": 100,
    "conditions": [{"type": "tag-value", "key": "env", "value": "prod", "operator": "equals"}],
    "action": {"association-method": "constant", "segment": "prod"}
  }]
}
```

`require-attachment-acceptance`를 켜면 태그만으로 운영 세그먼트에 무단 합류하는 것을 막고 네트워크 팀의 승인을 거치게 할 수 있다. 정책 문서가 Git에 저장되고 코드 리뷰를 거치면 "누가 언제 어떤 세그먼트를 열었는가"가 자연스럽게 기록된다.

== 하이브리드 연결: Site-to-Site VPN과 Direct Connect

온프레미스 데이터센터와 AWS를 잇는 방법은 두 가지다. *Site-to-Site VPN* 은 인터넷 위 IPsec 터널 두 개(서로 다른 AZ 엔드포인트)를 BGP로 묶는다. 터널당 대역폭은 오랫동안 1.25 Gbps였고, 2025년 11월부터 연결 생성 시 *Large(5 Gbps)* 터널을 고를 수 있다(가속 VPN과는 함께 쓸 수 없다). 그 이상은 ECMP로 여러 VPN 연결을 TGW에 묶는다. 빠르게 구성할 수 있고 저렴하지만 인터넷 품질에 종속된다.

*Direct Connect(DX)* 는 고객 라우터와 AWS 라우터를 DX 로케이션에서 물리적으로 교차 연결(cross-connect)하는 전용 회선이다. 1·10·100 Gbps 전용 연결과, 파트너가 제공하는 50 Mbps\~25 Gbps 호스티드 연결이 있으며, 2024년 7월부터 일부 로케이션에서 400 Gbps 전용 포트가 제공된다. 서울에는 KINX(가산), LG유플러스 등의 시설에 DX 로케이션이 있어, 국내 기업은 IDC에서 통신사 전용회선으로 이 로케이션까지 연결한 뒤 크로스 커넥트를 신청한다.

DX 위에는 802.1Q VLAN으로 구분되는 *가상 인터페이스(VIF)* 를 만든다.

#table(
  columns: (auto, 1fr, auto),
  [VIF 종류], [용도], [BGP로 받는 경로],
  [Private VIF], [단일 VPC(VGW) 또는 DX Gateway를 통한 다수 VPC], [VPC CIDR],
  [Transit VIF], [DX Gateway → Transit Gateway], [TGW에 연결된 CIDR 요약],
  [Public VIF], [S3 등 AWS 퍼블릭 엔드포인트에 공인 IP로 접근], [AWS 공인 프리픽스(수천 개)],
)

설계 시 주의할 점은 다음과 같다.

- *이중화 기준.* AWS의 「Resiliency Toolkit」은 중요 워크로드에 *두 개의 DX 로케이션 × 각 두 개의 연결* (최대 복원력 모델)을 권장한다. 한 로케이션 안에서 회선만 둘로 늘리면 시설 장애에 함께 죽는다.
- *BGP 경로 제어.* AWS는 고객이 광고한 경로 중 최장 프리픽스를 우선하고, 같은 길이면 AS-PATH, 그다음 로컬 선호 커뮤니티(`7224:7100` 낮음 \~ `7224:7300` 높음)를 따른다. 액티브/스탠바이를 만들려면 스탠바이 쪽에 AS-PATH 프리펜딩이나 낮은 로컬 선호 커뮤니티를 쓴다.
- *BFD.* 기본 BGP 홀드 타이머(90초)로는 장애 전환이 너무 느리다. 고객 라우터에서 BFD(예: 300 ms × 3)를 켜면 AWS 쪽은 비동기 BFD로 응답한다.
- *VPN 백업.* DX가 끊기면 같은 프리픽스를 VPN으로도 광고해 두어 자동 전환되게 한다. AWS는 같은 프리픽스라면 DX 경로를 VPN보다 우선한다.
- *암호화.* DX 자체는 암호화되지 않은 전용 회선이다. 10/100/400 Gbps 전용 연결은 *MACsec(802.1AE)* 을 지원하고, 그 밖에는 DX 위에 IPsec VPN(Private IP VPN)을 올린다.

```text
! 온프레미스 라우터 (Cisco IOS-XE 예) — DX Transit VIF, 액티브 회선
router bgp 65010
 neighbor 169.254.10.1 remote-as 64512
 neighbor 169.254.10.1 password 7 <MD5_KEY>
 neighbor 169.254.10.1 fall-over bfd
 address-family ipv4
  network 172.16.0.0 mask 255.240.0.0
  neighbor 169.254.10.1 route-map DX-OUT out
  neighbor 169.254.10.1 prefix-list FROM-AWS in
!
route-map DX-OUT permit 10
 set community 7224:7300      ! AWS 측 로컬 선호 '높음'
```

=== Direct Connect 운영 명령과 SiteLink

DX는 콘솔보다 CLI로 상태를 보는 편이 빠르다. BGP 상태, 받은 경로 수, 광 레벨까지 확인할 수 있다.

```sh
# 연결과 VIF 상태
$ aws directconnect describe-connections --query \
    'connections[].{id:connectionId,bw:bandwidth,loc:location,state:connectionState,macsec:macSecCapable}'
$ aws directconnect describe-virtual-interfaces --query \
    'virtualInterfaces[].{vif:virtualInterfaceId,type:virtualInterfaceType,vlan:vlan,bgp:bgpPeers[0].bgpStatus}'
# 장애 시험: BGP 세션을 일정 시간 강제로 내려 페일오버 검증 (최대 72시간)
$ aws directconnect start-bgp-failover-test \
    --virtual-interface-id dxvif-ffabc123 --test-duration-in-minutes 30
# CloudWatch 지표: ConnectionState, ConnectionBpsEgress, ConnectionLightLevelRx
```

`start-bgp-failover-test`는 실제 회선을 뽑지 않고 AWS 쪽 BGP 세션을 내려 백업 경로 전환을 확인한다. 금융권처럼 연 1회 이상 이중화 시험을 문서로 남겨야 하는 조직에서 특히 유용하다. 광 수신 레벨(`ConnectionLightLevelRx`)이 서서히 떨어지는 추세는 패치 코드 오염이나 커넥터 손상의 전조이므로 경보를 걸어 두자.

*SiteLink* 는 DX 로케이션 사이를 AWS 백본으로 직접 연결하는 기능이다. 서울 IDC와 도쿄 IDC를 각각 DX로 연결해 두었다면, SiteLink를 켠 VIF끼리는 리전을 거치지 않고 가장 가까운 DX 로케이션 사이 경로로 통신한다. 사설 WAN을 별도로 사지 않고 AWS 백본을 기업 WAN처럼 쓰는 셈이다. 과금은 시간당 요금과 전송량 기반이다.

#table(
  columns: (auto, auto, auto, 1fr),
  [연결 형태], [속도], [MACsec], [적합한 경우],
  [호스티드 연결], [50 Mbps–25 Gbps], [불가], [소규모, 빠른 개통, 파트너 망 경유],
  [전용 1 Gbps], [1 Gbps], [불가], [초기 하이브리드],
  [전용 10/100 Gbps], [10, 100 Gbps], [일부 로케이션], [일반 대기업, LAG로 묶기],
  [전용 400 Gbps], [400 Gbps], [일부 로케이션], [ML 데이터셋 이동, 대규모 복제(2024년 7월 도입)],
)

400 Gbps 전용 연결이 나오기 전에는 100 Gbps 4개를 LAG로 묶어야 했다. LAG는 구성원 링크마다 크로스 커넥트·광모듈을 관리해야 하고 해시 편중으로 실제 처리량이 4배에 못 미치는 경우가 많다. 다만 400G는 일부 로케이션에서만 제공되므로, 서울 로케이션에서 사용 가능한지는 신청 전에 DX 로케이션 목록에서 확인해야 한다.

== 로드밸런서와 EKS 네트워킹

=== 세 종류의 ELB

#table(
  columns: (auto, 1fr, 1fr, 1fr),
  [항목], [ALB], [NLB], [GWLB],
  [계층], [L7(HTTP/1.1, HTTP/2, gRPC)], [L4(TCP, UDP, TLS)], [L3(모든 IP 패킷)],
  [구현], [EC2 기반 프록시 노드 집합, 자동 확장], [Hyperplane], [Hyperplane],
  [고정 IP], [불가(DNS 이름만)], [AZ당 고정 IP/EIP], [해당 없음],
  [클라이언트 IP], [`X-Forwarded-For`], [기본 보존(인스턴스 타깃), PROXY v2], [원 패킷 그대로],
  [교차 영역 분산], [기본 켜짐], [기본 꺼짐], [기본 꺼짐],
  [주 용도], [웹·API, 경로·호스트 기반 라우팅], [고성능 TCP/UDP, PrivateLink 제공자], [방화벽·IDS 삽입],
)

NLB에서 *교차 영역 분산이 기본으로 꺼져 있다* 는 점은 설계에 직접 영향을 준다. 클라이언트는 DNS로 받은 AZ별 NLB IP 중 하나로 접속하고, 해당 AZ 노드는 같은 AZ의 타깃에만 보낸다. AZ-a에 타깃이 2대, AZ-b에 8대라면 AZ-a의 두 대가 전체 트래픽의 절반을 받는다. 교차 영역을 켜면 균등해지지만 AZ 간 전송 요금이 생긴다. 쿠버네티스에서 파드 분포가 AZ마다 다르면 이 불균형이 그대로 드러나므로 `topologySpreadConstraints`로 AZ 대칭을 맞추는 것이 먼저다.

ALB는 DNS 이름이 가리키는 IP가 수시로 바뀐다. 방화벽 허용 목록에 ALB IP를 넣어야 하는 파트너가 있다면 NLB를 앞에 두고 ALB를 타깃으로 등록하는 *NLB → ALB* 구성이나 Global Accelerator의 고정 애니캐스트 IP를 쓴다.

=== EKS와 Amazon VPC CNI

EKS의 기본 CNI인 *Amazon VPC CNI* 는 파드에 VPC 사설 IP를 직접 준다. 파드는 오버레이 없이 VPC의 일급 시민이 되어 SG, Flow Logs, TGW 라우팅이 파드 IP에 그대로 적용된다. 대신 노드가 붙일 수 있는 ENI 수와 ENI당 IP 수가 파드 수 상한이 된다.

$ "최대 파드 수" = N_"ENI" times (N_"IP/ENI" - 1) + 2 $

예를 들어 m5.large는 ENI 3개, ENI당 IP 10개이므로 $3 times 9 + 2 = 29$ 개 파드가 상한이다. 작은 인스턴스를 많이 쓰면 파드 밀도가 낮고, 각 노드가 예비 IP를 미리 잡아 두는 *웜 풀* 때문에 서브넷 IP가 빠르게 소진된다. 해결책은 두 가지다.

- *접두사 위임(prefix delegation)*: ENI 슬롯마다 개별 IP 대신 /28 IPv4 접두사(16개 주소)를 할당한다. m5.large의 이론 상한이 크게 늘어나며, 실무에서는 kubelet의 `maxPods` 권장값(110 또는 250)에 걸린다. 서브넷에 연속된 /28 블록이 남아 있어야 하므로 단편화된 서브넷에서는 할당이 실패할 수 있다. *서브넷 CIDR 예약* 으로 /28 블록을 미리 확보해 두는 것이 좋다.
- *커스텀 네트워킹*: 노드는 기존 서브넷에, 파드는 100.64.0.0/10 같은 보조 CIDR 서브넷에 배치한다. `ENIConfig` 리소스로 AZ별 파드 서브넷과 SG를 지정한다.

```sh
# 접두사 위임 켜기와 웜 풀 조정
$ kubectl set env daemonset aws-node -n kube-system \
    ENABLE_PREFIX_DELEGATION=true WARM_PREFIX_TARGET=1
# 커스텀 네트워킹: AZ 레이블로 ENIConfig 자동 선택
$ kubectl set env daemonset aws-node -n kube-system \
    AWS_VPC_K8S_CNI_CUSTOM_NETWORK_CFG=true \
    ENI_CONFIG_LABEL_DEF=topology.kubernetes.io/zone
```

```yaml
apiVersion: crd.k8s.amazonaws.com/v1alpha1
kind: ENIConfig
metadata:
  name: ap-northeast-2a          # 노드의 zone 레이블과 이름이 같아야 함
spec:
  subnet: subnet-0pod2a0000000000 # 100.64.0.0/19 파드 전용 서브넷
  securityGroups: [sg-0podbase000000000]
```

*파드용 보안 그룹(Security Groups for Pods)* 을 쓰면 특정 파드에 별도 브랜치 ENI를 붙여 SG를 적용할 수 있다. RDS 접근을 "결제 서비스 파드만"으로 제한하는 식이다. 브랜치 ENI는 Nitro의 VLAN 트렁킹으로 구현되며 인스턴스 유형별 브랜치 ENI 수 한도가 있다. 네트워크 정책(34장)과 SG는 서로 다른 계층에서 동작하므로, 클러스터 내부 동서 트래픽은 NetworkPolicy로, VPC 자원(RDS, ElastiCache) 접근은 SG로 나누는 것이 일반적이다.

EKS 노드에서 파드 간 트래픽이 많다면 앞서 본 ENA 한도가 노드 단위로 적용된다는 점도 잊지 말자. 노드 하나에 파드 100개가 각각 DNS 조회를 하면 링크 로컬 1,024 PPS 한도를 쉽게 넘는다. NodeLocal DNSCache를 배포하고 CoreDNS의 `ndots` 기본값(5) 때문에 생기는 불필요한 검색 도메인 조회를 줄이면 `linklocal_allowance_exceeded`가 눈에 띄게 줄어든다.

== 네트워크 비용 설계

클라우드에서 네트워크는 *성능 문제이기 전에 비용 문제* 인 경우가 많다. 온프레미스에서는 회선과 장비를 사고 나면 트래픽이 무료였지만, AWS에서는 바이트마다 경로에 따라 요금이 붙는다. 아래는 공개 요금표(미국 동부 기준, 리전마다 다름)의 대략적 구조다.

#table(
  columns: (auto, auto, 1fr),
  [경로], [대략 단가(GB)], [비고],
  [같은 AZ, 사설 IP], [무료], [같은 AZ에서도 퍼블릭 IP를 쓰면 과금],
  [AZ 간], [양방향 각 \$0.01], [복제형 DB·Kafka의 주 비용원],
  [NAT Gateway 처리], [\$0.045 + 시간 요금], [인터넷 송신 요금은 별도로 추가],
  [TGW 처리], [\$0.02 + 어태치먼트 시간 요금], [송신 측 어태치먼트에서 과금],
  [인터페이스 엔드포인트], [\$0.01 내외 + AZ당 시간 요금], [게이트웨이 엔드포인트는 무료],
  [리전 간], [\$0.02 내외], [리전 쌍에 따라 다름],
  [인터넷 송신], [첫 구간 \$0.09부터 구간 할인], [CloudFront 경유 시 단가 낮음],
  [퍼블릭 IPv4], [IP당 시간 \$0.005], [2024년 2월부터, 사용 중 IP도 과금],
)

비용 최적화의 효과가 큰 순서는 대개 다음과 같다.

+ *S3·DynamoDB는 게이트웨이 엔드포인트로.* NAT 처리 요금이 바로 사라진다.
+ *AZ 친화 라우팅.* Kafka의 `client.rack`(가장 가까운 복제본에서 읽기), 쿠버네티스의 토폴로지 인식 라우팅(Topology Aware Routing, `trafficDistribution: PreferClose`)으로 AZ 간 트래픽을 줄인다.
+ *TGW를 거치지 않아도 되는 대량 트래픽 분리.* 같은 두 VPC 사이 대량 복제는 TGW 대신 VPC 피어링으로 직접 연결하면 TGW 처리 요금이 없다. TGW와 피어링을 함께 쓰면 최장 접두사 일치에 따라 피어링 경로가 우선하도록 서브넷 라우팅 테이블을 설계한다.
+ *퍼블릭 IPv4 정리.* 쓰지 않는 EIP, 퍼블릭 IP 자동 할당 서브넷을 찾아 줄이고, 가능한 곳은 IPv6나 ALB 뒤로 옮긴다. VPC IPAM의 퍼블릭 IP 인사이트가 계정 전체의 퍼블릭 IP 사용처를 보여 준다.

#note("비용은 Flow Logs로 추적한다")[
  Cost Explorer는 "DataTransfer-Regional-Bytes"처럼 사용 유형만 알려 줄 뿐 *어느 서비스가* 그 바이트를 만들었는지는 알려 주지 않는다. VPC Flow Logs에 `az-id`, `sublocation-type`, `flow-direction`, `traffic-path` 필드를 넣어 저장하고 Athena로 "AZ가 다른 출발지·목적지 쌍"을 집계하면 AZ 간 비용의 주범을 찾을 수 있다.
]

== IP 주소와 DNS 설계

클라우드 망 설계에서 가장 되돌리기 어려운 결정은 *주소 계획* 이다. VPC CIDR은 나중에 보조 CIDR을 추가할 수는 있지만 바꿀 수는 없다. 온프레미스, 다른 클라우드, 인수합병 대상 회사와 겹치면 TGW·DX로 연결할 수 없고 NAT를 끼워야 한다. *Amazon VPC IPAM* 은 조직 전체 풀을 정의하고 계정별로 겹치지 않는 CIDR을 자동 할당하며 규정 준수(중복·미사용) 상태를 추적한다. EKS처럼 파드마다 VPC IP를 쓰는 환경(34장의 Amazon VPC CNI)에서는 IP 소모가 매우 빠르므로, 100.64.0.0/10 대역을 보조 CIDR로 붙여 파드 전용 서브넷으로 쓰는 패턴이 흔하다. IPv6 전용 서브넷과 NAT64/DNS64는 IPv4 고갈과 퍼블릭 IPv4 과금(2024년 2월부터 IP당 시간 과금)에 대한 장기적 해법이다.

DNS는 *Route 53 Resolver* 가 각 VPC의 +2 주소에서 제공한다. 하이브리드 환경에서는 *인바운드 엔드포인트* (온프레미스 → AWS 프라이빗 호스팅 영역 조회)와 *아웃바운드 엔드포인트 + 전달 규칙* (AWS → 사내 도메인 조회)을 공유 서비스 VPC에 두고, RAM(Resource Access Manager)으로 규칙을 조직 전체에 공유한다. *Route 53 Resolver DNS Firewall* 은 알려진 악성 도메인이나 허용 목록 외 도메인 조회를 차단해 DNS 터널링 기반 데이터 유출을 막는다.

== 관측과 문제 해결

VPC는 패킷 캡처 지점이 보이지 않으므로 관측 도구를 미리 깔아 두어야 한다.

#table(
  columns: (auto, 1fr),
  [도구], [용도],
  [VPC Flow Logs], [ENI·서브넷·VPC 단위 흐름 기록(5-tuple, 허용/거부, 바이트). v5 필드로 `pkt-srcaddr`, `tcp-flags`, `traffic-path` 확인],
  [Traffic Mirroring], [ENI 패킷을 VXLAN(UDP 4789)으로 복제해 IDS·패킷 분석기로 전송],
  [Reachability Analyzer], [설정만으로 출발지→목적지 경로를 정적 분석해 차단 지점(SG, NACL, 라우팅) 표시],
  [Network Access Analyzer], ["인터넷에서 DB 서브넷으로 가는 경로가 있는가" 같은 정책 질의],
  [CloudWatch Network Monitor·Internet Monitor], [하이브리드 경로 지연·손실, 사용자 관점 인터넷 품질],
  [ENA 통계(`ethtool -S`)], [인스턴스 한도 초과 드롭 확인],
)

```text
# VPC Flow Logs (사용자 정의 형식) 예
version account-id interface-id srcaddr dstaddr srcport dstport protocol packets bytes action tcp-flags
5 123456789012 eni-0a1b2c 203.0.113.50 10.10.1.20 51234 22 6 3 180 REJECT 2
5 123456789012 eni-0a1b2c 10.10.1.20 10.20.5.9 44310 5432 6 22 9310 ACCEPT 19
```

첫 줄은 인터넷에서 SSH(22)로 SYN(`tcp-flags`=2)이 들어왔다가 거부된 기록이고, 둘째 줄은 다른 VPC의 PostgreSQL로의 정상 연결(SYN+ACK+FIN 누적=19)이다. Flow Logs는 *샘플링이 아닌 집계* 이지만, 메타데이터(169.254.169.254), Amazon DNS, DHCP 트래픽은 기록되지 않는다는 점을 기억해야 한다.

문제 해결의 순서는 "설정 → 한도 → 경로"다. Reachability Analyzer로 SG·NACL·라우팅 설정을 먼저 배제하고, ENA 한도 카운터로 인스턴스 측 드롭을 확인한 뒤, 마지막으로 MTU(VPC 내부 9,001, IGW·VPN·피어링 리전 간 1,500 또는 그 이하)와 PMTUD를 의심한다. 특히 ICMP "Fragmentation Needed"(Type 3 Code 4)를 보안 그룹에서 막으면 점보 프레임 인스턴스와 인터넷 사이에서 블랙홀이 생긴다.

#practice("국내 기업의 AWS 망 설계 공개 사례")[
  AWS Summit Seoul과 각 사 기술 블로그에는 국내 기업의 네트워크 설계가 다수 공개되어 있다. 공통적으로 관찰되는 패턴은 다음과 같다.

  - *멀티 어카운트 + TGW 허브.* 우아한형제들(배달의민족), 당근 등 대규모 서비스 기업은 AWS Organizations로 서비스·환경별 계정을 나누고 네트워크 전용 계정에 TGW를 두는 구조를 AWS Summit Seoul과 기술 블로그(techblog.woowahan.com, medium.com/daangn)에서 발표한 바 있다. 계정은 늘어나도 연결 지점은 하나로 유지되며, 새 서비스 계정은 Terraform 모듈 하나로 TGW 연결·라우팅 테이블 연결·Route 53 규칙 공유까지 자동으로 붙는다.
  - *쿠팡의 대규모 AWS 이전.* 쿠팡은 AWS 공개 고객 사례에서 핵심 커머스 플랫폼을 AWS로 옮기고 수요 급증 시기(대형 할인 행사)에 탄력적으로 확장하는 구조를 소개했다. 이런 규모에서는 NAT Gateway 포트 고갈, AZ 간 전송 비용, ELB 사전 확장 같은 문제가 설계 초기부터 고려 대상이 된다.
  - *금융권의 전자금융감독규정 대응.* 2019년 이후 금융 클라우드 이용이 확대되면서, 국내 금융사들은 망분리 요건을 충족하기 위해 인터넷 접점 VPC와 내부 업무 VPC를 분리하고, 그 사이를 검사 VPC(방화벽·IPS)로 강제 경유시키며, 대외계·본사 IDC와는 이중화된 Direct Connect로 연결하는 구조를 주로 채택한다. 2024년 금융위원회의 망분리 규제 개선 로드맵 이후 SaaS·생성형 AI 이용 범위도 넓어지는 추세다. 토스뱅크·카카오뱅크처럼 핵심 계정계는 자체 IDC에 두고 일부 비핵심·분석 업무를 클라우드로 보내는 *하이브리드* 가 여전히 흔하며, 이때 DX 이중화와 Route 53 Resolver 규칙 설계가 핵심 과제가 된다.
  - *EKS IP 고갈 대응.* 파드 IP 소모 때문에 100.64.0.0/10 보조 CIDR, 접두사 위임(prefix delegation)으로 전환한 경험이 여러 기술 블로그에 공유되어 있다. 공통 교훈은 "VPC를 만들 때 파드 수를 노드 수가 아니라 *최대 동시 파드 수 × 웜 풀 계수* 로 계산하라"는 것이다.
  - *NAT 비용 절감 사례.* 여러 국내 스타트업이 기술 블로그에서 S3·ECR 트래픽을 게이트웨이·인터페이스 엔드포인트로 돌려 월 네트워크 비용을 크게 줄인 경험을 공유했다. 컨테이너 이미지 풀이 많은 CI 환경에서 ECR 이미지 레이어가 S3에서 내려온다는 점(ECR 엔드포인트 + S3 게이트웨이 엔드포인트가 모두 필요)이 자주 언급된다.

  공개 자료에는 개략 구조만 나오며, 실제 CIDR·규칙은 공개되지 않는다는 점에 유의하자. 설계를 따라 할 때는 원칙(세그먼트, 대칭성, 이중화)을 가져오고 수치는 자기 조직의 요구로 다시 계산해야 한다.
]

#security("VPC 보안의 다층 방어")[
  - *보안 그룹은 참조로 쓴다.* CIDR 대신 "웹 SG에서 오는 트래픽만 앱 SG의 8080 허용"처럼 SG ID를 소스로 지정하면 인스턴스가 늘어도 규칙이 유지되고 과잉 허용이 줄어든다. 0.0.0.0/0의 22/3389 인바운드는 AWS Config·Security Hub 규칙으로 탐지·차단한다. 원격 접속은 Systems Manager Session Manager나 EC2 Instance Connect Endpoint로 대체해 SSH 포트를 아예 닫는다.
  - *NACL은 무상태 방어선.* 서브넷 단위 거부 목록(알려진 악성 대역)과 임시 포트(1024–65535) 응답 허용을 함께 설계해야 한다. 응답 포트를 빠뜨리면 원인을 찾기 어려운 단방향 장애가 생긴다.
  - *IMDSv2 강제.* SSRF 공격으로 169.254.169.254의 자격 증명을 탈취한 2019년 대형 금융사 유출 사고(Capital One) 이후, 세션 토큰 기반 IMDSv2와 홉 제한 1이 표준이 되었다. 2024년 이후 신규 인스턴스 유형은 IMDSv2 전용으로 출시된다.
  - *데이터 유출 경로 차단.* VPC 엔드포인트 정책과 S3 버킷 정책의 `aws:SourceVpce` 조건을 함께 써서 "우리 VPC에서 우리 버킷으로만" 갈 수 있게 한다. 인터넷 출구는 Network Firewall의 도메인(SNI) 허용 목록과 DNS Firewall로 이중 통제한다.
  - *가시성.* 모든 VPC에 Flow Logs를 켜고 중앙 로그 계정으로 모은다. GuardDuty는 Flow Logs·DNS 로그를 분석해 암호화폐 채굴, C2 통신, 포트 스캔을 탐지한다.
  - *DDoS.* CloudFront·Route 53·Global Accelerator에는 Shield Standard가 기본 적용된다. 퍼블릭 엔드포인트는 가능한 한 이들 엣지 서비스 뒤에 두고 원본은 PrivateLink나 보안 그룹의 관리형 프리픽스 목록(`com.amazonaws.global.cloudfront.origin-facing`)으로 엣지에서만 접근 가능하게 한다.
]

== 요약

- VPC는 물리 망 위의 오버레이다. 매핑 서비스와 양 끝 검증이 격리를 만들며, 브로드캐스트·가시적 라우터가 없다.
- Nitro는 네트워크·스토리지·보안 기능을 전용 카드로 내려 보안 그룹을 모든 호스트에서 집행되는 분산 방화벽으로 만들었다. 대신 인스턴스별 PPS·대역폭·conntrack 한도가 존재하며 `ethtool -S`로 확인한다.
- Hyperplane은 셔플 샤딩된 분산 상태로 NLB·NAT Gateway·PrivateLink·TGW를 용량 계획 없이 확장한다.
- SRD는 순서 보장을 포기하고 다중 경로 분산과 μs 재전송으로 꼬리 지연을 줄인다. ENA Express는 이를 일반 TCP에, EFA는 HPC·ML에 제공한다.
- 멀티 VPC는 피어링 → TGW(라우팅 테이블 분리, 어플라이언스 모드) → Cloud WAN(정책 기반)으로 진화한다.
- Direct Connect는 두 로케이션 이중화, BGP 커뮤니티·BFD, MACsec 또는 IPsec 암호화를 함께 설계한다.

#exercises(
  [/24 서브넷 세 개(각 AZ 하나)를 가진 VPC에서 실제 할당 가능한 IP 주소 수를 계산하라. EKS 노드당 파드 30개, 노드 20대라면 이 설계는 충분한가?],
  [VRRP 기반 액티브/스탠바이 방화벽 쌍을 그대로 VPC로 옮기면 왜 페일오버가 동작하지 않는가? AWS에서 쓸 수 있는 대안 두 가지를 설명하라.],
  [TGW 어태치먼트의 어플라이언스 모드를 끈 상태에서 AZ-a의 클라이언트가 AZ-b의 서버에 접속할 때, 검사 VPC의 상태 기반 방화벽이 응답을 버리는 과정을 패킷 흐름으로 그려라.],
  [SRD가 순서 보장을 포기하는 것이 다중 경로 분산에 왜 필수적인지 TCP의 중복 ACK·빠른 재전송 동작과 비교해 설명하라.],
  [서울 리전과 두 IDC를 연결하는 Direct Connect 설계를 "최대 복원력 모델"로 그리고, 액티브/스탠바이를 위한 BGP 커뮤니티와 AS-PATH 설정을 제시하라.],
  [Capital One 사고의 공격 경로(SSRF → IMDS → S3)를 단계별로 나누고, 각 단계에서 이 장의 어떤 통제가 공격을 끊을 수 있었는지 대응시켜라.],
  [S3로 하루 20 TB를 올리는 배치가 NAT Gateway를 거칠 때와 게이트웨이 엔드포인트를 쓸 때의 월 비용 차이를 이 장의 단가표로 추정하라.],
  [m5.large 노드 10대로 파드 400개를 띄우려 한다. 기본 VPC CNI, 접두사 위임 각각에서 가능한지 계산하고, 필요한 서브넷 크기를 제시하라.],
  [TGW를 지나는 9,001바이트 패킷이 왜 버려질 수 있는지, 어떤 ICMP 메시지가 통과해야 하는지 설명하라.],
  [NLB 교차 영역 분산을 끈 상태에서 AZ별 타깃 수가 2:8일 때 각 타깃이 받는 부하 비율을 계산하라.],
)
