#import "/style/theme.typ": *

= Google의 네트워크: B4, Jupiter, Andromeda

#intro[
  - 소프트웨어 정의 WAN B4가 링크 이용률을 100% 가까이 끌어올린 방법과, 5년 뒤 계층화로 다시 설계한 이유
  - Clos 패브릭 Jupiter의 다섯 세대와, 2022년 광회선 스위치(OCS)로 스파인을 걷어낸 Jupiter Evolving
  - 호스트 가상화 스택 Andromeda, 피어링 에지 Espresso, 소프트웨어 로드밸런서 Maglev
  - 호스트 네트워킹 Snap, 지연 기반 혼잡 제어 Swift, 전송 암호화 PSP
  - 공개 논문에서 일반 기업이 가져갈 수 있는 설계 원칙
]

Google은 자사 네트워크를 논문으로 공개해 온 드문 하이퍼스케일러다. 2013년 B4부터 2022년 Jupiter Evolving까지 SIGCOMM·NSDI·SOSP에 실린 논문들은 사실상 "데이터센터·WAN 설계 교과서"가 됐다. 이 장은 그 논문들을 시간 순서가 아니라 *망의 층위* 순서로 읽는다. 바깥쪽 인터넷 에지(Espresso)에서 시작해 데이터센터 간 WAN(B4), 데이터센터 내부 패브릭(Jupiter), 호스트 안의 가상 네트워크(Andromeda, Snap)까지 들어간다. 각 층위에서 반복되는 주제는 세 가지다. *상용 칩(merchant silicon)과 자체 소프트웨어*, *중앙 집중 제어와 분산 데이터 평면의 분리*, 그리고 *점진적으로 진화시킬 수 있는 구조* 다.

#table(
  columns: (auto, auto, 1fr, auto),
  [시스템], [층위], [핵심 아이디어], [발표],
  [B4], [DC 간 WAN], [OpenFlow 기반 중앙 TE, 우선순위별 대역 공유], [SIGCOMM 2013],
  [B4 and After], [DC 간 WAN], [슈퍼노드 계층화, TE 분할, 비대칭 처리], [SIGCOMM 2018],
  [Jupiter Rising], [DC 패브릭], [Clos + 상용칩 + 중앙 제어, 10년 5세대], [SIGCOMM 2015],
  [Jupiter Evolving], [DC 패브릭], [OCS로 스파인 제거, 직접 연결 토폴로지], [SIGCOMM 2022],
  [Andromeda], [호스트 SDN], [Fast path·Hoverboard·Coprocessor], [NSDI 2018],
  [Espresso], [피어링 에지], [BGP를 소프트웨어로, 호스트 기반 출구 선택], [SIGCOMM 2017],
  [Maglev], [L4 LB], [일관 해싱 기반 소프트웨어 LB], [NSDI 2016],
  [Snap / Swift], [호스트 전송], [마이크로커널 네트워킹, 지연 기반 CC], [SOSP 2019 / SIGCOMM 2020],
)

== 두 개의 백본: B2와 B4

Google의 WAN은 두 개로 나뉜다. *B2* 는 사용자 트래픽, 즉 검색·YouTube·Gmail 응답이 인터넷으로 나가는 공개 백본이다. 전통적인 대형 라우터와 MPLS RSVP-TE로 운영되며, 신뢰성이 최우선이다. *B4* 는 데이터센터 사이의 내부 트래픽을 나른다. 인덱스 복제, 스토리지 동기화, 대규모 배치 작업처럼 양은 엄청나지만 상당 부분이 지연에 관대한 트래픽이다. B4 논문은 바로 이 성질, 즉 "누가 얼마나 보낼지 우리가 통제할 수 있다"는 점에서 출발한다.

전통적인 WAN은 링크 이용률을 30\~40% 수준에 머물게 한다. 장애 시 우회 경로를 위해 여유를 남기고, 개별 라우터가 분산 프로토콜로 경로를 정하므로 전역 최적을 알 수 없기 때문이다. 장거리 광 링크는 비싸다. B4 팀은 이를 "평균 이용률이 낮은 대신 모든 트래픽을 동등하게 보호하는" 구조라고 보았다. 대신 트래픽을 우선순위로 나누고, 저우선순위 트래픽이 남는 대역을 채우게 하면 링크를 거의 100% 가깝게 쓸 수 있다. 논문은 많은 링크가 장기간 평균 70%, 일부는 100% 가까운 이용률로 운영됐다고 보고한다.

=== B4의 구조

#fig("/figures/p04/ch30-b4.svg", [B4의 3계층 제어 구조. 중앙 TE가 경로를 계산하고 사이트 제어기가 OpenFlow로 스위치에 내린다], width: 92%)

B4는 세 층으로 이루어진다. 맨 아래 *스위치 하드웨어* 는 상용 칩 여러 개를 엮어 만든 자체 제작 스위치다. 당시 상용 칩은 버퍼와 라우팅 테이블이 작았지만, B4는 경계에서 트래픽을 통제하므로 깊은 버퍼가 필요 없다는 판단이었다. 가운데 *사이트 제어기* 는 각 데이터센터에 있는 OpenFlow 컨트롤러(OFC)로, Paxos로 마스터를 뽑아 이중화한다. 여기에서 오픈소스 Quagga가 BGP·IS-IS를 그대로 실행해 기존 라우팅과의 호환을 유지했다. 맨 위 *중앙 TE 서버* 는 전 세계 사이트 간 수요를 모아 경로를 계산한다.

중앙 TE는 응용을 *플로 그룹(Flow Group)* 으로 묶고 각 그룹에 대역폭 함수(bandwidth function)를 부여한다. 대역폭 함수는 "공정 몫(fair share)"이라는 추상 단위를 받아 그 그룹이 받을 대역을 돌려주는 함수다. TE는 모든 그룹의 공정 몫을 함께 올려 가며 링크가 포화될 때까지 대역을 배분하는 *max-min 공정* 근사 알고리즘을 쓴다. 결과는 사이트 쌍별 *터널 그룹* 과, 각 터널에 해시 비중을 나누는 규칙으로 변환돼 스위치에 설치된다.

간단한 예로 동작을 확인해 보자. 용량 10 Gbps 링크 하나를 두 플로 그룹이 공유한다. 그룹 A(서비스 복제)의 대역폭 함수는 공정 몫 $s$에 대해 $min(10 s, 4)$ Gbps, 즉 기울기가 크지만 4 Gbps에서 포화한다. 그룹 B(배치 복사)는 $5 s$ Gbps로 상한이 없다. TE는 $s$를 0부터 올린다. $s = 0.4$에서 A는 4 Gbps로 포화하고 B는 2 Gbps를 받는다. A가 멈춘 뒤에도 $s$는 계속 올라 $s = 1.2$에서 B가 6 Gbps가 되면 링크 합계 10 Gbps로 포화한다. 결과는 A 4 Gbps, B 6 Gbps다. 기울기는 *우선순위* (같은 공정 몫에서 누가 더 받는가)를, 포화점은 *수요* 를 표현한다. 운영자는 대역폭 함수만 바꿔 서비스 간 우선순위를 조정할 수 있고, 링크가 하나 끊기면 TE가 같은 절차를 남은 용량으로 다시 돌려 저우선순위 그룹부터 줄인다.

#table(
  columns: (auto, auto, auto, auto),
  [공정 몫 $s$], [그룹 A], [그룹 B], [링크 합계],
  [0.2], [2 Gbps], [1 Gbps], [3 Gbps],
  [0.4], [4 Gbps(포화)], [2 Gbps], [6 Gbps],
  [0.8], [4 Gbps], [4 Gbps], [8 Gbps],
  [1.2], [4 Gbps], [6 Gbps], [10 Gbps(링크 포화)],
)

