#import "common.typ": *
#show: appendix.with("A")
= 용어집

이 용어집은 본문에 등장한 주요 용어를 한국어 가나다순으로 정리하고, 관례상 영문 약어로 쓰는 용어는 마지막 A–Z 묶음에 모았다. 각 항목은 한국어 용어, 영문 원어, 짧은 정의 순서로 적었으며, 자세한 설명은 본문의 해당 장을 참고하기 바란다.

#columns(2, gutter: 6mm)[
#set text(8.6pt)
#set par(spacing: 0.55em, leading: 0.7em)

#group-head[ㄱ]

*가상 사설망* (Virtual Private Network) — 공용망 위에 암호화된 터널을 만들어 사설망처럼 쓰는 기술. IPsec, TLS, WireGuard 기반이 대표적이다.

*가상 스위치* (Virtual Switch) — 하이퍼바이저나 호스트 안에서 VM·컨테이너의 가상 인터페이스를 연결하는 소프트웨어 스위치. Open vSwitch가 대표적이다.

*가용 영역* (Availability Zone) — 하나의 클라우드 리전 안에서 전력·냉각·네트워크가 독립된 데이터센터 묶음. 장애 격리 단위다.

*간섭* (Interference) — 같은 또는 인접 주파수의 신호가 겹쳐 수신 품질을 떨어뜨리는 현상. 무선 설계의 핵심 제약이다.

*감쇠* (Attenuation) — 신호가 매체를 지나며 세기가 약해지는 현상. 광섬유에서는 dB/km로 나타낸다.

*개인키* (Private Key) — 공개키 암호에서 소유자만 보관하는 비밀 키. 서명 생성과 복호화에 쓴다.

*검사합* (Checksum) — 헤더나 데이터의 합을 계산해 오류를 검출하는 값. IP, TCP, UDP 헤더에 있다.

*게이트웨이* (Gateway) — 서로 다른 네트워크나 프로토콜 사이를 잇는 장비. 호스트 관점에서는 기본 경로의 다음 홉 라우터를 뜻한다.

*경로 벡터* (Path Vector) — 목적지까지 거치는 AS 목록을 함께 광고해 루프를 막는 라우팅 방식. BGP가 사용한다.

*경로 집약* (Route Aggregation) — 여러 연속 접두사를 하나의 짧은 접두사로 묶어 광고하는 것. 라우팅 테이블 크기를 줄인다.

*경로 하이재킹* (Route Hijacking) — 자신이 보유하지 않은 접두사를 BGP로 광고해 트래픽을 가로채는 사고나 공격. RPKI ROV로 완화한다.

*계층 모델* (Layered Model) — 통신 기능을 독립된 계층으로 나누고 각 계층이 아래 계층의 서비스만 쓰도록 한 설계 방식. OSI와 TCP/IP 모델이 대표적이다.

*고가용성* (High Availability) — 이중화와 자동 절체로 장애 시에도 서비스를 계속 제공하는 설계 특성.

*공개키 기반 구조* (Public Key Infrastructure) — 인증서와 인증기관(CA)으로 공개키의 소유자를 보증하는 체계. TLS 인증서 검증의 바탕이다.

*공유 책임 모델* (Shared Responsibility Model) — 클라우드 사업자는 인프라 보안을, 고객은 설정·데이터·접근 통제를 책임진다는 원칙.

*관측 가능성* (Observability) — 메트릭, 로그, 트레이스로 시스템 내부 상태를 외부에서 추론할 수 있는 정도.

*광 트랜시버* (Optical Transceiver) — 전기 신호와 광 신호를 서로 변환하는 모듈. SFP, QSFP, OSFP 등의 폼팩터가 있다.

*광대역* (Broadband) — 음성 대역보다 훨씬 넓은 대역으로 고속 상시 접속을 제공하는 인터넷 접속의 총칭.

*광섬유* (Optical Fiber) — 코어와 클래딩의 굴절률 차이로 빛을 전반사시켜 전송하는 유리 섬유. 단일 모드와 다중 모드가 있다.

*교착 상태* (Deadlock) — 무손실 네트워크에서 PFC 일시정지가 순환 의존을 이루어 트래픽이 영구히 멈추는 현상.

*구간 암호화* (Hop-by-hop Encryption) — 링크나 구간 단위로만 암호화하는 방식. 중간 노드에서 평문이 드러난다는 점에서 종단 간 암호화와 대비된다.

*국가 인터넷 레지스트리* (National Internet Registry) — RIR로부터 자원을 받아 국내에 배분하는 기관. 한국은 KISA가 맡는다.

*국제 인터넷 교환점* (Internet Exchange Point) — 여러 네트워크가 공용 스위칭 패브릭에서 직접 트래픽을 교환하는 시설. IXP로 줄여 쓴다.

*군집 위성* (Satellite Constellation) — 수백에서 수천 기의 위성을 궤도에 배치해 전 지구 커버리지를 제공하는 구성. 위성 간 레이저 링크를 쓰기도 한다.

*권한 있는 네임서버* (Authoritative Name Server) — 특정 영역(zone)의 DNS 레코드를 원본으로 보유하고 응답하는 서버.

*그레이스풀 리스타트* (Graceful Restart) — 제어 평면이 재시작되는 동안 이웃이 경로를 유지해 포워딩을 계속하도록 하는 기능.

*근거리 통신망* (Local Area Network) — 건물이나 캠퍼스 범위의 네트워크. 오늘날 대부분 이더넷과 Wi-Fi로 구성된다.

*금융권 망분리* (Financial Network Separation) — 전자금융감독규정에 따라 금융회사의 내부 업무망과 인터넷망을 분리하도록 한 규제. 최근 클라우드·생성형 AI 활용을 위해 단계적으로 완화되고 있다.

*기본 경로* (Default Route) — 더 구체적인 경로가 없을 때 쓰는 0.0.0.0/0 또는 ::/0 경로.

*기지국* (Base Station) — 단말과 무선으로 연결되어 코어망으로 트래픽을 전달하는 장비. 5G에서는 gNB라고 부른다.

*깊은 패킷 검사* (Deep Packet Inspection) — 헤더뿐 아니라 페이로드까지 분석해 애플리케이션이나 위협을 식별하는 기술.

#group-head[ㄴ]

*내부 게이트웨이 프로토콜* (Interior Gateway Protocol) — 하나의 AS 안에서 쓰는 라우팅 프로토콜. OSPF, IS-IS, EIGRP, RIP가 있다.

*내부망* (Internal Network) — 망분리 환경에서 업무 시스템과 중요 데이터가 있는, 인터넷과 분리된 네트워크.

