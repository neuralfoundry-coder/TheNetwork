#import "/style/theme.typ": *

= DNS·BGP 보안(DNSSEC, RPKI)

#intro[
  - 인터넷의 두 신뢰 기반, DNS와 BGP가 원래 인증 없이 설계된 이유
  - DNS 캐시 오염의 원리와 방어(포트 무작위화, 0x20, DNSSEC)
  - DNSSEC 신뢰 사슬, 키 관리와 롤오버, 운영 실패 사례
  - 암호화 DNS(DoT·DoH·DoQ)와 기업 통제
  - BGP 하이재킹과 경로 누출, 국내 KlaySwap 사례
  - RPKI ROA·ROV, ASPA, BGPsec, RFC 9234, MANRS
]

== 두 개의 약속

인터넷에서 "www.example.kr로 접속한다"는 행위는 두 개의 약속에 기대고 있다. 첫째는 DNS가 그 이름에 대해 *올바른 주소* 를 알려준다는 약속, 둘째는 BGP가 그 주소로 가는 패킷을 *올바른 망* 으로 보낸다는 약속이다. 두 프로토콜 모두 1980년대, 참여자가 서로를 알고 신뢰하던 시절에 설계됐다. 그래서 기본적으로 *응답이나 광고가 진짜인지 검증하지 않는다*.

이 두 약속 중 하나만 깨져도 TLS를 제외한 모든 보안이 무너진다. 그리고 2022년 국내 KlaySwap 사건이 보여주었듯, BGP 하이재킹은 TLS 인증서 발급의 도메인 검증까지 속여 TLS마저 무력화할 수 있다. 이 장은 두 프로토콜의 위협과 이를 보완하기 위해 30년간 쌓아 온 보안 확장을 다룬다.

== DNS에 대한 위협

#table(
  columns: (auto, 1fr, 1fr),
  [위협], [개념], [대표 방어],
  [캐시 오염(poisoning)], [리졸버 캐시에 위조 응답 주입], [소스 포트·ID 무작위화, DNSSEC 검증],
  [도메인 하이재킹], [등록기관 계정 탈취로 NS 변경], [레지스트리 잠금, MFA, 변경 감시],
  [서브도메인 탈취], [삭제된 클라우드 자원을 가리키는 CNAME 재점유], [DNS 레코드 정리 자동화],
  [DNS 터널링], [질의·응답에 데이터 은닉(C2, 유출)], [질의 엔트로피·볼륨 분석, 내부 리졸버 강제],
  [DDoS·증폭], [권한 서버 마비, 반사기로 악용], [애니캐스트, RRL, 개방 리졸버 금지],
  [도청·검열], [평문 질의 관찰·변조], [DoT/DoH/DoQ],
)

=== 캐시 오염의 원리

재귀 리졸버는 권한 서버에 UDP로 질의하고, 첫 번째로 도착한 *맞아 보이는* 응답을 받아들인다. "맞아 보인다"의 조건은 질의 이름·유형 일치, 16비트 트랜잭션 ID 일치, 목적지 포트 일치다. 과거에는 소스 포트가 고정되어 있어 공격자는 ID 65,536개만 맞히면 됐다.

2008년 Dan Kaminsky는 공격자가 존재하지 않는 서브도메인(`random123.bank.kr`)을 반복 질의하게 만들고, 위조 응답의 *추가 섹션* 에 `bank.kr` 의 NS 레코드를 끼워 넣으면 도메인 전체를 탈취할 수 있음을 보였다. TTL 때문에 한 번 실패하면 기다려야 하던 제약이 사라진 것이다. 업계는 긴급 공동 패치로 *소스 포트 무작위화* 를 도입해 추측 공간을 약 2^32로 늘렸다.

이후에도 연구자들은 무작위화를 우회하는 기법을 계속 발표했다. 2020년 *SAD DNS* 는 운영체제의 ICMP 레이트 제한이라는 부채널로 열린 포트를 추론했고, 단편화를 이용해 응답 뒷부분을 바꿔치기하는 기법도 보고됐다. 이런 우회의 공통 교훈은 *추측을 어렵게 만드는 방어는 결국 부채널에 뚫린다* 는 것이다. 근본적 해결은 응답 자체에 암호 서명을 붙이는 것, 즉 DNSSEC이다.

