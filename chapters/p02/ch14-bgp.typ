#import "/style/theme.typ": *

= BGP와 인터넷 라우팅

#intro[
  - 자율 시스템(AS), 피어링과 트랜짓 — 인터넷을 엮는 경제 구조
  - BGP-4(RFC 4271)의 세션·메시지·상태 기계
  - 경로 속성과 최선 경로 선택 알고리즘
  - iBGP 확장(라우트 리플렉터), 커뮤니티, 트래픽 엔지니어링
  - 하이재킹과 유출 사고, RPKI·ROV, ASPA, BGPsec, MANRS
]

== 인터넷은 네트워크의 네트워크

인터넷에는 약 7만 5천 개 이상의 *자율 시스템(AS)* 이 BGP로 경로를 교환하고 있다. AS는 하나의 라우팅 정책 아래 있는 네트워크 집합으로, 통신사·클라우드·CDN·대학·대기업이 각자 AS 번호(ASN)를 받는다. ASN은 16비트(1–65535)에서 32비트로 확장되었고(RFC 6793), 64512–65534와 4200000000–4294967294는 사설 ASN이다(RFC 6996). 한국의 ASN과 IP 주소는 KISA KRNIC을 통해 APNIC 체계로 할당된다.

이 AS들을 잇는 유일한 프로토콜이 *BGP(Border Gateway Protocol)* 다. 현재 버전 BGP-4는 1994년부터 쓰였고 *RFC 4271* 로 정리되었다. IGP(10–11장)가 한 조직 안에서 *최단 경로* 를 찾는다면, BGP는 조직 사이에서 *정책에 맞는 경로* 를 고른다. BGP의 경로 선택은 기술보다 계약을 반영한다.

=== 트랜짓과 피어링

#fig("/figures/p02/ch14-bgp-path.svg", [AS 간 경로와 AS_PATH. 그림의 AS 번호는 설명용 예시])

#table(
  columns: (auto, 1fr),
  [관계], [의미],
  [트랜짓(고객–제공자)], [고객이 돈을 내고 "인터넷 전체"로의 도달성을 산다. 제공자는 고객 경로를 모두에게 광고],
  [피어링(동등)], [두 AS가 자기와 자기 고객 경로만 서로 교환. 보통 무정산(settlement-free)],
  [IX(Internet Exchange)], [여러 AS가 공용 스위치 패브릭에서 피어링. 라우트 서버로 다자간 세션 단순화],
  [Tier-1], [트랜짓을 사지 않고 피어링만으로 전 세계에 도달하는 소수 AS],
)

경제적 관계가 경로 정책을 결정한다. 일반적인 규칙(Gao–Rexford 모델)은 다음과 같다. ① 고객 경로를 피어·제공자 경로보다 선호한다(돈을 받는 쪽). ② 피어나 제공자에게서 받은 경로는 고객에게만 전달하고 다른 피어·제공자에게는 전달하지 않는다. 이 규칙을 어기는 것이 *경로 유출(route leak, RFC 7908)* 이다.

국내 통신 환경의 특징으로, 한국은 주요 통신사 간 상호접속 대가가 「전기통신설비의 상호접속기준」에 따라 정산되는 구조이며, 국내 IX와 통신사 간 직접 접속이 혼재한다. 해외 CDN·콘텐츠 사업자와의 망 이용 대가 논쟁도 이 트랜짓/피어링 경제 구조에서 비롯되었다.

== BGP 세션과 메시지

BGP는 *TCP 179번* 위에서 동작한다. 라우팅 프로토콜이 TCP를 쓰는 것은 이례적이지만, 덕분에 신뢰성·순서 보장은 TCP에 맡기고 변화분(증분 갱신)만 보내면 된다. 전체 인터넷 경로표(IPv4 약 100만 개, IPv6 20만 개 이상)를 주기적으로 다시 보내는 것은 불가능하기 때문이다.

#table(
  columns: (auto, auto, 1fr),
  [Type], [메시지], [역할],
  [1], [OPEN], [버전, AS, Hold Time(기본 90/180초), BGP ID, Capability(4-byte ASN, MP-BGP, Add-Path, Graceful Restart 등)],
  [2], [UPDATE], [경로 광고(NLRI+속성)와 철회(Withdrawn)],
  [3], [NOTIFICATION], [오류 통지 후 세션 종료],
  [4], [KEEPALIVE], [Hold Time의 1/3 주기],
  [5], [ROUTE-REFRESH (RFC 2918)], [정책 변경 후 상대에게 경로 재전송 요청],
)

상태 기계는 Idle → Connect → Active → OpenSent → OpenConfirm → *Established* 다. 이름과 달리 *Active* 는 "TCP 연결을 능동적으로 다시 시도 중"이라는, 즉 문제가 있다는 뜻이다.

```text
R1# show bgp ipv4 unicast summary
BGP router identifier 10.255.0.1, local AS number 64500
Neighbor        V    AS      MsgRcvd MsgSent  Up/Down   State/PfxRcd
203.0.113.1     4    64510   1823311  42011   5w2d      1003114
198.51.100.1    4    64520   1755620  41987   5w2d      1002871
10.255.0.2      4    64500   88213    88190   5w2d      2140
192.0.2.9       4    64530   0        0       00:03:11  Active
```

마지막 이웃은 Active다. 원인 후보는 TCP 179 도달 불가(ACL), 업데이트 소스 주소 불일치, eBGP 멀티홉 미설정, 인증 키 불일치, 상대측 미설정이다.

=== eBGP와 iBGP

다른 AS와의 세션이 eBGP, 같은 AS 안의 세션이 iBGP다. 둘은 규칙이 다르다.

- eBGP는 보통 직접 연결(TTL 1)이며, 광고 시 자기 ASN을 AS_PATH 앞에 붙이고 NEXT_HOP을 자기로 바꾼다.
- iBGP는 루프백 간 다중 홉 세션이며, AS_PATH를 바꾸지 않는다. 그래서 루프 방지를 위해 *iBGP에서 배운 경로는 다른 iBGP 이웃에게 전달하지 않는다*(split horizon). 결과적으로 모든 iBGP 라우터가 풀메시(n(n−1)/2 세션)여야 한다.
- iBGP는 NEXT_HOP을 바꾸지 않으므로 외부 다음 홉이 IGP로 도달 가능해야 한다. 경계 라우터에서 `next-hop-self` 를 쓰는 이유다.