실제 B4에서는 링크가 수백 개, 플로 그룹이 수천 개이므로 "어느 링크가 먼저 포화하는가"를 순서대로 찾으며 그 링크를 지나는 그룹을 고정해 나간다. 또 각 사이트 쌍에 여러 터널(경로)을 두고, 첫 경로가 포화하면 다음 경로로 넘치게 하는 방식으로 다중 경로를 다룬다. 논문은 이 근사가 최적 LP 해와 비교해 충분히 가깝고 수 초 안에 계산된다고 보고한다.

중요한 안전장치는 *TE를 꺼도 망이 산다* 는 점이다. TE 경로는 기본 최단 경로 라우팅 위에 덧씌워진다. TE 서버가 죽거나 이상한 결과를 내면 운영자는 TE를 끄고 BGP/IS-IS 최단 경로로 돌아간다. 이 "폴백 가능한 SDN" 설계는 이후 거의 모든 하이퍼스케일 SDN에서 반복된다.

=== B4 and After: 5년 동안 무엇이 깨졌나

2018년 논문은 B4 트래픽이 5년간 약 100배 증가했고, 사이트 수와 서비스 다양성도 크게 늘었다고 밝힌다. 동시에 B4는 "배치용 망"에서 고가용성 서비스까지 싣는 망이 되면서 가용성 목표가 높아졌다. 논문이 지목한 문제는 세 가지다.

첫째, *규모*. 사이트당 스위치 칩을 키우는 대신 Google은 여러 *슈퍼블록* 을 묶은 *슈퍼노드(supernode)* 구조를 도입했다. 사이트 하나가 사실상 작은 Clos가 되었고, 이는 사이트 내부와 사이트 간을 분리한 *2계층 TE* 를 요구했다. 사이트 간에는 슈퍼노드 단위 경로를, 사이트 안에서는 슈퍼블록 사이 분배를 따로 계산한다.

둘째, *비대칭*. 슈퍼블록 일부 링크가 고장 나면 같은 사이트 안에서도 슈퍼블록마다 바깥으로 나갈 수 있는 용량이 달라진다. 단순 ECMP는 이를 모른 채 똑같이 나눠 일부 경로를 넘치게 만든다. B4 and After는 *사이드링크(sidelink)* 를 통해 슈퍼블록 사이 우회 용량까지 고려하는 가중치 배분을 도입했다.

셋째, *테이블 크기와 가용성*. 터널 수가 늘자 스위치의 매칭 테이블이 부족해졌다. 이를 위해 터널 분할 규칙을 계층적으로 압축하고, TE 계산 단위를 쪼개 한 지역의 결함이 전역으로 번지지 않게 했다. 논문은 이 개선으로 B4의 가용성을 4-nine(99.99%) 이상으로 끌어올렸다고 보고한다.

#note("중앙 집중의 진짜 비용")[
  B4 경험에서 얻을 교훈은 "SDN이 좋다"가 아니라 *중앙 제어기가 실패 영역을 넓힌다* 는 점이다. B4 and After의 대부분은 제어 평면을 잘라 실패 반경(blast radius)을 줄이는 작업이다. 국내 기업이 SD-WAN 컨트롤러를 도입할 때도 "컨트롤러가 죽으면 데이터 평면은 마지막 상태로 계속 동작하는가"를 반드시 시험해야 한다.
]

== Jupiter: 데이터센터 패브릭의 10년

=== Firehose에서 Jupiter까지

2015년 Jupiter Rising 논문은 2004년부터 2012년까지 다섯 세대의 자체 데이터센터 패브릭을 정리했다. 출발점은 단순했다. 상용 라우터를 계층형으로 쌓는 기존 구조로는 클러스터 대역폭 수요를 감당할 수 없었다. 서버 수만 대가 서로 무작위로 대화하는 MapReduce·GFS 트래픽은 "북-남"보다 "동-서"가 압도적이었다.

#table(
  columns: (auto, auto, auto, 1fr),
  [세대], [도입], [이분 대역폭(논문 기준)], [특징],
  [Firehose 1.0], [2005], [87 Tbps(목표)], [서버 리눅스 박스에 스위치 칩, 실운영 실패],
  [Firehose 1.1], [2006], [87 Tbps], [최초 운영 Clos, 기존 망과 병행],
  [Watchtower], [2008], [82 Tbps], [10G 칩, 광 케이블 묶음으로 배선 단순화],
  [Saturn], [2009], [207 Tbps], [24×10G 칩, ToR 대역 증가],
  [Jupiter], [2012], [1.3 Pbps], [16×40G 칩, 중앙 제어 Firepath],
)

모든 세대의 공통점은 세 가지 원칙이다. (1) 상용 스위치 칩을 여러 개 묶어 큰 논리 스위치를 만드는 *Clos 토폴로지*, (2) 대형 라우터가 아니라 작고 동일한 빌딩 블록, (3) 분산 라우팅 프로토콜 대신 *중앙 제어*. Jupiter의 라우팅 시스템 Firepath는 각 스위치가 링크 상태를 중앙 마스터로 보내고, 마스터가 전체 토폴로지를 다시 배포하는 방식이다. 데이터센터 안은 토폴로지가 미리 알려져 있으므로, 인터넷처럼 이웃을 발견하고 협상하는 범용 프로토콜이 필요 없다는 판단이다. 바깥 세계와는 클러스터 경계 라우터에서 eBGP로 연결했다.

Jupiter는 블록 단위로 설계됐다. ToR 스위치를 묶은 *Aggregation 블록* 과, 이 블록들을 서로 연결하는 *Spine 블록* 이다. 한 패브릭이 수만 대 서버를 1.3 Pbps 이분 대역폭으로 연결했다. 논문은 또한 이 구조에서 겪은 문제, 즉 스위치 칩의 얕은 버퍼로 인한 혼잡 손실을 ECN·DCTCP 계열 혼잡 제어와 QoS 조정으로 완화했다고 기술한다.

=== Jupiter Evolving: 스파인을 걷어내다

2022년 SIGCOMM 논문 Jupiter Evolving은 그 사이 10년의 변화를 담고 있다. 핵심 문제는 *이질성* 이다. 데이터센터는 한 번 짓고 끝나는 것이 아니라 15년 넘게 운영되면서 40G, 100G, 200G 블록이 섞인다. 고전적인 Clos에서는 블록 간 모든 트래픽이 스파인을 거치므로, 스파인이 가장 느린 세대에 묶이거나 새 세대가 올 때마다 스파인 전체를 한꺼번에 교체해야 한다. 이는 비싸고 위험한 작업이다.

#fig("/figures/p04/ch30-jupiter-ocs.svg", [고전 Clos(왼쪽)와 OCS 기반 직접 연결(오른쪽). OCS는 광 경로만 바꾸고 패킷을 처리하지 않는다], width: 95%)

Google의 해법은 스파인 층을 *광회선 스위치(OCS)* 로 대체하는 것이었다. OCS는 MEMS 거울 배열로 입력 광섬유의 빛을 원하는 출력 광섬유로 반사한다. 패킷을 읽지 않으므로 *전송 속도와 무관* 하다. 40G 블록과 400G 블록을 같은 OCS에 꽂을 수 있고, 미래 세대도 그대로 수용한다. 집계 블록들은 OCS를 통해 서로 *직접* 연결되는 메시가 되고, 스파인 패킷 스위치는 사라진다. 이 OCS 장비가 Google 자체 개발의 *Palomar* 이며, 관련 시스템 전체를 *Apollo* 라고 부른다. 2023년 SIGCOMM 논문 "Lightwave Fabrics"는 Apollo가 수년간 데이터센터 전반에 배치되었고, 같은 기술이 TPU v4 슈퍼컴퓨터의 칩 간 광 연결(ISCA 2023)에도 쓰였다고 밝힌다.

