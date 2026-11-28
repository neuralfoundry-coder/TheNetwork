#import "/style/theme.typ": *

= PKI·TLS 1.3·포스트양자암호(ML-KEM)

#intro[
  - 공개키 기반구조(PKI)의 신뢰 모델: X.509, 체인 검증, 신뢰 저장소
  - 인증서 투명성(CT), 폐기(CRL·OCSP)의 실패와 단기 인증서로의 전환
  - ACME 자동화와 CA/B Forum의 47일 인증서 로드맵
  - TLS 1.3 핸드셰이크, 0-RTT, ECH, mTLS
  - 양자 위협과 NIST PQC 표준(FIPS 203·204·205), X25519MLKEM768 하이브리드 배포
  - 암호 민첩성(crypto agility)과 국내 KpqC 표준
]

== 신뢰를 어떻게 위임하는가

공개키 암호는 "공개키를 가진 사람이 정말 그 사람인가"라는 질문에 스스로 답하지 못한다. 공격자가 자기 공개키를 은행의 공개키라고 속여 건네면, 암호화는 완벽하게 동작하면서 공격자와 대화하게 된다. PKI(Public Key Infrastructure)는 이 문제를 *제3자의 서명* 으로 푼다. 신뢰받는 인증기관(CA)이 "이 공개키는 example.kr의 것이다"라는 문장에 서명하고, 클라이언트는 그 CA의 공개키를 미리 신뢰 저장소에 가지고 있다.

웹 PKI의 신뢰 저장소는 운영체제와 브라우저 벤더(Microsoft, Apple, Google, Mozilla)가 관리하는 루트 프로그램이다. 각 루트 프로그램은 CA에게 CA/Browser Forum의 *Baseline Requirements* 준수와 정기 감사를 요구하며, 위반한 CA는 신뢰 저장소에서 제거된다. 2017년 Symantec, 2024년 Entrust의 신뢰 중단 사례는 "CA도 영원하지 않다"는 사실을 보여준다.

== X.509 인증서와 체인 검증

=== 인증서의 구조

X.509 v3 인증서(RFC 5280)의 주요 필드는 다음과 같다.

#table(
  columns: (auto, 1fr),
  [필드], [의미와 주의점],
  [Subject / Issuer], [소유자와 발급자. 웹 인증서에서 Subject CN은 더 이상 이름 검증에 쓰지 않는다],
  [Subject Alternative Name(SAN)], [유효한 DNS 이름·IP 목록. 이름 검증의 유일한 근거],
  [Validity(notBefore, notAfter)], [유효기간. 2026년 3월부터 공개 TLS 인증서 최대 200일],
  [Subject Public Key Info], [공개키와 알고리즘(RSA, ECDSA P-256, Ed25519, 향후 ML-DSA)],
  [Key Usage / Extended Key Usage], [용도 제한(serverAuth, clientAuth). 용도 밖 사용 거부],
  [Basic Constraints], [CA 여부와 경로 길이 제한. 리프 인증서는 반드시 CA:FALSE],
  [Name Constraints], [하위 CA가 발급 가능한 이름 공간 제한(사설 PKI에서 유용)],
  [AIA / CRL DP], [중간 CA 위치, 폐기 정보 위치],
  [SCT List], [CT 로그 제출 증명],
)

=== 체인 검증

#fig("/figures/p07/ch54-chain.svg", [인증서 체인 검증 항목과 CT 로그의 관계])

클라이언트는 서버가 보낸 리프와 중간 인증서로부터 신뢰 저장소의 루트까지 경로를 구성한 뒤, 각 단계에서 서명·유효기간·용도·제약 조건을 검사한다. 검증 실패의 고전적 원인은 다음과 같다.

- 서버가 중간 인증서를 보내지 않음(일부 브라우저는 AIA로 보완하지만 API 클라이언트는 실패)
- 서버 시간·클라이언트 시간 불일치(임베디드 장비의 RTC 초기화)
- 사설 CA가 신뢰 저장소에 없음(컨테이너 이미지에 CA 번들 누락)
- 와일드카드 범위 오해(`*.example.kr` 은 `a.b.example.kr` 을 포함하지 않음)

```sh
# 서버가 보내는 체인과 검증 결과 확인
openssl s_client -connect www.example.kr:443 -servername www.example.kr -showcerts </dev/null
# 인증서 상세(유효기간, SAN, 서명 알고리즘)
openssl x509 -in leaf.pem -noout -subject -issuer -dates -ext subjectAltName
# 만료 30일 이내 여부를 스크립트로
openssl x509 -in leaf.pem -noout -checkend $((30*86400)) || echo "갱신 필요"
```