풀메시 문제는 *라우트 리플렉터(RR, RFC 4456)* 로 해결한다. RR은 클라이언트에게서 받은 경로를 다른 클라이언트에게 반사하며, ORIGINATOR_ID와 CLUSTER_LIST 속성으로 루프를 막는다. 대규모 망은 RR을 이중화하고, 전달 경로와 분리된 전용 서버(가상 RR)로 운영하기도 한다. RR은 하나의 최선 경로만 반사하므로 경로 다양성이 줄어드는데, *Add-Path(RFC 7911)* 로 여러 경로를 함께 보내 빠른 복구(BGP PIC)와 ECMP를 가능하게 한다.

== 경로 속성과 최선 경로 선택

#table(
  columns: (auto, auto, 1fr),
  [속성], [분류], [의미],
  [ORIGIN], [Well-known 필수], [IGP(i) / EGP(e) / Incomplete(?)],
  [AS_PATH], [Well-known 필수], [거쳐 온 AS 목록. 루프 방지와 경로 길이],
  [NEXT_HOP], [Well-known 필수], [다음 홉 주소],
  [LOCAL_PREF], [Well-known 재량], [AS 내부 선호도(높을수록 좋음). 아웃바운드 제어의 핵심],
  [MED], [Optional 비전이], [인접 AS에게 "이쪽 입구로 들어오라"는 힌트(낮을수록 좋음)],
  [COMMUNITY], [Optional 전이], [32비트 태그(RFC 1997). Large Community(RFC 8092)는 96비트],
  [ATOMIC_AGGREGATE / AGGREGATOR], [—], [요약 정보],
)

Cisco·Juniper 등 구현에 따라 세부 단계가 조금 다르지만, 일반적인 최선 경로 선택 순서는 다음과 같다.

+ 다음 홉 도달 불가 경로 제외 (그리고 Cisco 고유의 Weight가 가장 높은 것)
+ *LOCAL_PREF* 가 가장 높은 것
+ 로컬에서 생성한 경로
+ *AS_PATH* 가 가장 짧은 것
+ ORIGIN이 낮은 것(IGP < EGP < Incomplete)
+ *MED* 가 가장 낮은 것(기본적으로 같은 인접 AS에서 온 경로끼리만 비교)
+ eBGP 경로를 iBGP 경로보다 선호
+ 다음 홉까지 IGP 메트릭이 가장 낮은 것(*hot potato* 라우팅)
+ 가장 오래된 eBGP 경로, 그다음 가장 낮은 BGP 라우터 ID, 가장 낮은 이웃 주소

=== 트래픽 엔지니어링

#table(
  columns: (auto, 1fr),
  [목적], [도구],
  [나가는 트래픽 제어], [LOCAL_PREF (예: 주 회선 200, 백업 100)],
  [들어오는 트래픽 제어], [AS_PATH 프리펜딩(자기 ASN 반복), MED, 더 구체적 접두사 광고, 제공자의 *커뮤니티 기반 정책*],
  [특정 지역 피어에 광고 금지], [제공자 커뮤니티(예: "64510:0 = 아무에게도 광고 금지")],
  [DDoS 대응], [*RTBH*(블랙홀 커뮤니티 65535:666, RFC 7999), *FlowSpec*(RFC 8955)],
)

들어오는 트래픽은 *내가 통제할 수 없다*. 다른 AS가 자기 정책으로 경로를 고르기 때문이다. 프리펜딩은 힌트일 뿐이고, 가장 확실한 방법은 더 구체적인 접두사(/24)를 광고하는 것이다. 그러나 이는 전역 라우팅 테이블을 키운다. IPv4에서 인터넷 전역으로 수용되는 가장 긴 접두사는 관례상 /24, IPv6는 /48이다.

```text
R1# show bgp ipv4 unicast 8.8.8.0/24
BGP routing table entry for 8.8.8.0/24
Paths: (2 available, best #1, table default)
  64510 15169
    203.0.113.1 from 203.0.113.1 (203.0.113.1)
      Origin IGP, metric 0, localpref 200, valid, external, best
      Community: 64510:100
      RPKI validation state: valid
  64520 3356 15169
    198.51.100.1 from 198.51.100.1 (198.51.100.1)
      Origin IGP, metric 0, localpref 100, valid, external
```

== 운영의 기본 위생

eBGP 경계의 표준 구성은 다음과 같다(MANRS와 각국 운영자 그룹의 권고).

- *인바운드 필터*: bogon 접두사, 너무 긴 접두사(IPv4 /25 이상, IPv6 /49 이상), 자기 접두사, 사설 ASN 포함 경로, 기본 경로(필요 없으면) 거부. 고객에게서는 IRR(RADb, APNIC 등)과 RPKI로 생성한 *접두사 목록* 만 받는다. 자동화 도구로 bgpq4, IRRd를 쓴다.
- *maximum-prefix*: 이웃별 최대 경로 수 제한. 고객이 실수로 전체 테이블을 재광고하는 사고를 막는다.
- *아웃바운드 필터*: 내 접두사와 고객 접두사만. "명시적 허용, 나머지 거부".
- *RFC 8212*: eBGP는 정책이 설정되지 않으면 아무 경로도 주고받지 않는 것이 기본이어야 한다(최근 구현의 기본 동작).
- *세션 보호*: TCP-AO(RFC 5925) 또는 MD5, GTSM(RFC 5082), CoPP.
- *Graceful Restart / BFD*: 제어 평면 재시작 중 포워딩 유지, 링크 장애의 빠른 감지.

== 하이재킹과 유출

BGP는 *아무도 검증하지 않는 신뢰* 위에 서 있다. AS는 어떤 접두사든 "내 것"이라고 광고할 수 있고, 이웃이 필터링하지 않으면 그 광고는 전 세계로 퍼진다.