직접 연결은 새 문제를 만든다. 블록 A에서 B로 가는 직통 링크 용량이 부족하면 다른 블록 C를 *경유(transit)* 해야 한다. 이는 링크 대역을 두 번 쓰는 셈이다. 그래서 Jupiter Evolving은 두 단계 최적화를 한다. 긴 시간 척도에서는 *토폴로지 엔지니어링(ToE)* 이 관측된 블록 간 수요에 맞춰 OCS 연결을 재구성한다. 짧은 시간 척도에서는 *트래픽 엔지니어링(TE)* 이 직통·경유 경로의 가중치를 조정한다. 블록 간 트래픽은 수요 행렬이 꽤 예측 가능하므로 이 방법이 효과적이다.

Google이 2022년 공개한 수치에 따르면, 이 전환으로 이전 세대 대비 *속도·처리량 5배, 자본 비용 30% 절감, 전력 41% 절감* 을 얻었다. 또한 OCS 덕분에 블록 단위로 세대를 섞어가며 *무중단 점진 업그레이드* 가 가능해졌고, 흐름 완료 시간(FCT)과 처리량이 개선됐다고 보고한다.

#table(
  columns: (auto, 1fr, 1fr),
  [항목], [Clos + 패킷 스파인], [OCS 직접 연결],
  [블록 간 경로], [항상 스파인 경유(2홉)], [직통(1홉) 또는 1회 경유],
  [세대 혼합], [스파인이 병목·동시 교체 필요], [블록별 독립 업그레이드],
  [전력·비용], [스파인 스위치·광모듈 다수], [OCS는 수동형에 가까워 저전력],
  [재구성], [배선 변경은 수작업], [소프트웨어로 광 경로 재구성],
  [새 과제], [—], [경유 트래픽 관리, ToE·TE 결합 최적화],
)

=== 혼잡 제어와 로드 밸런싱

패브릭이 빨라지면 혼잡 제어가 병목이 된다. Google은 2020년 *Swift* 를 발표했다. Swift는 ECN 대신 *지연* 을 혼잡 신호로 쓴다. NIC 하드웨어 타임스탬프로 정밀하게 측정한 RTT를 패브릭 지연과 호스트(엔드포인트) 지연으로 나누어, 각각 목표 지연과 비교해 혼잡 창을 조정한다. 스위치에서 지원할 것이 없으므로 다양한 세대의 스위치가 섞인 Jupiter에 적합하다. 논문은 수년간 운영에서 손실률과 테일 지연이 낮게 유지됐다고 보고한다.

2022년 *PLB(Protective Load Balancing)* 는 혼잡을 감지한 연결이 IPv6 Flow Label을 바꿔 스위치 ECMP 해시를 다시 뽑게 하는 단순한 기법이다. 스위치 변경 없이 경로를 바꿀 수 있어 Jupiter Evolving의 직접 연결 토폴로지에서 핫스팟을 줄이는 데 쓰였다.

== Andromeda: 호스트 안의 SDN

Google Cloud의 VM이 보는 가상 네트워크(VPC)는 *Andromeda* 가 만든다. NSDI 2018 논문은 Andromeda가 세 가지 목표, 즉 *성능*(물리 NIC에 가까운 대역과 지연), *격리*(이웃 VM의 영향 차단), *속도*(기능을 주 단위로 배포)를 동시에 달성해야 했다고 말한다.

#fig("/figures/p04/ch30-andromeda.svg", [Andromeda의 경로 계층화. 빈번한 플로는 호스트에서 직접, 롱테일은 Hoverboard 게이트웨이로], width: 92%)

데이터 평면은 *경로를 계층화* 한다. VM 패킷은 먼저 호스트의 *Fast Path* 에 들어간다. Fast Path는 OS 커널을 우회하는 사용자 공간 처리기로, 플로 캐시에 적중하면 캡슐화 후 바로 내보낸다. 무거운 작업(암호화, 일부 정책 처리)은 *Coprocessor* 스레드로 넘겨 Fast Path의 지연을 지킨다.

가장 흥미로운 것은 *Hoverboard* 모델이다. 대규모 VPC에서 각 호스트가 모든 다른 VM의 위치를 미리 다 알게 하면 제어 평면이 감당할 수 없다. Andromeda는 기본적으로 처음 보는 플로를 *Hoverboard 게이트웨이* 로 보낸다. 호스트는 플로 사용량을 보고하고, 컨트롤러는 트래픽이 많은 플로에만 직접 경로 규칙을 호스트에 내려준다(offload). 논문은 대부분의 VM 쌍이 거의 대화하지 않는 롱테일 분포 때문에 이 방식으로 제어 평면 부하를 크게 줄였다고 보고한다.

Andromeda는 또한 *라이브 마이그레이션* 과 *무중단 업그레이드* 를 고려해 설계됐다. 데이터 평면 프로세스를 새 버전으로 교체할 때 상태를 넘겨 짧은 중단 시간 안에 전환한다. 이는 주간 단위로 기능을 배포할 수 있게 만든 핵심이다.

=== Snap과 Pony Express

Andromeda Fast Path가 실행되는 틀이 *Snap* (SOSP 2019)이다. Snap은 커널 네트워킹 대신 사용자 공간 프로세스에 네트워크 기능을 모은 *마이크로커널식* 구조다. 커널 수정 없이 프로세스 업그레이드로 기능을 배포할 수 있고, CPU 코어를 전담시키거나 부하에 따라 동적으로 스케줄링한다. Snap 위의 *Pony Express* 는 RDMA와 비슷한 원격 메모리 접근·메시징 전송으로, 논문은 Linux TCP 대비 수 배 높은 코어당 처리량을 보고한다. 이 흐름은 2023년 OCP에 공개된 하드웨어 전송 *Falcon* 으로 이어진다.

#table(
  columns: (auto, 1fr, 1fr),
  [비교], [AWS (29장)], [Google],
  [가상화 데이터 평면], [Nitro 카드(전용 하드웨어)], [호스트 소프트웨어(Andromeda/Snap) 중심],
  [캡슐화], [자체 VPC 캡슐화], [자체 캡슐화(논문상 내부 형식)],
  [롱테일 플로], [매핑 서비스 조회], [Hoverboard 게이트웨이],
  [전송 혁신], [SRD(EFA)], [Pony Express, Swift, Falcon],
)

=== Falcon: 하드웨어로 내려간 전송

2023년 10월 Google은 OCP Global Summit에서 *Falcon* 을 발표하고 명세를 OCP에 기여했다. Falcon은 Pony Express와 Swift에서 얻은 경험을 NIC 하드웨어 전송 계층으로 옮긴 것이다. 핵심 특징은 다음과 같다.

- *지연 기반 혼잡 제어(Swift 계열)와 다중 경로 분산(PLB 계열)* 을 하드웨어에서 수행한다.
- *손실 허용 이더넷* 을 전제로 한다. PFC 같은 무손실 기능에 기대지 않고 선택적 재전송으로 손실을 복구한다. AWS SRD와 같은 노선이다.
- 상위에 RDMA(RoCE 동사)와 NVMe 같은 *ULP(상위 계층 프로토콜)* 를 올릴 수 있도록 설계되어, 기존 응용이 바뀌지 않아도 된다.
- 첫 하드웨어 구현은 Intel의 IPU E2000(Google과 공동 개발한 Mount Evans)이며, Google Cloud의 C3 등 신규 VM 세대 인프라에 쓰인다고 발표됐다.

