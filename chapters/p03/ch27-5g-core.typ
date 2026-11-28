#import "/style/theme.typ": *

= LTE/5G 코어: SBA와 네트워크 슬라이싱

#intro[
  - 이동통신 코어망이 GPRS 코어에서 EPC를 거쳐 5GC로 진화한 이유와 각 세대의 설계 원칙
  - EPC의 MME·S-GW·P-GW·HSS·PCRF와 GTP 터널, 베어러 모델
  - 5G 코어의 서비스 기반 아키텍처(SBA): NF, SBI(HTTP/2), NRF 탐색, SCP, OAuth2 인가
  - 제어·사용자 평면 분리(CUPS)와 PFCP, UPF 배치 전략과 MEC
  - 등록·PDU 세션 수립 절차, QoS 플로와 5QI
  - 네트워크 슬라이싱: S-NSSAI, NSSF, 종단 간 슬라이스와 전송망의 역할
  - NSA와 SA, 국내 5G SA·이음5G 특화망 현황, 5G-Advanced(Rel-18/19)와 6G(Rel-20/21)
  - Open5GS로 실습하는 5GC 설정, 가입자 인증 정보 보호와 코어망 보안
]

네트워크 엔지니어에게 이동통신 코어망은 오랫동안 "통신사 내부의 블랙박스"였다. 기지국과 코어 장비가 한 벤더의 상자로 공급되고, 인터페이스 이름은 S1, S5, Gx 같은 약어로 가득했으며, 트래픽은 GTP라는 낯선 터널 속에 감춰져 있었다. 그러나 5G 코어(5GC)는 이 블랙박스를 열어젖혔다. 제어 평면 기능은 HTTP/2 위의 REST API로 서로 대화하는 마이크로서비스가 되었고, 컨테이너와 쿠버네티스 위에서 돌아가며, 사용자 평면은 IP 라우팅과 세그먼트 라우팅, 클라우드 네이티브 네트워킹과 직접 맞물린다. 데이터센터 엔지니어가 다루던 기술이 통신 코어의 기본기가 된 것이다.

이 장은 코어망을 "IP 네트워크 엔지니어의 시선"으로 해부한다. 무선 구간의 물리 계층은 다루지 않는다. 대신 단말이 망에 붙고, 인증받고, IP 주소를 받고, 트래픽이 어떤 터널을 타고 어디서 인터넷으로 나가는지, 그리고 그 과정에서 어떤 장비가 어떤 프로토콜로 무엇을 결정하는지를 추적한다. 마지막으로 2025년 국내에서 벌어진 대규모 가입자 인증키 유출 사고를 통해 코어망 보안이 왜 국가적 문제인지 살펴본다.

== 코어망의 역할과 진화

=== 코어망이 하는 일

이동통신망은 크게 무선 접속망(RAN), 전송망(백홀·미드홀·프런트홀), 코어망으로 나뉜다. 코어망의 기능은 세대를 막론하고 다음 다섯 가지로 요약된다.

+ *가입자 관리와 인증* — 누가 이 망을 쓸 자격이 있는가. SIM에 저장된 비밀키와 가입자 데이터베이스(HLR/HSS/UDM)의 키로 상호 인증한다.
+ *이동성 관리* — 단말이 기지국을 옮겨 다녀도 세션을 유지하고, 유휴 상태 단말을 호출(paging)해 깨운다.
+ *세션 관리* — 단말에 IP 주소를 할당하고 외부 데이터망(DN, 인터넷이나 IMS)으로 가는 터널을 만든다.
+ *정책과 과금* — 요금제별 속도 제한, 제로 레이팅, QoS를 적용하고 사용량을 과금 시스템에 보고한다.
+ *사용자 트래픽 전달* — 단말의 IP 패킷을 터널에서 꺼내 인터넷으로 내보내고, 반대 방향 패킷을 올바른 기지국으로 되돌려 보낸다.

고정망에 대응시키면 이해가 쉽다. 인증은 RADIUS/AAA, 세션 관리는 BNG의 PPPoE·IPoE 세션, 정책은 BNG의 서비스 프로파일, 사용자 트래픽 전달은 BNG의 포워딩 평면에 해당한다. 다만 이동통신은 "단말이 끊임없이 움직인다"는 조건 때문에 이동성 관리와 터널링이 설계 전체를 지배한다.

=== 세대별 진화

#table(
  columns: (auto, auto, 1fr, 1fr),
  [세대], [코어], [핵심 요소], [설계 특징],
  [2G/3G], [CS + PS(GPRS)], [MSC, SGSN, GGSN, HLR], [음성은 회선교환, 데이터는 GTP 터널로 덧붙인 패킷 코어],
  [4G LTE], [EPC], [MME, S-GW, P-GW, HSS, PCRF], [All-IP. 음성도 IMS 위 VoLTE. 제어(MME)와 사용자(S/P-GW) 분리 시작],
  [4G 후기], [EPC + CUPS], [SGW-C/U, PGW-C/U, Sx(PFCP)], [Rel-14 CUPS로 사용자 평면을 엣지로 분산],
  [5G], [5GC], [AMF, SMF, UPF, AUSF, UDM, PCF, NRF, NSSF 등], [SBA, 클라우드 네이티브, 슬라이싱, 접속 무관(access-agnostic) 코어],
  [5G-Advanced], [5GC 진화], [NWDAF, 확장 슬라이싱, AI/ML], [Rel-18/19/20. 지능화·에너지 효율·위성(NTN) 통합],
)

세대 전환의 공통된 방향은 세 가지다. 첫째, 회선교환에서 패킷교환으로, 다시 IP 일원화로. 둘째, 제어 평면과 사용자 평면의 분리. 셋째, 전용 하드웨어에서 범용 서버와 클라우드로. 이 장에서 보게 될 5GC의 SBA는 세 번째 흐름의 귀결이고, CUPS와 UPF는 두 번째 흐름, 그리고 이 책의 앞 장들에서 다룬 SDN(21장)과 NFV(22장)가 이동통신 코어에 적용된 모습이기도 하다.

== EPC: LTE 패킷 코어

5GC를 이해하려면 EPC부터 알아야 한다. 국내 이동통신 가입자의 상당수가 여전히 LTE 또는 LTE 앵커를 쓰는 5G NSA로 서비스를 받고 있고, 5GC의 많은 개념이 EPC의 문제를 해결하려는 과정에서 나왔기 때문이다.

=== 구성 요소

#table(
  columns: (auto, 1fr, auto),
  [요소], [역할], [5GC 대응],
  [MME], [NAS 시그널링 종단, 인증 절차 조율, 이동성·페이징, 베어러 설정 지시, S-GW/P-GW 선택], [AMF + SMF 일부],
  [S-GW], [기지국 간 핸드오버의 사용자 평면 앵커, 유휴 단말의 하향 패킷 버퍼링], [UPF(중간 UPF)],
  [P-GW], [UE IP 할당, 외부 PDN 연결점(SGi), 정책 집행·과금 데이터 생성], [SMF + UPF(PSA)],
  [HSS], [가입자 프로파일과 인증 벡터 생성(Ki·OPc 보관)], [UDM + AUSF + UDR],
  [PCRF], [QoS·과금 정책 결정, Gx로 P-GW에 PCC 규칙 전달], [PCF],
  [OCS/OFCS], [온라인·오프라인 과금], [CHF],
)

인터페이스 이름은 한 번 정리해 두면 장비 로그를 읽을 때 큰 도움이 된다. S1-MME(eNB–MME, S1AP over SCTP), S1-U(eNB–S-GW, GTP-U), S11(MME–S-GW, GTPv2-C), S5/S8(S-GW–P-GW, GTP. S8은 로밍 구간), S6a(MME–HSS, Diameter), Gx(P-GW–PCRF, Diameter), SGi(P-GW–외부망, 일반 IP)다. 제어 평면은 GTPv2-C와 Diameter, 사용자 평면은 GTP-U라는 두 축을 기억하면 된다.

=== GTP 터널과 베어러

LTE에서 단말의 IP 패킷은 eNB에서 P-GW까지 *GTP-U* 로 캡슐화된다. 바깥 헤더는 IP/UDP(포트 2152)/GTP-U이고, GTP-U 헤더의 32비트 *TEID(Tunnel Endpoint Identifier)* 가 어느 단말의 어느 베어러인지 구분한다. 단말이 기지국을 옮기면 MME가 S-GW에 "하향 TEID를 새 eNB 것으로 바꾸라"고 지시할 뿐, 단말의 IP 주소는 P-GW에 고정된 채 바뀌지 않는다. 이것이 이동통신의 이동성이 IP 계층 위에서 터널 엔드포인트 교체로 구현되는 방식이다.

