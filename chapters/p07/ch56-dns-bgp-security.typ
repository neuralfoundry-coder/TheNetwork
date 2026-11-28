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

루트 KSK는 2018년 10월 11일 처음 교체되었다(KSK-2010 → KSK-2017). 일부 리졸버가 RFC 5011 자동 갱신을 못 해 장애 우려가 컸지만 실제 영향은 제한적이었다. 두 번째 교체도 같은 방식으로 진행되었다. ICANN은 2024년 키 의식에서 KSK-2024를 생성했고, 2025년 1월 11일 루트 존 DNSKEY 집합에 게시해 RFC 5011의 대기 기간(hold-down, 30일)을 충분히 넘기도록 했다. 그리고 *2026년 10월 11일 14:00 UTC* 루트 존의 DNSKEY 집합 서명이 KSK-2024로 전환되었다. ICANN은 10월 15일 "계획대로 완료되었다"고 발표했으며, 광범위한 장애 징후는 관측되지 않았고 일부 시스템의 문제 보고는 연관 여부를 조사 중이라고 밝혔다. 전환 전 집계에서 보고하는 리졸버의 95% 이상이 이미 KSK-2024를 신뢰 앵커로 받아들인 상태였다. 남은 단계는 KSK-2017에 REVOKE 비트를 붙여 게시하는 폐기 절차로, 2027년 1월로 예정되어 있다.

#fig("/figures/p07/ch56-ksk-timeline.svg", [루트 KSK-2017 → KSK-2024 롤오버 일정. 서명 전환은 2026년 10월 11일 완료되었다])

운영자에게 이 일정이 주는 점검 항목은 분명하다. 첫째, 리졸버의 신뢰 앵커 파일(`root.key`, BIND의 `managed-keys` 데이터베이스)에 키 태그 38696(KSK-2024)이 들어 있는지 확인한다. 둘째, 오래된 어플라이언스나 컨테이너 이미지처럼 앵커가 이미지에 *구워져* 자동 갱신이 불가능한 장비를 찾는다. 이런 장비는 2026년 10월 11일 이후 모든 서명된 응답을 Bogus로 판정했을 것이다. 셋째, 2027년 1월 REVOKE 게시 이후 KSK-2017(키 태그 20326)이 앵커 목록에서 정상적으로 빠지는지 확인한다.

```sh
# 리졸버가 알고 있는 루트 앵커 확인
unbound-anchor -l                         # 또는 cat /var/lib/unbound/root.key
rndc managed-keys status                  # BIND: 각 키의 상태와 다음 갱신 시각
dig . DNSKEY +multi | grep -E "key id|KSK" # 루트 존에 게시된 키 태그 확인
```

#security("DNSSEC은 무엇을 지키지 않는가")[
  DNSSEC은 *무결성과 출처 인증* 만 제공한다. 질의 내용은 여전히 평문이다(기밀성 없음). 또한 리졸버와 단말 사이의 "마지막 구간"은 보호하지 않는다. 단말이 AD 비트를 그대로 믿는다면, 리졸버까지의 경로가 신뢰할 수 있어야 한다. 그리고 등록기관 계정이 탈취되어 공격자가 DS까지 바꿔버리면 DNSSEC은 공격자의 서명을 정상으로 검증한다. 레지스트리 잠금과 등록기관 MFA는 DNSSEC과 별개로 필수다.
]

=== 부재 증명: NSEC, NSEC3, 그리고 RFC 9276

"그런 이름은 없다"는 응답(NXDOMAIN)과 "이름은 있지만 그 유형은 없다"는 응답(NODATA)에도 서명이 필요하다. 그렇지 않으면 공격자는 서명된 존에 대해서도 위조된 부재 응답을 보내 서비스를 지울 수 있다. 문제는 서명이 오프라인으로 미리 만들어진다는 점이다. 존재하지 않는 이름은 무한하므로 하나하나에 서명할 수 없다. NSEC은 존의 이름을 정렬해 "a.example.kr 다음 이름은 m.example.kr이다"라는 *구간* 에 서명하는 방식으로 이 문제를 풀었다. 질의한 이름이 그 구간 안에 있으면 부재가 증명된다.

부작용은 *존 열거(zone walking)* 다. NSEC 사슬을 따라가면 존의 모든 이름을 얻을 수 있다. NSEC3(RFC 5155)는 이름 대신 소금(salt)을 더해 반복 해시한 값을 정렬하고 그 구간에 서명한다. 하지만 해시는 오프라인 사전 공격으로 대부분 복원되므로, NSEC3의 열거 방지 효과는 생각보다 작다. 반면 반복 횟수가 크면 *검증 리졸버* 가 부재 응답마다 수백 번 해시를 계산해야 해 서비스 거부의 지렛대가 된다.