=== 인증서 투명성(CT)

2011년 네덜란드 CA DigiNotar가 침해되어 google.com 위조 인증서가 발급된 사건 이후, Google은 *Certificate Transparency*(RFC 6962, 이후 RFC 9162)를 도입했다. CA는 인증서를 발급하기 전에 공개 CT 로그(추가 전용 머클 트리)에 제출하고, 로그는 *SCT(Signed Certificate Timestamp)* 를 돌려준다. Chrome과 Safari는 SCT가 없는 공개 인증서를 거부한다. 결과적으로 *세상의 모든 공개 TLS 인증서는 공개 기록에 남는다*. 도메인 소유자는 crt.sh 같은 검색 서비스나 모니터링 도구로 자기 도메인의 예상치 못한 발급을 탐지할 수 있다. 동시에 공격자도 CT로 조직의 서브도메인을 정찰하므로, 내부 호스트 이름을 공개 인증서에 넣지 않도록 주의해야 한다.

== 폐기의 실패와 단기 인증서

인증서 개인키가 유출되면 만료 전이라도 폐기해야 한다. 전통적 방법은 두 가지였다.

- *CRL*: CA가 폐기된 인증서 일련번호 목록을 주기적으로 게시. 목록이 커지고 갱신 주기가 길다.
- *OCSP*: 클라이언트가 CA에게 실시간으로 상태를 질의. 지연이 늘고, 사용자가 어떤 사이트에 접속하는지 CA가 알게 되는 프라이버시 문제가 있다. OCSP 서버가 응답하지 않으면 브라우저는 대개 *soft-fail*(그냥 통과)했기 때문에, 공격자가 OCSP 응답만 막으면 무력화됐다.

OCSP Stapling(서버가 OCSP 응답을 받아 핸드셰이크에 첨부)이 대안이었지만 보급률이 낮았다. 결국 업계는 *폐기 대신 수명을 줄이는* 방향을 택했다. Chrome은 CRLSet, Firefox는 CRLite로 브라우저가 압축된 폐기 정보를 직접 배포하고, Let's Encrypt는 2025년 OCSP 서비스를 종료하고 CRL로 전환했으며 6일짜리 단기 인증서를 제공하기 시작했다.

2025년 4월 CA/B Forum은 Apple이 제안한 Ballot SC-081을 통과시켜, 공개 TLS 인증서 최대 유효기간을 단계적으로 줄이기로 했다.

#table(
  columns: (auto, auto, auto),
  [적용 시점], [최대 유효기간], [도메인 검증 재사용 기간],
  [2026년 3월 15일], [200일], [200일],
  [2027년 3월 15일], [100일], [100일],
  [2029년 3월 15일], [47일], [10일],
)

47일 인증서는 사람이 갱신할 수 없다. *자동화하지 않은 조직은 2029년 이전에 반드시 장애를 겪는다.* 이것이 다음 절의 ACME가 선택이 아니라 필수가 된 이유다.

== ACME와 인증서 수명주기 자동화

ACME(RFC 8555)는 Let's Encrypt가 만든 인증서 자동 발급 프로토콜로, 현재는 대부분의 공개 CA와 사설 CA 제품이 지원한다. 클라이언트는 계정 키로 서명된 요청을 보내고, CA가 제시하는 챌린지로 도메인 통제권을 증명한다.

#table(
  columns: (auto, 1fr, 1fr),
  [챌린지], [증명 방법], [적합한 환경],
  [HTTP-01], [`/.well-known/acme-challenge/` 에 토큰 게시], [공개 웹 서버],
  [DNS-01], [`_acme-challenge` TXT 레코드 게시], [와일드카드, 내부 서버, 다수 서버],
  [TLS-ALPN-01], [특수 ALPN으로 자체 서명 인증서 응답], [443만 열린 프록시],
)