#table(
  columns: (auto, auto, 1fr),
  [연도], [사건], [내용],
  [2008], [Pakistan Telecom–YouTube], [국내 차단 목적의 YouTube /24 광고가 상위 제공자를 통해 전 세계로 유출, 약 2시간 YouTube 불통],
  [2010], [China Telecom], [약 18분간 전 세계 접두사 수만 개를 잘못 광고],
  [2018], [Amazon Route 53 하이재킹], [DNS 서비스 접두사를 탈취해 암호화폐 지갑 사이트 이용자를 가짜 DNS로 유도],
  [2019], [Verizon 경로 유출], [BGP 최적화 장비가 만든 더 구체적인 경로가 유출되어 Cloudflare 등 대규모 장애],
  [2021], [Facebook 장애], [하이재킹이 아니라 자체 설정 변경으로 DNS 접두사 광고 철회 → 6시간 이상 전면 불통],
)

공격 유형은 *접두사 하이재킹*(남의 접두사를 원점에서 광고), *더 구체적인 접두사 하이재킹*(최장 일치로 무조건 승리), *경로 위조*(정상 원점을 AS_PATH 끝에 붙여 원점 검증 우회), *경로 유출*(정책 위반 재광고)이다.

=== RPKI와 ROV

#fig("/figures/p02/ch14-rpki.svg", [RPKI: ROA 발행부터 라우터의 원점 검증(ROV)까지])

*RPKI(Resource Public Key Infrastructure, RFC 6480)* 는 IP 주소와 ASN의 할당 관계를 X.509 인증서 체계로 표현한다. 주소 보유자는 RIR 포털에서 *ROA(Route Origin Authorization, RFC 9582)* 를 발행한다. "접두사 203.0.113.0/24, 최대 길이 /24는 AS 64500이 원점으로 광고할 수 있다." 운영자는 *RP(Relying Party) 검증기* (Routinator, rpki-client, FORT 등)로 전 세계 ROA를 내려받아 검증하고, *RTR 프로토콜(RFC 8210)* 로 라우터에 결과를 전달한다. 라우터는 각 경로를 Valid / Invalid / NotFound로 분류하고(RFC 6811), *Invalid를 거부* 한다. 이것이 *ROV(Route Origin Validation)* 다.

2025년 8월 측정에서 라우팅된 IPv4 주소 블록의 약 56%, IPv6의 59%가 ROA로 보호되었다. 주요 Tier-1과 대형 클라우드·CDN은 Invalid 경로를 거부한다. 다만 ROV 적용 비율은 지역 편차가 커서 아시아 지역은 상대적으로 낮다는 측정이 있다.

```sh
$ routinator vrps --format csv | grep ',203.0.113.0/24'
AS64500,203.0.113.0/24,24,apnic
$ routinator validate --asn 64666 --prefix 203.0.113.0/24
Invalid
```

=== ROV가 막지 못하는 것

ROV는 *원점* 만 검증한다. AS_PATH 끝에 정상 원점 ASN을 붙인 위조 경로(경로 위조)나, 정책을 어긴 유출은 막지 못한다. 이를 위해 다음이 개발되었다.

- *ASPA(Autonomous System Provider Authorization)*: AS가 "내 상위 제공자는 이들이다"를 RPKI 객체로 서명한다. 수신자는 AS_PATH의 각 관계가 계약 관계와 일치하는지 검사해 유출과 경로 위조 상당수를 탐지한다. IETF SIDROPS 작업반에서 표준화가 진행 중이며(검증 절차 draft-ietf-sidrops-aspa-verification, 객체 프로파일 draft-ietf-sidrops-aspa-profile — 2026년 11월 현재 모두 RFC 발행 전) 주요 RP 소프트웨어와 일부 라우터 구현이 이미 지원을 시작했다.
- *BGPsec(RFC 8205)*: 각 AS가 경로에 서명을 덧붙여 전체 경로를 암호학적으로 검증한다. 라우터 CPU 부담과 점진적 배포 불가 문제로 실사용은 거의 없다.
- *BGP Role과 OTC 속성(RFC 9234)*: 세션 양측이 관계(고객·피어·제공자)를 OPEN에서 선언하고, Only-to-Customer 속성으로 유출을 자동 차단한다.
- *MANRS*: 인터넷 소사이어티 주도의 운영자 규범. 필터링, 출발지 검증, 연락처 공개, 경로 정보 등록을 약속한다.

#practice("기업의 멀티홈 BGP와 ROA 관리")[
  국내 기업이나 공공기관이 자체 ASN과 주소(KRNIC 할당)를 보유하고 두 통신사에 멀티홈 연결하는 경우가 늘었다. 일반적인 설계는 ① 양 통신사에서 기본 경로 + 국내 경로 일부만 수신(풀 테이블은 라우터 메모리와 운영 부담이 크다) ② 아웃바운드는 LOCAL_PREF로 주/백업 지정 ③ 인바운드는 프리펜딩과 통신사 커뮤니티로 조정하고, 장애 시 /24 분할 광고 절차를 문서화 ④ *모든 광고 접두사에 ROA 발행*, maxLength는 실제 광고 길이와 정확히 일치시킨다. maxLength를 넉넉하게(/24 광고에 maxLength /24, 상위 /22에 maxLength /24 식) 주면 공격자가 더 구체적 접두사로 원점을 위조할 여지를 준다(RFC 9319 권고). ⑤ ROA 변경은 *광고 변경보다 먼저* 한다. 새 접두사를 광고하고 ROA를 나중에 만들면 ROV를 적용하는 통신사에서 Invalid로 버려져 장애가 난다. 클라우드로 접두사를 가져가는 BYOIP도 같은 원칙이다.
]

#security("BGP 이상 탐지와 대응")[
  - *모니터링*: 공개 수집기(RIPE RIS, RouteViews)와 이를 이용하는 서비스(BGPalerter 오픈소스, Cloudflare Radar 경로 이벤트 등)로 내 접두사의 원점 변경, 더 구체적 접두사 출현, 예상 밖 상위 AS를 실시간 경보한다.
  - *대응 절차*: 하이재킹 감지 시 ① 더 구체적 접두사 광고로 트래픽 회수(가능한 경우) ② 상위 통신사 NOC와 하이재킹 AS의 상위 제공자에 연락(PeeringDB 연락처) ③ ROA 확인. 사전에 연락 체계와 승인 절차를 갖춰 두어야 분 단위로 대응할 수 있다.
  - *DNS·인증서와의 결합*: 2018년 사례처럼 BGP 하이재킹은 DNS 하이재킹과 TLS 인증서 부정 발급으로 이어질 수 있다. CA의 다중 관점 도메인 검증(MPIC, CA/B 포럼 요구)과 CAA 레코드, 인증서 투명성 로그 감시를 함께 운영한다.
  - *내부 위험*: 대형 사고의 상당수는 공격이 아니라 *설정 실수* 다. 변경 전 자동화된 정책 검증(Batfish 등), 단계적 적용, maximum-prefix, 롤백 계획이 가장 효과적인 방어다.
]