Falcon은 이후 Ultra Ethernet Consortium(UEC)의 전송 논의에도 영향을 주었다. 하이퍼스케일러들이 각자 "손실 허용 + 하드웨어 다중 경로 + 정밀 혼잡 제어"라는 같은 결론에 도달했다는 점이 2020년대 데이터센터 전송의 큰 흐름이다(9부 참조).

#table(
  columns: (auto, 1fr, 1fr, 1fr),
  [항목], [RoCEv2(전통)], [AWS SRD], [Google Falcon],
  [손실 가정], [무손실(PFC 필요)], [손실 허용], [손실 허용],
  [순서 보장], [전송 계층에서 보장], [보장 안 함(상위 계층)], [ULP 요구에 따라],
  [다중 경로], [흐름당 단일 경로(ECMP)], [패킷 분산], [다중 경로 + 재해싱],
  [혼잡 신호], [ECN(DCQCN)], [RTT], [RTT(지연 기반)],
  [구현], [RNIC], [Nitro 카드], [IPU/NIC],
)

== Espresso와 Maglev: 인터넷과 만나는 곳

=== Espresso

Google의 인터넷 에지는 전 세계 IXP와 사설 피어링 지점(PoP)에서 수천 개 네트워크와 BGP로 연결된다. 전통적으로 피어링 라우터는 인터넷 전체 경로표(IPv4 약 100만 개)를 담을 수 있는 대형 라우터여야 했다. *Espresso* (SIGCOMM 2017)는 이 가정을 깼다.

Espresso에서 피어링 장비는 큰 FIB가 없는 상용 칩 *패킷 처리기* 다. BGP 세션은 장비 밖 서버의 소프트웨어 BGP 스피커가 맺는다. 그리고 출구 선택(어느 피어로 내보낼지)은 *호스트* 가 한다. 서버의 패킷 처리 스택이 목적지 프리픽스에 맞는 출구를 골라 레이블을 붙이면, 피어링 장비는 레이블만 보고 해당 포트로 내보낸다. 결정을 내리는 데이터는 *Global TE(GC)* 가 실시간 측정한 지연·손실·용량을 바탕으로 계산한다. BGP 최적 경로가 아니라 *응용 성능* 으로 출구를 고르는 것이다. 논문은 이를 통해 기능을 수주 단위로 배포할 수 있었고, 장애를 국지화할 수 있었다고 밝힌다. 이 아이디어는 Meta의 Edge Fabric(31장)과 함께 "에지 TE"의 표준 사례가 되었다.

=== Maglev

*Maglev* (NSDI 2016)는 Google 프런트엔드 앞에 놓인 소프트웨어 L4 로드밸런서다. 하드웨어 LB의 한계, 즉 수평 확장이 어렵고 장애 시 액티브-스탠바이 쌍 전체가 영향을 받는 문제를 피하기 위해 일반 리눅스 서버에서 동작한다.

동작은 이렇다. 라우터가 서비스 VIP를 여러 Maglev 머신에 ECMP로 뿌린다. 각 Maglev는 커널을 우회해 패킷을 받고, 5-tuple 해시로 백엔드를 고른 뒤 GRE로 캡슐화해 보낸다. 백엔드는 응답을 *직접 클라이언트로 보내는 DSR(Direct Server Return)* 방식이라 Maglev는 들어오는 방향만 처리한다.

핵심은 *Maglev 해싱* 이다. Maglev 머신 하나가 추가되거나 빠져 ECMP 분배가 바뀌어도, 같은 연결의 패킷은 어느 Maglev가 받든 같은 백엔드로 가야 한다. Maglev 해싱은 각 백엔드에 순열(permutation)을 만들고, 크기 M(소수)의 룩업 테이블을 백엔드들이 차례로 자기 순열의 빈 칸을 채우는 방식으로 구성한다. 결과적으로 (1) 백엔드 간 부하가 거의 균등하고, (2) 백엔드 집합이 바뀌어도 테이블 항목 변경이 최소화된다. 여기에 각 머신의 *연결 추적 테이블* 을 함께 써 기존 연결을 보호한다. 논문은 머신 한 대가 소수 코어로 10 Gbps 회선 속도를 처리했다고 보고한다.

```text
# Maglev 해싱 룩업 테이블 채우기(논문 의사코드 요약)
for each backend i:
    offset[i] = h1(name[i]) mod M
    skip[i]   = h2(name[i]) mod (M-1) + 1
    perm(i, j) = (offset[i] + j * skip[i]) mod M
반복: 각 백엔드 i가 차례로 perm(i, next[i])의 첫 빈 칸을 차지
     → 테이블 M칸이 모두 찰 때까지
```

GCP의 외부 패스스루 네트워크 로드밸런서는 공식 문서에서 Maglev 기반임을 밝히고 있으며, 그 위 L7 계층은 GFE(Google Front End)와 Envoy 기반 프록시가 맡는다.

== Google Cloud VPC: 전역 VPC의 설계

논문 속 시스템들이 고객에게 드러나는 얼굴이 Google Cloud의 VPC다. GCP VPC는 AWS VPC와 이름은 같지만 모델이 근본적으로 다르다. 가장 큰 차이는 *VPC가 전역(global) 자원* 이라는 점이다. 하나의 VPC 안에 서울(asia-northeast3)과 아이오와(us-central1) 서브넷이 함께 있을 수 있고, 두 서브넷의 VM은 피어링이나 게이트웨이 없이 사설 IP로 바로 통신한다. 트래픽은 B4·B2 위를 지나지만 사용자에게는 하나의 평면 L3 망으로 보인다.

#table(
  columns: (auto, 1fr, 1fr),
  [개념], [AWS], [Google Cloud],
  [VPC 범위], [리전], [전역],
  [서브넷 범위], [AZ], [리전(존을 가로지름)],
  [라우팅 테이블], [서브넷마다 연결], [VPC 단위 단일 테이블 + 태그·서비스 계정으로 적용 범위 지정],
  [방화벽], [SG(ENI) + NACL(서브넷)], [VPC 방화벽 규칙 + 계층적·전역 방화벽 정책],
  [NAT], [NAT Gateway(Hyperplane 장치)], [Cloud NAT(Andromeda에 분산 구현, 프록시 없음)],
  [서비스 사설 노출], [PrivateLink], [Private Service Connect(PSC)],
  [허브 연결], [Transit Gateway / Cloud WAN], [Network Connectivity Center(NCC)],
  [전용 회선], [Direct Connect], [Cloud Interconnect(Dedicated/Partner)],
)

서브넷이 리전 단위라는 점도 설계를 단순하게 한다. AWS처럼 "AZ마다 서브넷 세 개"를 만들 필요 없이 리전당 서브넷 하나로 여러 존에 VM을 배치한다. 서브넷에는 기본 IP 범위 외에 *보조 범위(secondary range)* 를 붙일 수 있고, GKE의 VPC 네이티브 클러스터는 이 보조 범위를 파드·서비스 IP로 쓴다(별칭 IP). 서브넷 범위는 운영 중에도 확장할 수 있다(`gcloud compute networks subnets expand-ip-range`). 줄이는 것은 불가능하다.

=== Andromeda가 만든 기능들

Andromeda의 설계는 GCP 기능의 특성으로 그대로 드러난다.