베어러(EPS bearer)는 단말과 P-GW 사이의 논리적 QoS 파이프다. 접속 시 반드시 생기는 *기본 베어러(default bearer)* 와, VoLTE 음성처럼 특정 QoS가 필요할 때 추가되는 *전용 베어러(dedicated bearer)* 가 있다. 베어러마다 QCI(QoS Class Identifier)와 ARP, GBR 여부가 정해지고, TFT(Traffic Flow Template)라는 패킷 필터가 어떤 플로가 어떤 베어러로 갈지 결정한다.

네트워크 엔지니어 관점에서 GTP-U는 MTU 문제를 일으키는 단골이다. IPv4 바깥 헤더 20바이트 + UDP 8바이트 + GTP-U 8바이트(확장 헤더가 붙으면 더)로 최소 36바이트가 더해지므로, 백홀 MTU가 1500이면 단말 측 MTU는 1464 이하가 되어야 한다. 실무에서는 백홀을 9000바이트 점보 프레임으로 구성하거나, P-GW/UPF가 단말에 MTU 1400 내외를 PCO(Protocol Configuration Options)로 알려 주고 TCP MSS를 조정한다. IPv6 전송망이라면 바깥 헤더가 40바이트라 여유가 더 필요하다.

=== EPC의 한계

EPC는 성공적이었지만 세 가지 구조적 한계가 드러났다.

- *경직된 점대점 인터페이스* — 새 기능을 추가하려면 새 인터페이스를 정의하고 모든 관련 노드를 업그레이드해야 했다. N개 노드면 인터페이스가 거의 N²으로 늘어난다.
- *집중된 사용자 평면* — P-GW가 소수의 대형 데이터센터에 있어, 엣지 컴퓨팅이나 저지연 서비스를 위해 트래픽을 지역에서 바로 내보내기 어려웠다. Rel-14 CUPS가 이를 부분적으로 해결했다.
- *단일 목적 망* — 스마트폰 브로드밴드, IoT 센서, 산업 제어처럼 요구 사항이 판이한 서비스를 하나의 코어로 처리하기 어려웠다. DECOR(Dedicated Core) 같은 임시 해법이 나왔지만 근본적이지 않았다.

5GC는 이 세 가지를 각각 SBA, UPF 분산, 네트워크 슬라이싱으로 해결한다.

== 5G 코어의 서비스 기반 아키텍처(SBA)

=== NF와 서비스

5GC는 장비가 아니라 *NF(Network Function)* 의 집합으로 정의된다. 각 NF는 하나 이상의 *서비스* 를 노출하는 생산자(producer)이자 다른 NF의 서비스를 호출하는 소비자(consumer)다. 예를 들어 UDM은 `Nudm_UECM`(UE 컨텍스트 관리), `Nudm_SDM`(가입 데이터 관리), `Nudm_UEAU`(인증) 같은 서비스를 노출하고, AMF가 이를 호출한다. 서비스 이름은 `N` + NF 이름 + `_` + 서비스명 규칙을 따른다.

#fig("/figures/p03/ch27-sba.svg", [5G 코어 SBA. 제어 평면 NF들은 공통 SBI 버스로 서비스를 주고받고, UE–gNB–UPF–DN의 사용자 평면은 GTP-U와 PFCP로 제어된다], width: 100%)

#table(
  columns: (auto, auto, 1fr),
  [NF], [이름], [주요 기능],
  [AMF], [Access and Mobility Management Function], [N1(NAS)·N2(NGAP) 종단, 등록·연결·이동성 관리, 보안 컨텍스트, SMF 선택 및 SM 메시지 중계],
  [SMF], [Session Management Function], [PDU 세션 수립·수정·해제, UE IP 할당, UPF 선택과 PFCP 제어, QoS 규칙 생성],
  [UPF], [User Plane Function], [패킷 라우팅·포워딩, GTP-U 캡슐화, QoS 집행, 사용량 보고, 합법 감청 지점],
  [AUSF], [Authentication Server Function], [5G-AKA·EAP-AKA' 인증 수행],
  [UDM], [Unified Data Management], [인증 자격 증명 처리(ARPF), SUCI 복호화(SIDF), 가입 데이터 제공],
  [UDR], [Unified Data Repository], [가입·정책·노출 데이터의 실제 저장소],
  [PCF], [Policy Control Function], [세션·접속·UE 정책 결정, PCRF의 후계],
  [NRF], [NF Repository Function], [NF 등록과 탐색(service discovery), 접근 토큰 발급],
  [NSSF], [Network Slice Selection Function], [허용 슬라이스(Allowed NSSAI) 결정, AMF 집합 선택],
  [NEF], [Network Exposure Function], [외부 애플리케이션에 망 능력을 안전하게 노출],
  [SEPP], [Security Edge Protection Proxy], [로밍 사업자 간 SBI 메시지 보호(N32)],
  [SCP], [Service Communication Proxy], [NF 간 간접 통신, 라우팅·부하 분산(서비스 메시 역할)],
  [NWDAF], [Network Data Analytics Function], [망 데이터 분석·예측, 다른 NF에 인사이트 제공],
  [CHF], [Charging Function], [통합 과금(온라인·오프라인)],
)

=== SBI 프로토콜 스택

NF 사이의 SBI(Service Based Interface)는 *HTTP/2 over TCP, TLS, JSON 페이로드* 로 구성되며 3GPP가 OpenAPI 3.0 명세로 API를 공개한다(TS 29.500 공통 규칙, TS 29.5xx 시리즈가 NF별 API). 예를 들어 AMF가 SMF에게 세션 생성을 요청하는 호출은 다음과 같은 형태다.

```
POST /nsmf-pdusession/v1/sm-contexts HTTP/2
Host: smf.5gc.mnc005.mcc450.3gppnetwork.org
Content-Type: multipart/related; boundary=----Boundary
Authorization: Bearer eyJhbGciOi...

{ "supi": "imsi-450059876543210",
  "pduSessionId": 1,
  "dnn": "internet",
  "sNssai": { "sst": 1 },
  "servingNfId": "c1a2...-amf",
  "anType": "3GPP_ACCESS",
  "n1SmMsg": { "contentId": "n1msg" } }
```

몇 가지 설계 포인트가 있다.

- *HTTP/2를 고른 이유* — 한 TCP 연결 위의 스트림 다중화로 연결 수를 줄이고, 헤더 압축(HPACK)으로 시그널링 오버헤드를 낮춘다. 웹 생태계의 로드 밸런서, 서비스 메시, 관측 도구를 그대로 쓸 수 있다는 점도 컸다.
- *TCP의 부작용* — 기존 Diameter·GTP-C는 SCTP나 UDP를 썼다. TCP의 헤드 오브 라인 블로킹과 연결 장애 감지 시간은 대규모 시그널링 폭주에서 문제가 될 수 있어, 구현체들은 연결 풀과 짧은 keepalive, HTTP/2 PING으로 보완한다. Rel-17 이후 HTTP/3(QUIC) 검토도 진행됐다.
- *콜백* — 구독·통지(subscribe/notify) 모델을 위해 소비자는 자신의 콜백 URI를 생산자에게 알려 주고, 생산자가 이벤트 발생 시 그 URI로 POST한다. 따라서 모든 NF는 클라이언트이자 서버다.

=== NRF와 서비스 탐색

SBA에서 NF는 상대방 주소를 정적으로 설정하지 않는다. 각 NF는 기동 시 NRF에 자신의 *NF 프로파일* (NF 종류, 인스턴스 ID, 지원 서비스, 슬라이스 S-NSSAI 목록, DNN, PLMN, IP 또는 FQDN, 용량·우선순위)을 `PUT /nnrf-nfm/v1/nf-instances/{nfInstanceId}` 로 등록하고, 주기적으로 heartbeat(`PATCH`)를 보낸다. 소비자 NF는 `GET /nnrf-disc/v1/nf-instances?target-nf-type=SMF&requester-nf-type=AMF&snssais=...&dnn=internet` 처럼 조건을 걸어 후보를 조회하고, 결과를 캐시해 쓴다.