== BGP UPDATE 메시지 해부

BGP의 모든 경로 정보는 UPDATE 메시지 하나에 담긴다. 구조는 다음과 같다.

#table(
  columns: (auto, auto, 1fr),
  [필드], [크기], [내용],
  [Marker], [16 B], [모두 1(0xFF). 역사적 이유로 남음],
  [Length / Type], [2 B / 1 B], [전체 길이(최대 4096, Extended Message RFC 8654로 65535), Type 2],
  [Withdrawn Routes Length + 목록], [가변], [철회할 IPv4 접두사],
  [Path Attributes Length + 속성들], [가변], [각 속성은 Flags(Optional/Transitive/Partial/Extended Length)·Type·Length·Value],
  [NLRI], [가변], [이 속성들을 공유하는 IPv4 접두사 목록],
)

IPv6·VPN·EVPN·FlowSpec 같은 다른 주소 패밀리는 *MP-BGP(RFC 4760)* 의 MP_REACH_NLRI / MP_UNREACH_NLRI 속성 안에 실린다. AFI/SAFI 조합(IPv6 유니캐스트 2/1, VPNv4 1/128, EVPN 25/70 등)으로 구분한다. 하나의 UPDATE에 같은 속성을 공유하는 접두사를 여러 개 담을 수 있어(*속성 패킹*), 속성 종류가 다양할수록 메시지 수가 늘고 수렴이 느려진다. 커뮤니티를 접두사마다 다르게 붙이는 정책이 대형 라우터의 수렴 시간을 늘리는 이유다.

```text
Border Gateway Protocol - UPDATE Message
    Length: 61
    Path attributes
        ORIGIN: IGP
        AS_PATH: 64510 15169   (AS4_PATH 대신 4-byte AS 협상됨)
        NEXT_HOP: 203.0.113.1
        COMMUNITIES: 64510:100
    Network Layer Reachability Information (NLRI)
        8.8.8.0/24
```

속성 오류 처리도 중요한 운영 주제다. 과거 BGP는 잘못된 속성 하나만 받아도 NOTIFICATION을 보내고 세션 전체를 리셋했다. 2009년 한 소규모 AS가 매우 긴 AS_PATH 프리펜딩 경로를 보내자 일부 라우터 구현이 이를 처리하지 못하고 연쇄적으로 세션이 끊긴 사례가 있었다. *RFC 7606(개정된 오류 처리)* 은 대부분의 속성 오류를 "해당 경로만 철회한 것으로 처리(treat-as-withdraw)"하도록 바꿨다. 인터넷 전체를 흔드는 단일 UPDATE를 막는 중요한 개선이다.

== 실습: FRR로 멀티홈 BGP 랩

containerlab으로 고객(AS 64500) 라우터 하나와 두 ISP(AS 64510, 64520), 그리고 두 ISP가 공통으로 연결된 "인터넷" AS 64530을 만든다.

```text
! cust (AS 64500)
router bgp 64500
 bgp router-id 10.255.0.1
 neighbor 203.0.113.1 remote-as 64510
 neighbor 198.51.100.1 remote-as 64520
 address-family ipv4 unicast
  network 192.0.2.0/24
  neighbor 203.0.113.1 route-map ISP-A-IN in
  neighbor 198.51.100.1 route-map ISP-B-IN in
  neighbor 198.51.100.1 route-map PREPEND-B out
  neighbor 203.0.113.1 prefix-list MY-NETS out
  neighbor 198.51.100.1 prefix-list MY-NETS out
  neighbor 203.0.113.1 maximum-prefix 1000
 exit-address-family
!
ip prefix-list MY-NETS seq 10 permit 192.0.2.0/24
route-map ISP-A-IN permit 10
 set local-preference 200
route-map ISP-B-IN permit 10
 set local-preference 100
route-map PREPEND-B permit 10
 set as-path prepend 64500 64500
```

```text
inet# show bgp ipv4 unicast 192.0.2.0/24
Paths: (2 available, best #1)
  64510 64500
    203.0.113.254 from 203.0.113.254 (10.255.0.10)
      Origin IGP, valid, external, best (AS Path)
  64520 64500 64500 64500
    198.51.100.254 from 198.51.100.254 (10.255.0.20)
      Origin IGP, valid, external
```

"인터넷" AS에서는 프리펜딩 때문에 ISP-A 경로가 선택된다. 이제 다음을 실험한다.

+ cust–ISP-A 링크를 끊고 인터넷 AS에서 경로가 ISP-B로 넘어가는 시간을 측정한다. 철회가 전파되는 데 걸리는 시간과 MRAI(Minimum Route Advertisement Interval, eBGP 기본 30초였으나 현대 구현은 0에 가깝게 설정)의 영향을 관찰한다.
+ ISP-A에서 `192.0.2.0/25` 두 개를 광고하게 해 보라(하이재킹 시뮬레이션). 인터넷 AS는 프리펜딩·LOCAL_PREF와 무관하게 더 구체적인 /25를 택한다. 이어 인터넷 AS에 Routinator 대신 FRR의 정적 RPKI 캐시(`rpki` 설정에 로컬 RTR 서버)로 ROA `192.0.2.0/24-24 AS64500` 을 넣고 `match rpki invalid` → deny 정책을 적용하면 /25가 Invalid로 거부되는 것을 확인할 수 있다.
+ cust에서 실수로 ISP-B에서 받은 경로 전체를 ISP-A로 재광고하게 아웃바운드 필터를 지워 보라. maximum-prefix가 ISP-A 측에서 세션을 내리는 것, 그리고 RFC 9234 BGP Role(`neighbor X local-role customer`)을 설정하면 OTC 속성으로 유출이 자동 차단되는 것을 FRR 9.1 이후 버전에서 관찰할 수 있다.

== 커뮤니티 설계