보조 방어로는 다음이 있다.

- *0x20 인코딩*: 질의 이름의 대소문자를 무작위로 섞어 보내고, 응답이 같은 대소문자를 복사했는지 확인
- *DNS Cookies*(RFC 7873): 클라이언트·서버 간 가벼운 인증 토큰
- *bailiwick 검사*: 권한 밖 레코드를 추가 섹션에서 받아들이지 않음
- *TCP 폴백·EDNS 버퍼 1232바이트*: 단편화 회피(2020 DNS Flag Day 권고)

== DNSSEC

=== 레코드와 신뢰 사슬

DNSSEC(RFC 4033–4035)은 각 존이 자신의 레코드 집합(RRset)에 서명하고, 상위 존이 하위 존의 키를 보증하는 구조다.

#table(
  columns: (auto, 1fr),
  [레코드], [역할],
  [DNSKEY], [존의 공개키. 보통 KSK(키 서명 키)와 ZSK(존 서명 키) 두 종류],
  [RRSIG], [RRset에 대한 서명. 유효 시작·만료 시각 포함],
  [DS], [하위 존 KSK의 해시. *상위 존* 에 게시되어 위임을 보증],
  [NSEC / NSEC3], [이름 부재 증명. NSEC3는 해시로 존 열거(zone walking)를 어렵게 함],
  [CDS / CDNSKEY], [하위 존이 상위에 DS 변경을 자동 요청(RFC 7344, 8078)],
)

#fig("/figures/p07/ch56-dnssec.svg", [DNSSEC 신뢰 사슬과 검증 결과의 세 가지 상태])

검증 리졸버는 루트 KSK를 *신뢰 앵커* 로 내장하고, 루트가 서명한 `.kr` 의 DS → `.kr` 의 DNSKEY → `.kr` 이 서명한 `example.kr` 의 DS → `example.kr` 의 DNSKEY → `www.example.kr` A 레코드의 RRSIG 순서로 검증한다. 하나라도 어긋나면 결과는 *Bogus* 이고, 리졸버는 SERVFAIL을 돌려준다.

=== 알고리즘 선택

#table(
  columns: (auto, auto, 1fr),
  [번호], [알고리즘], [권고(RFC 8624 및 후속)],
  [8], [RSA/SHA-256], [널리 쓰임, 응답이 큼],
  [13], [ECDSA P-256/SHA-256], [현재 권장 기본값, 서명 작음],
  [15], [Ed25519], [권장, 지원 확대 중],
  [5, 7], [RSA/SHA-1], [사용 금지(서명 생성 금지)],
)

알고리즘 13으로의 전환은 응답 크기를 줄여 단편화와 증폭 위험을 낮춘다. PQC 서명은 크기가 훨씬 커서 DNSSEC은 PQ 전환에서 가장 어려운 프로토콜 중 하나로 꼽힌다(54장).

=== 권한 서버 설정

```
// BIND 9.18+ : dnssec-policy로 키 생성·롤오버 자동화
dnssec-policy "tn-standard" {
    keys {
        ksk lifetime unlimited algorithm ecdsap256sha256;
        zsk lifetime P90D algorithm ecdsap256sha256;
    };
    nsec3param iterations 0 optout no salt-length 0;   // RFC 9276 권고
    signatures-validity P14D;
    signatures-refresh P5D;
    parent-ds-ttl P1D;
    publish-safety PT1H;
    retire-safety PT1H;
};

zone "example.kr" {
    type primary;
    file "/var/named/example.kr.db";
    dnssec-policy "tn-standard";
    inline-signing yes;
    allow-transfer { key "xfr-key"; };
};
```

=== 검증 리졸버 설정

```
# Unbound: 검증 리졸버
server:
    interface: 10.0.0.53
    access-control: 10.0.0.0/8 allow
    access-control: 0.0.0.0/0 refuse          # 개방 리졸버 금지
    auto-trust-anchor-file: "/var/lib/unbound/root.key"   # RFC 5011 자동 갱신
    harden-dnssec-stripped: yes
    harden-below-nxdomain: yes
    harden-referral-path: yes
    use-caps-for-id: yes                      # 0x20
    qname-minimisation: yes                   # RFC 9156
    aggressive-nsec: yes                      # RFC 8198
    edns-buffer-size: 1232
    val-log-level: 2
    ratelimit: 1000
```