이는 쿠버네티스의 서비스 디스커버리나 Consul과 같은 개념이다. 차이는 탐색 조건에 슬라이스, DNN, 위치(TAI), 가입자 범위(SUPI 범위) 같은 통신 도메인 속성이 들어간다는 점이다. 대규모 통신사는 NRF를 지역·계층별로 나누고(로컬 NRF, PLMN NRF), 상위 NRF가 하위 NRF로 질의를 위임하는 계층 구조를 쓴다.

=== 직접 통신과 간접 통신(SCP)

Rel-16은 NF 간 통신 모델을 네 가지(Model A–D)로 정리했다. A와 B는 소비자가 직접 생산자를 호출(B는 NRF 탐색 사용)하고, C와 D는 *SCP(Service Communication Proxy)* 를 경유한다. 특히 Model D에서는 소비자가 "SMF가 필요하다"는 조건만 SCP에 보내면 SCP가 탐색·선택·라우팅을 모두 대행한다. SCP는 사실상 통신 도메인 특화 서비스 메시이며, 실제로 Istio/Envoy 기반으로 구현한 상용 제품도 있다. 장점은 재시도·서킷 브레이커·과부하 제어·관측을 한 곳에 모을 수 있다는 것이고, 단점은 추가 홉의 지연과 SCP 자체가 장애 지점이 된다는 것이다.

=== OAuth2 기반 인가

SBI 보안은 두 층이다. 전송 계층은 NF 간 *TLS(대개 상호 인증 mTLS)* 로 보호하고, 애플리케이션 계층은 *OAuth 2.0 Client Credentials* 흐름으로 인가한다. 소비자 NF는 NRF(인가 서버 역할)에 "SMF의 `nsmf-pdusession` 서비스를 쓸 토큰"을 요청하고, NRF는 소비자 프로파일을 확인해 JWT 형식 액세스 토큰을 발급한다. 생산자는 토큰의 서명, 대상(audience), 범위(scope), 만료를 검증한다. 이로써 "같은 내부망에 있다"는 이유만으로 아무 NF나 UDM의 가입자 데이터를 읽는 일을 막는다. 다만 상호 연동 문제로 OAuth2를 끈 채 운영하는 사례가 적지 않다는 보고가 있어, 보안 감사에서 반드시 확인해야 할 항목이다.

== 사용자 평면: CUPS, PFCP, UPF

=== PFCP와 패킷 처리 규칙

5GC에서 SMF는 UPF의 동작을 *PFCP(Packet Forwarding Control Protocol, TS 29.244, UDP 8805)* 로 프로그래밍한다. 이는 21장의 OpenFlow와 놀라울 만큼 닮았다. SMF가 컨트롤러이고 UPF가 스위치이며, PFCP 세션마다 다음 규칙을 내려보낸다.

#table(
  columns: (auto, 1fr, auto),
  [규칙], [의미], [OpenFlow 유비],
  [PDR (Packet Detection Rule)], [패킷 매치 조건. 소스 인터페이스(Access/Core), TEID, UE IP, SDF 필터, 우선순위], [매치 필드 + 우선순위],
  [FAR (Forwarding Action Rule)], [포워딩·드롭·버퍼링, GTP-U 외부 헤더 생성·제거, 목적지 인터페이스], [액션(output, push/pop)],
  [QER (QoS Enforcement Rule)], [MBR/GBR 속도 제한, 게이트 개폐, QFI 표시], [미터],
  [URR (Usage Reporting Rule)], [볼륨·시간 임계치 도달 시 사용량 보고], [카운터 + 통지],
  [BAR (Buffering Action Rule)], [유휴 단말 하향 패킷 버퍼링 정책], [—],
)

상향 패킷의 처리 흐름은 이렇다. gNB에서 GTP-U로 들어온 패킷이 "소스 인터페이스 Access, TEID 0x1a2b" PDR에 매치되면, 연결된 FAR이 "외부 헤더 제거, 목적지 Core로 포워딩"을 지시하고, QER이 요금제 속도를 적용하며, URR이 바이트를 센다. 하향은 반대로 "소스 Core, 목적지 IP가 UE IP" PDR에 매치되어 FAR이 "GTP-U 헤더 생성(gNB 주소, gNB TEID), Access로 포워딩"을 수행한다.

=== UPF 배치와 MEC

UPF는 여러 개를 체인으로 둘 수 있다. *PSA(PDU Session Anchor) UPF* 는 세션의 IP 앵커로 N6를 통해 DN에 연결되고, *I-UPF(Intermediate UPF)* 는 이동성 앵커나 분기점 역할을 한다. *UL CL(Uplink Classifier)* 또는 *IPv6 멀티호밍 분기점* 을 두면 한 PDU 세션 안에서 특정 목적지 트래픽만 지역 엣지 UPF로 빼내 MEC 서버로 보내고 나머지는 중앙 PSA로 보낼 수 있다. 클라우드 게임, 공장 자동화, 스타디움 영상 같은 저지연 서비스가 이 구조를 쓴다.

UPF는 성능이 곧 비용인 NF다. 상용 UPF는 DPDK·SR-IOV 기반 x86, SmartNIC/DPU 오프로드, P4 프로그래머블 스위치(21장) 하드웨어 가속 등을 조합해 서버당 수백 Gbps 처리량을 목표로 한다. 오픈소스 쪽에서는 ONF의 SD-Core·BESS-UPF, eBPF/XDP 기반 UPF 구현들이 연구되고 있다.

=== 전송망과의 접점

UPF의 N3 쪽은 기지국 백홀과, N6 쪽은 인터넷 게이트웨이·IMS·기업망과 연결된다. 통신사 전송망은 보통 MPLS 또는 SRv6 기반(17·18장)이며, N3·N9 GTP-U 트래픽은 L3VPN의 VRF로 분리된다. 3GPP와 IETF는 GTP-U를 SRv6로 대체하거나 상호 변환하는 방식(IETF `draft-ietf-dmm-srv6-mobile-uplane`, 이후 RFC 9433)을 정의했다. 이 경우 UPF의 터널 기능 일부가 전송망 라우터의 SRv6 엔드포인트 동작(`End.M.GTP4.E` 등)으로 흡수된다.

== 핵심 절차: 등록과 PDU 세션

=== 등록(Registration)

단말이 전원을 켜면 다음 순서로 망에 붙는다.

+ 단말은 gNB를 통해 NAS `Registration Request` 를 보낸다. 신원은 IMSI 평문이 아니라 *SUCI(Subscription Concealed Identifier)*, 즉 홈 망의 공개키로 ECIES 암호화된 가입자 식별자로 보낸다. LTE의 IMSI 캐처 문제를 막는 5G의 핵심 개선이다.
+ gNB는 NGAP으로 AMF를 선택해 메시지를 전달한다. AMF는 AUSF에 인증을 요청하고, AUSF는 UDM에 인증 벡터를 요청한다. UDM의 SIDF가 SUCI를 SUPI로 복호화하고, ARPF가 가입자 키 K와 OPc로 인증 벡터를 생성한다.
+ 5G-AKA 또는 EAP-AKA' 로 단말과 홈 망이 상호 인증한다. 홈 망(AUSF)이 최종 확인을 하므로 방문 망이 인증 결과를 위조할 수 없다(LTE 대비 홈 통제 강화).
+ NAS 보안 모드 명령으로 암호화·무결성 키가 활성화된다.
+ AMF는 UDM에 자신을 서빙 AMF로 등록하고(`Nudm_UECM`), 가입 데이터를 받아온다. 요청된 슬라이스가 있으면 NSSF에 허용 여부를 묻는다.
+ AMF는 `Registration Accept` 로 5G-GUTI(임시 식별자), 허용 NSSAI, 등록 영역(TAI 목록)을 내려준다.

=== PDU 세션 수립

등록만으로는 데이터 통신을 할 수 없다. 단말은 DNN(APN의 후계, 예: `internet`, `ims`)과 S-NSSAI를 지정해 PDU 세션을 요청한다.

+ 단말이 NAS로 `PDU Session Establishment Request` 를 보내면 AMF가 NRF 탐색으로 해당 DNN·슬라이스를 지원하는 SMF를 고르고 `Nsmf_PDUSession_CreateSMContext` 를 호출한다.
+ SMF는 UDM에서 세션 가입 데이터를, PCF에서 정책(SM Policy)을 받아온다.
+ SMF는 UPF를 선택하고 UE IP를 할당한 뒤 PFCP `Session Establishment Request` 로 PDR/FAR/QER/URR을 설치한다.
+ SMF는 AMF를 통해 gNB에 N2 메시지로 UPF의 N3 주소·TEID와 QoS 프로파일을 알리고, 단말에 NAS로 세션 수락(IP 주소, QoS 규칙)을 보낸다.
+ gNB는 자신의 하향 TEID를 응답하고, SMF가 PFCP `Session Modification` 으로 이를 UPF에 반영하면 양방향 터널이 완성된다.