RFC 9276(2022)은 이 비대칭을 정리해 다음을 권고한다.

#table(
  columns: (auto, auto, 1fr),
  [매개변수], [권고값], [이유],
  [추가 반복(iterations)], [0], [반복은 열거 방지에 거의 기여하지 않고 검증 비용만 늘림],
  [소금(salt)], [없음(길이 0)], [존마다 다른 소금은 이미 존 이름이 그 역할을 함, 재서명 부담만 증가],
  [opt-out], [대규모 위임 존(TLD) 외에는 사용하지 않음], [서명되지 않은 위임을 끼워 넣을 여지],
  [리졸버 측], [반복이 일정 수(예: 100, 구현별 상이) 초과 시 Insecure 또는 SERVFAIL 처리], [자원 고갈 방지],
)

열거 방지가 실제로 중요하다면 NSEC3보다 *온라인 서명 기반의 거짓 응답*(compact denial, "black lies")이 효과적이다. 질의 시점에 질의 이름 바로 뒤의 가짜 이름까지만 덮는 NSEC 레코드를 만들어 서명하는 방식으로, Cloudflare 등 대형 권한 서비스가 쓴다. 대신 서명 키가 온라인 서버에 있어야 하므로 키 보호 요구 수준이 달라진다.

=== 알고리즘 롤오버

RSA(8)에서 ECDSA(13)로 옮기는 *알고리즘 롤오버* 는 일반 KSK 롤오버보다 까다롭다. RFC 6840은 "존의 DNSKEY 집합에 있는 모든 알고리즘으로 모든 RRset에 서명이 있어야 한다"고 요구하므로, 새 알고리즘의 서명을 먼저 존 전체에 퍼뜨린 *뒤에야* 새 DNSKEY를 게시할 수 있다(RFC 6781의 보수적 절차). 순서는 다음과 같다.

+ 새 알고리즘으로 모든 RRset에 RRSIG를 추가한다(아직 DNSKEY는 게시하지 않음). 기존 RRSIG의 TTL만큼 기다린다.
+ 새 KSK·ZSK를 DNSKEY 집합에 게시한다. DNSKEY TTL만큼 기다린다.
+ 상위 존의 DS를 새 KSK의 것으로 교체한다. 상위 DS TTL만큼 기다린다.
+ 이전 DNSKEY를 제거하고, DNSKEY TTL만큼 기다린 뒤 이전 알고리즘의 RRSIG를 제거한다.

BIND 9.18 이후의 `dnssec-policy` 는 이 절차를 상태 기계로 자동 수행한다. 정책의 `algorithm` 만 바꾸고 `rndc reconfig` 하면, 각 단계의 대기 시간을 존의 TTL과 `publish-safety` 등으로 계산해 진행한다. 단, 3단계의 DS 교체는 상위 존이 해 주어야 하므로, 운영자가 `rndc dnssec -checkds published` 로 알려주거나 아래의 CDS 자동화를 쓴다.

```sh
# 롤오버 진행 상태 확인 (BIND)
rndc dnssec -status example.kr
# 등록기관 포털에서 DS를 바꾼 뒤 BIND에 알림
rndc dnssec -checkds -key 31406 published example.kr
rndc dnssec -checkds -key 12345 withdrawn example.kr
```

=== CDS·CDNSKEY 자동화

KSK 롤오버 사고의 대부분은 사람이 등록기관 웹 포털에서 DS를 복사·붙여넣는 과정에서 생긴다. RFC 7344와 8078은 하위 존이 자기 존에 *CDS*(원하는 DS)와 *CDNSKEY* 를 게시하고, 상위 존(레지스트리)이 이를 주기적으로 조회해 DS를 갱신하는 방법을 정의했다. 하위 존의 기존 KSK로 서명된 CDS만 받아들이므로, 한 번 DNSSEC이 켜진 뒤의 롤오버는 사람 개입 없이 안전하게 진행된다. 특별 레코드 `CDS 0 0 0 00` 은 "DNSSEC을 끄고 DS를 지워 달라"는 요청이다.