- *Cloud NAT에는 NAT 장비가 없다.* 각 VM 호스트의 Andromeda가 미리 할당받은 외부 IP·포트 범위로 직접 SNAT한다. 그래서 Cloud NAT는 처리량 병목이나 단일 장애 지점이 없지만, VM당 *포트 할당량* (기본 VM당 64개 포트, 동적 포트 할당 시 최대 65,536)이 한도가 된다. 같은 목적지로 많은 연결을 여는 VM은 `OUT_OF_RESOURCES` 드롭을 겪는다.
- *방화벽 규칙도 호스트에서 집행된다.* 규칙은 우선순위(0–65535, 작을수록 우선)로 평가되며, 모든 VPC에는 "인그레스 묵시적 거부, 이그레스 묵시적 허용" 규칙이 우선순위 65535로 존재한다. 적용 대상은 IP가 아니라 *네트워크 태그* 나 *서비스 계정* 으로 지정할 수 있다. 서비스 계정 기반 규칙은 VM의 신원에 묶이므로 태그보다 위조하기 어렵다.
- *라이브 마이그레이션 중에도 연결이 유지된다.* Andromeda가 VM 이동 시 흐름 상태와 매핑을 함께 옮긴다. 호스트 유지 보수가 사용자에게 거의 보이지 않는 이유다.

조직이 커지면 *계층적 방화벽 정책* 을 조직·폴더 수준에 두어 하위 프로젝트가 무시할 수 없는 기본 규칙(예: 관리 포트 차단, 보안 스캐너 허용)을 강제한다. 기본 평가 순서는 조직 정책 → 폴더 정책 → VPC 방화벽 규칙 → 전역·리전 네트워크 방화벽 정책이며(VPC 설정으로 뒤의 두 단계 순서를 바꿀 수 있다), 상위 정책은 `goto_next`로 하위에 결정을 넘길 수 있다.

```sh
# 서비스 계정 기반 방화벽 규칙: web SA → app SA의 8080만 허용
$ gcloud compute firewall-rules create allow-web-to-app \
    --network=prod-vpc --direction=INGRESS --priority=1000 \
    --action=ALLOW --rules=tcp:8080 \
    --source-service-accounts=web@prj.iam.gserviceaccount.com \
    --target-service-accounts=app@prj.iam.gserviceaccount.com
# 방화벽 로그 켜기, 규칙 적중 확인
$ gcloud compute firewall-rules update allow-web-to-app --enable-logging
# Cloud NAT 포트 고갈 확인 (동적 포트 할당 켜기)
$ gcloud compute routers nats update nat-seoul --router=cr-seoul \
    --region=asia-northeast3 --enable-dynamic-port-allocation \
    --min-ports-per-vm=64 --max-ports-per-vm=4096
```

=== Shared VPC, 피어링, PSC, NCC

여러 프로젝트가 망을 공유하는 방식은 네 가지다.

- *Shared VPC*: 네트워크 팀의 *호스트 프로젝트* 가 VPC를 소유하고, 서비스 프로젝트들이 그 서브넷에 VM·GKE를 만든다. 주소·방화벽·라우팅을 중앙에서 통제하면서 과금과 IAM은 프로젝트별로 나뉜다. GCP에서 가장 권장되는 조직 구조다.
- *VPC 네트워크 피어링*: 두 VPC의 서브넷 경로를 교환한다. AWS와 마찬가지로 비전이적이며, 피어링 그룹 전체에 대한 경로·인스턴스 수 할당량이 공유되는 점에 주의한다.
- *Private Service Connect*: 생산자 서비스(내부 LB 뒤)를 소비자 VPC의 사설 IP 엔드포인트로 노출한다. Google API(`*.googleapis.com`)를 특정 사설 IP로 받는 PSC 엔드포인트도 만들 수 있다. CIDR 중복이 허용된다.
- *Network Connectivity Center*: 허브-앤-스포크 모델로 VPC 스포크, Interconnect·VPN 스포크, SD-WAN 라우터 어플라이언스를 묶는다. 2023년 VPC 스포크가 추가되면서 피어링 메시의 대안이 되었다.

```hcl
# Terraform: Shared VPC 호스트 + 서울 서브넷(GKE 보조 범위 포함)
resource "google_compute_network" "prod" {
  name                    = "prod-vpc"
  auto_create_subnetworks = false
  routing_mode            = "GLOBAL"   # Cloud Router가 모든 리전 경로를 광고
}
resource "google_compute_subnetwork" "seoul" {
  name          = "prod-seoul"
  region        = "asia-northeast3"
  network       = google_compute_network.prod.id
  ip_cidr_range = "10.40.0.0/20"
  private_ip_google_access = true
  secondary_ip_range {
    range_name    = "pods"
    ip_cidr_range = "100.64.0.0/14"
  }
  secondary_ip_range {
    range_name    = "services"
    ip_cidr_range = "10.40.64.0/20"
  }
  log_config {
    aggregation_interval = "INTERVAL_5_SEC"
    flow_sampling        = 0.5
  }
}
resource "google_compute_shared_vpc_host_project" "host" {
  project = "net-host-prj"
}
resource "google_compute_shared_vpc_service_project" "svc" {
  host_project    = "net-host-prj"
  service_project = "payments-prj"
}
```

`routing_mode = "GLOBAL"` 은 전역 VPC의 성질을 하이브리드에 그대로 연장한다. 서울 Cloud Router에 붙은 Interconnect가 VPC의 모든 리전 서브넷 경로를 온프레미스에 광고하고, 온프레미스 경로도 모든 리전에서 쓸 수 있다. 편리하지만 의도치 않게 미국 리전 VM이 서울 Interconnect로 온프레미스에 나가는 경로가 생길 수 있으므로, 리전 간 경로에는 MED 기반 페널티가 붙는다는 점(다른 리전에서 학습한 경로는 비용이 더해진다)을 이해하고 리전마다 Interconnect를 두는 것이 원칙이다. VPC Flow Logs는 AWS와 달리 *샘플링* 기반이라 `flow_sampling`으로 비율을 고르며, 비용과 가시성 사이에서 조정한다.

=== 네트워크 서비스 계층: 콜드 포테이토와 핫 포테이토

GCP는 인터넷 송신에 두 가지 *네트워크 서비스 계층(Network Service Tiers)* 을 제공한다. 이는 Google 망 구조가 요금 선택지로 드러난 드문 예다.

#fig("/figures/p04/ch30-tiers.svg", [Premium 계층(콜드 포테이토)과 Standard 계층(핫 포테이토)의 경로 차이], width: 95%)

*Premium 계층* 은 기본값이다. 사용자 트래픽은 사용자와 가장 가까운 Google PoP에서 Google 망에 들어오고(애니캐스트 IP), 리전까지 Google 백본으로 간다. 응답도 Google 백본을 따라 사용자 근처 PoP까지 간 뒤에야 인터넷으로 나간다. 상대 ISP에게 짐(트래픽)을 가능한 늦게 넘긴다는 뜻에서 *콜드 포테이토 라우팅* 이라 부른다. Espresso가 PoP의 출구를 고르고, B2가 PoP와 리전을 잇는다. *Standard 계층* 은 리전 근처에서 바로 일반 인터넷으로 넘기는 *핫 포테이토* 방식으로, 단가가 낮은 대신 지연·손실이 공용 인터넷 품질에 좌우된다. 전역 외부 애플리케이션 LB(애니캐스트 단일 IP)는 Premium 계층에서만 쓸 수 있다.

#table(
  columns: (auto, 1fr, 1fr),
  [항목], [Premium], [Standard],
  [Google 망 진입·이탈], [사용자 근처 PoP], [리전 근처],
  [IP 모델], [전역 애니캐스트 가능], [리전 IP],
  [부하 분산기], [전역 외부 LB 사용 가능], [리전 LB만],
  [적합한 워크로드], [전 세계 사용자 대상, 지연 민감], [국내·리전 사용자 중심, 비용 민감],
)