=== QoS 플로와 5QI

5G는 LTE의 베어러 대신 더 가벼운 *QoS 플로* 를 쓴다. 한 PDU 세션 안에 여러 QoS 플로가 있고, GTP-U 확장 헤더의 *QFI(QoS Flow Identifier)* 로 구분된다. 각 플로의 특성은 *5QI* 로 표준화된다.

#table(
  columns: (auto, auto, auto, auto, 1fr),
  [5QI], [유형], [패킷 지연 예산], [오류율], [예시 서비스],
  [1], [GBR], [100 ms], [10⁻²], [대화형 음성(VoNR)],
  [2], [GBR], [150 ms], [10⁻³], [대화형 영상],
  [5], [Non-GBR], [100 ms], [10⁻⁶], [IMS 시그널링],
  [9], [Non-GBR], [300 ms], [10⁻⁶], [일반 인터넷(기본 플로)],
  [82], [Delay-critical GBR], [10 ms], [10⁻⁴], [이산 자동화(산업 제어)],
  [85], [Delay-critical GBR], [5 ms], [10⁻⁵], [고압 전력 배전 제어],
)

전송망 엔지니어가 신경 써야 할 부분은 QFI·5QI와 전송망 DSCP의 매핑이다. gNB와 UPF는 GTP-U 바깥 IP 헤더의 DSCP를 5QI에 따라 표시해야 하며, 백홀 라우터는 그 DSCP를 신뢰해 큐잉한다. 이 매핑이 무너지면 무선과 코어에서 아무리 우선순위를 줘도 혼잡한 백홀에서 VoNR 패킷이 동영상 트래픽과 같은 큐에서 버려진다.

== 네트워크 슬라이싱

=== 개념과 식별자

네트워크 슬라이스는 "특정 서비스 요구에 맞춘 논리적 종단 간 네트워크"다. 같은 물리 인프라 위에서 대용량 브로드밴드(eMBB), 초저지연 고신뢰(URLLC), 대규모 IoT(mIoT) 같은 서로 다른 특성의 망을 동시에 운영한다는 아이디어다.

슬라이스는 *S-NSSAI(Single Network Slice Selection Assistance Information)* 로 식별된다. S-NSSAI는 8비트 *SST(Slice/Service Type)* 와 선택적인 24비트 *SD(Slice Differentiator)* 로 구성된다. 표준 SST 값은 1(eMBB), 2(URLLC), 3(MIoT), 4(V2X), 5(HMTC), 6(HDLLC) 등이 있고, SD는 같은 SST 안에서 고객이나 용도를 구분한다. 단말은 최대 8개의 S-NSSAI를 동시에 쓸 수 있으며, 그 목록이 NSSAI다. 상태에 따라 Configured NSSAI(단말에 설정된 것), Requested NSSAI(단말이 요청한 것), Allowed NSSAI(망이 허용한 것), Rejected NSSAI로 나뉜다.

=== 슬라이스 선택 흐름

등록 시 AMF는 단말의 Requested NSSAI와 UDM의 가입 S-NSSAI를 비교하고, 필요하면 NSSF에 질의한다. NSSF는 현재 위치(TA)에서 제공 가능한 슬라이스, 운영 정책, 슬라이스별 쿼터를 고려해 Allowed NSSAI를 결정하며, 현재 AMF가 그 슬라이스를 서빙할 수 없으면 적합한 AMF 집합으로 *재배정(AMF re-allocation)* 을 지시한다. 이후 PDU 세션 요청 시 S-NSSAI가 SMF 선택 조건이 되고, SMF는 슬라이스 전용 UPF를 고른다. 결과적으로 AMF는 여러 슬라이스가 공유하는 경우가 많고, SMF·UPF는 슬라이스별로 분리되는 경우가 많다.

Rel-17 이후에는 *NSACF(Network Slice Admission Control Function)* 가 슬라이스별 최대 단말 수·최대 PDU 세션 수를 제어하고, *NSSAA(Network Slice-Specific Authentication and Authorization)* 로 기업 슬라이스에 기업 자체 AAA 인증을 추가할 수 있게 됐다. Rel-18에서는 슬라이스 가용성이 없을 때 대체 슬라이스로 옮기는 기능, 임시 슬라이스 같은 확장이 들어갔다.

=== 종단 간 슬라이스: 코어만으로는 부족하다

#fig("/figures/p03/ch27-slicing.svg", [종단 간 네트워크 슬라이스. 코어의 SMF·UPF 분리만으로는 격리가 완성되지 않으며, RAN 스케줄링과 전송망 경로·큐까지 함께 매핑되어야 한다], width: 100%)

슬라이싱에 대한 가장 흔한 오해는 "코어에서 S-NSSAI를 나누면 슬라이스가 생긴다"는 것이다. 실제 품질 격리는 세 구간이 모두 맞물려야 완성된다.

- *RAN* — gNB 스케줄러가 슬라이스별로 PRB(무선 자원)를 예약하거나 우선순위를 준다. 무선 자원이 가장 비싸고 부족하므로 슬라이스 SLA의 대부분이 여기서 결정된다.
- *전송망* — IETF는 이를 *IETF Network Slice* 로 정의했다(RFC 9543 프레임워크). 구현은 VRF와 QoS 큐 분리(소프트 격리), SR-TE 정책과 Flex-Algo로 저지연 전용 경로 선택(18장), FlexE 채널화로 물리 대역 분할(하드 격리) 등을 조합한다. 슬라이스 S-NSSAI를 전송망 식별자로 매핑하는 방식으로는 VLAN·DSCP·SRv6 SID·별도 GTP-U 주소 대역 등이 쓰인다.
- *코어* — 슬라이스별 SMF/UPF 인스턴스, 별도 쿠버네티스 네임스페이스나 클러스터, 별도 DN 연결.

슬라이스 수명 주기는 3GPP 관리 체계(TS 28.530/28.531)에서 NSMF(슬라이스 관리)·NSSMF(서브넷 관리)가 다루고, GSMA는 고객 요구를 표준 템플릿으로 적는 *GST/NEST(Generic Slice Template, NG.116)* 를 정의했다. 예를 들어 "지연 10 ms, 가용성 99.999%, 최대 단말 500대, 영역 공장 A" 같은 속성을 NEST로 기술하면 오케스트레이터가 이를 RAN·전송·코어 설정으로 번역한다.

=== 상업적 현실

슬라이싱은 5G의 대표 약속이었지만 상용화는 더뎠다. 이유는 명확하다. 첫째, 대부분 망이 NSA로 시작해 슬라이싱이 가능한 SA 코어가 늦게 깔렸다. 둘째, 단말·칩셋의 URSP(UE Route Selection Policy) 지원이 늦었다. URSP는 "이 앱의 트래픽은 이 슬라이스로"라는 규칙을 단말에 내려주는 기능인데, 운영체제 지원이 2023년 전후에야 본격화됐다. 셋째, 수익 모델이 불분명했다. 2024–2025년 사이 해외에서는 방송 중계용 업링크 슬라이스, 공공안전 슬라이스, 결제 단말용 슬라이스, 그리고 일부 사업자의 게임·화상회의 우선 슬라이스 요금제 등 구체적 상품이 나오기 시작했다.

== NSA와 SA, 그리고 국내 현황

=== 배치 옵션

3GPP는 LTE와 5G를 조합하는 여러 배치 옵션을 정의했다. 실제로 쓰인 것은 둘이다.

#table(
  columns: (auto, 1fr, 1fr),
  [항목], [NSA(Option 3x)], [SA(Option 2)],
  [코어], [EPC(5G 지원 업그레이드, EPC+)], [5GC],
  [제어 앵커], [LTE eNB(시그널링은 LTE)], [5G gNB 단독],
  [사용자 평면], [5G NR은 데이터 가속용 보조 셀(EN-DC)], [5G NR 단독],
  [장점], [기존 LTE 커버리지 활용, 빠른 출시], [지연 단축, 배터리 효율, 슬라이싱·VoNR·URLLC 가능],
  [한계], [LTE 의존, 5G 고유 기능 제한], [초기 커버리지·단말 지원·투자 부담],
)