```sh
# 검증 확인: ad 플래그, 고의로 깨진 테스트 도메인은 SERVFAIL
dig +dnssec www.example.kr @10.0.0.53
dig dnssec-failed.org @10.0.0.53        # 기대: SERVFAIL
delv @10.0.0.53 www.example.kr          # 전체 검증 경로 표시
```

=== 키 롤오버와 루트 KSK

DNSSEC 운영의 가장 위험한 순간은 키 교체다. ZSK 교체는 존 내부에서 끝나지만, KSK 교체는 상위 존의 DS를 바꿔야 하므로 TTL과 캐시를 고려한 순서(사전 게시 → DS 교체 → 이전 키 제거)를 지켜야 한다. 순서를 틀리면 그 존 전체가 Bogus가 되어, *검증하는 리졸버를 쓰는 사용자에게만* 사이트가 사라진다. 원인 파악이 어려운 장애다.

루트 KSK는 2018년 10월 처음 교체되었다(KSK-2010 → KSK-2017). 일부 리졸버가 RFC 5011 자동 갱신을 못 해 장애 우려가 컸지만 실제 영향은 제한적이었다. ICANN은 두 번째 교체를 위해 KSK-2024를 생성해 2025년 루트 존에 게시했고, 2026년 10월을 새 키로의 서명 전환 시점으로 계획했다. 운영자는 리졸버의 신뢰 앵커 파일이 자동 갱신되는지, 오래된 장비·컨테이너 이미지에 앵커가 하드코딩되어 있지 않은지 점검해야 한다.

#security("DNSSEC은 무엇을 지키지 않는가")[
  DNSSEC은 *무결성과 출처 인증* 만 제공한다. 질의 내용은 여전히 평문이다(기밀성 없음). 또한 리졸버와 단말 사이의 "마지막 구간"은 보호하지 않는다. 단말이 AD 비트를 그대로 믿는다면, 리졸버까지의 경로가 신뢰할 수 있어야 한다. 그리고 등록기관 계정이 탈취되어 공격자가 DS까지 바꿔버리면 DNSSEC은 공격자의 서명을 정상으로 검증한다. 레지스트리 잠금과 등록기관 MFA는 DNSSEC과 별개로 필수다.
]

== 암호화 DNS

평문 DNS는 경로상의 누구나 관찰하고 변조할 수 있다. 이를 해결하는 세 가지 표준이 있다.

#table(
  columns: (auto, auto, 1fr),
  [프로토콜], [포트], [특징],
  [DoT(RFC 7858)], [TCP 853], [전용 포트 — 네트워크에서 식별·차단 쉬움],
  [DoH(RFC 8484)], [TCP/UDP 443], [HTTPS와 구분 불가 — 브라우저 기본 탑재],
  [DoQ(RFC 9250)], [UDP 853], [QUIC 기반, 낮은 지연, 연결 이동성],
)

기업 보안 관점에서 DoH는 양날의 검이다. 사용자의 프라이버시는 높이지만, 브라우저가 사내 리졸버를 우회해 외부 DoH 서버로 직접 질의하면 *DNS 기반 보안 통제(악성 도메인 차단, 로깅, 터널 탐지)가 무력화* 된다. 악성코드도 DoH로 C2 도메인을 조회한다. 대응 원칙은 다음과 같다.

- 관리 단말의 브라우저·OS 정책으로 사내 리졸버(사내 DoH 포함)를 강제
- 사내 리졸버 자체를 DoT/DoH로 제공해 암호화 이점은 유지
- 알려진 공용 DoH 엔드포인트로의 443 접속을 프록시·방화벽에서 차단
- Mozilla의 canary 도메인(`use-application-dns.net`)으로 브라우저 자동 DoH 비활성화 신호
- Discovery of Designated Resolvers(DDR, RFC 9462)로 사내 암호화 리졸버를 자동 발견하게 함

== BGP에 대한 위협

=== 신뢰 기반 프로토콜

BGP 라우터는 이웃이 광고하는 "프리픽스 P는 AS 경로 X를 거쳐 도달 가능하다"를 기본적으로 믿는다. 누가 그 프리픽스를 광고할 권한이 있는지, 경로가 실제로 존재하는지 검증하지 않는다. 그 결과 두 종류의 사고가 반복된다.