*네이글 알고리즘* (Nagle's Algorithm) — 확인 응답을 받지 못한 작은 세그먼트가 있으면 새 작은 데이터를 모아 보내는 TCP 기법. TCP\_NODELAY로 끈다.

*네임스페이스* (Namespace) — 리눅스 커널 자원을 프로세스 그룹별로 격리하는 기능. 네트워크 네임스페이스는 컨테이너 네트워킹의 기초다.

*네트워크 가상화* (Network Virtualization) — 물리 네트워크 위에 논리적으로 독립된 여러 네트워크를 만드는 기술. 오버레이와 VRF가 대표적이다.

*네트워크 계층* (Network Layer) — OSI 3계층. 논리 주소 지정과 라우팅으로 패킷을 목적지 네트워크까지 전달한다.

*네트워크 기능 가상화* (Network Functions Virtualization) — 방화벽, 로드 밸런서 같은 기능을 전용 장비 대신 범용 서버의 소프트웨어로 구현하는 것.

*네트워크 슬라이싱* (Network Slicing) — 하나의 5G 물리망 위에 서비스별로 성능이 다른 논리망을 나눠 제공하는 기술.

*네트워크 정책* (NetworkPolicy) — 쿠버네티스에서 파드 간 허용 트래픽을 레이블 기반으로 선언하는 리소스. CNI 플러그인이 집행한다.

*네트워크 주소 변환* (Network Address Translation) — 패킷의 IP 주소·포트를 바꿔 사설 주소 호스트가 공인 주소를 공유하게 하는 기술.

*네트워크 텔레메트리* (Network Telemetry) — 장비가 상태 데이터를 실시간 스트리밍으로 내보내는 방식. gNMI가 대표적이다.

*넷플로* (NetFlow) — 라우터가 플로 단위 통계를 수집해 내보내는 시스코 기술. 표준화 버전이 IPFIX다.

*논리 링크 제어* (Logical Link Control) — IEEE 802 데이터 링크 계층의 상위 부계층. 상위 프로토콜 식별과 흐름 제어를 담당한다.

*논리적 망분리* (Logical Network Separation) — 한 PC에서 가상화(VDI 등)로 업무 환경과 인터넷 환경을 분리하는 방식.

#group-head[ㄷ]

*다익스트라 알고리즘* (Dijkstra's Algorithm) — 음수가 없는 가중 그래프에서 최단 경로 트리를 구하는 알고리즘. 링크 상태 라우팅이 쓴다.

*다중 경로 TCP* (Multipath TCP) — 하나의 TCP 연결이 여러 경로의 서브플로를 동시에 쓰도록 한 확장.

*다중 모드 광섬유* (Multimode Fiber) — 코어가 굵어 여러 모드가 전파되는 광섬유. 모드 분산 때문에 수백 미터 이내 단거리용이다.

*다중화* (Multiplexing) — 여러 신호나 흐름을 하나의 매체·연결에 함께 싣는 기법. 시분할, 주파수 분할, 파장 분할, 통계적 다중화가 있다.

*단일 모드 광섬유* (Single-mode Fiber) — 코어가 약 9마이크로미터로 가늘어 한 모드만 전파되는 광섬유. 장거리·고속 전송에 쓴다.

*대기 시간* (Latency) — 데이터가 출발지에서 목적지까지 가는 데 걸리는 시간. 전파·전송·처리·큐잉 지연의 합이다.

*대역폭 지연 곱* (Bandwidth-Delay Product) — 대역폭과 RTT의 곱. 링크를 가득 채우려면 전송 중인 데이터가 이만큼 필요하다.

*대역폭* (Bandwidth) — 링크가 단위 시간에 전송할 수 있는 최대 데이터 양. 실제 달성량인 처리율과 구별한다.

*대칭키 암호* (Symmetric Cryptography) — 암호화와 복호화에 같은 키를 쓰는 방식. AES, ChaCha20이 대표적이다.

*데이터 링크 계층* (Data Link Layer) — OSI 2계층. 인접 노드 간 프레임 전달, MAC 주소 지정, 오류 검출을 담당한다.

*데이터 평면* (Data Plane) — 패킷을 실제로 전달하는 부분. 포워딩 테이블을 조회해 출력 포트로 보낸다.

*데이터그램* (Datagram) — 연결 설정 없이 독립적으로 전달되는 패킷 단위. IP와 UDP가 데이터그램 서비스를 제공한다.

*데이터센터 인터커넥트* (Data Center Interconnect) — 지리적으로 떨어진 데이터센터들을 고용량으로 잇는 연결. 코히어런트 광학과 EVPN을 쓴다.

*도메인 이름 시스템* (Domain Name System) — 도메인 이름을 IP 주소 등으로 바꾸는 계층적 분산 데이터베이스.

*동적 라우팅* (Dynamic Routing) — 라우팅 프로토콜로 경로를 자동 학습·갱신하는 방식. 정적 라우팅과 대비된다.

*동적 호스트 설정 프로토콜* (Dynamic Host Configuration Protocol) — 호스트에 IP 주소, 게이트웨이, DNS 서버 등을 자동 할당하는 프로토콜.

*듀얼 스택* (Dual Stack) — 호스트나 망이 IPv4와 IPv6를 동시에 운영하는 전환 방식.

*디스턴스 벡터* (Distance Vector) — 이웃에게 목적지별 거리만 알리고 벨만–포드 방식으로 경로를 계산하는 라우팅. RIP가 대표적이다.

*디피–헬먼 키 교환* (Diffie-Hellman Key Exchange) — 공개 채널에서 공유 비밀을 만드는 키 합의 방식. TLS 1.3은 ECDHE를 쓴다.

#group-head[ㄹ]

*라우터 광고* (Router Advertisement) — IPv6 라우터가 접두사와 기본 게이트웨이 정보를 알리는 NDP 메시지.

*라우터* (Router) — IP 주소를 보고 네트워크 사이에서 패킷을 전달하는 3계층 장비.

*라우트 리플렉터* (Route Reflector) — iBGP 풀메시 대신 경로를 다른 iBGP 피어에 반사해 주는 BGP 스피커.

*라우팅 정책* (Routing Policy) — 어떤 경로를 받아들이고 광고할지, 속성을 어떻게 바꿀지 정하는 규칙. BGP 운영의 핵심이다.

*라우팅 테이블* (Routing Table) — 목적지 접두사별 다음 홉과 출력 인터페이스를 담은 표. RIB라고도 한다.

*레이블 스위칭 라우터* (Label Switching Router) — MPLS 레이블을 보고 교환·교체·제거하는 라우터.

*레이어 2 스위치* (Layer 2 Switch) — MAC 주소 테이블을 학습해 프레임을 해당 포트로만 전달하는 장비.

*레이트 리미팅* (Rate Limiting) — 단위 시간당 요청이나 트래픽 양을 제한하는 기법. 남용과 DDoS 완화에 쓴다.

*로드 밸런서* (Load Balancer) — 여러 서버에 요청을 분산하는 장비나 소프트웨어. L4는 연결 단위, L7은 요청 내용 기반으로 분산한다.

*로컬 프리퍼런스* (Local Preference) — AS 내부에서 나가는 경로를 고를 때 쓰는 BGP 속성. 값이 클수록 우선한다.

*롱기스트 프리픽스 매치* (Longest Prefix Match) — 여러 경로가 목적지와 일치할 때 가장 긴 접두사를 고르는 IP 포워딩 규칙.

*루트 네임서버* (Root Name Server) — DNS 계층의 최상위 서버. 13개 이름(A–M)으로 운영되며 애니캐스트로 전 세계에 분산되어 있다.

*루프백 인터페이스* (Loopback Interface) — 장비 내부의 가상 인터페이스. 127.0.0.1, ::1 또는 라우터 ID용 주소로 쓴다.

*리전* (Region) — 클라우드 사업자가 특정 지리적 위치에 둔 여러 가용 영역의 묶음.

*리졸버* (Resolver) — 클라이언트를 대신해 루트부터 차례로 질의해 DNS 응답을 얻는 재귀 서버.

*리프–스파인* (Leaf-Spine) — 모든 리프 스위치가 모든 스파인 스위치에 연결되는 2단 Clos 토폴로지. 데이터센터 표준 구조다.

*링크 상태* (Link State) — 각 라우터가 인접 링크 정보를 전체에 플러딩하고 다익스트라 알고리즘으로 경로를 계산하는 방식. OSPF, IS-IS가 사용한다.

*링크 애그리게이션* (Link Aggregation) — 여러 물리 링크를 하나의 논리 링크로 묶어 대역폭과 이중화를 얻는 기술. LACP로 협상한다.

#group-head[ㅁ]

*마이크로서비스* (Microservices) — 애플리케이션을 네트워크로 통신하는 작은 독립 서비스들로 나눈 구조.

*마이크로세그멘테이션* (Microsegmentation) — 워크로드 단위로 세밀하게 접근 정책을 적용해 내부 확산을 막는 보안 기법.

*망 중립성* (Network Neutrality) — 통신사가 콘텐츠·서비스·이용자에 따라 트래픽을 차별하지 않아야 한다는 원칙.

*망분리* (Network Separation) — 업무망과 인터넷망을 물리적 또는 논리적으로 분리하는 보안 정책. 한국 공공·금융권에서 의무화되어 왔다.

*망연계* (Network Linkage) — 분리된 망 사이에서 승인된 파일·데이터만 통제된 방식으로 전달하는 시스템.

*매체 접근 제어* (Medium Access Control) — 공유 매체에서 누가 언제 전송할지 정하는 데이터 링크 하위 부계층. MAC 주소도 이 계층에 속한다.

*멀티캐스트* (Multicast) — 하나의 송신을 특정 그룹에 속한 여러 수신자에게 전달하는 방식.

*멀티홈* (Multihoming) — 하나의 네트워크가 둘 이상의 상위 사업자에 연결되는 구성. 이중화와 경로 선택에 쓴다.

*메시 네트워크* (Mesh Network) — 노드들이 서로 여러 경로로 연결되어 트래픽을 중계하는 구조.

*메타데이터 서비스* (Instance Metadata Service) — 클라우드 VM이 169.254.169.254로 자기 정보와 임시 자격 증명을 얻는 서비스. SSRF 공격 대상이 된다.

*메트릭* (Metric) — 라우팅 프로토콜이 경로의 우열을 판단하는 값. 홉 수, 비용, 대역폭·지연 조합 등이 쓰인다.

*모뎀* (Modem) — 디지털 데이터를 아날로그 신호로 변조하고 다시 복조하는 장치.

*무선 랜* (Wireless LAN) — IEEE 802.11 표준 기반의 무선 근거리 통신망. Wi-Fi라는 상표로 알려져 있다.

*무선 접속점* (Access Point) — 무선 단말을 유선망에 연결하는 Wi-Fi 장비.

*무손실 이더넷* (Lossless Ethernet) — PFC와 ECN으로 혼잡 시에도 패킷을 버리지 않도록 구성한 이더넷. RoCE의 전제 조건이다.

*물리 계층* (Physical Layer) — OSI 1계층. 비트를 전기·광·전파 신호로 바꿔 매체로 전송한다.

*물리적 망분리* (Physical Network Separation) — 업무용과 인터넷용 PC·회선을 별도로 두는 방식.

#group-head[ㅂ]

*반사 증폭 공격* (Reflection Amplification Attack) — 출발지를 위조한 작은 질의로 DNS·NTP·memcached 서버의 큰 응답을 피해자에게 보내게 하는 DDoS.

*반이중* (Half Duplex) — 양방향 통신이 가능하지만 한 번에 한쪽만 전송하는 방식.

*방송 도메인* (Broadcast Domain) — 브로드캐스트 프레임이 도달하는 범위. 라우터나 VLAN 경계로 나뉜다.

*방화벽* (Firewall) — 정해진 정책에 따라 네트워크 트래픽을 허용·차단하는 장비나 소프트웨어. 상태 기반 방화벽이 일반적이다.

*분산 집합 통신* (Collective Communication) — all-reduce, all-gather처럼 여러 노드가 함께 데이터를 교환하는 연산. 분산 학습의 핵심 트래픽이다.

*백본* (Backbone) — 여러 하위 네트워크를 연결하는 고용량 핵심 네트워크.

*버퍼블로트* (Bufferbloat) — 과도하게 큰 버퍼가 가득 차 큐잉 지연이 크게 늘어나는 현상. AQM으로 완화한다.

*베스트 에포트* (Best Effort) — 전달을 보장하지 않고 최선을 다해 전송하는 서비스 모델. IP의 기본 성격이다.

*변조* (Modulation) — 데이터를 반송파의 진폭·위상·주파수 변화로 싣는 과정. QAM이 대표적이다.

*병목 링크* (Bottleneck Link) — 경로에서 가용 대역폭이 가장 작은 링크. 종단 간 처리율을 결정한다.

*보더 게이트웨이 프로토콜* (Border Gateway Protocol) — AS 사이에서 경로를 교환하는 인터넷의 표준 외부 라우팅 프로토콜. TCP 179번 포트를 쓴다.

*보안 그룹* (Security Group) — 클라우드 인스턴스 단위로 적용하는 상태 기반 가상 방화벽 규칙.

*봇넷* (Botnet) — 악성코드에 감염되어 원격 조종되는 기기들의 네트워크. DDoS에 자주 쓰인다.

*브로드캐스트* (Broadcast) — 같은 방송 도메인의 모든 노드에 전달하는 전송. IPv6에는 없고 멀티캐스트로 대체되었다.

*브리지* (Bridge) — MAC 주소를 학습해 LAN 세그먼트를 연결하는 2계층 장비. 스위치의 전신이다.

*비대칭 라우팅* (Asymmetric Routing) — 왕복 트래픽의 가는 길과 오는 길이 다른 현상. 상태 기반 장비에서 문제를 일으킨다.

*비동기 전송 모드* (Asynchronous Transfer Mode) — 53바이트 고정 크기 셀을 쓰는 연결 지향 교환 기술. 1990년대 통신사 백본에 쓰였다.

*비트 오류율* (Bit Error Rate) — 전송된 비트 중 오류 비트의 비율. 물리 계층 품질 지표다.

*빔포밍* (Beamforming) — 다중 안테나의 위상을 조정해 전파를 특정 방향으로 모으는 기술.

#group-head[ㅅ]

*사설 IP 주소* (Private IP Address) — 인터넷에서 라우팅되지 않도록 예약된 주소 범위. 10/8, 172.16/12, 192.168/16이 있다.

*사이드카* (Sidecar) — 애플리케이션 컨테이너 옆에 프록시를 붙여 트래픽을 가로채는 서비스 메시 배치 방식.

*상태 기반 검사* (Stateful Inspection) — 연결 상태를 추적해 응답 트래픽을 자동 허용하는 방화벽 기법.

*상호 연결* (Interconnection) — 네트워크 사업자끼리 트래픽을 주고받기 위한 물리·계약상 연결의 총칭.

*섀넌 용량* (Shannon Capacity) — 대역폭 B와 신호 대 잡음비로 정해지는 채널의 이론적 최대 전송률. C = B log2(1 + SNR).

*서브넷 마스크* (Subnet Mask) — IP 주소의 네트워크 부분을 표시하는 32비트 값. 255.255.255.0은 /24와 같다.

*서브넷* (Subnet) — 하나의 IP 네트워크를 접두사 길이로 나눈 하위 네트워크.

*서비스 거부 공격* (Denial of Service) — 자원을 고갈시켜 정상 사용자의 서비스 이용을 막는 공격. 분산형이 DDoS다.

*서비스 메시* (Service Mesh) — 마이크로서비스 간 통신에 mTLS, 재시도, 관측을 제공하는 인프라 계층. Istio, Linkerd가 있다.

*서비스 수준 협약* (Service Level Agreement) — 가용성, 지연 같은 서비스 품질을 사업자가 약정한 계약.

*세그먼트 라우팅* (Segment Routing) — 출발지가 경로를 세그먼트 목록으로 패킷에 담는 소스 라우팅 방식. MPLS 레이블이나 IPv6 헤더로 구현한다.

*세그먼트* (Segment) — TCP 계층의 데이터 단위. 헤더와 페이로드로 구성된다.

*세션 계층* (Session Layer) — OSI 5계층. 대화의 설정·유지·종료를 담당한다. TCP/IP에서는 애플리케이션이 흡수했다.

*셀* (Cell) — 기지국 하나가 담당하는 무선 서비스 구역. ATM에서는 고정 크기 데이터 단위를 뜻한다.

*소켓 API* (Berkeley Sockets API) — socket, bind, listen, accept, connect, send, recv 등으로 이루어진 표준 네트워크 프로그래밍 인터페이스. 4.2BSD에서 유래했다.

*소켓* (Socket) — 애플리케이션이 네트워크 통신을 하기 위한 운영체제의 종단점 추상화. 주소·포트·프로토콜로 식별한다.

*수신 윈도* (Receive Window) — 수신자가 더 받을 수 있는 버퍼 크기를 송신자에게 알리는 TCP 흐름 제어 값.

*수신 측 확장* (Receive Side Scaling) — 수신 패킷을 플로 해시로 여러 CPU 코어 큐에 분산하는 NIC 기능.

*스니핑* (Sniffing) — 네트워크를 지나는 패킷을 몰래 수집·분석하는 행위.

*스위치* (Switch) — 프레임을 목적지 MAC 주소 포트로 전달하는 장비. 다계층 스위치는 라우팅도 한다.

*스위칭 패브릭* (Switching Fabric) — 장비나 데이터센터 안에서 입력과 출력을 연결하는 내부 교환 구조.

*스트림* (Stream) — 순서가 보장되는 바이트 흐름. QUIC와 HTTP/2는 한 연결에 여러 스트림을 다중화한다.

*스패닝 트리 프로토콜* (Spanning Tree Protocol) — 이중화된 2계층 망에서 일부 포트를 차단해 루프를 없애는 프로토콜. IEEE 802.1D.

*스푸핑* (Spoofing) — 출발지 IP·MAC 등을 위조해 다른 주체로 가장하는 공격.

*슬라이딩 윈도* (Sliding Window) — 확인 응답 전에 여러 패킷을 보낼 수 있게 하는 흐름 제어 기법.

*슬로 스타트* (Slow Start) — TCP가 연결 초기에 혼잡 윈도를 RTT마다 두 배로 늘리며 가용 대역을 탐색하는 단계.

*시분할 다중화* (Time Division Multiplexing) — 시간을 슬롯으로 나눠 여러 신호를 번갈아 싣는 다중화. 전화망 T1·E1이 사용했다.

*신뢰 전송* (Reliable Delivery) — 손실·중복·순서 뒤바뀜 없이 데이터를 전달하는 것. TCP가 순서 번호와 재전송으로 제공한다.

*신호 대 잡음비* (Signal-to-Noise Ratio) — 신호 전력과 잡음 전력의 비. 섀넌 용량을 결정한다.

*쓰리웨이 핸드셰이크* (Three-way Handshake) — SYN, SYN-ACK, ACK 세 메시지로 TCP 연결을 여는 절차.

#group-head[ㅇ]

*아파넷* (ARPANET) — 미국 ARPA가 1969년 개통한 최초의 패킷 교환망. 1983년 TCP/IP로 전환해 인터넷의 모체가 되었다.

*애니캐스트* (Anycast) — 여러 위치에서 같은 IP 주소를 광고해 라우팅상 가장 가까운 곳으로 연결되게 하는 방식. DNS·CDN에 쓴다.

*애드혹 네트워크* (Ad hoc Network) — 기반 시설 없이 단말끼리 직접 구성하는 무선 네트워크.

*애플리케이션 계층* (Application Layer) — 사용자 프로그램이 쓰는 프로토콜 계층. HTTP, DNS, SMTP 등이 있다.

*양자 키 분배* (Quantum Key Distribution) — 양자 상태의 관측 교란 성질을 이용해 도청을 감지하며 비밀키를 공유하는 기술. BB84가 대표적이다.

*양자내성암호* (Post-Quantum Cryptography) — 양자컴퓨터로도 풀기 어려운 수학 문제에 기반한 공개키 암호. ML-KEM, ML-DSA가 NIST 표준이다.

*에이전트 데이터 유출* (Agent Data Exfiltration) — 에이전트가 도구 호출이나 링크 생성으로 민감 정보를 외부로 내보내는 위협. 출력 경로 통제로 막는다.

*에이전트* (AI Agent) — LLM이 도구를 호출하며 여러 단계 작업을 스스로 수행하는 시스템. 권한 관리와 입력 검증이 보안의 핵심이다.

*엣지 컴퓨팅* (Edge Computing) — 연산을 사용자 가까운 망 가장자리에서 처리해 지연을 줄이는 방식.

*역다중화* (Demultiplexing) — 수신한 데이터를 헤더의 식별자(포트 등)에 따라 알맞은 상위 개체로 넘기는 것.

*연결 이전* (Connection Migration) — 클라이언트 IP가 바뀌어도 연결 ID로 세션을 유지하는 QUIC 기능.

*오류 정정 부호* (Forward Error Correction) — 여분 비트를 추가해 수신 측이 재전송 없이 오류를 고치게 하는 기법.

*오버레이 네트워크* (Overlay Network) — 기존 네트워크 위에 터널로 구성한 논리 네트워크. VXLAN, GENEVE 등이 쓰인다.

*오토 네고시에이션* (Auto-negotiation) — 이더넷 양 끝이 속도와 이중 모드를 자동으로 맞추는 기능.

*오프로드* (Offload) — 체크섬, 분할(TSO), 암호화 같은 처리를 CPU 대신 NIC가 수행하게 하는 것.

*와이어샤크* (Wireshark) — 패킷을 캡처하고 프로토콜별로 해석해 보여주는 오픈소스 분석 도구.

*외부 게이트웨이 프로토콜* (Exterior Gateway Protocol) — AS 사이 라우팅에 쓰는 프로토콜의 총칭. 오늘날 사실상 BGP다.

*요청 위조* (Server-Side Request Forgery) — 서버가 공격자가 지정한 내부 주소로 요청을 보내게 만드는 공격.

*우선순위 흐름 제어* (Priority Flow Control) — 이더넷 트래픽 클래스별로 일시정지를 거는 IEEE 802.1Qbb 기능. 무손실 RoCE에 쓴다.

*원격 직접 메모리 접근* (Remote Direct Memory Access) — CPU와 커널을 거치지 않고 원격 호스트 메모리를 직접 읽고 쓰는 기술. AI 학습 클러스터의 핵심이다.

*위성 인터넷* (Satellite Internet) — 위성을 경유해 인터넷 접속을 제공하는 서비스. 저궤도 군집 위성으로 지연이 크게 줄었다.

*윈도 스케일* (Window Scale) — TCP 수신 윈도를 65,535바이트 이상으로 키우는 옵션.

*육양국* (Cable Landing Station) — 해저 케이블이 육지에 올라와 지상망과 연결되는 시설. 한국은 부산, 거제, 태안 등에 있다.

*인그레스* (Ingress) — 쿠버네티스 클러스터 외부의 HTTP 트래픽을 내부 서비스로 라우팅하는 규칙과 컨트롤러. 후속으로 Gateway API가 있다.

*인증기관* (Certificate Authority) — 공개키와 소유자 신원을 묶은 인증서에 서명하는 신뢰 기관.

*인터넷 거버넌스* (Internet Governance) — 이름·번호·프로토콜 등 인터넷 자원과 정책을 다자간에 관리하는 체계.

*인터넷 프로토콜* (Internet Protocol) — 패킷의 주소 지정과 전달을 담당하는 3계층 프로토콜. IPv4와 IPv6가 있다.

*인터넷망* (Internet Network) — 망분리 환경에서 외부 인터넷에 접속하는 쪽의 네트워크.

*인피니밴드* (InfiniBand) — 낮은 지연과 RDMA를 기본 제공하는 고성능 컴퓨팅용 네트워크 기술. 크레딧 기반 무손실 흐름 제어를 쓴다.

*임대 회선* (Leased Line) — 두 지점 사이를 전용으로 연결하는 통신사 회선. 전용선이라고도 한다.

#group-head[ㅈ]

*자율 시스템* (Autonomous System) — 하나의 라우팅 정책 아래 운영되는 네트워크 집합. 고유한 AS 번호로 식별한다.

*재귀 질의* (Recursive Query) — 리졸버가 최종 답을 찾아 돌려주도록 요청하는 DNS 질의 방식.

*재전송 타임아웃* (Retransmission Timeout) — 확인 응답이 이 시간 안에 오지 않으면 재전송하는 TCP 타이머. RTT 추정으로 계산한다.

*저궤도 위성* (Low Earth Orbit Satellite) — 고도 약 2,000km 이하를 도는 위성. 정지궤도보다 지연이 작아 위성 인터넷에 쓰인다.

*전송 계층* (Transport Layer) — 종단 프로세스 간 통신을 담당하는 4계층. TCP, UDP, QUIC가 있다.

*전송 지연* (Transmission Delay) — 패킷 전체 비트를 링크에 밀어 넣는 데 걸리는 시간. 패킷 크기를 대역폭으로 나눈 값이다.

*전이중* (Full Duplex) — 양방향으로 동시에 송수신하는 방식. 현대 스위치드 이더넷의 기본이다.

*전파 지연* (Propagation Delay) — 신호가 매체를 따라 이동하는 데 걸리는 시간. 광섬유에서 약 5마이크로초/km다.

*점보 프레임* (Jumbo Frame) — 1500바이트보다 큰(보통 9000바이트) MTU의 이더넷 프레임. 데이터센터와 스토리지망에 쓴다.

*접두사* (Prefix) — IP 주소의 네트워크 부분. 10.0.0.0/8처럼 길이와 함께 표기한다.

*정적 라우팅* (Static Routing) — 관리자가 경로를 직접 입력하는 방식.

*제로 트러스트* (Zero Trust) — 네트워크 위치를 신뢰하지 않고 모든 접근을 신원·기기·맥락으로 매번 검증하는 보안 모델.

*제어 평면* (Control Plane) — 라우팅 프로토콜 등으로 포워딩 규칙을 결정하는 부분.

*종단 간 원칙* (End-to-End Principle) — 신뢰성 같은 기능은 네트워크 중간이 아닌 종단에서 구현해야 한다는 인터넷 설계 원칙.

*주파수 대역* (Frequency Band) — 무선 통신에 할당된 주파수 범위. Wi-Fi는 2.4, 5, 6GHz를 쓴다.

*중간자 공격* (Man-in-the-Middle Attack) — 통신 경로 중간에 끼어들어 내용을 엿보거나 조작하는 공격.

*중계기* (Repeater) — 약해진 신호를 재생·증폭해 전송 거리를 늘리는 장비. 해저 케이블에는 수십 km마다 광 중계기가 있다.

*지역 인터넷 레지스트리* (Regional Internet Registry) — RIR. A–Z 항목 참조.

*지터* (Jitter) — 패킷 지연의 변동. 실시간 음성·영상 품질에 영향을 준다.

*직접 연결* (Direct Connect) — 고객 네트워크와 클라우드를 전용 회선으로 연결하는 서비스. AWS Direct Connect, Azure ExpressRoute, GCP Interconnect가 있다.

#group-head[ㅊ]

*채널 본딩* (Channel Bonding) — 인접한 무선 채널을 묶어 더 넓은 대역폭으로 전송하는 기술.

*처리율* (Throughput) — 단위 시간에 실제로 전달된 데이터 양.

*최대 세그먼트 크기* (Maximum Segment Size) — TCP 세그먼트 페이로드의 최대 크기. 핸드셰이크에서 알린다.

*최대 전송 단위* (Maximum Transmission Unit) — 링크가 한 프레임에 담을 수 있는 최대 IP 패킷 크기. 이더넷 기본값은 1500바이트다.

*충돌 도메인* (Collision Domain) — 공유 매체에서 동시 전송 시 충돌이 일어나는 범위. 스위치는 포트마다 분리한다.

*침입 방지 시스템* (Intrusion Prevention System) — 탐지한 공격 트래픽을 인라인에서 즉시 차단하는 시스템.

*침입 탐지 시스템* (Intrusion Detection System) — 트래픽이나 로그에서 공격 징후를 탐지해 경보를 내는 시스템.

#group-head[ㅋ]

*캐시 포이즈닝* (Cache Poisoning) — 리졸버 캐시에 위조 응답을 심어 사용자를 잘못된 주소로 보내는 DNS 공격.

*캡슐화* (Encapsulation) — 상위 계층 데이터에 하위 계층 헤더를 덧붙이는 과정. 수신 측에서는 역캡슐화한다.

*커넥션리스* (Connectionless) — 연결 설정 없이 데이터를 보내는 통신 방식. UDP와 IP가 해당한다.

*컨버전스* (Convergence) — 토폴로지 변화 후 모든 라우터가 일관된 경로에 도달하는 과정이나 그 시간.

*컨테이너 네트워크 인터페이스* (Container Network Interface) — 컨테이너에 네트워크를 붙이고 떼는 플러그인 규격. 쿠버네티스가 사용한다.

*코어망* (Core Network) — 이동통신에서 인증, 이동성, 세션, 과금을 처리하는 중앙 네트워크. 5G 코어는 서비스 기반 구조다.

*코히어런트 광학* (Coherent Optics) — 위상·편광까지 이용하고 DSP로 복원하는 광 전송 방식. 장거리 400G 이상을 가능하게 한다.

*콘텐츠 전송 네트워크* (Content Delivery Network) — 사용자 가까운 엣지 서버에 콘텐츠를 캐시해 지연과 원본 부하를 줄이는 분산망.

*콜로케이션* (Colocation) — 데이터센터 공간·전력을 임대해 고객 장비를 두는 서비스. 상호 연결의 거점이 된다.

*쿠버네티스* (Kubernetes) — 컨테이너를 배포·확장·관리하는 오케스트레이션 플랫폼. 모든 파드가 NAT 없이 통신하는 평면 네트워크 모델을 요구한다.

*쿠버네티스 서비스* (Kubernetes Service) — 파드 집합에 고정 가상 IP와 이름을 주는 쿠버네티스 리소스. kube-proxy나 eBPF가 구현한다.

*큐잉 지연* (Queuing Delay) — 패킷이 출력 큐에서 전송 차례를 기다리는 시간.

*클로스 네트워크* (Clos Network) — 작은 스위치를 여러 단으로 엮어 큰 비차단 패브릭을 만드는 구조. 1953년 찰스 클로스가 제안했다.

#group-head[ㅌ]

*타임스탬프* (Timestamp) — 이벤트 시각 기록. TCP 타임스탬프 옵션은 RTT 측정과 순서 번호 순환 방지에 쓴다.

*터널링* (Tunneling) — 한 프로토콜의 패킷을 다른 프로토콜 안에 캡슐화해 전달하는 기법. GRE, IPsec, VXLAN 등이 있다.

*토폴로지* (Topology) — 노드와 링크가 연결된 구조. 버스, 스타, 링, 메시, Clos 등이 있다.

*트래픽 셰이핑* (Traffic Shaping) — 버퍼에 담아 송신 속도를 일정하게 다듬는 기법. 초과분을 버리는 폴리싱과 대비된다.

*트래픽 엔지니어링* (Traffic Engineering) — 망 자원을 효율적으로 쓰도록 트래픽 경로를 의도적으로 조정하는 것. MPLS-TE, SR-TE가 대표적이다.

*트랜짓* (IP Transit) — 상위 사업자가 비용을 받고 전체 인터넷 경로로 트래픽을 전달해 주는 서비스.

*트러스트 앵커* (Trust Anchor) — 신뢰 체인의 출발점이 되는 키나 인증서. DNSSEC 루트 키, RPKI의 RIR 인증서가 해당한다.

*티어 1 네트워크* (Tier 1 Network) — 트랜짓을 구매하지 않고 피어링만으로 인터넷 전체에 도달하는 최상위 사업자.

#group-head[ㅍ]

*파드* (Pod) — 쿠버네티스의 최소 배포 단위. 하나 이상의 컨테이너가 네트워크 네임스페이스와 IP를 공유한다.

*파이프라이닝* (Pipelining) — 앞 요청의 응답을 기다리지 않고 여러 요청을 연이어 보내는 기법.

*파장 분할 다중화* (Wavelength Division Multiplexing) — 한 광섬유에 여러 파장의 빛을 실어 용량을 늘리는 기술. 고밀도형이 DWDM이다.

*패브릭* (Fabric) — 다수 스위치를 하나의 논리적 교환망처럼 동작하게 묶은 데이터센터 네트워크.

*패킷 교환* (Packet Switching) — 데이터를 패킷으로 나눠 각각 독립적으로 전달하고 링크를 통계적으로 공유하는 방식. 폴 배런과 도널드 데이비스가 독자적으로 제안했다.

*패킷* (Packet) — 네트워크 계층의 데이터 단위. 넓게는 헤더가 붙은 데이터 묶음 일반을 가리킨다.

*편광 분할 다중화* (Polarization Division Multiplexing) — 빛의 두 편광에 서로 다른 신호를 실어 용량을 두 배로 늘리는 기법.

*포워딩 테이블* (Forwarding Table) — 데이터 평면이 실제 조회에 쓰는 표. RIB에서 최적 경로를 골라 만든 FIB다.

*포트 번호* (Port Number) — 전송 계층에서 호스트 안의 프로세스를 식별하는 16비트 번호.

*표현 계층* (Presentation Layer) — OSI 6계층. 데이터 형식 변환, 암호화, 압축을 담당한다.

*프레임* (Frame) — 데이터 링크 계층의 데이터 단위. 이더넷 프레임은 MAC 주소와 FCS를 포함한다.

*프로토콜* (Protocol) — 통신 개체 간에 주고받는 메시지의 형식, 순서, 동작을 정한 규약.

*프록시* (Proxy) — 클라이언트와 서버 사이에서 요청을 대신 중계하는 서버. 순방향과 역방향이 있다.

*프롬프트 인젝션* (Prompt Injection) — 외부 입력에 지시문을 숨겨 LLM이나 에이전트가 의도하지 않은 행동을 하게 만드는 공격.

*플러딩* (Flooding) — 목적지를 모르는 프레임이나 링크 상태 정보를 받은 포트 외 모든 포트로 내보내는 동작.

*피싱* (Phishing) — 신뢰할 만한 주체로 위장해 자격 증명이나 정보를 빼내는 사회공학 공격.

*피어링* (Peering) — 두 네트워크가 서로의 고객 경로를 대가 없이 교환하는 연결. IXP 공용 피어링과 사설 피어링이 있다.

#group-head[ㅎ]

*해시 기반 부하 분산* (Hash-based Load Balancing) — 5-튜플 해시로 플로를 경로나 서버에 고정 배분하는 방식. 큰 플로가 몰리는 충돌이 단점이다.

*해저 케이블* (Submarine Cable) — 바다 밑에 깔린 광케이블. 대륙 간 인터넷 트래픽의 대부분을 실어 나르며 중계기로 신호를 증폭한다.

*핸드오버* (Handover) — 이동 단말의 연결을 한 기지국에서 다른 기지국으로 끊김 없이 넘기는 절차.

*허니팟* (Honeypot) — 공격자를 유인해 행위를 관찰하도록 만든 미끼 시스템.

*허브* (Hub) — 받은 신호를 모든 포트로 그대로 내보내는 1계층 장비. 하나의 충돌 도메인을 이룬다.

*헤더* (Header) — 패킷 앞부분에 붙어 주소, 길이, 제어 정보를 담는 부분.

*헤드 오브 라인 블로킹* (Head-of-Line Blocking) — 앞 패킷이나 요청이 막혀 뒤따르는 것들까지 지연되는 현상. QUIC는 스트림 단위로 이를 줄인다.

*호스트* (Host) — 네트워크에 연결된 종단 컴퓨터.

*혼잡 윈도* (Congestion Window) — 송신자가 네트워크 혼잡을 고려해 스스로 제한하는 전송 중 데이터 양.

*혼잡 제어* (Congestion Control) — 네트워크 과부하를 피하도록 송신 속도를 조절하는 메커니즘. Reno, CUBIC, BBR 등이 있다.

*홉* (Hop) — 패킷이 라우터 하나를 거쳐 가는 구간.

*확인 응답* (Acknowledgment) — 데이터를 잘 받았음을 송신자에게 알리는 메시지. TCP는 누적 ACK를 쓴다.

*흐름 제어* (Flow Control) — 송신자가 수신자의 처리 능력을 넘지 않도록 속도를 맞추는 메커니즘.

#group-head[A–Z]

*AAA* (Authentication, Authorization, Accounting) — 인증, 권한 부여, 사용 기록을 묶은 접근 관리 체계. RADIUS, TACACS+가 구현한다.

*ACL* (Access Control List) — 주소·포트 조건으로 패킷 허용·차단을 정하는 규칙 목록.

*AH* (Authentication Header) — 무결성과 출발지 인증을 제공하는 IPsec 프로토콜. 암호화는 하지 않는다.

*ALB* (Application Load Balancer) — AWS의 L7 로드 밸런서. 경로·호스트 기반 라우팅을 지원한다.

*APNIC* (Asia-Pacific Network Information Centre) — 아시아·태평양 지역 RIR. 한국은 KISA를 국가 인터넷 레지스트리로 둔다.

*AQM* (Active Queue Management) — 큐가 가득 차기 전에 패킷을 버리거나 표시해 지연을 관리하는 기법. RED, CoDel, FQ-CoDel이 있다.

*ARP 스푸핑* (ARP Spoofing) — 위조한 ARP 응답으로 다른 호스트의 트래픽을 가로채는 공격. DAI로 방어한다.

*ARP* (Address Resolution Protocol) — IPv4 주소에 대응하는 MAC 주소를 브로드캐스트 질의로 알아내는 프로토콜.

*AS 경로* (AS\_PATH) — BGP 경로가 거쳐 온 AS 번호 목록. 루프 방지와 경로 선택에 쓴다.

*ASIC* (Application-Specific Integrated Circuit) — 특정 기능 전용 칩. 스위치 ASIC은 선로 속도로 패킷을 처리한다.

*ASN* (Autonomous System Number) — AS를 식별하는 번호. 16비트에서 32비트로 확장되었다.

*AWS Transit Gateway* (AWS Transit Gateway) — 여러 VPC와 온프레미스 망을 허브–스포크로 연결하는 AWS 라우팅 서비스.

*Azure VNet* (Azure Virtual Network) — Azure의 격리된 가상 네트워크. 피어링과 NSG로 연결·통제한다.

*BBR* (Bottleneck Bandwidth and RTT) — 병목 대역폭과 최소 RTT를 추정해 송신 속도를 정하는 구글의 혼잡 제어 알고리즘.

*BFD* (Bidirectional Forwarding Detection) — 밀리초 단위로 경로 장애를 감지해 라우팅 프로토콜에 알리는 경량 프로토콜.

*BGP 커뮤니티* (BGP Community) — 경로에 태그를 붙여 정책을 전달하는 BGP 속성. 대형 커뮤니티로 확장되었다.

*CA* (Certificate Authority) — 인증기관. ㅇ 항목 참조.

*CDN* (Content Delivery Network) — 콘텐츠 전송 네트워크. ㅋ 항목 참조.

*CGNAT* (Carrier-Grade NAT) — 통신사가 많은 가입자에게 공인 IPv4 주소를 공유시키는 대규모 NAT. 100.64.0.0/10을 쓴다.

*CIDR* (Classless Inter-Domain Routing) — 클래스 대신 임의 길이 접두사로 주소를 할당·집약하는 방식. 1993년 도입되었다.

*Cilium* (Cilium) — eBPF 기반 쿠버네티스 CNI. 네트워킹, 정책, 로드 밸런싱, 관측(Hubble)을 커널에서 처리한다.

*CNI* (Container Network Interface) — 컨테이너 네트워크 인터페이스. ㅋ 항목 참조. Calico, Cilium, Flannel 등이 있다.

*CoDel* (Controlled Delay) — 큐 체류 시간을 기준으로 패킷을 버려 버퍼블로트를 줄이는 AQM 알고리즘.

*CRC* (Cyclic Redundancy Check) — 다항식 나눗셈으로 오류를 검출하는 부호. 이더넷 FCS가 CRC-32다.

*CSMA/CA* (Carrier Sense Multiple Access with Collision Avoidance) — 전송 전 대기와 확인 응답으로 충돌을 피하는 Wi-Fi 매체 접근 방식.

*CSMA/CD* (Carrier Sense Multiple Access with Collision Detection) — 충돌을 감지하면 중단하고 임의 시간 후 재전송하는 초기 공유 이더넷 방식.

*CUBIC* (CUBIC) — 혼잡 윈도를 3차 함수로 증가시키는 TCP 혼잡 제어. 리눅스 기본값이다.

*CU·DU·RU* (Central, Distributed, Radio Unit) — 5G 기지국 기능을 계층별로 나눈 구성 요소. O-RAN은 이 인터페이스를 개방한다.

*DCQCN* (Data Center Quantized Congestion Notification) — ECN 표시를 바탕으로 RoCEv2 송신 속도를 조절하는 혼잡 제어.

*DDoS* (Distributed Denial of Service) — 다수의 감염 기기로 대량 트래픽을 보내는 분산 서비스 거부 공격. 스크러빙과 애니캐스트로 완화한다.

*DHCP* (Dynamic Host Configuration Protocol) — 동적 호스트 설정 프로토콜. ㄷ 항목 참조. DORA 4단계로 동작한다.

*DMZ* (Demilitarized Zone) — 외부 공개 서버를 내부망과 분리해 두는 완충 네트워크 구간.

*DNS* (Domain Name System) — 도메인 이름 시스템. ㄷ 항목 참조.

*DNSSEC* (DNS Security Extensions) — DNS 응답에 전자서명을 붙여 위조를 검증하게 하는 확장.

*DoH* (DNS over HTTPS) — DNS 질의를 HTTPS로 암호화해 보내는 방식. TLS를 직접 쓰는 DoT도 있다.

*DPU* (Data Processing Unit) — 네트워킹, 스토리지, 보안 처리를 호스트 CPU에서 떼어 맡는 프로그래머블 NIC.

*DSCP* (Differentiated Services Code Point) — IP 헤더에서 패킷의 서비스 등급을 표시하는 6비트 필드.

*DWDM* (Dense Wavelength Division Multiplexing) — 좁은 간격으로 수십 개 이상의 파장을 한 광섬유에 싣는 기술.

*eBPF* (extended Berkeley Packet Filter) — 리눅스 커널 안에서 검증된 프로그램을 안전하게 실행하는 기술. 네트워킹, 관측, 보안에 쓴다.

*ECMP* (Equal-Cost Multi-Path) — 비용이 같은 여러 경로에 플로를 해시로 분산하는 라우팅 기법.

*ECN* (Explicit Congestion Notification) — 패킷을 버리지 않고 IP 헤더에 혼잡 표시를 해 송신자에게 알리는 메커니즘.

*EDFA* (Erbium-Doped Fiber Amplifier) — 에르븀 첨가 광섬유로 광 신호를 직접 증폭하는 장치. 해저·장거리 망의 핵심이다.

*EIGRP* (Enhanced Interior Gateway Routing Protocol) — DUAL 알고리즘을 쓰는 시스코의 고급 디스턴스 벡터 IGP.

*ESP* (Encapsulating Security Payload) — 암호화와 무결성을 제공하는 IPsec 프로토콜.

*EVPN* (Ethernet VPN) — BGP로 MAC·IP 도달성을 광고하는 제어 평면. VXLAN과 결합해 데이터센터 오버레이를 만든다.

*FEC* (Forward Error Correction) — 오류 정정 부호. ㅇ 항목 참조. 고속 이더넷 PAM4 링크에 필수다.

*FIB* (Forwarding Information Base) — 포워딩 테이블. ㅍ 항목 참조.

*GCP VPC* (Google Cloud VPC) — 리전을 가로지르는 글로벌 VPC를 제공하는 구글 클라우드 네트워크.

*GENEVE* (Generic Network Virtualization Encapsulation) — 확장 가능한 옵션 필드를 가진 UDP 기반 오버레이 캡슐화.

*gNB* (Next Generation NodeB) — 5G 기지국. CU와 DU로 기능을 나눌 수 있다.

*gNMI* (gRPC Network Management Interface) — gRPC 기반으로 설정과 스트리밍 텔레메트리를 다루는 관리 인터페이스.

*GPU 패브릭* (GPU Fabric) — AI 학습용 GPU 간 집합 통신을 위한 고대역 무손실 네트워크. 레일 최적화 구조를 쓰기도 한다.

*GRE* (Generic Routing Encapsulation) — 임의의 프로토콜을 IP 안에 캡슐화하는 단순 터널 프로토콜.

*HSTS* (HTTP Strict Transport Security) — 브라우저가 해당 사이트에 HTTPS로만 접속하도록 강제하는 헤더.

*HTTP* (Hypertext Transfer Protocol) — 웹의 요청–응답 프로토콜. HTTP/1.1은 텍스트, HTTP/2는 이진 다중화, HTTP/3는 QUIC 위에서 동작한다.

*HTTPS* (HTTP over TLS) — TLS로 암호화한 HTTP. 기본 포트는 443이다.

*Hubble* (Hubble) — Cilium의 eBPF 기반 네트워크 플로 관측 도구.

*IANA* (Internet Assigned Numbers Authority) — IP 주소 블록, AS 번호, 프로토콜 번호, 루트 영역을 관리하는 기능. ICANN 산하 PTI가 수행한다.

*ICANN* (Internet Corporation for Assigned Names and Numbers) — 도메인 이름과 번호 자원을 조정하는 비영리 다중 이해관계자 기구. 1998년 설립되었다.

*ICMP* (Internet Control Message Protocol) — 오류 보고와 진단(ping, traceroute)에 쓰는 IP 보조 프로토콜.

*ICMPv6* (ICMP for IPv6) — IPv6의 ICMP. 오류 보고뿐 아니라 NDP와 MLD도 담당하므로 무분별하게 차단하면 안 된다.

*IETF* (Internet Engineering Task Force) — RFC 문서로 인터넷 프로토콜을 표준화하는 개방형 조직.

*IGMP* (Internet Group Management Protocol) — IPv4 호스트가 멀티캐스트 그룹 가입을 라우터에 알리는 프로토콜.

*IKE* (Internet Key Exchange) — IPsec 보안 연관(SA)과 키를 협상하는 프로토콜. 현재 IKEv2가 표준이다.

*IPAM* (IP Address Management) — IP 주소 공간과 할당을 계획·추적하는 도구나 체계.

*IPFIX* (IP Flow Information Export) — 플로 정보를 내보내는 IETF 표준. NetFlow v9 기반이다.

*IPsec* (IP Security) — IP 계층에서 인증과 암호화를 제공하는 프로토콜 모음. IKE로 키를 교환한다.

*IPv4* (Internet Protocol version 4) — 32비트 주소를 쓰는 IP. 주소 고갈로 NAT와 IPv6 전환이 필요해졌다.

*IPv6* (Internet Protocol version 6) — 128비트 주소, 단순화된 헤더, 확장 헤더를 갖춘 차세대 IP.

*IS-IS* (Intermediate System to Intermediate System) — OSI에서 유래해 2계층 위에서 직접 동작하는 링크 상태 IGP. 대형 사업자 망에서 많이 쓴다.

*ISP* (Internet Service Provider) — 인터넷 접속을 제공하는 사업자.

*Istio* (Istio) — Envoy 프록시 기반 서비스 메시. 사이드카 없는 ambient 모드도 제공한다.

*IXP* (Internet Exchange Point) — 인터넷 교환점. ㄱ 항목 참조. 한국에는 KINX 등이 있다.

*KT·SKB·LGU+* (Korean Carriers) — 한국의 주요 유무선 통신사. 국내 백본과 국제 관문, 해저 케이블 육양국을 운영한다.

*kube-proxy* (kube-proxy) — iptables나 IPVS 규칙으로 쿠버네티스 Service 가상 IP를 구현하는 노드 구성 요소.

*LACP* (Link Aggregation Control Protocol) — 링크 애그리게이션 구성을 협상하는 IEEE 802.1AX 프로토콜.

*LLDP* (Link Layer Discovery Protocol) — 인접 장비의 이름·포트 정보를 광고하는 2계층 표준 프로토콜.

*LLM 보안* (LLM Security) — 대형 언어 모델 서비스의 프롬프트 인젝션, 데이터 유출, 과도한 권한 같은 위협을 다루는 분야.

*LPM* (Longest Prefix Match) — 롱기스트 프리픽스 매치. ㄹ 항목 참조.

*LTE* (Long Term Evolution) — 4G 이동통신 표준. OFDMA와 전 IP 코어(EPC)를 쓴다.

*MAC 주소* (MAC Address) — 네트워크 인터페이스에 부여된 48비트 2계층 주소. 앞 24비트가 제조사 식별자(OUI)다.

*MCP* (Model Context Protocol) — LLM 애플리케이션이 외부 도구·데이터에 연결하는 개방형 프로토콜. 도구 권한과 출처 검증이 보안 쟁점이다.

*MED* (Multi-Exit Discriminator) — 이웃 AS에 여러 진입점 중 선호하는 쪽을 알리는 BGP 속성. 작을수록 우선한다.

*MIMO* (Multiple-Input Multiple-Output) — 여러 송수신 안테나로 공간 다중화를 해 용량을 높이는 무선 기술.

*ML-KEM* (Module-Lattice Key Encapsulation Mechanism) — 격자 기반 양자내성 키 캡슐화 표준. NIST FIPS 203, 구 Kyber.

*MPLS* (Multiprotocol Label Switching) — 짧은 레이블로 패킷을 교환하는 기술. VPN과 트래픽 엔지니어링에 쓴다.

*mTLS* (Mutual TLS) — 클라이언트와 서버가 서로 인증서로 인증하는 TLS. 서비스 메시와 제로 트러스트에서 쓴다.

*NAT* (Network Address Translation) — 네트워크 주소 변환. ㄴ 항목 참조.

*NCCL* (NVIDIA Collective Communications Library) — GPU 간 all-reduce 같은 집합 통신을 수행하는 라이브러리.

*NDP* (Neighbor Discovery Protocol) — IPv6에서 주소 해석, 라우터 발견, 중복 주소 검사를 수행하는 ICMPv6 기반 프로토콜.

*NFV* (Network Functions Virtualization) — 네트워크 기능 가상화. ㄴ 항목 참조.

*NIC* (Network Interface Card) — 호스트를 네트워크에 연결하는 카드. 스마트NIC·DPU는 오프로드 기능을 갖춘다.

*NSFNET* (NSF Network) — 미국 국립과학재단이 1986년 구축한 학술 백본. 아파넷을 이어 1995년 상용 인터넷으로 넘겨졌다.

*NSG* (Network Security Group) — Azure의 서브넷·NIC 단위 트래픽 필터 규칙.

*NTP* (Network Time Protocol) — 계층(stratum) 구조로 시계를 동기화하는 프로토콜. UDP 123번 포트를 쓴다.

*O-RAN* (Open RAN) — 무선 접속망 장비 인터페이스를 개방해 벤더 혼합 구성을 가능하게 하려는 표준화 흐름.

*OFDM* (Orthogonal Frequency Division Multiplexing) — 서로 직교하는 다수의 부반송파로 데이터를 나눠 보내는 변조 방식. Wi-Fi와 LTE·5G가 쓴다.

*OFDMA* (Orthogonal Frequency Division Multiple Access) — OFDM 부반송파를 여러 사용자에게 나눠 할당하는 다중 접속. Wi-Fi 6부터 도입되었다.

*OpenFlow* (OpenFlow) — 컨트롤러가 스위치의 플로 테이블을 원격 프로그래밍하는 초기 SDN 프로토콜.

*OpenTelemetry* (OpenTelemetry) — 메트릭, 로그, 트레이스를 수집·전송하는 벤더 중립 관측 표준.

*OSI 모델* (Open Systems Interconnection Model) — ISO가 정의한 7계층 참조 모델. 물리, 데이터 링크, 네트워크, 전송, 세션, 표현, 응용 계층으로 이루어진다.

*OSPF* (Open Shortest Path First) — 영역(area) 계층을 가진 링크 상태 IGP. IP 프로토콜 번호 89로 동작한다.

*P4* (Programming Protocol-independent Packet Processors) — 스위치 데이터 평면의 파싱·매치·액션을 기술하는 프로그래밍 언어.

*PAM4* (4-level Pulse Amplitude Modulation) — 4개 진폭으로 심볼당 2비트를 보내는 변조. 50G 이상 레인의 표준이다.

*PoP* (Point of Presence) — 사업자가 장비를 두고 다른 망이나 사용자와 접속하는 거점.

*PQC* (Post-Quantum Cryptography) — 양자내성암호. ㅇ 항목 참조. TLS에서는 X25519와 ML-KEM 하이브리드 키 교환이 보급되고 있다.

*Prometheus* (Prometheus) — 풀 방식으로 메트릭을 수집하고 시계열로 저장·질의하는 오픈소스 모니터링 시스템.

*PTP* (Precision Time Protocol) — 하드웨어 타임스탬프로 서브마이크로초 정밀도의 시각 동기화를 제공하는 IEEE 1588 프로토콜.

*QKD* (Quantum Key Distribution) — 양자 키 분배. ㅇ 항목 참조.

*QoS* (Quality of Service) — 분류, 표시, 큐잉, 셰이핑으로 트래픽 등급별 성능을 보장하는 기법.

*QSFP* (Quad Small Form-factor Pluggable) — 4레인 고속 트랜시버 폼팩터. QSFP28은 100G, QSFP-DD는 400G·800G에 쓴다.

*QUIC* (QUIC) — UDP 위에서 TLS 1.3, 다중 스트림, 연결 이전을 통합한 전송 프로토콜. HTTP/3의 기반이다.

*RADIUS* (Remote Authentication Dial-In User Service) — 네트워크 접근의 AAA를 중앙에서 처리하는 프로토콜. 802.1X 인증에 쓴다.

*RDMA* (Remote Direct Memory Access) — 원격 직접 메모리 접근. ㅇ 항목 참조.

*RFC* (Request for Comments) — IETF가 발행하는 인터넷 표준·정보 문서. 1969년 RFC 1부터 시작되었다.

*RIB* (Routing Information Base) — 라우팅 테이블. ㄹ 항목 참조.

*RIP* (Routing Information Protocol) — 홉 수를 메트릭으로 쓰고 최대 15홉까지 지원하는 디스턴스 벡터 IGP.

*RIR* (Regional Internet Registry) — 대륙별로 IP 주소와 AS 번호를 배분하는 기관. ARIN, RIPE NCC, APNIC, LACNIC, AFRINIC 다섯 곳이다.

*ROA* (Route Origin Authorization) — 특정 AS가 어떤 접두사를 광고할 권한이 있는지 서명한 RPKI 객체.

*RoCE* (RDMA over Converged Ethernet) — 이더넷 위에서 RDMA를 수행하는 기술. RoCEv2는 UDP·IP로 캡슐화해 라우팅이 가능하다.

*RPKI* (Resource Public Key Infrastructure) — IP 주소·AS 번호 보유를 인증서로 증명하는 체계. 경로 원점 검증(ROV)에 쓴다.

*RTT* (Round-Trip Time) — 패킷을 보내고 응답을 받기까지의 왕복 시간.

*SASE* (Secure Access Service Edge) — SD-WAN과 클라우드 보안 기능(SWG, CASB, ZTNA 등)을 통합한 서비스 모델.

*SD-WAN* (Software-Defined WAN) — 여러 WAN 회선을 중앙 정책으로 묶어 애플리케이션별로 경로를 선택하는 기술.

*SDN* (Software-Defined Networking) — 제어 평면을 데이터 평면에서 분리해 중앙 소프트웨어로 망을 프로그래밍하는 접근.

*SFP* (Small Form-factor Pluggable) — 1레인 소형 트랜시버 폼팩터. SFP+는 10G, SFP28은 25G다.

*SLAAC* (Stateless Address Autoconfiguration) — IPv6 호스트가 라우터 광고의 접두사로 스스로 주소를 만드는 방식.

*SNI* (Server Name Indication) — TLS 핸드셰이크에서 접속할 호스트 이름을 알리는 확장. ECH로 암호화할 수 있다.

*SNMP* (Simple Network Management Protocol) — 장비의 MIB 정보를 조회·설정하는 관리 프로토콜. 스트리밍 텔레메트리로 대체되는 추세다.

*SR-MPLS* (Segment Routing over MPLS) — 세그먼트를 MPLS 레이블 스택으로 표현하는 세그먼트 라우팅.

*SRE* (Site Reliability Engineering) — SLO, 오류 예산, 자동화로 서비스 신뢰성을 관리하는 운영 방법론.

*SRv6* (Segment Routing over IPv6) — 세그먼트를 IPv6 주소 목록(SRH)으로 표현하는 세그먼트 라우팅.

*SSH* (Secure Shell) — 암호화된 원격 접속과 파일 전송을 제공하는 프로토콜. TCP 22번 포트를 쓴다.

*SSRF* (Server-Side Request Forgery) — 요청 위조. ㅇ 항목 참조.

*STP* (Spanning Tree Protocol) — 스패닝 트리 프로토콜. ㅅ 항목 참조. RSTP, MSTP로 개선되었다.

*SYN 플러드* (SYN Flood) — 핸드셰이크를 완료하지 않는 SYN을 대량으로 보내 연결 자원을 고갈시키는 공격. SYN 쿠키로 방어한다.

*TCP 빠른 재전송* (Fast Retransmit) — 중복 ACK 3개를 받으면 타임아웃 전에 손실 세그먼트를 재전송하는 기법.

*TCP* (Transmission Control Protocol) — 연결 지향, 신뢰성, 순서 보장, 흐름·혼잡 제어를 제공하는 전송 프로토콜.

*TCP/IP 모델* (TCP/IP Model) — 링크, 인터넷, 전송, 애플리케이션 4계층으로 구성된 인터넷의 실용 모델.

*TLS* (Transport Layer Security) — 전송 계층 위에서 기밀성, 무결성, 서버 인증을 제공하는 프로토콜. TLS 1.3은 1-RTT 핸드셰이크를 쓴다.

*ToR 스위치* (Top-of-Rack Switch) — 랙 상단에 두고 그 랙의 서버를 연결하는 스위치. 리프–스파인의 리프 역할을 한다.

*traceroute* (traceroute) — TTL을 하나씩 늘려 보내 경로상 라우터를 차례로 알아내는 진단 도구.

*TTL* (Time to Live) — 패킷이 거칠 수 있는 최대 홉 수. 라우터마다 1씩 줄고 0이 되면 버린다. IPv6에서는 Hop Limit이다.

*UDP* (User Datagram Protocol) — 연결 설정과 재전송 없이 데이터그램을 보내는 단순 전송 프로토콜.

*UEC* (Ultra Ethernet Consortium) — AI·HPC용으로 이더넷 전송 계층을 재설계하는 업계 컨소시엄. 멀티패스 패킷 분사 등을 정의한다.

*VLAN* (Virtual LAN) — 하나의 물리 스위치망을 논리적으로 나눈 방송 도메인. 802.1Q 태그의 12비트 ID로 구분한다.

*VPC* (Virtual Private Cloud) — 클라우드 안에서 고객 전용으로 격리된 가상 네트워크. 서브넷, 라우팅 테이블, 보안 그룹으로 구성한다.

*VPN* (Virtual Private Network) — 가상 사설망. ㄱ 항목 참조.

*VRF* (Virtual Routing and Forwarding) — 한 라우터에 독립된 여러 라우팅 테이블을 두는 기능.

*VRRP* (Virtual Router Redundancy Protocol) — 여러 라우터가 가상 게이트웨이 주소를 공유해 장애 시 넘겨받는 이중화 프로토콜.

*VXLAN* (Virtual Extensible LAN) — 2계층 프레임을 UDP로 캡슐화하고 24비트 VNI로 약 1,600만 개 세그먼트를 구분하는 오버레이.

*WAN* (Wide Area Network) — 도시나 국가처럼 넓은 지역을 연결하는 광역 통신망.

*Wi-Fi 6/7* (IEEE 802.11ax/be) — OFDMA, MU-MIMO, 6GHz 대역(6E), 다중 링크 동작(7) 등을 도입한 무선 랜 세대.

*WireGuard* (WireGuard) — Noise 프레임워크와 고정 암호 조합을 쓰는 간결한 UDP 기반 VPN. 리눅스 커널에 포함되어 있다.

*XDP* (eXpress Data Path) — NIC 드라이버 단계에서 eBPF로 패킷을 처리하는 리눅스 고속 경로. DDoS 필터링에 쓴다.

*ZTNA* (Zero Trust Network Access) — 사용자·기기 검증 후 특정 애플리케이션에만 접근을 허용하는 제로 트러스트 원격 접속 방식.

*0-RTT* (Zero Round-Trip Time Resumption) — TLS 1.3과 QUIC에서 이전 세션 키로 첫 패킷부터 데이터를 보내는 기능. 재전송 공격에 주의해야 한다.

*5G* (Fifth Generation Mobile) — eMBB, URLLC, mMTC를 목표로 한 이동통신 세대. 서비스 기반 코어와 네트워크 슬라이싱을 쓴다.

*6G* (Sixth Generation Mobile) — 2030년경 상용화를 목표로 하는 차세대 이동통신. 서브테라헤르츠, AI 네이티브, 비지상망 통합이 논의된다.

*802.1X* (IEEE 802.1X) — 포트 단위로 사용자·기기를 인증한 뒤에만 접속을 허용하는 네트워크 접근 제어 표준.

]