=== 국내 5G SA

한국은 2019년 4월 세계 최초로 NSA 방식 5G를 상용화했다. SA는 KT가 2021년 7월 상용화했으며, 공개 보도 기준으로 다른 사업자들은 오랫동안 NSA를 주력으로 유지해 왔다. 정부는 품질 평가와 주파수 정책에서 SA 전환을 꾸준히 촉구해 왔고, 2025–2026년 주파수 재할당 논의에서도 SA 도입이 주요 조건으로 거론됐다. 수치와 일정은 계속 바뀌므로 최신 현황은 과학기술정보통신부의 통신서비스 품질평가 보고서와 각 사 발표를 확인해야 한다.

SA 전환이 느린 이유는 기술보다 경제성에 있다. NSA에서도 소비자가 체감하는 다운로드 속도는 충분하고, SA로 가면 5GC 투자, 단말 호환성 검증, VoNR 도입, 그리고 3.5GHz 대역 커버리지만으로 품질을 유지해야 하는 부담이 생긴다. 반대로 슬라이싱·저지연·대규모 IoT 같은 5G 고유 수익원은 SA 없이 불가능하다.

#practice("이음5G 특화망과 기업 전용 코어")[
  과학기술정보통신부는 2021년 통신사가 아닌 기업·기관이 특정 건물이나 부지에 한정해 5G 주파수를 받아 전용망을 구축할 수 있는 *이음5G(5G 특화망)* 제도를 도입했다. 4.7GHz 대역(100MHz)과 28GHz 대역(600MHz)이 공급되었고, 네이버클라우드가 1호 사업자로 신사옥 로봇 서비스용 망을 구축한 이후 제조 공장, 병원, 항만·물류센터, 대학, 공공기관 등으로 지정이 확대되었다(구체적 사업자·건수는 과기정통부 보도자료 참조).

  네트워크 설계 관점에서 이음5G는 "작은 통신사"를 직접 운영하는 일이다. 일반적인 구성은 다음과 같다.
  - *코어 배치* — 현장 서버 한두 대에 경량 5GC(AMF·SMF·UPF·UDM 통합형)를 올리는 온프레미스 방식, 또는 제어 평면은 클라우드에 두고 UPF만 현장에 두는 분리 방식. 후자는 앞서 본 CUPS의 전형적 활용이다.
  - *주소 체계* — 공장 OT 망과 직접 라우팅하려면 UPF의 N6를 기업 VLAN/VRF에 붙이고, UE IP 풀을 기업 IPAM에 등록한다. NAT를 두지 않아야 PLC·AGV와 양방향 통신이 쉽다.
  - *가입자 관리* — 사설 PLMN ID(국내 특화망용 식별자)와 자체 SIM/eSIM을 발급해야 하므로 Ki·OPc 키 관리가 기업 보안팀의 새로운 책임이 된다.
  - *운영 과제* — 공개 사례 발표에서 반복되는 과제는 단말(산업용 모뎀) 수급, 4.7GHz 지원 단말 부족, 이동통신 운영 인력 부재, 그리고 Wi-Fi 대비 비용 정당화다. 그래서 통신 3사와 장비 기업들이 구축·운영을 대행하는 매니지드 형태가 많다.
]

== 오픈소스 5GC 실습: Open5GS

학습과 실험에는 오픈소스 코어가 유용하다. 대표적으로 *Open5GS*(C 언어, EPC와 5GC 모두 지원), *free5GC*(Go), *OAI CN5G*(OpenAirInterface), ONF *SD-Core* 가 있다. 무선 구간은 *UERANSIM*(gNB·UE 시뮬레이터)이나 srsRAN과 SDR 장비로 구성한다. 여기서는 Open5GS의 설정 구조를 살펴본다. 각 NF는 별도 데몬이고 `/etc/open5gs/*.yaml` 로 설정한다(아래는 v2.7 계열 형식).

```yaml
# /etc/open5gs/amf.yaml (발췌)
amf:
  sbi:
    server:
      - address: 127.0.0.5
        port: 7777
    client:
      scp:
        - uri: http://127.0.0.200:7777   # Model C/D 간접 통신
  ngap:
    server:
      - address: 10.10.0.10             # gNB가 붙는 N2 주소(SCTP 38412)
  guami:
    - plmn_id: { mcc: 999, mnc: 70 }   # 테스트용 PLMN
      amf_id: { region: 2, set: 1 }
  tai:
    - plmn_id: { mcc: 999, mnc: 70 }
      tac: 1
  plmn_support:
    - plmn_id: { mcc: 999, mnc: 70 }
      s_nssai:
        - sst: 1                         # eMBB
        - sst: 2
          sd: 000010                     # URLLC 테스트 슬라이스
  security:
    integrity_order: [ NIA2, NIA1, NIA0 ]
    ciphering_order: [ NEA0, NEA1, NEA2 ]
  network_name:
    full: Lab5GC
```

```yaml
# /etc/open5gs/smf.yaml (발췌)
smf:
  sbi:
    server:
      - address: 127.0.0.4
        port: 7777
  pfcp:
    server:
      - address: 127.0.0.4
    client:
      upf:
        - address: 127.0.0.7           # 중앙 UPF
          dnn: internet
        - address: 10.20.0.7           # 엣지 UPF (URLLC 슬라이스 전용)
          dnn: factory
  session:
    - subnet: 10.45.0.0/16
      gateway: 10.45.0.1
      dnn: internet
    - subnet: 10.46.0.0/24
      gateway: 10.46.0.1
      dnn: factory
  dns: [ 8.8.8.8 ]
  mtu: 1400                            # PCO로 단말에 전달(GTP 오버헤드 고려)
```

```yaml
# /etc/open5gs/upf.yaml (발췌)
upf:
  pfcp:
    server:
      - address: 127.0.0.7
  gtpu:
    server:
      - address: 10.10.0.7             # N3: gNB와 GTP-U(UDP 2152)
  session:
    - subnet: 10.45.0.0/16
      gateway: 10.45.0.1
      dev: ogstun                     # N6 쪽 TUN 인터페이스
```

UPF 호스트에서는 TUN 인터페이스 주소와 NAT, 포워딩을 설정해야 인터넷으로 나갈 수 있다.

```bash
ip tuntap add name ogstun mode tun
ip addr add 10.45.0.1/16 dev ogstun && ip link set ogstun up
sysctl -w net.ipv4.ip_forward=1
iptables -t nat -A POSTROUTING -s 10.45.0.0/16 ! -o ogstun -j MASQUERADE
```

가입자는 WebUI(기본 포트 9999) 또는 `open5gs-dbctl` 로 MongoDB에 등록한다. 실습용 키라도 실제 SIM에 쓰는 키를 재사용하지 말아야 한다.

```bash
open5gs-dbctl add 999700000000001 465B5CE8B199B49FAA5F0A2EE238A6BC \
    E8ED289DEBA952E4283B54E88E6183CA
# IMSI, K(Ki), OPc 순서. 슬라이스 지정 추가:
open5gs-dbctl add_ue_with_slice 999700000000002 <K> <OPc> internet 1 111111
```

동작 확인은 와이어샤크로 한다. 루프백에서 `http2`(SBI, 포트 7777), `pfcp`, `ngap`, `gtp` 필터를 걸면 등록부터 세션 수립까지의 전 과정을 볼 수 있다. SBI가 평문 HTTP/2(h2c)로 설정된 실습 환경에서는 JSON 본문까지 그대로 보이는데, 이는 곧 *운영 환경에서 TLS를 끄면 가입자 정보가 내부망에 평문으로 흐른다* 는 뜻이기도 하다.

#note("UERANSIM으로 종단 간 테스트")[
  UERANSIM의 `nr-gnb` 는 AMF의 NGAP 주소로 SCTP 연결을 맺고, `nr-ue` 는 위에서 등록한 IMSI·K·OPc로 인증한다. 성공하면 UE 쪽에 `uesimtun0` 인터페이스가 생기고 10.45.0.x 주소가 붙는다. `ping -I uesimtun0 8.8.8.8` 이 성공하면 N1·N2·N3·N4·N6 전 구간이 동작하는 것이다. 슬라이스를 바꿔 가며 SMF가 다른 UPF를 고르는지 확인해 보면 슬라이싱의 코어 측 동작을 체감할 수 있다.
]

== 로밍, 연동, 음성

=== 4G–5G 연동(N26)과 결합 노드