```yaml
# cert-manager(쿠버네티스) ClusterIssuer 예 — DNS-01, 자동 갱신
apiVersion: cert-manager.io/v1
kind: ClusterIssuer
metadata: { name: le-prod }
spec:
  acme:
    server: https://acme-v02.api.letsencrypt.org/directory
    email: pki-ops@example.kr
    privateKeySecretRef: { name: le-prod-account }
    solvers:
    - dns01:
        rfc2136:
          nameserver: 10.0.0.53:53
          tsigKeyName: acme-update
          tsigAlgorithm: HMACSHA256
          tsigSecretSecretRef: { name: tsig-secret, key: secret }
---
apiVersion: cert-manager.io/v1
kind: Certificate
metadata: { name: api-tls, namespace: prod }
spec:
  secretName: api-tls
  dnsNames: [ "api.example.kr" ]
  privateKey: { algorithm: ECDSA, size: 256, rotationPolicy: Always }
  duration: 1128h        # 47일
  renewBefore: 360h      # 15일 전 갱신
  issuerRef: { name: le-prod, kind: ClusterIssuer }
```

인증서 자동화는 발급만이 아니다. *인벤토리*(어디에 어떤 인증서가 있는가), *만료 감시*, *배포*(로드밸런서·장비·HSM), *폐기 절차* 를 함께 갖춰야 한다. 실무에서 가장 위험한 인증서는 로드밸런서나 네트워크 장비에 수동으로 올린, 아무도 기억하지 못하는 인증서다.

#practice("만료된 인증서 하나가 멈춘 서비스")[
  국내외에서 인증서 만료로 인한 대형 장애는 매년 반복된다. 2020년 이후에도 통신사 인증 서버, 클라우드 관리 콘솔, 모바일 앱의 API 게이트웨이 등이 인증서 만료로 수 시간 중단된 사례가 공개됐다. 공통점은 ① 해당 인증서가 인벤토리에 없었고 ② 갱신 담당자가 퇴사·이동했으며 ③ 만료 경보가 개인 메일로만 갔다는 것이다. 한 국내 금융사는 이후 모든 TLS 엔드포인트를 주 1회 스캔해 인증서를 수집하는 내부 CT 유사 시스템을 만들고, 만료 45일 전부터 팀 채널과 티켓으로 경보하도록 바꿨다.
]

== TLS 1.3

=== 1.2에서 무엇이 바뀌었나

TLS 1.3(RFC 8446, 2018)은 단순한 버전 업이 아니라 대수술이었다.

#table(
  columns: (auto, 1fr, 1fr),
  [항목], [TLS 1.2], [TLS 1.3],
  [핸드셰이크 왕복], [2-RTT], [1-RTT(재개 시 0-RTT 가능)],
  [키 교환], [RSA 키 전송 포함], [(EC)DHE만 — 전방 비밀성 필수],
  [암호 스위트], [수백 개 조합], [AEAD 5개(AES-GCM, ChaCha20-Poly1305 등)],
  [인증서 전송], [평문], [암호화],
  [제거된 것], [], [RC4, CBC 모드, SHA-1, 압축, 재협상, 정적 RSA],
  [다운그레이드 방지], [취약(POODLE, FREAK 등)], [ServerHello 랜덤에 감지 값 내장],
)

#fig("/figures/p07/ch54-tls13.svg", [TLS 1.3 핸드셰이크와 X25519MLKEM768 하이브리드 키 공유])

클라이언트는 ClientHello에 지원할 것 같은 그룹의 key_share를 *미리* 넣어 보낸다. 서버가 그 그룹을 받아들이면 ServerHello만으로 키가 확정되어 1-RTT가 된다. 추측이 틀리면 서버가 HelloRetryRequest로 다른 그룹을 요구해 1회 왕복이 늘어난다.

=== 0-RTT와 재전송 위험

세션 재개 시 클라이언트는 이전 세션에서 받은 PSK로 첫 메시지에 애플리케이션 데이터를 실어 보낼 수 있다(0-RTT, early data). 지연은 줄지만 *0-RTT 데이터는 재전송(replay) 방지가 보장되지 않는다*. 공격자가 녹화한 0-RTT 요청을 다시 보내면 서버가 같은 요청을 두 번 처리할 수 있다. 따라서 0-RTT는 GET처럼 멱등한 요청에만 허용하고, 결제·송금 같은 상태 변경 요청에는 절대 쓰지 않는다. CDN과 리버스 프록시는 0-RTT로 받은 요청에 `Early-Data: 1` 헤더(RFC 8470)를 붙여 백엔드가 판단할 수 있게 한다.

=== ECH