처음 DNSSEC을 켤 때(부트스트랩)에는 신뢰할 기존 키가 없다는 닭과 달걀 문제가 있다. RFC 9615(2024)는 권한 서버 운영자의 서명된 존 아래 `_dsboot` 이름에 CDS를 게시해 이를 해결하는 *인증된 부트스트랩* 을 정의했다. 레지스트리의 CDS 처리 지원은 TLD마다 다르다. `.ch`, `.cz`, `.se` 등 일부 ccTLD가 적극적으로 지원하며, `.kr` 의 지원 여부는 KISA의 최신 안내를 확인해야 한다.

```
dnssec-policy "tn-auto" {
    keys { csk lifetime P1Y algorithm ecdsap256sha256; };   // KSK+ZSK 통합 CSK
    cds-digest-types { 2; };                 // SHA-256 CDS만 게시
    nsec3param iterations 0 optout no salt-length 0;
};
zone "example.kr" {
    type primary; file "example.kr.db";
    dnssec-policy "tn-auto";
    parental-agents { 203.0.113.53; };       // 상위 권한 서버: DS 반영 여부 자동 확인
    checkds explicit;
};
```

=== KeyTrap: 검증 자체가 공격 표면이 되다

2024년 2월 공개된 *KeyTrap*(CVE-2023-50387)은 DNSSEC 검증 알고리즘의 설계 수준 약점이었다. RFC 4035는 견고성을 위해 "가능한 키와 서명 조합을 모두 시도하라"는 취지로 쓰였고, 거의 모든 검증 리졸버가 이를 충실히 구현했다. 공격자는 자기 존에 *같은 키 태그를 가진* DNSKEY 수십 개와 RRSIG 수십 개를 게시한다(키 태그는 16비트 체크섬이라 충돌을 만들기 쉽다). 리졸버는 모든 키 × 모든 서명 조합을 검증하느라, 단 하나의 응답에 수십만\~수백만 번의 서명 검증을 수행한다. 연구진은 패킷 하나로 주요 리졸버를 수 분에서 수 시간 마비시킬 수 있음을 보였다. 함께 공개된 *NSEC3 반복 해시* 변종이 CVE-2023-50868이다.

#table(
  columns: (auto, 1fr),
  [구현], [대응(2024년 2월 전후 패치)],
  [BIND 9], [9.16.48·9.18.24·9.19.21 이상, 검증 작업량 상한],
  [Unbound], [1.19.1 이상, 응답당 검증 시도 제한],
  [PowerDNS Recursor], [4.8.6·4.9.3·5.0.2 이상],
  [Knot Resolver], [5.7.1 이상],
  [공용 리졸버], [Google·Cloudflare 등이 공개 전 비공개 조율로 선제 적용],
)

교훈은 *표준의 "관대하게 받아들여라" 원칙이 자원 고갈 공격의 문이 될 수 있다* 는 것이다. 패치된 리졸버는 응답당 시도할 키·서명 조합과 해시 연산 수에 상한을 두고, 이를 넘으면 SERVFAIL로 끝낸다. 운영자는 사내 리졸버 버전이 위 기준 이상인지, 그리고 어플라이언스 내장 리졸버(방화벽·UTM의 DNS 프록시)도 패치되었는지 확인해야 한다.

=== 검증 실패 문제 해결

"특정 사이트가 우리 회사에서만 안 열린다"는 신고가 오고, 사내 리졸버가 DNSSEC 검증을 한다면 먼저 DNSSEC을 의심한다. 순서는 다음과 같다.

```sh
# 1) 검증 리졸버에서 SERVFAIL인지, 검증을 끄면 응답이 오는지
dig www.example.kr @10.0.0.53            # status: SERVFAIL
dig +cd www.example.kr @10.0.0.53        # CD(Checking Disabled)로 정상 응답 → DNSSEC 문제 확정

# 2) delv로 어느 단계에서 깨졌는지
delv @10.0.0.53 www.example.kr +vtrace
#  ;; validating example.kr/DNSKEY: no valid signature found
#  ;; resolution failed: broken trust chain

# 3) 상위 DS와 하위 DNSKEY 키 태그 대조
dig +short example.kr DS @a.dns.kr       # 31406 13 2 ...
dig +multi example.kr DNSKEY @ns1.example.kr | grep "key id"   # 12345만 존재 → 불일치

# 4) 서명 만료 확인
dig +dnssec example.kr SOA @ns1.example.kr | grep RRSIG   # 만료 시각이 과거인지
```