- *하이재킹(hijack)*: 권한 없는 AS가 남의 프리픽스를 광고(출처 위조). 더 구체적인 프리픽스(/24)를 광고하면 최장 일치 원칙에 따라 전 세계가 그쪽으로 간다.
- *경로 누출(route leak)*: AS가 한 상위·피어로부터 받은 경로를 다른 상위·피어에게 재광고(RFC 7908). 대개 설정 실수이며, 트래픽이 작은 망으로 몰려 장애가 난다.

#table(
  columns: (auto, auto, 1fr),
  [연도], [사건], [개요],
  [2008], [파키스탄 텔레콤의 YouTube 하이재킹], [국내 차단 목적의 /24 광고가 상위로 새어 나가 전 세계 YouTube가 약 2시간 중단],
  [2010], [China Telecom 경로 누출], [약 15%의 인터넷 경로가 18분간 해당 AS로 우회],
  [2017], [Rostelecom], [주요 금융·결제 기업 프리픽스 일시 광고],
  [2018], [Amazon Route 53 하이재킹], [DNS 서버 주소 하이재킹으로 암호화폐 지갑 사이트 사용자 탈취],
  [2019], [Verizon 경유 경로 누출], [최적화 장비의 더 구체적 경로가 누출되어 Cloudflare 등 대규모 장애],
  [2022], [KlaySwap(국내)], [카카오 SDK 배포 서버 IP 대역 하이재킹 → 악성 스크립트 → 암호화폐 탈취],
  [2024], [여러 소규모 하이재킹·누출], [RPKI ROV 적용 망에서 피해가 크게 줄어드는 효과가 관측됨],
)

=== KlaySwap 사건

2022년 2월 국내 탈중앙화 거래소 KlaySwap 사용자가 피해를 입은 사건은 BGP 하이재킹이 실제 금전 피해로 이어진 대표 사례다. 공개된 분석에 따르면, 공격자는 국내 한 ISP를 통해 KlaySwap 웹이 불러오던 카카오 SDK 자바스크립트 배포 서버의 IP 대역 중 일부를 더 구체적인 프리픽스로 광고했다. 국내 일부 망의 트래픽이 공격자 서버로 향했고, 공격자는 그 상태에서 *인증서 발급 기관의 HTTP 도메인 검증을 통과해* 해당 도메인의 정상 TLS 인증서까지 발급받았다. 결과적으로 사용자 브라우저는 유효한 HTTPS로 악성 스크립트를 받았고, 이 스크립트가 거래 승인을 조작해 수십억 원 규모의 자산이 탈취됐다.

이 사건의 교훈은 세 가지다.

+ BGP 하이재킹은 *TLS를 우회할 수 있다*. 도메인 검증이 네트워크 경로에 의존하기 때문이다. 이후 CA/B Forum은 여러 네트워크 관점에서 검증하는 *Multi-Perspective Issuance Corroboration(MPIC)* 을 2025년부터 의무화했다.
+ 프리픽스 소유자는 ROA를 등록하고, 망 사업자는 ROV를 적용해야 효과가 있다. 한쪽만으로는 부족하다.
+ 서드파티 스크립트 의존은 공급망 위험이다. Subresource Integrity(SRI)는 이 공격을 막을 수 있었다.

== RPKI

=== ROA와 ROV

RPKI(Resource Public Key Infrastructure, RFC 6480)는 IP 주소와 AS 번호의 할당을 인증서로 증명하는 PKI다. 지역 인터넷 레지스트리(RIR, 한국은 APNIC과 KRNIC)가 루트 역할을 한다. 프리픽스 소유자는 *ROA(Route Origin Authorization)* 를 발행해 "이 프리픽스는 이 AS만, 이 길이까지 광고할 수 있다"고 서명한다.

#fig("/figures/p07/ch56-rpki.svg", [RPKI 객체 배포와 경계 라우터의 ROV 판정])

망 사업자는 *RP(Relying Party) 검증기* 로 전 세계 RPKI 저장소를 가져와 검증된 ROA 목록(VRP)을 만들고, RTR 프로토콜(RFC 8210)로 라우터에 전달한다. 라우터는 수신한 각 경로를 Valid, Invalid, NotFound로 분류하고, Invalid를 폐기한다. 이것이 *ROV(Route Origin Validation)* 다.