TLS 1.3에서도 ClientHello의 SNI는 평문이다. 즉, 네트워크 관찰자는 사용자가 어느 사이트에 접속하는지 알 수 있다. *ECH(Encrypted Client Hello)* 는 DNS HTTPS 레코드로 공개된 키로 내부 ClientHello를 암호화하고, 외부에는 공용 프런트 이름만 보이게 한다. 2023년 이후 Chrome·Firefox와 Cloudflare가 ECH를 지원하며 IETF 표준화가 마무리 단계에 있다. 기업 보안 관점에서 ECH는 SNI 기반 URL 필터링과 NGFW App-ID를 무력화한다. 기업은 관리 단말에서 ECH를 정책으로 끄거나, DNS 단계(HTTPS 레코드 제거)·프록시 강제로 대응한다. 프라이버시와 기업 통제 사이의 긴장이 가장 첨예한 지점이다.

=== mTLS

일반 TLS는 서버만 인증한다. *상호 TLS(mTLS)* 는 클라이언트도 인증서를 제시해 양방향을 인증한다. 서비스 메시(Istio, Linkerd)의 서비스 간 통신, 금융 오픈 API, IoT 장비 인증, 제로트러스트의 단말 신원(57장)에 쓰인다. mTLS 운영의 핵심은 사설 CA의 수명주기다. 서비스 메시는 24시간 이하의 단기 워크로드 인증서를 자동 발급·회전하며, SPIFFE ID(`spiffe://trust-domain/ns/prod/sa/payment`)를 SAN URI에 넣어 워크로드 신원을 표현한다.

```nginx
# nginx: 파트너 API에 mTLS 적용
server {
    listen 443 ssl;
    http2 on;
    server_name partner-api.example.kr;
    ssl_protocols TLSv1.3;
    ssl_certificate     /etc/pki/partner-api.crt;
    ssl_certificate_key /etc/pki/partner-api.key;
    ssl_ecdh_curve X25519MLKEM768:X25519:prime256v1;   # OpenSSL 3.5 이상
    ssl_client_certificate /etc/pki/partner-ca.crt;
    ssl_verify_client on;
    ssl_verify_depth 2;
    ssl_early_data off;

    location / {
        proxy_set_header X-Client-DN $ssl_client_s_dn;
        proxy_pass http://partner_backend;
    }
}
```

== 양자 위협과 PQC 표준

=== 무엇이 깨지는가

충분히 큰 양자 컴퓨터(CRQC, Cryptographically Relevant Quantum Computer)는 Shor 알고리즘으로 소인수분해와 이산로그 문제를 다항 시간에 푼다. RSA, DH, ECDH, ECDSA, EdDSA가 모두 여기에 해당한다. 대칭 암호와 해시는 Grover 알고리즘으로 안전성이 제곱근으로 줄어드는 정도라, AES-256과 SHA-384 이상이면 충분하다.

CRQC가 언제 등장할지는 불확실하다. 그러나 두 가지 이유로 전환은 지금 시작해야 한다.

- *HNDL*: 오늘 암호화된 트래픽을 녹화해 두었다가 미래에 복호화할 수 있다. 장기 기밀이 필요한 데이터(국방, 의료, 금융, 통신 가입자 정보)는 이미 위험하다.
- *전환 기간*: 역사적으로 SHA-1 폐기, TLS 1.0 퇴출 같은 암호 전환에는 10년 이상이 걸렸다.

이 관계를 *Mosca 부등식* 으로 표현한다. 데이터 기밀 유지 기간 X + 시스템 전환 기간 Y가 CRQC 등장까지의 시간 Z보다 크면(X + Y > Z) 이미 늦은 것이다.

=== NIST 표준

NIST는 2016년 공모를 시작해 2024년 8월 첫 세 개의 PQC 표준을 확정했다.

#table(
  columns: (auto, auto, auto, 1fr),
  [표준], [이름], [원 제안], [용도와 특징],
  [FIPS 203], [ML-KEM], [CRYSTALS-Kyber], [키 캡슐화. 격자(Module-LWE). ML-KEM-768 공개키 1,184 B, 암호문 1,088 B],
  [FIPS 204], [ML-DSA], [CRYSTALS-Dilithium], [전자서명. 격자. ML-DSA-65 서명 약 3.3 KB],
  [FIPS 205], [SLH-DSA], [SPHINCS+], [전자서명. 해시 기반, 보수적이지만 서명이 큼(수~수십 KB)],
  [(FIPS 206 예정)], [FN-DSA], [Falcon], [작은 서명, 구현 난이도 높음(부동소수점)],
  [(선정 2025)], [HQC], [HQC], [코드 기반 KEM, ML-KEM의 백업],
)