서울 리전에서 국내 사용자만 대상으로 하는 서비스라면, 사용자와 리전이 이미 가까우므로 두 계층의 차이가 작을 수 있다. 반대로 서울 리전에서 동남아·북미 사용자에게 서비스한다면 Premium이 공용 인터넷 국제 구간을 피하게 해 준다. 33장의 피어링 경제학과 연결해 보면, Premium 계층은 Google이 직접 피어링과 해저케이블(32장)에 투자한 결과를 고객에게 재판매하는 상품이다.

=== 하이브리드 연결: Cloud Interconnect, HA VPN, Cloud Router

온프레미스와 GCP를 잇는 수단은 AWS와 구조가 비슷하지만 용어와 가용성 모델이 다르다. 중심에는 *Cloud Router* 가 있다. Cloud Router는 장비가 아니라 Andromeda 제어 평면에 구현된 *BGP 스피커* 로, 패킷을 직접 전달하지 않고 경로만 교환해 VPC 라우팅 테이블에 반영한다. 데이터 평면은 Interconnect의 경우 Google 에지 라우터, VPN의 경우 HA VPN 게이트웨이가 맡는다.

#table(
  columns: (auto, auto, 1fr),
  [방식], [대역], [특징],
  [Dedicated Interconnect], [10 Gbps 회선 최대 8개, 100 Gbps 회선 최대 2개를 묶음], [코로케이션에서 Google 에지와 직접 교차 연결, MACsec 지원],
  [Partner Interconnect], [50 Mbps–50 Gbps VLAN 연결], [통신사·파트너 망 경유, 빠른 개통],
  [Cross-Cloud Interconnect], [10/100 Gbps], [Google 에지와 AWS·Azure·OCI 등 다른 클라우드를 직접 연결(2023)],
  [HA VPN], [터널당 약 1–3 Gbps(패킷 크기에 좌우)], [인터페이스 두 개, 올바른 구성 시 99.99% SLA],
)

Interconnect의 가용성은 *에지 가용성 도메인(EAD)* 으로 설계한다. 각 메트로(도시)의 Google 에지는 유지 보수가 동시에 일어나지 않는 두 개의 EAD로 나뉜다. Google이 공개한 권장 토폴로지는 다음과 같다.

- *99.9%*: 같은 메트로의 서로 다른 EAD에 연결 2개.
- *99.99%*: 서로 다른 두 메트로에 각각 EAD 두 개씩, 총 4개 연결. 각 메트로 연결은 서로 다른 리전의 Cloud Router에 붙이고 VPC 동적 라우팅 모드를 `GLOBAL`로 둔다.

AWS의 "두 로케이션 × 두 연결" 최대 복원력 모델과 같은 사상이다. 국내에서는 서울 메트로의 Interconnect 위치 두 곳과, 도쿄·오사카 같은 해외 메트로를 조합해 99.99% 구성을 만드는 경우가 있다. 해외 메트로를 쓰면 해저케이블(32장) 경로 다양성까지 확보해야 진짜 이중화가 된다.

```sh
# HA VPN 게이트웨이와 Cloud Router(BGP) 구성
$ gcloud compute vpn-gateways create havpn-seoul \
    --network=prod-vpc --region=asia-northeast3
$ gcloud compute routers create cr-seoul --network=prod-vpc \
    --region=asia-northeast3 --asn=64514 \
    --advertisement-mode=custom --set-advertisement-groups=all_subnets \
    --set-advertisement-ranges=10.255.0.0/24
$ gcloud compute vpn-tunnels create t0 --region=asia-northeast3 \
    --vpn-gateway=havpn-seoul --interface=0 \
    --peer-external-gateway=onprem-gw --peer-external-gateway-interface=0 \
    --ike-version=2 --shared-secret="$PSK" --router=cr-seoul
$ gcloud compute routers add-bgp-peer cr-seoul --region=asia-northeast3 \
    --peer-name=onprem-0 --interface=if-t0 --peer-ip-address=169.254.0.2 \
    --peer-asn=65010 --advertised-route-priority=100 --enable-bfd \
    --bfd-min-transmit-interval=1000 --bfd-multiplier=5
# 학습한 경로와 BGP 상태 확인
$ gcloud compute routers get-status cr-seoul --region=asia-northeast3 \
    --format="table(result.bgpPeerStatus[].name,result.bgpPeerStatus[].status,result.bgpPeerStatus[].numLearnedRoutes)"
```

`--advertised-route-priority`는 Cloud Router가 광고할 때 붙이는 MED 값이다. 두 Interconnect 중 하나를 주 경로로 쓰려면 주 경로 쪽 값을 낮춘다. 온프레미스에서 GCP로 들어오는 방향은 온프레미스 라우터가, GCP에서 나가는 방향은 온프레미스가 광고하는 MED·AS-PATH 길이로 정해진다. 전역 동적 라우팅에서 다른 리전의 Cloud Router가 학습한 경로를 쓸 때는 리전 간 비용이 MED에 더해지므로, 같은 접두사를 서울과 도쿄 양쪽에서 받으면 서울 VM은 서울 경로를 자연스럽게 선호한다.

Cloud Router의 한도도 기억하자. VPC 하나가 온프레미스에서 학습할 수 있는 동적 경로 수에는 리전별 할당량이 있으며, 초과하면 일부 경로가 설치되지 않는다. 온프레미스에서 수천 개의 세부 접두사를 그대로 광고하지 말고 요약해서 보내는 것이 원칙이다.

== 관측과 문제 해결: Network Intelligence Center

GCP는 Andromeda가 모든 VM 패킷을 처리한다는 점을 이용해, 설정 분석과 측정을 하나의 콘솔(*Network Intelligence Center*)로 묶었다.

#table(
  columns: (auto, 1fr),
  [도구], [용도],
  [Connectivity Tests], [출발지·목적지·포트를 넣으면 방화벽·라우팅·LB 설정을 정적 분석하고, 가능하면 실제 패킷을 주입해 동적 검증(라이브 데이터 평면 분석)],
  [Performance Dashboard], [존·리전 간, 그리고 Google과 인터넷 사이의 손실·지연을 Google이 측정한 값으로 표시],
  [Firewall Insights], [적중이 없는 규칙, 다른 규칙에 가려진(shadowed) 규칙, 과잉 허용 규칙 탐지],
  [Network Topology], [VPC·리전·외부 사이 트래픽 흐름을 그래프로 시각화],
  [Network Analyzer], [IP 고갈 임박 서브넷, 잘못된 경로, GKE 설정 오류를 자동 진단],
  [VPC Flow Logs], [샘플링된 5-tuple 흐름 기록, 지연(RTT) 필드 포함],
)

```sh
# Connectivity Test: GKE 노드에서 온프레미스 DB로 5432가 열려 있는가
$ gcloud network-management connectivity-tests create gke-to-db \
    --source-instance=projects/payments-prj/zones/asia-northeast3-a/instances/gke-node-1 \
    --destination-ip-address=172.16.20.15 --destination-port=5432 \
    --protocol=TCP --destination-network=projects/net-host-prj/global/networks/prod-vpc
$ gcloud network-management connectivity-tests describe gke-to-db \
    --format="value(reachabilityDetails.result, reachabilityDetails.traces[0].steps[-1].state)"
```

결과가 `UNREACHABLE`이면 trace의 각 step에 "어떤 방화벽 규칙·경로에서 멈췄는가"가 나온다. Performance Dashboard는 "내 VM이 느린가, Google 망이 지금 손실을 겪고 있는가"를 구분하는 데 유용하다. 다른 VM에서는 보이지 않는 프로젝트 전체 지표를 Google이 대신 측정해 주는 셈이다.