커뮤니티는 BGP 정책을 *데이터로 표현* 하는 도구다. 대형 통신사는 고객이 쓸 수 있는 커뮤니티 목록을 공개(IRR의 remarks, 웹 문서)하고, 고객은 이를 붙여 제공자 망 안에서의 처리를 제어한다.

#table(
  columns: (auto, 1fr),
  [커뮤니티 예(가상의 AS 64510 정책)], [의미],
  [64510:100 / 64510:90], [고객이 LOCAL_PREF를 백업 수준으로 낮춤],
  [64510:2001], [아시아 피어에게만 광고],
  [64510:0], [모든 피어·업스트림에 광고 금지(고객에게만)],
  [64510:3x], [특정 피어 방향 x회 프리펜딩],
  [65535:666 (BLACKHOLE, RFC 7999)], [이 /32를 블랙홀 처리 — DDoS 대응],
  [65535:65281 (NO_EXPORT)], [다른 AS로 전달 금지(RFC 1997 잘 알려진 커뮤니티)],
  [64510:1:65001 (Large Community)], [32비트 ASN 환경에서 "관리자:기능:인자" 구조(RFC 8092, 8195)],
)

자기 망 안에서는 *정보 커뮤니티* 로 경로의 출처(어느 도시의 어느 피어·고객에게서 배웠는가)를 표시해 두면 장애 분석과 정책 적용이 쉬워진다. 들어오는 경로에서 자기 ASN 이름 공간의 커뮤니티를 제거하는 *커뮤니티 위생* 도 필수다. 외부에서 위조한 커뮤니티로 내부 정책(예: 블랙홀)을 트리거할 수 있기 때문이다.

== 인터넷 라우팅 테이블의 현재

#table(
  columns: (auto, 1fr),
  [지표(2025–2026년 공개 측정 기준 대략치)], [의미],
  [IPv4 전역 경로 약 100만 개], [/24 분할 광고와 트래픽 엔지니어링이 증가 요인],
  [IPv6 전역 경로 약 20–25만 개], [빠르게 증가 중],
  [활성 AS 약 7만 5천 개 이상], [32비트 ASN이 신규 할당의 대부분],
  [ROA 커버리지 IPv4 약 56%, IPv6 약 59% (2025.8)], [5년 사이 급증],
)

경로 수 증가는 하드웨어 문제다. 오래된 라우터의 FIB(TCAM) 한계를 넘는 순간 장애가 난다. 2014년 8월 IPv4 경로가 51만 2천 개(일부 장비의 기본 TCAM 할당 한계)를 넘었을 때 여러 통신사에서 장애가 보고되었다("512K Day"). 라우터 도입 시 FIB 용량을 IPv4·IPv6 합산으로 향후 5년치 이상 확보하고, 필요 없다면 *기본 경로 + 부분 테이블* 만 받는 설계를 검토한다. 최근에는 FIB에 실제 트래픽이 가는 경로만 설치하는 *선택적 FIB 설치* 기능도 쓰인다.

```sh
$ birdc show route count
2148210 of 2148210 routes for 1003114 networks in table master4
$ vtysh -c 'show bgp ipv6 unicast summary' | grep -i 'RIB entries'
RIB entries 231884, using 42 MiB of memory
```

#fig("/figures/p02/ch14-rr.svg", [라우트 리플렉터로 iBGP 풀메시를 대체한 구조])

== 최선 경로 선택을 실제 출력으로 따라가기

선택 규칙을 외우는 것보다, 한 접두사에 대한 여러 경로를 놓고 라우터가 *왜* 하나를 골랐는지 출력에서 읽어 내는 능력이 훨씬 중요하다. 다음은 두 트랜짓과 하나의 IX 피어에서 같은 접두사를 받은 FRR 경계 라우터다.

#fig("/figures/p02/ch14-bestpath.svg", [한 접두사에 대한 세 경로와 비교 단계. LOCAL_PREF에서 먼저 갈리고, 같은 LOCAL_PREF끼리는 AS_PATH 길이로 갈린다], width: 92%)

```text
# 예시 출력
r1# show bgp ipv4 unicast 198.51.100.0/24
BGP routing table entry for 198.51.100.0/24, version 912233
Paths: (3 available, best #2, table default)
  64510 64999 64777
    203.0.113.1 from 203.0.113.1 (10.0.0.1)
      Origin IGP, metric 0, localpref 100, valid, external
      Community: 64500:100
      Last update: Tue Nov 24 09:12:01 2026
  64530 64777
    192.0.2.9 from 192.0.2.9 (10.0.0.30)
      Origin IGP, localpref 200, valid, external, best (Local Pref)
      Community: 64500:200
      Last update: Tue Nov 24 08:01:44 2026
  64520 64777
    198.51.100.254 from 198.51.100.254 (10.0.0.20)
      Origin IGP, metric 50, localpref 100, valid, external
      Community: 64500:100
      Last update: Mon Nov 23 22:40:03 2026
```