NIST는 IR 8547 초안에서 RSA·ECC 기반 알고리즘을 2030년 이후 단계적으로 폐기(deprecated)하고 2035년에는 금지(disallowed)하는 일정을 제시했다. 미국 NSA의 CNSA 2.0도 국가안보 시스템에 대해 2030년대 초반까지 PQC 전환을 요구한다.

=== 국내 KpqC

한국은 2021년부터 *KpqC(Korean Post-Quantum Cryptography)* 공모전을 진행해 2025년 1월 최종 알고리즘을 발표했다. 키 캡슐화에 SMAUG-T와 NTRU+, 전자서명에 HAETAE와 AIMer가 선정됐다. 정부는 2035년까지 국가 주요 시스템의 양자내성암호 전환을 목표로 하는 로드맵을 발표했으며, 공공 부문은 KCMVP 체계에 PQC 알고리즘을 편입하는 작업을 진행 중이다. 국제 상호운용이 필요한 웹·VPN은 NIST 표준을, 국내 공공 전용 시스템은 KpqC를 쓰는 이원 구조가 될 가능성이 높다.

== 하이브리드 키 교환의 배포

=== 왜 키 교환이 먼저인가

HNDL은 *기밀성* 의 문제다. 녹화된 트래픽을 나중에 복호화하려면 키 교환을 깨면 된다. 반면 *인증(서명)* 은 실시간 공격이므로, CRQC가 실제로 등장하기 전까지는 고전 서명으로도 안전하다. 그래서 업계는 키 교환을 먼저 PQ로 바꾸고, 서명 전환(인증서 체인 전체를 ML-DSA로)은 그 다음 단계로 두었다.

=== X25519MLKEM768

TLS의 하이브리드 키 교환은 고전 ECDH(X25519)와 ML-KEM-768을 동시에 수행하고 두 공유 비밀을 이어 붙여 키를 유도한다. 둘 중 하나만 안전해도 세션 키는 안전하다. 코드포인트 `X25519MLKEM768`(0x11EC)은 IETF draft-ietf-tls-ecdhe-mlkem에 정의되어 있다.

배포 경과는 다음과 같다.

- 2023–2024년: Chrome과 Cloudflare가 초안 버전(X25519Kyber768)으로 대규모 실험
- 2024년 11월: Chrome 131이 최종 ML-KEM 기반 `X25519MLKEM768` 을 기본 활성화, Firefox도 뒤따름
- 2025년 4월: OpenSSL 3.5(LTS)가 ML-KEM·ML-DSA·SLH-DSA를 내장하고 기본 key_share에 하이브리드 그룹 포함
- 2025년: Apple iOS 26/macOS 26 계열이 TLS 하이브리드 키 교환을 지원, Cloudflare는 자사로 들어오는 사람 트래픽의 상당 부분(공개 통계 기준 절반 수준)이 PQ로 보호된다고 발표
- Go 1.24, BoringSSL, rustls, AWS-LC 등 주요 TLS 라이브러리도 기본 지원

=== 배포 시 장애 요인

하이브리드 key_share는 ClientHello를 약 1.1 KB 키운다. 이로 인해 ClientHello가 한 TCP 세그먼트(또는 QUIC 초기 패킷 한 개)에 들어가지 않게 되면서, 다음과 같은 *경직화(ossification)* 문제가 드러났다.

- ClientHello가 여러 TCP 세그먼트로 나뉘면 처리하지 못하는 구형 미들박스·방화벽·IPS
- SNI를 첫 패킷에서만 찾는 DPI 장비가 SNI를 못 찾아 연결을 차단
- 알 수 없는 그룹 코드포인트를 오류로 처리하는 서버(TLS 표준 위반)

Google과 Cloudflare는 이런 장비 목록을 공개하고 업체 패치를 유도했다. 기업 네트워크 운영자는 PQ 전환 전에 경계의 TLS 검사 장비가 분할된 ClientHello와 신규 그룹을 처리하는지 반드시 시험해야 한다.

```sh
# 서버가 하이브리드 그룹을 협상하는지 확인(OpenSSL 3.5 이상)
openssl s_client -connect www.example.kr:443 -groups X25519MLKEM768 </dev/null 2>&1 \
  | grep -E "Negotiated TLS1.3 group|Server Temp Key"
# 기대 출력 예: Negotiated TLS1.3 group: X25519MLKEM768
```