장애 분석 순서는 AWS와 같다. *설정(Connectivity Tests, Firewall Insights) → 한도(Cloud NAT 포트, VM 송신 대역 한도) → 경로(Performance Dashboard, Flow Logs의 RTT)*. GCP VM의 송신 대역은 vCPU 수에 비례하는 기본 한도가 있고, 일부 머신 계열은 *Tier_1 네트워킹* 을 켜면 VM당 최대 100–200 Gbps까지 올라간다. VM 내부의 gVNIC 드라이버를 쓰지 않으면 높은 대역이 나오지 않으므로 이미지 선택도 성능 문제의 일부다.

== Cloud Load Balancing과 GKE Dataplane V2

GCP의 전역 외부 애플리케이션 LB는 하나의 애니캐스트 IP로 전 세계 GFE에서 연결을 받는다. TLS는 사용자 근처 GFE에서 종료되고, GFE에서 백엔드 리전까지는 Google 백본 위의 장수명 연결을 재사용한다. 사용자 관점의 TLS 핸드셰이크 RTT가 리전까지가 아니라 가까운 PoP까지로 줄어드는 것이 지연 개선의 핵심이다. 내부 LB는 Andromeda 안에 구현되어 프록시 없이 호스트에서 분산하는 *패스스루* 형과, Envoy 기반 *프록시* 형으로 나뉜다.

GKE의 *Dataplane V2* 는 eBPF 기반 Cilium을 GKE에 통합한 데이터 평면으로, kube-proxy의 iptables 대신 eBPF 맵으로 서비스 분산과 NetworkPolicy를 처리한다. 네트워크 정책 로깅이 기본 제공되어 "어떤 정책이 이 연결을 거부했는가"를 Cloud Logging에서 볼 수 있다. 신규 Autopilot 클러스터는 Dataplane V2를 기본으로 쓴다. 35장에서 다룰 Cilium의 동작 원리가 그대로 적용된다.

```sh
# Dataplane V2 클러스터 생성과 정책 로깅 확인
$ gcloud container clusters create pay-seoul \
    --region=asia-northeast3 --enable-dataplane-v2 \
    --enable-ip-alias --cluster-secondary-range-name=pods \
    --services-secondary-range-name=services \
    --network=projects/net-host-prj/global/networks/prod-vpc \
    --subnetwork=projects/net-host-prj/regions/asia-northeast3/subnetworks/prod-seoul
$ kubectl -n kube-system get ds anetd     # Dataplane V2 에이전트(Cilium 기반)
```

== PSP: 데이터센터 안의 전송 암호화

Google은 2022년 *PSP Security Protocol* 명세와 참조 구현을 공개했다. PSP는 데이터센터 내부 트래픽을 NIC 하드웨어에서 암호화하기 위해 설계된 프로토콜로, IPsec ESP와 비슷한 패킷 형식을 갖되 *연결별 상태를 NIC에 두지 않는* 것이 특징이다. 수신 측 NIC는 마스터 키와 패킷의 SPI(Security Parameter Index)로부터 복호 키를 즉석에서 *유도* 한다. 수백만 연결을 가진 서버에서도 NIC 메모리가 연결 수에 비례해 늘지 않는다. 키 교환은 TLS처럼 응용 계층(Google 내부에서는 ALTS)이 맡고, PSP는 AES-GCM 데이터 보호만 한다.

```text
PSP 수신 키 유도(공개 명세 개념)
  SPI 최상위 비트 → 마스터 키 0/1 선택(주기적 순환)
  수신 키 = KDF(마스터 키, SPI)         # NIC 하드웨어에서 계산
  평문 = AES-GCM-Decrypt(수신 키, IV, 암호문, AAD=헤더)
```

PSP 덕분에 Google은 TLS 소프트웨어 암호화의 CPU 비용 없이 내부 RPC 트래픽 대부분을 암호화할 수 있다고 밝혔다. 공개 이후 일부 SmartNIC 벤더와 Linux 커널에서 PSP 오프로드 지원 작업이 진행되고 있다.

== ML 시대의 패브릭: TPU와 광 재구성

Apollo OCS의 두 번째 무대는 머신러닝 가속기다. ISCA 2023 논문에 따르면 TPU v4 슈퍼컴퓨터는 4,096개 칩을 64개 큐브(큐브당 4×4×4 = 64칩)로 나누고, 큐브 사이를 OCS로 연결한다. 큐브 내부는 전기 연결, 큐브 간은 광 연결이다. 이렇게 하면 (1) 고장 난 큐브를 광 경로 재구성만으로 빼고 예비 큐브를 넣을 수 있고, (2) 작업마다 3D 토러스 모양(예: 꼬인 토러스)을 바꿔 통신 패턴에 맞출 수 있다. 논문은 OCS와 관련 광 부품이 전체 시스템 비용의 5% 미만, 전력의 3% 미만이라고 보고했다.

여기서 일반 데이터센터 설계자가 얻을 시사점은 "토폴로지도 소프트웨어 자원"이라는 관점이다. 전통적으로 배선은 한 번 깔면 수년간 고정되는 물리 자산이었다. OCS는 배선 변경을 분 단위 소프트웨어 작업으로 바꿨다. 다만 MEMS 거울 재구성에는 밀리초 단위 시간이 걸리고 그 사이 해당 링크는 끊기므로, 패킷 단위가 아니라 *수요 행렬이 바뀌는 시간 척도(시간\~일)* 에서만 재구성한다. Jupiter Evolving 논문도 재구성을 *드레인 → 광 경로 변경 → 검증 → 복귀* 의 안전한 절차로 수행한다고 강조한다.

#table(
  columns: (auto, 1fr, auto),
  [시간 척도], [제어 수단], [예],
  [마이크로초], [혼잡 제어, 스위치 큐], [Swift, ECN],
  [밀리초\~초], [경로 재해싱, 패스 선택], [PLB, ECMP 가중치],
  [분], [트래픽 엔지니어링], [Jupiter TE, B4 TE],
  [시간\~일], [토폴로지 엔지니어링], [OCS 재구성(ToE)],
  [개월\~년], [용량 계획·세대 교체], [블록 증설, 광 링크 증설],
)

=== 운영 자동화와 의도 기반 모델

이 모든 시스템은 사람이 CLI로 설정하는 방식으로는 운영할 수 없다. Google은 여러 발표에서 네트워크를 *모델 기반* 으로 관리한다고 설명해 왔다. 토폴로지·장비·링크를 하나의 정형 모델로 표현하고, 변경은 모델의 차이(diff)로 계산해 단계적으로 배포한다. 2020년 NSDI 논문 "Experiences with Modeling Network Topologies at Multiple Levels of Abstraction"(MALT)은 이 모델을 소개한다. 장비 설정은 모델에서 *생성* 되며, 상태는 gNMI/OpenConfig 같은 스트리밍 텔레메트리로 수집된다. Google이 OpenConfig 작업 그룹을 주도한 이유가 여기에 있다.

```text
# 의도 기반 변경 흐름(개념)
의도 모델 수정 → 정적 검증(루프·용량·SRLG) → 설정 생성
  → 카나리 블록 배포 → 텔레메트리 확인(gNMI) → 전체 확산 / 자동 롤백
```