#table(
  columns: (auto, auto, auto, auto, 1fr),
  [경로], [이웃], [LOCAL_PREF], [AS_PATH 길이], [판정],
  [\#1], [트랜짓 A (64510)], [100], [3], [LOCAL_PREF에서 탈락],
  [\#2], [IX 피어 (64530)], [*200*], [2], [*best (Local Pref)*],
  [\#3], [트랜짓 B (64520)], [100], [2], [LOCAL_PREF에서 탈락. \#2가 없다면 AS_PATH가 짧아 \#1을 이김],
)

FRR과 최신 IOS-XE는 `best (…)` 뒤에 *결정을 내린 단계* 를 표시한다(위의 `Local Pref`). Junos는 `show route 198.51.100.0/24 detail` 의 비활성 경로에 `Inactive reason: Local Preference` 처럼 *진 이유* 를 적는다. 어느 쪽이든 "왜 이 경로인가"를 추측하지 말고 장비에게 물어보는 습관이 중요하다.

```text
# 예시 출력 — Junos
user@r2> show route 198.51.100.0/24 detail | match "AS path|Local|reason|\*BGP"
        *BGP    Preference: 170/-201
                Local AS: 64500 Peer AS: 64530
                AS path: 64530 64777 I
         BGP    Preference: 170/-101
                Inactive reason: Local Preference
                AS path: 64520 64777 I
```

Junos의 `Preference: 170/-201` 에서 두 번째 값은 LOCAL_PREF를 음수로 바꾼 보조 선호도다(값이 작을수록 좋다는 Junos 관례에 맞추기 위해 −(LOCAL_PREF+1)을 쓴다). 이런 벤더 고유 표기는 처음 보면 혼란스럽지만 원리는 같다.

== RPKI 검증기 운영과 라우터 연동

ROV를 하려면 ① RIR 저장소에서 ROA를 내려받아 암호 검증하는 *RP(Relying Party) 소프트웨어*, ② 검증 결과(VRP)를 라우터에 전달하는 *RTR 프로토콜(RFC 8210)*, ③ 라우터의 정책이 필요하다. 대표 RP 구현은 Routinator(NLnet Labs), rpki-client(OpenBSD), FORT(LACNIC/NIC.MX)이며, 최소 두 종류를 서로 다른 서버에서 돌리는 것이 권장된다. 한 구현의 버그나 저장소 접근 장애가 망 전체의 ROV 판단을 흔들지 않게 하기 위해서다.

```sh
# Routinator — RTR 서버(3323/tcp)와 HTTP 상태(8323/tcp)
$ routinator server --rtr 0.0.0.0:3323 --http 0.0.0.0:8323
$ routinator vrps -p 192.0.2.0/24 -o -  # 예시 출력: 특정 접두사의 VRP
ASN,IP Prefix,Max Length,Trust Anchor
AS64500,192.0.2.0/23,24,apnic
$ curl -s localhost:8323/api/v1/validity/AS64500/192.0.2.0/24 | jq .validated_route.validity.state
"valid"
```

```text
! FRR — 두 RTR 캐시, Invalid는 버리고 NotFound는 LOCAL_PREF를 조금 낮춤
rpki
 rpki cache tcp 10.0.9.10 3323 preference 1
 rpki cache tcp 10.0.9.11 3323 preference 2
exit
route-map TRANSIT-IN deny 10
 match rpki invalid
route-map TRANSIT-IN permit 20
 match rpki notfound
 set local-preference 90
route-map TRANSIT-IN permit 30

# Junos
set routing-options validation group RP session 10.0.9.10 port 3323
set routing-options validation group RP session 10.0.9.11 port 3323
set policy-options policy-statement RPKI term inv from validation-database invalid
set policy-options policy-statement RPKI term inv then reject

# BIRD 2
roa4 table r4;
protocol rpki rp1 { roa4 { table r4; }; remote 10.0.9.10 port 3323; retry keep 90; }
filter transit_in { if roa_check(r4, net, bgp_path.last) = ROA_INVALID then reject; accept; }
```

설정 후에는 라우터가 받은 VRP 수와 경로별 판정을 확인한다. 전 세계 VRP는 IPv4·IPv6 합쳐 수십만 개 규모다.

```text
# 예시 출력
r1# show rpki cache-connection
Connected to group 1
rpki tcp cache 10.0.9.10 3323 pref 1 (connected)
rpki tcp cache 10.0.9.11 3323 pref 2 (connected)
r1# show rpki prefix 192.0.2.0/24
Prefix                                   Prefix Length  Origin-AS
192.0.2.0                                   23 -  24        64500
```

#note("RP가 모두 죽으면?")[
  RTR 세션이 끊겨 VRP가 만료되면 라우터는 모든 경로를 NotFound로 본다. Invalid만 버리는 정책이라면 이때 *모든 경로가 허용* 되는 쪽으로 실패(fail-open)하므로 망이 끊기지는 않는다. 반대로 "Valid만 허용" 같은 정책은 RP 장애가 곧 전면 장애다. ROV 정책은 반드시 *Invalid 거부* 로만 구성한다.
]

=== ASPA 검증의 원리

ASPA 검증(SIDROPS 작업반의 draft-ietf-sidrops-aspa-verification, 2026년 11월 현재 RFC 발행 전)은 AS_PATH의 인접한 두 AS 사이마다 "이 관계가 고객→제공자 방향으로 등록되어 있는가"를 묻는다. 고객에게서 받은 경로라면 경로는 원점에서 출발해 *계속 위로만(고객→제공자)* 올라와야 한다. 피어나 제공자에게서 받은 경로라면 *위로 올라갔다가 한 번 정점(peak)을 넘은 뒤 아래로만* 내려와야 한다(골짜기 없는 경로, valley-free). 이 형태를 벗어나면서 그 관계가 ASPA로 명시적으로 부정되면 Invalid, 판단할 ASPA가 없으면 Unknown이다. 2018년 이후 대형 유출의 대부분은 고객 AS가 한 제공자에게서 받은 경로를 다른 제공자에게 넘긴 "골짜기" 형태였으므로, 주요 AS가 ASPA를 등록하면 이런 유출을 원점과 무관하게 걸러 낼 수 있다. Routinator·rpki-client 등 RP 소프트웨어와 일부 라우터 구현(BIRD 등)은 초안 기준의 ASPA를 이미 지원한다.

== BGP 트러블슈팅 흐름

#table(
  columns: (auto, 1fr, 1fr),
  [증상], [확인 명령], [흔한 원인],
  [세션이 Idle/Active], [`show bgp neighbor X`, TCP 179 도달성, `ping` 출발지 지정], [ACL·방화벽, 출발지 주소(update-source), eBGP 멀티홉 TTL, GTSM(RFC 5082) 불일치, AS 번호 오설정],
  [OpenSent → Idle 반복], [NOTIFICATION 코드(`show bgp neighbor` 의 Last reset)], [Capability 불일치, Hold Time, 인증(TCP-AO/MD5) 키],
  [Established인데 경로 0], [`show bgp neighbor X received-routes`(soft-reconfig 필요) / `adj-rib-in`], [인바운드 정책이 전부 거부, eBGP 정책 없음 기본 거부(RFC 8212)],
  [경로는 받았는데 FIB에 없음], [`show bgp <prefix>` 의 valid 여부, 다음 홉 해석], [다음 홉 도달 불가(iBGP next-hop-self 누락), RPKI Invalid],
  [광고가 상대에 안 보임], [`show bgp neighbor X advertised-routes`], [아웃바운드 필터, network 문과 RIB 불일치(정확한 접두사 필요), 상대의 IRR·RPKI 필터],
  [트래픽이 엉뚱한 출구로], [`show bgp <prefix>` best 사유, `traceroute`], [LOCAL_PREF·커뮤니티 정책, 더 구체적 접두사 존재],
)