SA 망이 전국을 덮기 전까지 단말은 5G와 LTE를 오가야 한다. 3GPP는 이를 위해 *결합 노드* 를 정의했다. SMF+PGW-C, UPF+PGW-U, UDM+HSS, PCF+PCRF를 한 기능으로 묶어 단말이 어느 접속망에 있든 같은 IP 앵커와 세션을 유지하게 한다. AMF와 MME 사이의 *N26* 인터페이스가 있으면 이동 시 컨텍스트를 직접 넘겨 끊김 없는 핸드오버가 가능하고, N26이 없으면 단말이 재등록하는 방식이라 짧은 중단이 생긴다. 실무에서는 N26 구현의 복잡도 때문에 초기에는 생략했다가 VoNR 도입과 함께 추가하는 경우가 많다.

=== 로밍: SEPP와 N32

5G 로밍에서 방문 망(VPLMN)과 홈 망(HPLMN)의 NF는 사업자 경계를 넘어 SBI로 통신한다. 이 경계를 지키는 것이 *SEPP* 다. 두 사업자의 SEPP는 N32 인터페이스로 연결되며, *N32-c* 로 보안 능력을 협상하고 *N32-f* 로 실제 메시지를 전달한다. 보호 방식은 TLS 종단 간 보호와, 중간의 IPX 사업자가 일부 헤더만 볼 수 있게 하면서 민감 필드는 JWE로 암호화하는 *PRINS* 가 있다. 이는 SS7·Diameter 로밍 망에서 위치 추적·SMS 가로채기 공격이 끊이지 않았던 역사에 대한 대응이다. 사용자 평면 로밍은 방문 망에서 바로 내보내는 *LBO(Local Breakout)* 와 홈 망까지 터널로 되돌아가는 *HR(Home Routed)* 이 있으며, 국내 사업자의 해외 로밍 데이터는 대개 HR 방식이라 해외에서도 국내 IP로 보이는 경우가 많다.

=== 음성: IMS, VoLTE, VoNR

이동통신 음성은 4G부터 IMS(IP Multimedia Subsystem) 위의 SIP 서비스다. 단말은 `ims` DNN으로 별도 PDU 세션을 만들고, P-CSCF·S-CSCF를 거쳐 SIP 등록을 한다. 통화가 시작되면 IMS의 P-CSCF가 PCF에 Rx/N5로 미디어 정보를 알리고, PCF는 SMF에 5QI 1 GBR 플로를 추가하도록 지시한다. 5G SA에서 IMS 음성을 NR로 바로 하는 것이 VoNR이며, 아직 VoNR이 준비되지 않은 망은 통화 시 LTE로 내려가는 *EPS Fallback* 을 쓴다. EPS Fallback은 통화 연결 시간이 수백 밀리초 늘어나므로 SA 전환의 품질 지표로 자주 언급된다.

#table(
  columns: (auto, 1fr, auto),
  [항목], [식별자·주소], [비고],
  [SUPI], [영구 식별자(IMSI 형식 `imsi-<MCC><MNC><MSIN>`)], [평문으로 무선에 보내지 않음],
  [SUCI], [홈 망 공개키로 암호화된 SUPI], [보호 방식 Profile A/B(ECIES)],
  [5G-GUTI], [AMF가 할당하는 임시 식별자], [주기적 재할당 권장],
  [GPSI], [외부 식별자(MSISDN 등)], [NEF·AF 연동용],
  [PEI], [단말 장비 식별자(IMEI)], [도난 단말 차단(EIR)],
)

== 클라우드 네이티브 5GC 운영

=== 쿠버네티스 위의 NF

상용 5GC는 대부분 CNF(Cloud-native Network Function) 형태로 공급된다. NF 하나가 수십 개의 마이크로서비스 파드로 쪼개지고, 상태는 Redis·etcd 같은 외부 저장소로 분리되어 파드가 죽어도 세션이 유지되도록 설계된다(stateless NF + state store). 그러나 데이터센터 애플리케이션과 다른 요구가 있다.

- *다중 네트워크* — SBI는 쿠버네티스 기본 CNI로 충분하지만, N2(SCTP)·N3·N4·N6는 별도 네트워크가 필요하다. Multus로 파드에 보조 인터페이스를 붙이고 SR-IOV·macvlan으로 성능을 확보한다.
- *SCTP와 로드 밸런싱* — 일반 쿠버네티스 Service와 L4 로드 밸런서는 SCTP 멀티호밍을 잘 지원하지 않아, AMF 앞단에 전용 SCTP 프록시를 둔다.
- *UPF의 데이터 평면* — CPU 고정(pinning), HugePage, NUMA 정렬, DPDK가 필요하고 노드 단위 성능 튜닝이 필수다.
- *업그레이드* — 시그널링 폭주(signaling storm)를 피하려고 카나리 배포와 점진적 트래픽 이전을 쓰며, 3GPP 표준의 NF 집합(NF Set)·백업 인스턴스 개념으로 무중단 교체를 지원한다.

=== 용량과 장애 설계

코어망 장애는 전국 단위 통신 장애로 직결된다. 국내외의 대형 장애 사례는 대개 소프트웨어 업데이트 후 특정 NF의 오동작이 전국 시그널링 재시도를 유발하는 패턴이었다. 설계 원칙은 다음과 같다.

- *지역 이중화(geo-redundancy)* — 최소 두 개 이상 지역 데이터센터에 액티브-액티브로 분산하고, UDM/UDR 데이터는 지역 간 복제한다.
- *과부하 제어* — SBI의 `503`·`Retry-After`, 3GPP 과부하 제어 정보(OCI)와 부하 정보(LCI) 헤더로 소비자가 호출을 줄이게 한다. 재시도에는 지수 백오프와 지터를 넣는다.
- *셀 기반 분할* — 가입자 범위(SUPI 범위)별로 NF 집합을 나눠 장애 반경(blast radius)을 제한한다.
- *관측* — 등록 성공률, PDU 세션 수립 성공률, SBI 응답 코드 분포, PFCP 응답 지연, UPF 처리량·드롭이 핵심 KPI다. 28장에서 다룰 스트리밍 텔레메트리와 OpenTelemetry가 코어망 관측에도 그대로 쓰인다. NWDAF는 이 데이터를 3GPP 표준 방식으로 분석해 NF에 되먹이는 기능이다.

== 5G-Advanced와 6G

=== 5G-Advanced: Rel-18, 19, 20

3GPP는 Rel-18부터를 *5G-Advanced* 로 부른다. Rel-18은 2024년 상반기에, Rel-19는 2025년 말 동결 일정을 거쳐 2026년 초 동결 완료가 공개 보도되었다. Rel-20은 5G-Advanced의 세 번째 릴리스이자 6G 스터디를 함께 담은 릴리스다. 코어망과 관련된 주요 주제는 다음과 같다.

#table(
  columns: (auto, 1fr),
  [릴리스], [코어·시스템 측면 주요 주제],
  [Rel-18], [NWDAF·AI/ML 확장, 네트워크 슬라이싱 2단계(대체 슬라이스, 임시 슬라이스), 에지 컴퓨팅 2단계, XR 미디어 QoS(PDU 세트), 위성 접속(NTN) 지원 확대, RedCap 단말],
  [Rel-19], [AI/ML 기반 망 관리 고도화, 에너지 효율(에너지 소비 정보 노출), 위성 통합 심화, 앰비언트 IoT 스터디, 분산 MIMO 등 무선 진화],
  [Rel-20], [5G-Advanced 마무리 항목과 6G 스터디(요구 사항, 아키텍처, 무선 인터페이스). 6G 스터디 결과는 기술 보고서(TR) 형태],
  [Rel-21], [첫 6G 규범 규격(normative). 공개된 계획상 ASN.1·OpenAPI 동결은 2029년 이후],
)

=== 6G 코어의 쟁점

6G 아키텍처 논의는 아직 진행 중이지만 몇 가지 방향이 공개 자료에서 반복된다. AI를 망 기능의 일급 구성 요소로 넣는 *AI-native* 설계, 지상·위성을 통합한 단일 코어, 통신과 센싱의 통합(ISAC)으로 생기는 새로운 데이터 노출, 그리고 SBA 자체의 단순화(NF 수 감소, 시그널링 축소)다. 또한 양자 내성 암호(PQC) 전환이 SBI TLS, SUCI 암호화, 가입자 인증 체계 모두에 영향을 준다는 점이 보안 측면의 큰 주제다.