#security("PQ 전환이 만드는 새 공격 표면")[
  새 알고리즘 구현은 새 버그를 가져온다. 2024년 ML-KEM 참조 구현 계열에서 컴파일러 최적화로 인한 타이밍 부채널(KyberSlash)이 보고된 것처럼, 상수 시간 구현과 검증된 라이브러리 사용이 중요하다. 자체 구현을 피하고, FIPS 140-3 검증 모듈이나 형식 검증된 구현(예: AWS-LC, libcrux)을 쓰자. 또한 하이브리드 협상 실패 시 고전 알고리즘으로 조용히 폴백되는지 모니터링해야 한다.
]

== 암호 민첩성

PQC 전환이 가르쳐준 가장 큰 교훈은 *암호 알고리즘이 코드와 설정 곳곳에 하드코딩되어 있다* 는 사실이다. 암호 민첩성(crypto agility)은 알고리즘을 시스템 재설계 없이 교체할 수 있는 능력이다.

+ *암호 인벤토리(CBOM)*: 어떤 시스템이 어떤 알고리즘·키 길이·라이브러리·인증서를 쓰는지 목록화한다. CycloneDX는 SBOM 확장으로 CBOM(Cryptography Bill of Materials) 형식을 제공한다.
+ *위험 분류*: 데이터 기밀 기간과 외부 노출 여부로 우선순위를 정한다. 외부 TLS, VPN, 장기 보관 암호화 데이터가 최우선이다.
+ *추상화*: 애플리케이션은 "알고리즘 이름"이 아니라 "정책 이름"(예: `tls-default-2026`)을 참조하고, 중앙 설정으로 교체한다.
+ *시험*: 큰 키·서명 크기가 프로토콜(DNSSEC 응답, IKE, 인증서 체인, X.509 파서)에 미치는 영향을 시험한다.
+ *단계적 전환*: 하이브리드 키 교환 → 내부 PKI의 PQ 서명 시범 → 공개 PKI PQ 서명(표준·브라우저 정책 확정 후).

#note("PQ 서명 인증서는 왜 늦는가")[
  ML-DSA-65 서명은 약 3.3 KB, 공개키는 약 2 KB다. 인증서 체인(리프+중간)과 SCT 서명, OCSP/CRL 서명까지 모두 PQ로 바꾸면 핸드셰이크에 수십 KB가 추가될 수 있어 TCP 초기 혼잡 윈도우를 넘어 추가 왕복이 생긴다. 이를 줄이기 위해 Merkle Tree Certificates, KEMTLS, 인증서 압축 같은 대안이 IETF에서 논의 중이다.
]

== 요약

- PKI는 CA의 서명으로 신뢰를 위임하며, 루트 프로그램과 CT가 CA를 감시한다.
- 폐기(OCSP)는 실패했고, 업계는 단기 인증서로 전환 중이다. 2029년이면 공개 TLS 인증서 최대 수명은 47일이다.
- ACME와 인증서 인벤토리 자동화는 선택이 아닌 필수다.
- TLS 1.3은 1-RTT, 전방 비밀성 필수, 인증서 암호화를 기본으로 하며, 0-RTT는 멱등 요청에만 쓴다.
- ECH는 프라이버시를 높이지만 기업의 SNI 기반 통제를 약화시킨다.
- NIST는 ML-KEM·ML-DSA·SLH-DSA를 표준화했고, 국내는 KpqC 4종을 선정했다.
- 웹은 이미 X25519MLKEM768 하이브리드 키 교환을 대규모로 쓰고 있으며, 미들박스 경직화가 주요 장애 요인이다.
- 암호 민첩성은 인벤토리(CBOM) → 우선순위 → 추상화 → 시험 → 단계 전환으로 확보한다.

#exercises(
  [인증서의 SAN에 내부 호스트 이름을 넣는 것이 왜 정보 노출인지 CT 관점에서 설명하라.],
  [OCSP soft-fail 정책이 공격자에게 어떤 이점을 주는지 시나리오로 설명하고, 단기 인증서가 이를 어떻게 완화하는지 논하라.],
  [유효기간 47일, 갱신 시작 15일 전일 때 ACME 서버가 3일간 장애가 나도 서비스가 영향받지 않는 이유를 계산으로 보여라.],
  [Mosca 부등식을 이용해, 기밀 유지 기간 15년인 통신 가입자 데이터의 PQ 전환 시급성을 평가하라.],
  [사내 TLS 검사 프록시가 X25519MLKEM768 ClientHello를 처리하는지 확인하는 시험 계획을 작성하라.],
)