RFC 8212는 *eBGP 세션에 정책이 없으면 아무 경로도 주고받지 않는다* 를 기본으로 정했다. FRR은 이를 따라 정책 없는 eBGP 이웃을 `(Policy)` 로 표시하고 경로를 교환하지 않으며, 랩에서 "세션은 올라왔는데 경로가 0"인 가장 흔한 이유다(`no bgp ebgp-requires-policy` 로 끌 수 있지만 운영망에서는 권장되지 않는다). 외부 관점 확인에는 RIPE RIS(RIPEstat), RouteViews, bgp.tools, 그리고 각 통신사의 looking glass가 유용하다. 내 접두사가 *다른 AS에서 어떻게 보이는지* 는 내 라우터 출력만으로는 절대 알 수 없다.

== 사례 연구: ROA 누락으로 인한 접근 장애

한 기관이 새 /24 대역을 인터넷에 광고하기 시작했는데, 일부 해외 사용자와 특정 클라우드에서만 접속이 되지 않았다. 공개 BGP 수집기(RIPE RIS)에서 경로를 조회하자 일부 관측점에는 경로가 아예 없었다. 원인은 상위 /22에 대한 기존 ROA(`maxLength 22`)였다. 새로 광고한 /24는 *더 긴 접두사* 라 ROA와 일치하지 않아 RPKI Invalid가 되었고, ROV를 적용한 네트워크들이 버린 것이다.

조치는 /24에 대한 ROA를 추가 발행하는 것이었다(maxLength를 24로 넓히는 대신 정확히 필요한 접두사만). ROA가 전 세계 RP 검증기에 퍼지는 데는 수십 분이 걸렸다. 이 사례 이후 이 기관은 "광고 변경 체크리스트"에 ① ROA 선발행 ② 공개 RPKI 검증 도구(RIPE NCC RPKI Validator 웹, Cloudflare "Is BGP safe yet" 류 서비스, `rpki-client` 결과)로 상태 확인 ③ 광고 후 RIPE RIS/RouteViews 관측 확인을 넣었다.

== 더 읽을거리: 핵심 RFC

#table(
  columns: (auto, 1fr),
  [RFC], [제목·의의],
  [4271 / 4760 / 6793], [BGP-4 / 다중 프로토콜 확장 / 4바이트 ASN],
  [4456 / 7911], [라우트 리플렉터 / Add-Path],
  [1997 / 8092 / 7999], [커뮤니티 / Large Community / BLACKHOLE 커뮤니티],
  [7606 / 8212], [개정 오류 처리 / eBGP 기본 정책 거부],
  [6480 / 6811 / 8210 / 9582], [RPKI 구조 / ROV / RTR / ROA 프로파일],
  [9319], [maxLength 사용 자제 권고],
  [8205 / 9234], [BGPsec / BGP Role·OTC],
  [7908], [경로 유출 정의와 분류],
  [8955], [FlowSpec],
)

== 깊이 읽기: 인터넷 라우팅의 거버넌스

BGP의 보안 문제는 기술만으로 풀리지 않는다. 인터넷에는 중앙 관리자가 없고, 각 AS는 자기 이익과 판단에 따라 필터를 적용하거나 적용하지 않는다. 그래서 라우팅 보안의 진전은 언제나 *기술 + 규범 + 경제적 동기* 의 조합으로 이뤄졌다.

기술 측면에서 RPKI는 수십 년 만에 처음으로 "이 주소의 정당한 원점"을 암호학적으로 확인할 수 있게 했다. 그러나 RPKI의 신뢰 체계는 RIR을 정점으로 하는 중앙화된 구조다. 이는 RIR이나 정부가 특정 주소의 ROA를 철회하거나 변경해 사실상 그 망을 인터넷에서 지울 수 있다는 우려를 낳았다. RPKI 도입 초기 일부 운영자가 신중했던 이유다. 운영 측면에서도 RP 소프트웨어 장애나 RIR 저장소 장애가 ROV를 쓰는 망에 영향을 줄 수 있어, RTR 캐시 이중화와 "RPKI 데이터를 얻지 못하면 NotFound로 처리(fail-open)"하는 설계가 표준이 되었다.

규범 측면에서 *MANRS(Mutually Agreed Norms for Routing Security)* 는 2014년 네트워크 운영자들이 시작하고 인터넷 소사이어티(ISOC)가 지원·운영해 온 이니셔티브로, 통신사·IXP·CDN·클라우드·장비 제조사별로 실천 항목을 정의한다. 네트워크 운영자에게는 ① 필터링(고객 경로 검증) ② 출발지 주소 검증(BCP 38) ③ 운영 연락처 공개(PeeringDB 등) ④ 라우팅 정보의 전역 검증 가능성(IRR·RPKI 등록)을 요구한다. 참여는 자발적이지만, 대형 사업자의 참여가 늘면서 "MANRS를 지키는 망과만 피어링한다"는 시장 압력이 생겼다.

정부와 규제 기관의 역할도 커지고 있다. 미국 FCC는 2024년 6월 광대역 사업자가 RPKI 중심의 BGP 보안 위험 관리 계획을 작성하고, 대형 사업자 9곳은 이를 정기 제출하게 하는 규칙 제정안(NPRM, PS Docket 24-146)을 의결했다. 다만 2026년 11월 현재 최종 규칙으로 채택되었다는 공식 기록은 확인되지 않는다. 미국 백악관 국가사이버국(ONCD)은 2024년 9월 「인터넷 라우팅 보안 강화 로드맵」을 발표해 RPKI를 즉시 도입 가능한 성숙한 수단으로 규정하고, 연방 기관 망의 ROA 발행·ROV 적용과 조달 요건 반영을 권고했다. 유럽에서도 네덜란드 등 일부 국가는 공공 조달 기준에 RPKI를 포함했다. 한국에서도 KISA KRNIC이 회원사를 대상으로 RPKI ROA 발행 서비스를 제공하고 이용을 안내하고 있다. 국가 기반 시설·금융 기관처럼 서비스 가용성이 중요한 조직은 자체 주소의 ROA 발행을 기본 위생 항목으로 관리해야 한다.