네트워크 엔지니어에게 주는 시사점은 분명하다. 코어망은 이미 클라우드 애플리케이션이며, 앞으로는 더욱 데이터 분석과 자동화 중심이 된다. IP 라우팅·전송망 지식에 HTTP/2·gRPC·쿠버네티스·관측성 역량을 더한 사람이 코어망을 운영하게 된다.

#security("2025년 SKT 유심 정보 유출 사고와 코어망 보안의 교훈")[
  2025년 4월 SK텔레콤은 해킹으로 가입자 유심(USIM) 관련 정보가 유출된 사실을 신고했다. 민관합동조사단의 공개 발표와 언론 보도에 따르면 공격자는 2021년경부터 내부망에 침투해 BPFDoor 계열 백도어 등 다수의 악성코드를 리눅스 서버들에 설치했고, 가입자 인증 정보를 다루는 HSS 관련 서버도 감염되었다. 개인정보보호위원회는 2025년 8월 조사 결과를 발표하며 LTE·5G 가입자(알뜰폰 포함) 약 2,324만 명의 전화번호, IMSI, 유심 인증키(Ki, OPc) 등이 유출된 것으로 보고, 역대 최대 규모인 약 1,348억 원의 과징금을 부과했다. 위원회는 인증키가 암호화되지 않은 채 저장되었고, 관리망 서버에 계정 정보가 평문으로 남아 있었다는 점 등을 지적했다.

  기술적으로 이 사고가 심각한 이유는 Ki가 SIM과 홈 망만 공유하는 *모든 인증의 근원 비밀* 이라는 데 있다. IMSI와 Ki·OPc를 함께 가진 공격자는 이론상 SIM 복제를 시도할 수 있다. 실제 피해 차단을 위해 SKT는 유심 무상 교체, 유심 보호 서비스(비정상 단말 인증 차단), 유심 재설정(가입자 키 재생성) 같은 조치를 시행했다. 코어망 보안 관점의 교훈은 다음과 같다.

  - *인증키는 HSM에 두고 꺼내지 않는다* — Ki·OPc는 하드웨어 보안 모듈 안에서만 인증 벡터 계산에 쓰이고, DB에는 HSM 키로 암호화된 형태로만 저장해야 한다. 5G UDM의 ARPF·SIDF도 같은 원칙이다.
  - *관리망 분리와 자격 증명 위생* — 공격자는 대개 IT·관리망에서 출발해 코어로 이동한다. 점프 호스트, 다중 인증, 비밀 관리 시스템(평문 계정 파일 금지), 서버 간 최소 권한 통신을 강제한다.
  - *리눅스 서버의 은밀한 백도어 탐지* — BPFDoor는 BPF 필터로 특정 매직 패킷만 받아 포트를 열지 않고 대기하는 백도어다. 원시 소켓 사용 프로세스 점검, eBPF 프로그램 목록 감사, 무결성 모니터링, EDR이 필요하다. 28장의 플로 기반 관측으로 비정상 패킷도 찾아야 한다.
  - *SBI 제로 트러스트* — mTLS와 OAuth2 토큰을 실제로 켜고, NF별로 호출 가능한 API를 제한한다. 내부망이라는 이유로 평문 HTTP/2를 허용하면 한 대의 침해가 가입자 DB 전체로 이어진다.
  - *로밍 경계 보호* — 사업자 간 연동은 SEPP와 N32 보호, 레거시 SS7·Diameter 구간은 시그널링 방화벽으로 필터링한다.
  - *탐지와 신고의 속도* — 침투에서 인지까지 수년이 걸렸다는 점이 가장 뼈아프다. 장기 로그 보존, 이상 행위 분석, 침해 사고 대응 훈련, 그리고 규정 시한 내 이용자 통지 체계가 필요하다.
]

== 호 흐름을 메시지 단위로 읽기

앞의 등록·PDU 세션 절차를 실제 메시지와 인터페이스로 펼쳐 보면 각 NF의 책임 경계가 선명해진다. 아래 그림은 3GPP TS 23.502의 절차 4.2.2.2(등록)와 4.3.2.2(PDU 세션 수립)를 실습 환경에서 관찰되는 수준으로 줄인 것이다.

#fig("/figures/p03/ch27-callflow.svg", [등록(①\~⑥)과 PDU 세션 수립(⑦\~⑬) 호 흐름. 파란색은 NAS·인증, 녹색은 세션 제어, 빨간색은 사용자 평면이다], width: 98%)

=== 등록 절차의 세부

+ *① Registration Request*: 단말은 RRC 연결을 맺은 뒤 NAS 메시지를 보낸다. gNB는 이를 NGAP `InitialUEMessage` 에 담아 AMF로 전달하며, 이때 gNB가 붙인 `RAN UE NGAP ID` 와 AMF가 붙일 `AMF UE NGAP ID` 쌍이 이후 이 단말의 N2 컨텍스트를 식별한다. 등록 유형은 초기 등록, 이동성 갱신, 주기적 갱신, 긴급 등록으로 나뉜다.
+ *② 인증 요청*: AMF는 `Nausf_UEAuthentication_Authenticate` 를 호출하고, AUSF는 `Nudm_UEAuthentication_Get` 으로 UDM에 인증 벡터를 요청한다. UDM의 SIDF가 SUCI를 SUPI로 풀고, 5G-AKA의 경우 RAND·AUTN·XRES\*·KAUSF가 생성된다. AUSF는 XRES\* 대신 그 해시인 HXRES\* 만 AMF에 주므로 방문 망이 최종 판정을 할 수 없다.
+ *③ 인증*: 단말 USIM이 AUTN으로 망을 검증하고 RES\* 를 계산해 응답한다. 시퀀스 번호가 어긋나면 `Authentication Failure (Synch failure)` 와 AUTS로 재동기화한다. 실습에서 가장 흔한 실패는 K·OPc 오입력으로 인한 `MAC failure` 다.
+ *④ NAS 보안 모드*: AMF가 선택한 NEA/NIA 알고리즘으로 NAS 메시지 암호화·무결성이 켜진다. 이후 NAS는 와이어샤크에서 키 없이 보이지 않는다(실습용 NEA0은 예외).
+ *⑤ UDM 등록과 가입 데이터*: `Nudm_UECM_Registration` 으로 서빙 AMF를 등록하고, `Nudm_SDM_Get` 으로 접근·이동성 가입 데이터(허용 S-NSSAI, AMBR 등)를 받는다. 필요한 경우 PCF와 AM 정책 연관(`Npcf_AMPolicyControl`)을 맺는다.
+ *⑥ Registration Accept*: 5G-GUTI, 허용 NSSAI, TAI 목록, 주기적 등록 타이머(T3512)를 내려준다. 단말이 `Registration Complete` 로 GUTI 수신을 확인하면 절차가 끝난다.

=== PDU 세션 수립의 세부

+ *⑦ 세션 요청*: 단말은 PDU 세션 ID(1\~15), DNN, S-NSSAI, 세션 유형(IPv4, IPv6, IPv4v6, Ethernet, Unstructured), SSC 모드를 지정한다. 이 NAS-SM 메시지는 NAS-MM `UL NAS Transport` 에 싸여 AMF로 가고, AMF는 내용을 해석하지 않고 SMF에 넘긴다.
+ *⑧ SM 컨텍스트 생성*: AMF는 NRF에서 DNN·S-NSSAI를 지원하는 SMF를 찾고 `Nsmf_PDUSession_CreateSMContext` 를 호출한다. SMF는 UDM에서 세션 가입 데이터(`Nudm_SDM_Get`, 허용 5QI·세션 AMBR)를 받고 PCF와 SM 정책 연관(`Npcf_SMPolicyControl_Create`)을 맺어 PCC 규칙을 받는다.
+ *⑨ UPF 설치*: SMF는 UPF를 선택하고(DNN, 슬라이스, 위치, 부하 기준) PFCP `Session Establishment Request` 로 상향·하향 PDR, FAR, QER, URR을 설치한다. 이때 UPF가 할당한 N3 상향 F-TEID가 응답으로 돌아온다.
+ *⑩\~⑫ 무선 자원 설정*: SMF가 `Namf_Communication_N1N2MessageTransfer` 로 N2 정보(UPF 주소·TEID, QoS 플로 프로파일)와 N1 정보(`PDU Session Establishment Accept`: UE IP, QoS 규칙, 세션 AMBR)를 AMF에 넘기면, AMF가 NGAP `PDU Session Resource Setup Request` 로 gNB에 전달한다. gNB는 DRB를 설정하고 자신의 하향 TEID를 응답한다.
+ *⑬ 터널 완성*: AMF가 `Nsmf_PDUSession_UpdateSMContext` 로 gNB TEID를 SMF에 전달하면, SMF가 PFCP `Session Modification` 으로 하향 FAR의 목적지를 갱신한다. 이 순간부터 N3 양방향 GTP-U 터널이 동작한다.