흔한 원인은 세 가지로 수렴한다. *DS 불일치*(KSK를 바꿨는데 DS를 안 바꾸었거나 그 반대), *서명 만료*(서명 서버가 멈추었거나 inline-signing 재서명 실패), *부분 서명*(여러 권한 서버 중 일부만 서명된 존을 받음, 존 전송 실패나 멀티 공급자 구성 오류)이다. DNSViz 같은 시각화 도구는 위 과정을 한 화면에 보여 준다. 리졸버에서 당장 서비스를 살려야 한다면 해당 도메인에 *부정 신뢰 앵커(NTA, RFC 7646)* 를 걸어 한시적으로 검증을 끈다. NTA는 반드시 만료 시각을 두고, 상대 존 운영자에게 연락한다.

```sh
rndc nta -lifetime 1d example.kr                 # BIND
unbound-control insecure_add example.kr          # Unbound (해제: insecure_remove)
```

=== 국내 현황: .kr DNSSEC

`.kr` 은 KISA가 운영하며, 2010년대 초 루트와 연결되는 DNSSEC 서명을 도입했다. 상위 쪽은 준비되어 있지만 *하위 도메인의 서명 비율은 낮은 편* 이라는 것이 여러 측정의 공통된 결과다. 서명하려면 등록기관이 DS 등록을 지원해야 하고, DNS 호스팅 사업자가 서명 기능을 제공해야 하는데, 국내 등록·호스팅 시장에서 이 지원이 고르지 않았기 때문이다. 검증 측도 마찬가지로, 국내 주요 ISP 리졸버의 검증 적용 비율은 해외 공용 리졸버보다 낮다는 측정이 반복되어 왔다(APNIC Labs가 국가별 검증 비율을 공개한다). 정확한 수치는 시점에 따라 크게 달라지므로 실무에서는 APNIC Labs와 KISA의 최신 통계를 직접 확인하는 것이 좋다.

#practice("도메인 하이재킹: 공격 → 탐지 → 대응")[
  *공격.* 공격자가 피싱으로 한 기업 DNS 담당자의 등록기관 계정을 탈취한다(2018–2019년 *DNSpionage*·*Sea Turtle* 캠페인이 정부·통신 기관을 상대로 이 방식을 썼다). 공격자는 NS를 자기 서버로 바꾸고, 메일·VPN 호스트 이름에 대해서만 자기 IP를 돌려주며 나머지는 원래 값을 중계해 눈에 띄지 않게 한다. 이어 ACME 도메인 검증으로 정상 인증서를 받아 VPN·웹메일 로그인을 가로챈다. DNSSEC이 켜져 있어도, 계정을 쥔 공격자가 DS를 지우거나 자기 키로 바꾸면 검증은 통과한다.

  *탐지.* ① 레지스트리 WHOIS·RDAP의 NS·DS 변경을 주기적으로 대조하는 감시(가장 빠른 신호) ② 인증서 투명성(CT) 로그에서 자사 도메인에 대해 평소 쓰지 않는 CA·시점의 발급 경보 ③ 외부 여러 지점에서의 권한 응답 모니터링 ④ 등록기관 계정의 로그인·변경 알림 메일. CAA 레코드가 있어도 공격자가 DNS 자체를 장악했으면 CAA도 바꿀 수 있다는 점을 기억한다.

  *대응.* 등록기관에 즉시 연락해 NS·DS를 원복하고 계정을 회수한다. 원복 후에도 리졸버 캐시에 위조 NS가 TTL만큼 남으므로 영향 시간을 TTL 기준으로 산정한다. 공격 기간에 발급된 인증서를 CT에서 모두 찾아 CA에 폐기를 요청하고, 그 기간에 노출되었을 수 있는 계정 비밀번호·세션을 일괄 초기화한다.

  *예방.* 레지스트리 잠금(registry lock: 변경 시 레지스트리가 대면·전화로 확인), 등록기관 계정의 FIDO2 MFA와 공유 계정 금지, CAA의 `accounturi`(RFC 8657)로 특정 ACME 계정만 발급 허용, NS·DS 변경 감시 자동화.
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

주요 글로벌 통신사와 클라우드 사업자 대부분이 ROV를 적용했고, 국내 주요 ISP도 적용을 확대해 왔다. 구체적 현황은 뒤의 도입 현황에서 다룬다.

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

=== RPKI 저장소와 배포: rsync에서 RRDP로

ROA는 한곳에 모여 있지 않다. 다섯 RIR의 신뢰 앵커(TA) 아래로 자원 인증서가 위임되고, 각 인증서 소유자는 자기 *발행 지점(publication point)* 에 ROA, 매니페스트(그 지점의 모든 파일과 해시 목록), CRL을 게시한다. RP 검증기는 다섯 TAL(Trust Anchor Locator) 파일에서 출발해 트리를 따라 내려가며 수만 개의 객체를 내려받고 서명·매니페스트·유효기간을 검증한 뒤 VRP를 만든다.