2025년 기준 전 세계 IPv4 경로의 절반 이상이 ROA로 보호되고, 주요 글로벌 통신사와 클라우드 사업자 대부분이 ROV를 적용했다. 국내 주요 ISP도 ROV 적용을 확대해 왔다.

=== maxLength의 함정

ROA에 `198.51.100.0/22, maxLength 24` 처럼 넓은 maxLength를 주면, 공격자가 *출처 AS를 위조한 /24* 를 광고하는 것은 막지만(출처 불일치), *자기 AS를 경로 끝에 붙인 위조 경로*(forged-origin) 의 /24 광고는 Valid로 판정될 수 있다. RFC 9319는 실제로 광고하는 프리픽스만 ROA에 넣고 maxLength를 최소화할 것을 권고한다.

=== 구성 예

```
# Routinator(RP) 실행: RTR 서버 3323 포트
routinator --config /etc/routinator.conf server --rtr 10.255.1.10:3323 --http 10.255.1.10:8323
```

```
# BIRD 2.x: ROV 적용
roa4 table r4;
roa6 table r6;

protocol rpki rpki_routinator {
    roa4 { table r4; };
    roa6 { table r6; };
    remote 10.255.1.10 port 3323;
    retry keep 90; refresh keep 900; expire keep 172800;
}

filter peer_in_v4 {
    if (roa_check(r4, net, bgp_path.last) = ROA_INVALID) then {
        print "ROV invalid: ", net, " ", bgp_path;
        reject;
    }
    if (net.len > 24) then reject;            # 너무 구체적인 프리픽스 차단
    accept;
}

protocol bgp upstream1 {
    local as 64500;
    neighbor 192.0.2.1 as 64496;
    local role customer;                      # RFC 9234 역할
    require roles on;
    ipv4 { import filter peer_in_v4; export where proto = "static_own"; };
}
```

```
! FRR: RPKI 및 ROV
rpki
 rpki cache 10.255.1.10 3323 preference 1
exit
route-map RPKI-IN deny 10
 match rpki invalid
route-map RPKI-IN permit 20
router bgp 64500
 neighbor 192.0.2.1 remote-as 64496
 neighbor 192.0.2.1 local-role customer strict
 address-family ipv4 unicast
  neighbor 192.0.2.1 route-map RPKI-IN in
```

RP 검증기는 최소 두 대를 서로 다른 구현(예: Routinator와 rpki-client)으로 운영하는 것이 좋다. 검증기가 모두 죽으면 라우터는 일정 시간 후 VRP를 잃고 모든 경로를 NotFound로 취급한다. 이것은 "실패 시 개방" 동작이어서 서비스 장애는 없지만 보호도 사라진다.

== 경로 위조와 누출에 대한 다음 단계

ROV는 출처만 검증한다. AS 경로 중간을 조작하거나, 정상 출처의 경로를 잘못된 방향으로 누출하는 것은 막지 못한다.

#table(
  columns: (auto, 1fr, 1fr),
  [기술], [검증 대상], [상태(2026)],
  [ROV(RFC 6811)], [출처 AS], [광범위 배포],
  [RFC 9234 역할 + OTC], [BGP 세션 역할(고객·피어·상위)로 누출 방지], [BIRD·FRR 등 구현, 확산 중],
  [ASPA], [각 AS가 자신의 상위 공급자 목록을 서명 → 경로의 valley-free 검증], [IETF 표준화 막바지, RPKI 저장소·검증기 지원 시작],
  [BGPsec(RFC 8205)], [경로상 각 AS가 서명], [성능·점진 배포 문제로 실배포 미미],
  [피어링 필터(IRR 기반)], [고객이 광고 가능한 프리픽스 목록], [기본기, IRR 데이터 품질 문제],
)

RFC 9234는 BGP OPEN 메시지에서 세션의 역할(provider, customer, peer, route-server 등)을 협상하고, 경로에 *OTC(Only To Customer)* 속성을 붙여 고객 방향으로만 전파되어야 할 경로가 상위·피어로 새어 나가는 것을 자동으로 막는다. 설정 몇 줄로 경로 누출의 대표 유형을 차단할 수 있어 비용 대비 효과가 매우 크다.