=== 유휴 모드와 페이징, 서비스 요청

단말이 일정 시간 데이터를 보내지 않으면 gNB는 RRC를 해제하고 AMF는 단말을 *CM-IDLE* 로 둔다. 이때 SMF는 PFCP로 UPF의 하향 FAR을 *버퍼링* 으로 바꾸거나(UPF 버퍼) 패킷 도착 시 SMF에 알리도록(`Downlink Data Report`) 설정한다. 하향 패킷이 도착하면 SMF가 `N1N2MessageTransfer` 로 AMF에 알리고, AMF는 등록 영역의 gNB들에 *페이징* 을 보낸다. 단말이 `Service Request` 로 응답하면 사용자 평면이 재활성화된다. 대규모 IoT 망에서 페이징 영역과 T3512 같은 타이머 조정이 AMF 부하와 단말 배터리 사이의 핵심 트레이드오프다.

=== 핸드오버: Xn과 N2

gNB 간 *Xn 핸드오버* 는 두 gNB가 직접 컨텍스트를 넘기고 데이터를 포워딩한 뒤, 목표 gNB가 AMF에 `Path Switch Request` 를 보내 하향 경로를 바꾼다. SMF는 PFCP로 UPF의 하향 FAR을 새 gNB TEID로 교체하고, UPF는 기존 경로에 *End Marker* 패킷을 보내 순서 역전을 막는다. Xn 인터페이스가 없거나 AMF가 바뀌는 경우는 AMF가 중재하는 *N2 핸드오버* 로 처리되며, UPF 재배치가 필요하면 중간 UPF(I-UPF)가 끼어든다. MEC 환경에서 단말이 이동할 때 세션 연속성은 SSC 모드로 결정된다. SSC 1은 앵커 UPF를 유지하고, SSC 2는 끊고 다시 만들며, SSC 3은 새 세션을 먼저 만든 뒤 옛 세션을 끊는다(make-before-break).

=== Open5GS 로그로 절차 확인하기

Open5GS는 NF별 로그를 `/var/log/open5gs/*.log` 에 남긴다. UERANSIM UE를 붙인 뒤 다음처럼 보면 위 절차가 그대로 보인다.

```bash
tail -f /var/log/open5gs/amf.log /var/log/open5gs/smf.log
# amf.log
# [amf] INFO: InitialUEMessage
# [amf] INFO: [Added] Number of gNB-UEs is now 1
# [gmm] INFO: Registration request
# [gmm] INFO: [suci-0-999-70-0000-0-0-0000000001] SUCI
# [gmm] INFO: [imsi-999700000000001] Registration complete
# smf.log
# [smf] INFO: [Added] Number of SMF-UEs is now 1
# [smf] INFO: UE SUPI[imsi-999700000000001] DNN[internet] IPv4[10.45.0.2]
# [gtp] INFO: gtp_connect() [10.10.0.7]:2152
```

와이어샤크에서는 `ngap || pfcp || http2 || gtp` 필터로 시간순 흐름을 보고, 메뉴의 *Telephony → VoIP/Flow Graph* 대신 *Statistics → Flow Graph* 를 쓰면 위 그림과 비슷한 시퀀스 다이어그램을 얻는다. PFCP `Session Establishment Request` 를 열어 PDR의 `Source Interface`(Access/Core), `F-TEID`, `UE IP Address`, FAR의 `Apply Action`(FORW/BUFF/DROP) 필드를 확인해 보면 사용자 평면이 "규칙 테이블" 이라는 점이 실감 난다.

#note("Open5GS 설정 형식의 변화")[
  Open5GS는 v2.7.0(2024년 3월)에서 YAML 설정 구조를 크게 바꿨다. 이전 버전은 `amf: sbi: - addr:` 처럼 목록에 `addr` 키를 썼고, v2.7부터는 `sbi: server: - address:` 와 `client:` 를 나누고 SMF·UPF의 주소 풀을 `session:` 으로 표기한다. 인터넷의 튜토리얼 상당수가 구버전 형식이므로, 설치한 버전의 `/etc/open5gs/*.yaml` 기본 파일을 기준으로 수정하는 것이 안전하다.
]

== 요약

- 코어망은 가입자 인증, 이동성, 세션, 정책·과금, 사용자 트래픽 전달을 담당한다. EPC는 MME·S-GW·P-GW·HSS·PCRF와 GTP·Diameter로 구성되었고, 점대점 인터페이스·집중형 사용자 평면·단일 목적 구조의 한계가 있었다.
- 5GC는 NF들이 HTTP/2·JSON 기반 SBI로 서비스를 주고받는 SBA다. NRF가 등록·탐색·토큰 발급을, SCP가 간접 통신을 맡고, mTLS와 OAuth2가 보안의 두 축이다.
- SMF는 PFCP로 UPF에 PDR·FAR·QER·URR을 설치하며, 이는 SDN의 컨트롤러–스위치 관계와 같다. UPF 분산과 UL CL로 MEC·로컬 브레이크아웃을 구현한다.
- 등록은 SUCI·5G-AKA로 가입자 신원을 보호하고, PDU 세션은 DNN·S-NSSAI 기반으로 SMF·UPF를 선택한다. QoS는 QFI·5QI로 구분되며 전송망 DSCP 매핑이 필수다.
- 네트워크 슬라이스는 SST·SD로 된 S-NSSAI로 식별되며, NSSF가 허용 슬라이스를 결정한다. 실제 격리는 RAN·전송망·코어가 함께 맞물려야 완성된다.
- 국내는 NSA 위주로 출발해 SA 전환이 진행 중이며, 이음5G 특화망은 기업이 소형 코어를 직접 운영하는 모델이다. 5G-Advanced(Rel-18–20)는 AI·에너지·위성을, 6G(Rel-21)는 AI-native·통합 코어를 지향한다.
- 2025년 유심 정보 유출 사고는 인증키 보호, 관리망 분리, 백도어 탐지, SBI 제로 트러스트의 중요성을 보여 준다.

#exercises(
  [LTE EPC의 MME, S-GW, P-GW, HSS, PCRF가 5GC의 어떤 NF로 대응되는지 표로 정리하고, 1:1로 대응되지 않는 기능을 설명하라.],
  [백홀 MTU가 1500바이트이고 GTP-U 바깥 헤더가 IPv6일 때 단말의 최대 IP MTU를 계산하라. GTP-U 확장 헤더(QFI 포함 PDU 세션 컨테이너)가 붙는 경우도 고려하라.],
  [SBI가 HTTP/2를 채택한 장점과 TCP 기반이라 생기는 운영상 위험을 각각 두 가지씩 서술하라.],
  [SCP를 사용하는 간접 통신(Model D)과 NRF 탐색 기반 직접 통신(Model B)을 장애 반경, 지연, 운영 복잡도 측면에서 비교하라.],
  [하향 패킷 하나가 UPF에 도착해 gNB로 전달되기까지 매치되는 PDR과 실행되는 FAR·QER·URR을 순서대로 기술하라.],
  [S-NSSAI {SST=2, SD=0x000010}의 의미를 설명하고, 이 슬라이스의 지연 SLA를 보장하기 위해 RAN·전송망·코어에서 각각 해야 할 설정을 제시하라.],
  [이음5G 특화망을 공장에 구축할 때 코어를 온프레미스로 둘지 클라우드에 둘지 결정하는 기준을 지연, 보안, 운영 인력 측면에서 논하라.],
  [Open5GS에서 `factory` DNN 트래픽만 엣지 UPF로 보내도록 설정하는 방법을 설명하고, 이를 와이어샤크로 검증하는 절차를 작성하라.],
  [가입자 인증키(Ki) 유출이 왜 비밀번호 유출보다 대응이 어려운지 설명하고, HSM 기반 저장과 유심 재설정이 각각 어떤 위협을 줄이는지 논하라.],
  [5G 코어에 양자 내성 암호(PQC)를 도입할 때 영향을 받는 프로토콜과 식별자 보호 메커니즘을 나열하라.],
)