#table(
  columns: (auto, 1fr, 1fr),
  [항목], [rsync], [RRDP(RFC 8182)],
  [전송], [rsync 프로토콜(TCP 873)], [HTTPS 위의 XML 스냅숏과 델타],
  [확장성], [서버 측 CPU 부담, CDN 활용 어려움], [정적 파일이라 CDN 배포 용이],
  [현재 위치], [폴백 수단(RFC 8182bis 논의에서 축소 방향)], [사실상 기본],
  [위험], [느린 저장소가 검증기 전체를 지연], [거대·악의적 스냅숏으로 검증기 자원 고갈],
)

검증기 자체가 공격 표면이라는 점도 연구로 드러났다. 의도적으로 느리거나 무한히 깊은 저장소를 만들어 검증기를 멈추게 하는 공격이 보고되었고, 각 구현은 시간 제한과 크기 제한으로 대응했다. *위임 CA(delegated)* 대신 RIR 포털에서 ROA를 만드는 *호스팅 RPKI* 를 쓰면 운영 부담이 가장 적다. 자체 발행 지점을 운영하는 위임 CA는 그 서버가 죽으면 자기 ROA가 결국 만료되어 사라진다는 점을 감당해야 한다.

국내에서는 KISA의 KRNIC이 APNIC의 국가 인터넷 레지스트리(NIR)로서 국내 주소 보유 기관의 RPKI 서비스를 제공한다. 보유 기관은 KRNIC의 자원 관리 시스템에서 ROA를 생성할 수 있으며, KlaySwap 사건 이후 국내 ROA 등록을 늘리기 위한 안내와 교육이 이어졌다.

=== 검증기 운영: rpki-client와 Routinator

```sh
# OpenBSD 계열 rpki-client: 주기적 실행형, 결과를 파일로 출력
rpki-client -j -c -o /var/db/rpki-client      # JSON·CSV 출력
# 이를 RTR로 내보내는 별도 데몬(StayRTR 등)
stayrtr -cache /var/db/rpki-client/json -bind 10.255.1.11:3323

# Routinator: 특정 프리픽스의 판정 확인
routinator vrps --format csv | grep 198.51.100
routinator validate --asn 64500 --prefix 198.51.100.0/24
#  198.51.100.0/24 => AS64500: valid
```

두 구현을 함께 쓰면 한쪽의 버그나 저장소 처리 차이로 VRP가 비정상적으로 줄어드는 사고를 막을 수 있다. 라우터에서 두 RTR 캐시를 모두 연결하고, VRP 개수가 평소보다 크게 줄면 경보가 울리도록 감시한다(예: Routinator의 Prometheus 지표 `routinator_vrps_total`).

=== Junos의 ROV 정책

```
routing-options {
    validation {
        group rpki { session 10.255.1.10 { port 3323; refresh-time 300; } 
                     session 10.255.1.11 { port 3323; } }
    }
}
policy-options {
    policy-statement RPKI-IN {
        term invalid { from { protocol bgp; validation-database invalid; }
                       then { validation-state invalid; reject; } }
        term valid   { from { protocol bgp; validation-database valid; }
                       then { validation-state valid; next policy; } }
        term unknown { from { protocol bgp; validation-database unknown; }
                       then { validation-state unknown; next policy; } }
    }
}
protocols { bgp { group upstream { import [ RPKI-IN CUST-PREFIX-FILTER ]; } } }
```

판정 결과를 바로 폐기하지 않고 먼저 *태깅만* 하는 단계적 도입이 안전하다. 한두 주 동안 Invalid로 분류되는 경로의 목록을 보고, 그중 자사·주요 고객의 것이 없는지(즉 ROA가 잘못 만들어진 정상 경로가 없는지) 확인한 뒤 거부로 바꾼다. 실제로 ROV 도입 초기에는 Invalid 경로의 상당수가 공격이 아니라 *소유자 스스로 잘못 만든 ROA* (maxLength 누락, 새 AS로 이전하면서 ROA 미갱신)였다.

=== 도입 현황