#practice("국내 클라우드·플랫폼 기업이 Google 논문을 읽는 법")[
  네이버클라우드, KT Cloud, 카카오 등 국내 사업자들은 자체 데이터센터(예: 네이버 '각 세종', 카카오 안산 데이터센터)를 Clos 기반 리프-스파인과 BGP 언더레이로 운영한다고 기술 블로그·컨퍼런스(NAVER DEVIEW, if(kakao) 등)에서 공개해 왔다. 이들 규모에서 OCS나 자체 스위치 칩 설계를 그대로 따라가는 것은 현실적이지 않다. 대신 가져갈 원칙은 다음과 같다.

  - *폴백 가능한 중앙 제어*: B4처럼 컨트롤러 기반 TE는 BGP 최단 경로 위에 덧씌우고, 끄면 원래대로 돌아가게 한다. 카카오가 2022년 10월 판교 데이터센터 화재 이후 공개한 재발 방지 대책(이중화·다중 데이터센터 액티브-액티브 전환)은 "중앙 시스템이 한 곳에 몰리면 실패 반경이 회사 전체가 된다"는 B4 and After의 교훈을 국내에서 가장 극적으로 확인한 사례다.
  - *세대 혼합을 전제한 패브릭*: 스파인 교체가 가장 위험한 작업임을 인정하고, 스파인 용량을 블록 단위로 나눠 순차 교체할 수 있게 설계한다.
  - *소프트웨어 LB의 일관 해싱*: Maglev 해싱은 오픈소스(예: Katran, Cilium의 Maglev 모드)로 이미 쓸 수 있다. L4 LB 증설 시 연결 끊김 문제를 해결한다.
  - *지연 기반 측정*: Swift처럼 하드웨어 타임스탬프를 쓰는 RTT 측정은 혼잡 제어가 아니라도 패브릭 품질 모니터링에 유용하다.

  GCP 고객 사례로는 리디(RIDI)가 글로벌 웹툰·웹소설 플랫폼 '만타(Manta)'를 GKE 기반으로 구축한 사례가 Google Cloud 공식 고객 사례로 공개되어 있다. 해외 사용자 대상 서비스에서 GKE와 전역 LB를 결합하는 구조는 이 장의 Premium 계층·GFE 설명과 맞닿아 있다. 국내 사용자 중심 서비스는 서울 리전(asia-northeast3, 2020년 개설, 3개 존)에 두고 Standard 계층을 검토하는 식으로 계층 선택을 서비스 대상 지역에 따라 나누는 것이 실용적이다.
]

Cilium에서 Maglev 해싱을 켜는 예시는 다음과 같다(35장에서 자세히 다룬다).

```yaml
# Cilium Helm values: kube-proxy 대체 + Maglev 일관 해싱
kubeProxyReplacement: true
loadBalancer:
  algorithm: maglev
  mode: dsr
maglev:
  tableSize: 16381   # 소수, 백엔드 수의 100배 이상 권장
```

#security("하이퍼스케일 설계에서 배우는 방어 원칙")[
  - *심층 암호화*: Google은 2017년 백서 'Encryption in Transit'에서 물리 경계 밖으로 나가는 WAN 트래픽을 자동 암호화하고, ALTS·PSP로 내부 RPC도 인증·암호화한다고 밝혔다. "데이터센터 안은 안전하다"는 가정은 2013년 이후 무너졌다. 내부망 서비스 간 통신에도 mTLS(36장)를 적용하자.
  - *제어 평면이 곧 공격 표면*: B4·Firepath·Andromeda 모두 중앙 컨트롤러가 데이터 평면 전체를 바꿀 권한을 가진다. 컨트롤러 API는 별도 관리망, 강한 인증, 변경 승인과 단계적 배포(canary)로 보호한다. 컨트롤러 출력에 대한 *검증기(sanity checker)* 로 비정상 경로 대량 설치를 차단한다.
  - *L4 LB와 DDoS*: Maglev처럼 VIP 앞단 소프트웨어 LB는 대규모 SYN 플러드의 첫 접점이다. 연결 추적 테이블 고갈을 막기 위해 SYN Cookie, 해시 기반 무상태 분배, 상위 단계의 Cloud Armor 같은 필터를 결합한다.
  - *데이터 유출 경계*: GCP의 *VPC Service Controls* 는 Cloud Storage·BigQuery 같은 Google API 주위에 "서비스 경계(perimeter)"를 둔다. 경계 밖 프로젝트나 인터넷에서는 유효한 자격 증명이 있어도 API 호출이 거부된다. 네트워크 방화벽이 막을 수 없는 "탈취한 키로 외부에서 버킷 복사"를 API 계층에서 막는 장치다. Private Google Access와 함께 쓰면 내부 VM만 Google API에 닿는 구조가 된다.
  - *출구 선택과 BGP 하이재킹*: Espresso처럼 측정 기반 출구 선택은 성능뿐 아니라, RPKI 검증 실패 경로를 피하는 정책 입력으로도 쓸 수 있다(33장).
]

== 정리

- Google은 *B2(사용자)와 B4(내부)* 두 WAN을 운영한다. B4는 트래픽 우선순위와 중앙 TE로 링크 이용률을 크게 높였고, B4 and After는 슈퍼노드 계층화와 TE 분할로 규모·가용성을 해결했다.
- Jupiter는 상용 칩 Clos와 중앙 라우팅(Firepath)으로 2012년 1.3 Pbps에 도달했고, 2022년 *OCS(Palomar/Apollo)* 로 스파인을 제거해 직접 연결·토폴로지 엔지니어링 구조로 진화했다.
- Andromeda는 Fast Path·Coprocessor·Hoverboard로 성능·격리·배포 속도를 잡았고, Snap·Pony Express·Falcon이 호스트 전송을 이끈다.
- Espresso는 피어링 에지의 출구 선택을 호스트와 소프트웨어로 옮겼고, Maglev는 일관 해싱 소프트웨어 LB의 표준이 되었다.
- Swift(지연 기반 CC), PLB(Flow Label 재해싱), PSP(무상태 NIC 암호화)는 일반 기업도 오픈소스·표준으로 활용할 수 있는 성과다.

#exercises(
  [B4가 링크 이용률을 높일 수 있었던 전제 조건 두 가지를 들고, 일반 기업의 인터넷 회선에는 왜 그대로 적용하기 어려운지 설명하라.],
  [Clos 패브릭에서 스파인을 OCS로 바꾸면 블록 간 트래픽에 "경유"가 생긴다. 균일한 전체 대 전체(all-to-all) 수요에서 직통 용량이 부족할 때 경유 트래픽이 링크 대역을 어떻게 소모하는지 계산식으로 보여라.],
  [Andromeda의 Hoverboard 모델이 효과적이려면 VM 간 트래픽이 어떤 분포를 가져야 하는가? 반대 분포에서는 어떤 문제가 생기는가?],
  [Maglev 해싱에서 테이블 크기 M을 소수로 하는 이유와, 백엔드 하나가 제거될 때 바뀌는 항목 비율을 직관적으로 설명하라.],
  [PSP가 연결별 키를 NIC에 저장하지 않고도 복호화할 수 있는 원리를 설명하고, 마스터 키 순환 시 고려할 점을 논하라.],
  [Swift가 RTT를 패브릭 지연과 호스트 지연으로 나누는 이유는 무엇인가?],
  [용량 12 Gbps 링크를 대역폭 함수 $min(6 s, 3)$인 그룹 A와 $2 s$인 그룹 B가 공유할 때 B4 TE의 배분 결과를 구하라.],
  [GCP의 전역 VPC와 AWS의 리전 VPC를 비교해, 서울·도쿄 두 리전을 쓰는 서비스의 주소 계획과 라우팅 설계가 어떻게 달라지는지 설명하라.],
  [Cloud NAT에서 `OUT_OF_RESOURCES` 드롭이 발생하는 조건을 설명하고, 동적 포트 할당의 최소·최대 포트 설정이 미치는 영향을 논하라.],
  [Premium 계층과 Standard 계층에서 서울 리전 서비스에 접속하는 상파울루 사용자의 경로를 각각 그리고, 어느 구간에서 지연 차이가 생기는지 설명하라.],
)