경제적 측면에서는 하이재킹과 유출의 *비용* 이 가시화되면서 동기가 생겼다. 대형 클라우드와 CDN이 Invalid 경로를 거부하기 시작하자, ROA를 잘못 관리한 망은 이들 서비스로부터 도달 불가능해지는 "처벌"을 받는다. 반대로 ROA를 정확히 발행한 망은 하이재킹 시 피해를 줄일 수 있다. ROV는 혼자 적용해서는 효과가 제한적이지만(내 망만 Invalid를 버려도 다른 망은 여전히 잘못된 경로를 따른다), 적용하는 망이 많아질수록 모두가 혜택을 본다. 전형적인 공공재 문제이고, 그래서 규범과 조달 기준 같은 외부 압력이 중요하다.

엔지니어 개인이 할 수 있는 일도 분명하다. 내 조직의 주소에 대한 ROA가 정확한지 확인하고, 경계 라우터에 ROV와 고객 필터를 적용하며, 공개 모니터링으로 내 접두사를 감시하고, PeeringDB에 연락처를 최신으로 유지하는 것이다. 이 네 가지만 해도 인터넷 라우팅 보안의 상당 부분이 해결된다. BGP는 신뢰의 프로토콜이고, 그 신뢰는 각 운영자의 성실함으로 지탱된다.

== 점검 질문과 해설

*Q1. 풀 테이블을 받아야 하나, 기본 경로만 받아야 하나?* \
멀티홈에서 회선별 최적 경로 선택이 중요하다면 풀 테이블(또는 상위 사업자 직접 고객 경로 + 기본 경로)이 유리하고, 단순 이중화가 목적이라면 기본 경로만으로 충분하다. 풀 테이블은 라우터 메모리·FIB와 수렴 시간 부담이 크므로 장비 용량과 운영 역량을 함께 고려한다.

*Q2. BGP 세션이 수시로 끊겼다 붙는다(flap). 무엇부터 보나?* \
NOTIFICATION 코드(Hold Timer Expired면 keepalive 손실 — 회선 품질·CPU·CoPP 확인, Cease/Maximum Number of Prefixes면 경로 수 초과), 인터페이스 오류 카운터, MTU(큰 UPDATE가 버려지는 PMTU 문제로 Established 직후 끊기는 경우가 흔하다), 그리고 TCP 재전송을 확인한다.

*Q3. AS_PATH 프리펜딩은 몇 번까지 의미가 있나?* \
보통 2–3회면 대부분의 경로 선택에 영향을 준다. 그 이상은 효과가 거의 없고, 지나치게 긴 AS_PATH는 일부 망에서 필터링되거나 과거처럼 구현 버그를 유발할 수 있다. 확실한 제어가 필요하면 상위 사업자의 커뮤니티를 쓴다.

*Q4. RPKI Invalid를 거부하면 정상 서비스가 끊길 위험은?* \
ROA를 잘못 관리한 망의 경로가 거부되어 그 망에 도달할 수 없게 될 수 있다. 그러나 이는 해당 망이 ROA를 고쳐야 하는 문제이며, 주요 사업자들은 이미 Invalid를 거부하고 있으므로 위험은 이미 현실화되어 있다. 도입 초기에는 Invalid 경로 목록을 모니터링하며 영향을 평가한 뒤 거부 정책을 적용하는 것이 일반적이다.

*Q5. iBGP 세션에 루프백 주소를 쓰는 이유는?* \
물리 인터페이스 주소로 세션을 맺으면 그 링크가 끊길 때 세션도 끊긴다. 루프백은 IGP로 여러 경로를 통해 도달 가능하므로 링크 하나의 장애가 세션에 영향을 주지 않는다. 이를 위해 `update-source loopback0` 과 IGP의 루프백 광고가 필요하다.

== 핵심 용어

#table(
  columns: (auto, 1fr),
  [용어], [정의],
  [AS / ASN], [자율 시스템 / 그 번호],
  [트랜짓 / 피어링], [유상 전체 도달성 구매 / 상호 경로 교환],
  [eBGP / iBGP], [AS 간 / AS 내부 BGP 세션],
  [LOCAL_PREF / MED], [나가는 경로 선호 / 들어오는 입구 힌트],
  [라우트 리플렉터], [iBGP 풀메시를 대체하는 경로 반사 라우터],
  [커뮤니티], [경로에 붙이는 정책 태그],
  [ROA / ROV], [원점 인가 객체 / 원점 검증],
  [경로 유출], [수신한 경로를 정책에 어긋나게 재광고하는 것],
)

== 요약

- 인터넷은 AS들이 트랜짓·피어링 계약에 따라 BGP로 경로를 교환하는 구조다.
- BGP는 TCP 179 위에서 증분 갱신을 하며, Active 상태는 "문제 있음"을 뜻한다.
- 최선 경로는 LOCAL_PREF → AS_PATH 길이 → ORIGIN → MED → eBGP 우선 → IGP 메트릭 순으로 고른다.
- iBGP 풀메시는 라우트 리플렉터로, 경로 다양성은 Add-Path로 보완한다.
- 경계 필터(bogon, 길이, IRR/RPKI 기반 접두사 목록), maximum-prefix, 세션 인증이 운영 위생의 기본이다.
- RPKI ROV는 원점 하이재킹을 막고, ASPA·RFC 9234가 유출과 경로 위조를 겨냥한다. ROA는 광고보다 먼저, maxLength는 최소로.

#exercises(
  [AS 64500이 ISP-A(주)와 ISP-B(백업)에 멀티홈한다. 나가는 트래픽과 들어오는 트래픽을 각각 주 회선으로 유도하는 설정 방법을 서술하라.],
  [iBGP에서 배운 경로를 다른 iBGP 이웃에게 전달하지 않는 규칙의 이유와, 라우트 리플렉터가 루프를 막는 방법을 설명하라.],
  [ROA가 `203.0.113.0/22, maxLength 24, AS64500` 일 때 AS 64666이 `203.0.113.0/24` 를 광고하면 ROV 결과는? AS64500이 `203.0.113.0/25` 를 광고하면?],
  [2008년 YouTube 사건을 ROV가 막을 수 있었는가? 경로 위조 공격은 왜 ROV를 통과하는가?],
  [고객이 실수로 인터넷 전체 경로를 재광고할 때 피해를 막는 제공자 측 설정 세 가지를 들어라.],
)