ROA 커버리지는 꾸준히 늘었다. NIST RPKI Monitor 등 공개 측정에 따르면 2024년 무렵 전 세계 IPv4 프리픽스의 절반 정도가 Valid 상태였고, 그 뒤로도 증가했다. ROV 적용 측은 측정이 더 어렵지만, 대형 통신사(Tier-1 다수)와 주요 클라우드·CDN이 Invalid 경로를 폐기하면서 *Invalid 경로가 전파되는 범위* 자체가 크게 줄었다. 이 효과 때문에 ROV를 하지 않는 망도 상위 사업자 덕분에 간접 보호를 받는 경우가 많다. 다만 국가·지역별 편차가 크고, 측정 방법(데이터 평면 측정인지 제어 평면 측정인지)에 따라 수치가 달라지므로 특정 비율을 인용할 때는 측정 출처와 시점을 함께 밝혀야 한다.

== 경로 위조와 누출에 대한 다음 단계

ROV는 출처만 검증한다. AS 경로 중간을 조작하거나, 정상 출처의 경로를 잘못된 방향으로 누출하는 것은 막지 못한다.

#table(
  columns: (auto, 1fr, 1fr),
  [기술], [검증 대상], [상태(2026)],
  [ROV(RFC 6811)], [출처 AS], [광범위 배포],
  [RFC 9234 역할 + OTC], [BGP 세션 역할(고객·피어·상위)로 누출 방지], [BIRD·FRR 등 구현, 확산 중],
  [ASPA], [각 AS가 자신의 상위 공급자 목록을 서명 → 경로의 valley-free 검증], [IETF 드래프트(2026년 11월 기준 RFC 미발행), 검증기·BIRD 등 실험적 지원],
  [BGPsec(RFC 8205)], [경로상 각 AS가 서명], [성능·점진 배포 문제로 실배포 미미],
  [피어링 필터(IRR 기반)], [고객이 광고 가능한 프리픽스 목록], [기본기, IRR 데이터 품질 문제],
)

RFC 9234는 BGP OPEN 메시지에서 세션의 역할(provider, customer, peer, route-server 등)을 협상하고, 경로에 *OTC(Only To Customer)* 속성을 붙여 고객 방향으로만 전파되어야 할 경로가 상위·피어로 새어 나가는 것을 자동으로 막는다. 설정 몇 줄로 경로 누출의 대표 유형을 차단할 수 있어 비용 대비 효과가 매우 크다.

ASPA(Autonomous System Provider Authorization)는 "AS64500의 상위 공급자는 AS64496과 AS64497뿐"이라는 객체를 RPKI에 등록한다. 수신 측은 AS 경로가 "위로 올라갔다가 아래로 내려오는" 정상 형태(valley-free)를 따르는지 검증해, 누출과 상당수의 경로 위조를 탐지할 수 있다.

=== RFC 9234 OTC의 동작

RFC 9234 이전에는 누출 방지가 운영자가 직접 다는 커뮤니티 태그와 출력 필터에 의존했다. 실수 한 번이면 필터가 빠진다. RFC 9234는 이것을 프로토콜 동작으로 옮겼다.

+ OPEN 메시지의 *BGP Role* 능력으로 양쪽이 역할을 선언한다. 한쪽이 provider면 반대쪽은 customer여야 하고, peer–peer, rs–rs-client 짝만 허용된다. 불일치면 `strict` 설정에서 세션 자체를 맺지 않는다.
+ provider·peer·route-server에게서 받은 경로에 OTC 속성이 없으면, 수신 측이 상대 AS 번호로 OTC를 붙인다. "이 경로는 이제 고객에게만 보낼 수 있다"는 표시다.
+ OTC가 붙은 경로는 provider·peer에게 보내지 않는다(출력 규칙).
+ customer에게서 받은 경로에 OTC가 이미 붙어 있다면, 그 고객이 위에서 받은 것을 다시 올려 보낸 것이므로 *누출* 로 판정하고 거부한다. peer에게서 받은 경로의 OTC 값이 그 peer의 AS가 아니어도 누출이다.

이 규칙은 경로가 여러 AS를 지나도 속성으로 따라다니므로, 누출을 일으킨 AS가 RFC 9234를 지원하지 않아도 그 위쪽의 지원 AS가 잡아낼 수 있다. Junos는 `bgp-role`, Cisco IOS XR와 Nokia SR OS도 근래 릴리스에서 지원을 추가했다(지원 버전은 벤더 문서로 확인).

#fig("/figures/p07/ch56-aspa.svg", [valley-free 원칙과 경로 누출. OTC와 ASPA가 각각 누출을 판정하는 지점])

=== ASPA 검증 알고리즘