ASPA(Autonomous System Provider Authorization)는 "AS64500의 상위 공급자는 AS64496과 AS64497뿐"이라는 객체를 RPKI에 등록한다. 수신 측은 AS 경로가 "위로 올라갔다가 아래로 내려오는" 정상 형태(valley-free)를 따르는지 검증해, 누출과 상당수의 경로 위조를 탐지할 수 있다.

== MANRS와 운영 위생

*MANRS(Mutually Agreed Norms for Routing Security)* 는 망 사업자가 지켜야 할 최소 규범이다.

+ *필터링*: 고객·자기 망에서 잘못된 경로 광고 방지(IRR·RPKI 기반 프리픽스 필터)
+ *위조 방지*: BCP38 출발지 검증(55장)
+ *조정*: PeeringDB 등 공개 연락처 유지
+ *전역 검증*: ROA 등록, IRR 객체 관리

#practice("국내 콘텐츠 사업자의 RPKI 도입")[
  한 국내 콘텐츠 사업자는 KlaySwap 사건 이후 자사 IP 대역에 대한 RPKI 도입을 다음 순서로 진행했다. ① APNIC/KRNIC 포털에서 보유 대역 확인, 실제 광고 중인 프리픽스와 출처 AS 목록 정리 ② DDoS 스크러빙 업체가 비상시 대신 광고하는 경우를 고려해 스크러버 AS에 대한 ROA를 미리 발행(가장 많이 빠뜨리는 항목) ③ maxLength를 실제 광고 길이로 최소화 ④ BGP 모니터링 서비스로 자사 프리픽스의 비정상 출처 광고를 실시간 감시 ⑤ 업스트림 ISP 모두에게 ROV 적용 여부를 확인하고, 미적용 사업자에 적용을 요청.
]

#note("BGP 모니터링")[
  RIPE RIS, RouteViews의 공개 수집기 데이터를 이용한 모니터링 서비스(오픈소스 BGPalerter 등)로 자사 프리픽스의 출처 변경, 더 구체적인 프리픽스 등장, 경로 급변을 실시간 경보로 받을 수 있다. 하이재킹은 수 분 단위로 피해가 발생하므로, 탐지와 함께 상위 사업자 연락 절차를 미리 마련해야 한다.
]

== 요약

- DNS와 BGP는 인증 없이 설계되었고, 이 둘이 깨지면 TLS 도메인 검증까지 흔들린다.
- DNS 캐시 오염은 무작위화로 어렵게 만들 수 있지만, 근본 해결은 DNSSEC 서명 검증이다.
- DNSSEC은 무결성만 제공하며, 키 롤오버 실수는 검증 리졸버 사용자에게만 보이는 장애를 만든다.
- 암호화 DNS는 프라이버시를 높이지만 기업은 사내 리졸버 강제 정책이 필요하다.
- BGP 하이재킹·누출은 반복되는 사고이며, KlaySwap 사건은 하이재킹이 TLS 인증서 발급까지 속일 수 있음을 보여줬다.
- RPKI ROA(소유자)와 ROV(사업자)가 함께 있어야 출처 위조를 막는다. maxLength는 최소화한다.
- 경로 누출과 위조에는 RFC 9234 역할·OTC, ASPA가 다음 단계다.

#exercises(
  [소스 포트 무작위화가 적용된 리졸버에서 공격자가 위조 응답을 맞힐 확률을 계산하고, 0x20이 추가될 때 어떻게 바뀌는지 설명하라.],
  [KSK 롤오버에서 DS 교체를 너무 빨리 하면 어떤 리졸버에서 어떤 결과가 나타나는지 TTL을 이용해 설명하라.],
  [사내에서 외부 DoH 사용을 통제하는 방법 네 가지를 비교하고, 각각의 우회 가능성을 평가하라.],
  [ROA 198.51.100.0/22 maxLength 24 상태에서 가능한 forged-origin 하이재킹 시나리오를 설명하고, 권장 ROA 구성을 제시하라.],
  [RFC 9234 OTC 속성이 경로 누출을 막는 과정을 고객–상위–피어 세 AS 예시로 설명하라.],
)