ASPA 객체는 "고객 AS → 그 AS가 허락한 상위 공급자 집합"이다. 수신 측은 받은 AS 경로의 각 인접 쌍 (AS#sub[i], AS#sub[i+1])에 대해, AS#sub[i]의 ASPA가 있으면 AS#sub[i+1]이 그 공급자 집합에 있는지를 *Provider+*, *Not Provider+*, *No Attestation* 으로 판정한다. 그리고 경로가 출처에서 "올라가는 구간 → (최대 한 번의 피어 구간) → 내려오는 구간" 형태로 설명될 수 있는지를 본다.

#table(
  columns: (auto, 1fr, 1fr),
  [수신 위치], [검증 방식], [의미],
  [고객·피어로부터 수신(상향 검증)], [경로 전체가 출처부터 상향으로만 이어져야 함], [고객이 위에서 받은 경로를 올려 보내면 Invalid],
  [상위로부터 수신(하향 검증)], [위로 올라갔다 내려온 형태 하나로 설명 가능해야 함], [중간에 골짜기(내려왔다 다시 올라감)가 있으면 Invalid],
  [결과], [Valid / Invalid / Unknown], [Unknown은 ASPA 미등록 AS가 있어 판단 불가],
)

ASPA의 장점은 BGPsec과 달리 *라우터가 실시간 서명 검증을 하지 않는다* 는 점이다. ROA처럼 RP 검증기가 객체를 모아 RTR(버전 2, ASPA PDU 추가)로 라우터에 전달하고, 라우터는 표 조회만 한다. 또한 부분 배포에서도 이득이 있다. 내 AS만 ASPA를 등록해도 내 경로를 누출하거나 내 AS를 끼워 넣은 위조 경로의 일부를 다른 망이 걸러낼 수 있다.

표준화 상태는 아직 진행형이다. 2026년 11월 현재 ASPA 객체 프로파일(draft-ietf-sidrops-aspa-profile)과 검증 절차(draft-ietf-sidrops-aspa-verification)는 IETF SIDROPS 워킹그룹의 인터넷 드래프트이며, 검증 문서는 워킹그룹 합의 후 IESG 제출을 기다리는 단계로 보인다. 그럼에도 RIPE NCC 등 일부 RIR 포털이 ASPA 객체 생성을 시범 제공하고, rpki-client·Routinator·BIRD·OpenBGPD 등이 드래프트 기준으로 구현을 마쳐 실험적 배포가 이루어지고 있다.

```
# BIRD 2.16+ (드래프트 기준 ASPA 지원)
aspa table at;
protocol rpki rpki1 { roa4 { table r4; }; aspa { table at; }; remote 10.255.1.10 port 3323; }
filter from_customer {
    if aspa_check_upstream(at) = ASPA_INVALID then reject;
    accept;
}
filter from_provider {
    if aspa_check_downstream(at) = ASPA_INVALID then reject;
    accept;
}
```

=== 기술 비교

#table(
  columns: (auto, auto, auto, auto, 1fr),
  [기술], [출처 위조], [경로 누출], [경로 위조], [배포 부담],
  [IRR 필터], [부분], [부분], [불가], [낮음, 데이터 품질에 좌우],
  [ROV], [차단], [불가], [불가(forged-origin은 maxLength로 완화)], [중간: 검증기·RTR],
  [RFC 9234 OTC], [불가], [차단(인접 지원 시)], [불가], [매우 낮음: 설정 몇 줄],
  [ASPA], [불가], [차단], [상당 부분 탐지], [중간: ROV 인프라 재사용],
  [BGPsec], [차단], [불가(누출은 정상 서명 경로)], [차단], [매우 높음: 라우터 서명·경로 전체 배포 필요],
)

#practice("BGP 하이재킹: 공격 → 탐지 → 대응")[
  *상황.* 자사(AS64500)가 203.0.113.0/22를 광고하고 ROA(maxLength 22)를 등록했다. 새벽 3시, 해외의 한 AS가 203.0.113.0/24를 자기 출처로 광고하고, ROV를 하지 않는 몇몇 망이 이를 받아들인다. KlaySwap 사건처럼 공격자는 그 /24 안의 웹 서버 주소로 오는 트래픽을 받아 인증서까지 발급받으려 한다.

  *탐지.* BGPalerter가 RIS 실시간 스트림에서 "새로운 더 구체적 프리픽스, 출처 불일치, RPKI Invalid" 경보를 몇 분 안에 띄운다. 동시에 CT 로그 감시에서 자사 도메인의 낯선 인증서 발급이 보이면 공격 의도가 확실해진다. RIPEstat의 BGPlay, 공개 Looking Glass로 어느 망이 공격 경로를 선택했는지 확인한다.

  *대응.* ① 자사도 같은 /24를 광고해 최장 일치 경쟁에 들어간다(ROA에 /24를 미리 허용하지 않았다면 이 /24는 자기 ROA에 의해 Invalid가 되므로, *ROA 수정을 먼저* 한다. 비상용 ROA 절차를 미리 문서화하는 이유다). 공격이 /24라면 /25는 대부분 망에서 필터되므로 같은 길이로 맞서는 것이 한계다. ② 공격 경로를 수용한 상위 사업자들과 공격 AS의 상위 사업자 NOC에 PeeringDB 연락처로 연락해 필터를 요청한다. ③ 인증서가 발급되었다면 CA에 폐기를 요청하고, 해당 시간대 로그인 세션을 무효화한다. ④ 사후에 MANRS 관측 데이터, RIR에 사건을 보고한다.

  *예방.* ROA 등록(스크러빙 업체 AS 포함)과 maxLength 최소화, 서비스 주소의 /24 단위 광고(더 구체적 경로 공격의 여지 축소), 상위 사업자의 ROV 적용 계약 조건화, CAA와 다중 관점 검증(MPIC)을 쓰는 CA 선택, 서드파티 스크립트의 SRI 적용.
]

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
- NSEC3는 RFC 9276에 따라 반복 0, 소금 없음으로 설정한다. 반복 해시와 KeyTrap은 검증 자체가 자원 고갈 공격의 표면임을 보여 준다.
- 루트 KSK는 2026년 10월 11일 KSK-2024로 전환되었고, KSK-2017 폐기는 2027년 1월 예정이다. 앵커가 고정된 장비를 점검한다.
- CDS·CDNSKEY와 BIND dnssec-policy는 롤오버의 사람 실수를 줄인다. 검증 장애는 dig +cd, delv, DS·DNSKEY 대조, NTA로 다룬다.
- 도메인 하이재킹은 DNSSEC으로 막을 수 없으며 레지스트리 잠금, MFA, NS·DS·CT 감시가 핵심이다.
- RPKI 객체는 RRDP로 배포되고, 검증기는 서로 다른 구현으로 이중화한다. ROV는 태깅 후 거부로 단계적 도입한다.
- 경로 누출과 위조에는 RFC 9234 역할·OTC, ASPA가 다음 단계다. ASPA는 2026년 11월 현재 드래프트이지만 구현이 앞서 나가 있다.

#exercises(
  [소스 포트 무작위화가 적용된 리졸버에서 공격자가 위조 응답을 맞힐 확률을 계산하고, 0x20이 추가될 때 어떻게 바뀌는지 설명하라.],
  [KSK 롤오버에서 DS 교체를 너무 빨리 하면 어떤 리졸버에서 어떤 결과가 나타나는지 TTL을 이용해 설명하라.],
  [사내에서 외부 DoH 사용을 통제하는 방법 네 가지를 비교하고, 각각의 우회 가능성을 평가하라.],
  [ROA 198.51.100.0/22 maxLength 24 상태에서 가능한 forged-origin 하이재킹 시나리오를 설명하고, 권장 ROA 구성을 제시하라.],
  [RFC 9234 OTC 속성이 경로 누출을 막는 과정을 고객–상위–피어 세 AS 예시로 설명하라.],
  [NSEC3 반복 횟수를 크게 하면 존 열거 방지와 리졸버 부하가 각각 어떻게 변하는지 비교하고, RFC 9276의 권고가 합리적인 이유를 논하라.],
  [KeyTrap 공격에서 키 태그 충돌이 왜 쉽게 만들어지는지, 패치된 리졸버는 어떤 상한으로 이를 막는지 설명하라.],
  [RSA(8)에서 ECDSA(13)로 알고리즘 롤오버할 때 새 DNSKEY보다 새 RRSIG를 먼저 게시해야 하는 이유를 RFC 6840의 요구로 설명하라.],
  [경로 [AS64510 AS64496 AS64500 AS64497]을 AS64497이 받았을 때, 각 AS의 ASPA가 등록되어 있다는 가정하에 하향 검증 결과를 단계별로 판정하라.],
  [자사 /22 대역에 대해 /24 하이재킹이 발생했을 때 30분 안에 수행할 대응 절차와, 이를 가능하게 하는 사전 준비(ROA·연락처·모니터링)를 작성하라.],
)
