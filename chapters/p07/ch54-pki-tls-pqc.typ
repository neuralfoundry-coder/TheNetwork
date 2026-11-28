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

==== CT 로그의 내부 구조

CT 로그는 *추가 전용 머클 트리* 다. 새 인증서는 잎으로만 추가되고, 로그는 주기적으로 트리 루트에 서명한 *STH(Signed Tree Head)* 를 공개한다. 두 가지 증명이 로그의 정직성을 담보한다.

- *포함 증명(inclusion proof)*: 특정 인증서가 트리에 들어 있음을 $log_2 n$ 개의 해시로 증명한다. 수십억 개 항목이 있어도 증명은 30여 개 해시면 충분하다.
- *일관성 증명(consistency proof)*: 이전 STH의 트리가 현재 트리의 접두부임을, 즉 로그가 과거 항목을 지우거나 바꾸지 않았음을 증명한다.

SCT는 "최대 병합 지연(MMD, 보통 24시간) 안에 로그에 넣겠다"는 *약속* 이지 포함 그 자체가 아니다. 그래서 브라우저는 서로 다른 운영자의 로그에서 받은 SCT를 여러 개(Chrome 기준 유효기간에 따라 2\~3개) 요구하고, 모니터와 감사자(auditor)가 실제 포함 여부를 확인한다. SCT를 전달하는 경로는 세 가지다. 인증서 확장에 내장(가장 흔함, 사전 인증서 precertificate 사용), TLS 확장 `signed_certificate_timestamp`, OCSP 스테이플링 응답이다. 2022년 이후 Chrome은 로그 목록을 자체 관리하며, 운영 기간이 끝난 로그(연 단위로 샤딩된 로그, 예: `2026h1`)를 순차적으로 은퇴시킨다. 최근에는 대역폭과 운영비를 줄인 *Static CT API*(타일 기반 로그, Sunlight 구현) 로그가 늘고 있다.

```sh
# crt.sh에서 자기 도메인의 발급 이력 조회(서브도메인 포함)
curl -s 'https://crt.sh/?q=%25.example.kr&output=json' \
  | jq -r '.[] | [.not_before, .issuer_name, .name_value] | @tsv' | sort -u | tail -20
# 인증서에 내장된 SCT 확인
openssl x509 -in leaf.pem -noout -ext ct_precert_scts
```

CT 모니터링은 *예상하지 못한 발급* 을 잡는 데 의미가 있다. 조직은 CAA 레코드(RFC 8659)로 발급 가능한 CA를 제한하고, CT 모니터에서 CAA에 없는 CA의 발급이 보이면 즉시 경보하는 이중 장치를 둔다.

```text
example.kr.  IN CAA 0 issue "letsencrypt.org"
example.kr.  IN CAA 0 issuewild ";"
example.kr.  IN CAA 0 iodef "mailto:pki-ops@example.kr"
```

== 폐기의 실패와 단기 인증서

인증서 개인키가 유출되면 만료 전이라도 폐기해야 한다. 전통적 방법은 두 가지였다.

- *CRL*: CA가 폐기된 인증서 일련번호 목록을 주기적으로 게시. 목록이 커지고 갱신 주기가 길다.
- *OCSP*: 클라이언트가 CA에게 실시간으로 상태를 질의. 지연이 늘고, 사용자가 어떤 사이트에 접속하는지 CA가 알게 되는 프라이버시 문제가 있다. OCSP 서버가 응답하지 않으면 브라우저는 대개 *soft-fail*(그냥 통과)했기 때문에, 공격자가 OCSP 응답만 막으면 무력화됐다.

OCSP Stapling(서버가 OCSP 응답을 받아 핸드셰이크에 첨부)이 대안이었지만 보급률이 낮았다. 결국 업계는 *폐기 대신 수명을 줄이는* 방향을 택했다. Chrome은 CRLSet, Firefox는 CRLite로 브라우저가 압축된 폐기 정보를 직접 배포하고, Let's Encrypt는 2025년 OCSP 서비스를 종료하고 CRL로 전환했으며 6일짜리 단기 인증서를 내놓았다.

=== 브라우저가 직접 배포하는 폐기 정보

OCSP가 퇴장하면서 폐기 확인의 무게중심은 *브라우저 벤더가 CRL을 모아 압축 배포* 하는 방식으로 옮겨갔다.

#table(
  columns: (auto, 1fr, 1fr),
  [방식], [동작], [한계],
  [Chrome CRLSet], [Google이 주요 CA의 CRL을 수집해 중요한 폐기(주로 중간 CA, 긴급 폐기)만 수백 KB 크기로 배포], [모든 리프 폐기를 담지 않는다],
  [Firefox CRLite], [모든 공개 인증서의 폐기 상태를 CT로 열거하고 계단식 블룸 필터(현재는 더 작은 구조)로 압축, 하루 여러 번 증분 배포], [CT에 기록된 인증서만 대상],
  [Apple valid], [OS가 폐기 정보를 주기적으로 받아 로컬 확인], [동작 세부 비공개],
  [단기 인증서], [7일 이하 인증서는 폐기 정보 없이도 허용(Baseline Requirements)], [갱신 자동화 전제],
)

CRLite의 아이디어는 우아하다. CT 덕분에 브라우저는 *세상에 존재하는 모든 공개 인증서 집합* 을 알 수 있다. 전체 집합 U와 폐기 집합 R을 알면, "R에 속하는가"를 거짓 양성 없이 판별하는 필터를 만들 수 있다(U 안에서 거짓 양성을 다음 단계 필터로 교정). 수억 개 인증서의 폐기 상태가 수 MB, 일일 증분은 수십\~수백 KB로 줄어든다. 프라이버시 누출이 없고 네트워크 질의도 없으므로 *hard-fail* 이 가능하다.

Let's Encrypt의 경과는 업계 흐름을 그대로 보여준다. 2024년 12월 OCSP 종료 계획을 발표했고, 2025년 5월 신규 인증서에서 OCSP URL을 뺐으며, 기존 인증서가 모두 만료된 2025년 8월 OCSP 서비스를 종료했다. 또한 2025년 2월 첫 6일 인증서를 시범 발급한 뒤 2026년 1월 유효기간 160시간의 단기 인증서와 IP 주소 인증서를 정식 제공하기 시작했다. IP 주소 인증서는 반드시 단기 프로필이어야 한다. 단기 인증서에는 OCSP·CRL 정보가 없다. 폐기 필요성이 사라지도록 수명을 짧게 만든 것이다.

#security("CA가 신뢰를 잃는 과정 — Entrust")[
  2024년 6월 Chrome은 Entrust가 수년간 반복된 규정 위반과 부실한 사고 대응을 보였다며, 2024년 11월 이후(SCT 타임스탬프 기준) 발급된 Entrust 루트 체인의 TLS 인증서를 신뢰하지 않겠다고 발표했고 Mozilla·Apple도 비슷한 조치를 취했다. 기존 인증서는 만료까지 유효했으므로 고객사는 수개월에 걸쳐 다른 CA로 이전해야 했다. 교훈은 두 가지다. 첫째, 루트 프로그램은 "한 번의 대형 사고"가 아니라 *지속적인 규정 준수 문화* 를 본다. 둘째, 고객 입장에서 *CA 교체 자체가 하나의 장애 시나리오* 이므로 ACME처럼 CA 독립적인 자동화와 복수 CA 계약(백업 CA)을 갖춰야 한다.
]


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


=== certbot과 ACME 운영 실무

쿠버네티스 밖의 단일 서버에서는 certbot이나 acme.sh, lego, Caddy의 내장 ACME가 흔하다. 다음은 DNS-01 대신 webroot로 HTTP-01을 쓰고, 갱신 후 nginx를 재적재하는 예다.

```sh
# 최초 발급(ECDSA P-256 키, 스테이징에서 먼저 시험)
certbot certonly --webroot -w /var/www/acme \
  -d www.example.kr -d example.kr \
  --key-type ecdsa --elliptic-curve secp256r1 \
  --test-cert            # 시험 후 이 줄을 빼고 운영 발급
# 갱신은 systemd 타이머(certbot.timer)가 하루 두 번 시도한다
systemctl list-timers | grep certbot
# 갱신 성공 시에만 실행되는 훅
cat /etc/letsencrypt/renewal-hooks/deploy/reload-nginx.sh
#   #!/bin/sh
#   nginx -t && systemctl reload nginx
certbot renew --dry-run
```

수명 단축 시대의 ACME 운영 원칙은 다음과 같다.

- *갱신 시점은 고정 일수가 아니라 비율로*: 유효기간의 3분의 1이 남았을 때 갱신하면 90일·47일·6일 인증서 모두에 같은 정책을 쓸 수 있다.
- *ARI(ACME Renewal Information, RFC 9773)*: CA가 "이 인증서는 이 시간대에 갱신하라"고 알려준다. 대량 폐기 사고 때 CA가 갱신을 앞당기도록 유도할 수 있고, 갱신 요청이 한 시각에 몰리는 것을 분산시킨다. certbot·lego·cert-manager 최신판이 지원한다.
- *속도 제한(rate limit)*: Let's Encrypt는 등록 도메인당 주간 발급 수 등 한도가 있다. 장애 복구 중 발급을 반복하다 한도에 걸리는 일이 흔하니 스테이징 환경에서 먼저 시험한다.
- *계정 키와 EAB*: 상용 CA의 ACME는 외부 계정 바인딩(EAB) 키를 요구한다. 계정 키는 인증서 개인키만큼 중요하게 보관한다.
- *배포까지가 갱신이다*: 파일만 새로 받고 프로세스를 재적재하지 않아 만료 인증서를 계속 내보내는 사고가 가장 흔하다. 갱신 후 외부에서 `openssl s_client` 로 실제 제공 인증서의 만료일을 검사하는 합성 모니터링을 둔다.

```sh
# 외부에서 실제 제공 중인 인증서의 남은 일수(모니터링 스크립트용)
end=$(echo | openssl s_client -connect www.example.kr:443 -servername www.example.kr 2>/dev/null \
      | openssl x509 -noout -enddate | cut -d= -f2)
echo $(( ($(date -d "$end" +%s) - $(date +%s)) / 86400 ))   # GNU date 기준
```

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

=== 키 스케줄

TLS 1.3의 모든 키는 하나의 *키 스케줄* 에서 HKDF(RFC 5869)로 유도된다. TLS 1.2의 PRF가 마스터 시크릿 하나에서 모든 키를 뽑았다면, 1.3은 단계마다 새 입력을 섞으며(Extract) 용도별 키를 꺼낸다(Expand).

#fig("/figures/p07/ch54-keyschedule.svg", [TLS 1.3 키 스케줄: PSK와 (EC)DHE 비밀이 단계적으로 섞인다])

+ *Early Secret* = HKDF-Extract(0, PSK). PSK가 없으면 0으로 채운다. 여기서 0-RTT 데이터 키와 PSK 바인더 키가 나온다.
+ *Handshake Secret* = HKDF-Extract(Derive-Secret(Early, "derived"), (EC)DHE 공유 비밀). 핸드셰이크 트래픽 키(인증서·CertificateVerify·Finished 암호화)가 나온다.
+ *Master Secret* = HKDF-Extract(Derive-Secret(Handshake, "derived"), 0). 애플리케이션 트래픽 키, 익스포터 키, 재개용 비밀이 나온다.

각 Derive-Secret에는 그 시점까지의 *핸드셰이크 전사(transcript) 해시* 가 들어간다. 그래서 메시지 한 바이트라도 바뀌면 모든 이후 키가 달라지고 Finished 검증이 실패한다. 다운그레이드 공격 방어가 별도 장치 없이 구조적으로 이루어지는 이유다. 애플리케이션 트래픽 키는 KeyUpdate 메시지로 연결 중에 갱신할 수 있어, 장시간 연결에서도 키당 암호화량 한계(AES-GCM의 경우 약 $2^(24.5)$ 레코드 권고)를 지킨다.

하이브리드 그룹에서 바뀌는 것은 (EC)DHE 자리의 입력뿐이다. X25519MLKEM768은 ML-KEM 공유 비밀(32 B)과 X25519 공유 비밀(32 B)을 이어 붙인 64 B를 그대로 HKDF-Extract에 넣는다. 키 스케줄과 나머지 핸드셰이크는 손대지 않았기 때문에 배포가 빨랐다. 익스포터 키(RFC 5705/8446)는 상위 프로토콜이 TLS 세션에 묶인 값을 얻는 데 쓰이며, 채널 바인딩(토큰 바인딩, EAP-TLS, QUIC의 일부 확장)의 기반이다.

=== 0-RTT와 재전송 위험

세션 재개 시 클라이언트는 이전 세션에서 받은 PSK로 첫 메시지에 애플리케이션 데이터를 실어 보낼 수 있다(0-RTT, early data). 지연은 줄지만 *0-RTT 데이터는 재전송(replay) 방지가 보장되지 않는다*. 공격자가 녹화한 0-RTT 요청을 다시 보내면 서버가 같은 요청을 두 번 처리할 수 있다. 따라서 0-RTT는 GET처럼 멱등한 요청에만 허용하고, 결제·송금 같은 상태 변경 요청에는 절대 쓰지 않는다. CDN과 리버스 프록시는 0-RTT로 받은 요청에 `Early-Data: 1` 헤더(RFC 8470)를 붙여 백엔드가 판단할 수 있게 한다.

0-RTT의 재전송 위험은 프로토콜 수준에서 완전히 막을 수 없다. RFC 8446 8절은 서버가 택할 수 있는 완화책을 제시한다.

- *단일 사용 티켓*: 서버가 발급한 세션 티켓을 데이터베이스에 기록하고 한 번만 받아들인다. 분산 서버 간 상태 공유가 필요하다.
- *ClientHello 기록*: 허용 시간 창 안의 ClientHello 해시를 저장해 중복을 거부한다.
- *신선도 검사*: 티켓의 obfuscated_ticket_age로 클라이언트가 주장하는 경과 시간을 확인해 오래된 녹화를 거부한다.

이 방어도 여러 데이터센터에 퍼진 CDN에서는 완벽하지 않다. 공격자가 같은 0-RTT 데이터를 서로 다른 POP로 동시에 보내면 상태 공유가 끝나기 전에 둘 다 처리될 수 있다. 결국 *애플리케이션 계층의 멱등성* 이 최종 방어선이다. 운영 원칙은 단순하다. 기본은 끄고(`ssl_early_data off`), 정적 콘텐츠나 멱등 API 엔드포인트처럼 명확한 이득이 있는 곳에서만 켜며, 백엔드는 `Early-Data: 1` 요청에 상태 변경이 필요하면 *425 Too Early* 로 응답해 클라이언트가 핸드셰이크 완료 후 재전송하게 한다.

=== ECH

TLS 1.3에서도 ClientHello의 SNI는 평문이다. 즉, 네트워크 관찰자는 사용자가 어느 사이트에 접속하는지 알 수 있다. *ECH(Encrypted Client Hello)* 는 DNS HTTPS 레코드로 공개된 키로 내부 ClientHello를 암호화하고, 외부에는 공용 프런트 이름만 보이게 한다. 2023년 이후 Chrome·Firefox와 Cloudflare가 ECH를 지원하며 IETF 표준화가 마무리 단계에 있다. 기업 보안 관점에서 ECH는 SNI 기반 URL 필터링과 NGFW App-ID를 무력화한다. 기업은 관리 단말에서 ECH를 정책으로 끄거나, DNS 단계(HTTPS 레코드 제거)·프록시 강제로 대응한다. 프라이버시와 기업 통제 사이의 긴장이 가장 첨예한 지점이다.

ECH의 동작을 조금 더 들여다보자. 서버 운영자(보통 CDN)는 HPKE(RFC 9180) 공개키와 공용 이름(public_name)을 담은 *ECHConfig* 를 DNS HTTPS 레코드(RFC 9460)의 `ech` 파라미터로 게시한다. 클라이언트는 실제 목적지 SNI와 민감한 확장을 담은 *ClientHelloInner* 를 HPKE로 암호화해, 공용 이름만 보이는 *ClientHelloOuter* 의 `encrypted_client_hello` 확장에 넣는다. 서버는 복호화에 성공하면 Inner로 핸드셰이크를 진행하고, 실패하면(키 회전 등) Outer의 공용 이름으로 핸드셰이크해 새 ECHConfig를 돌려주며 재시도를 유도한다.

```text
$ dig +short HTTPS crypto.cloudflare.com
1 . alpn="http/1.1,h2" ipv4hint=... ech=AEX+DQBB... ipv6hint=...
```

ECH가 의미 있으려면 *DNS 질의도 암호화* (DoH·DoT)되어야 한다. 평문 DNS에서 HTTPS 레코드를 조회하면 목적지가 그대로 드러나기 때문이다. 또 같은 공용 이름 뒤에 많은 사이트가 숨어 있어야 익명성 집합이 커지므로, 현실적으로 ECH는 대형 CDN에서 효과가 크다. IETF는 2025년 ECH를 RFC로 발행하는 마지막 절차를 진행했으며, 일부 국가는 ECH 트래픽을 통째로 차단하는 방식으로 대응하고 있다. 기업 측 대응을 정리하면 다음과 같다.

#table(
  columns: (auto, 1fr),
  [통제 지점], [방법],
  [관리 단말 브라우저], [Chrome·Edge·Firefox 정책으로 ECH 비활성화, 사내 DoH 리졸버 강제],
  [사내 DNS], [HTTPS 레코드의 ech 파라미터 제거(사내 리졸버가 응답 재작성)],
  [명시적 프록시/SWG], [CONNECT 요청의 호스트명으로 정책 적용, TLS 검사],
  [비관리 단말], [네트워크에서 통제 불가를 전제로 ZTNA·애플리케이션 계층 통제(57장)],
)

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


== TLS 1.3 서버 구성과 시험

=== OpenSSL 3.5의 기본값

OpenSSL 3.5(2025년 4월, LTS)는 ML-KEM·ML-DSA·SLH-DSA를 기본 제공자(default provider)에 넣고, TLS 기본 그룹 목록을 하이브리드 우선으로 바꿨다. 3.5의 기본 설정은 ClientHello에 `X25519MLKEM768` 과 `X25519` 두 개의 key_share를 미리 보내며, 서버 측도 하이브리드 그룹을 최우선으로 선호한다. OpenSSL 3.5의 그룹 지정 문법은 `/` 로 선호 단계(tuple)를 구분하고, `*` 접두사는 "이 그룹의 key_share를 미리 보낸다", `?` 접두사는 "지원하지 않으면 무시한다"는 뜻이다.

```sh
openssl version                      # OpenSSL 3.5.x 이상인지
openssl list -kem-algorithms | grep -i ml-kem
openssl list -signature-algorithms | grep -iE "ml-dsa|slh-dsa"
# 클라이언트가 그룹 선호를 지정하는 예(하이브리드 → 고전 순)
openssl s_client -connect www.example.kr:443 -servername www.example.kr \
  -groups '*X25519MLKEM768/*X25519:secp256r1' -tls1_3 -brief </dev/null
```

배포판 패키지 버전에 주의한다. 2025년 이후 출시된 배포판 일부(예: Ubuntu 25.10, Debian 14 계열 예정)는 3.5를 기본으로 싣지만, RHEL 9나 Ubuntu 24.04 같은 장기 지원판은 3.0·3.2 계열이어서 하이브리드 그룹을 쓰려면 별도 빌드나 oqs-provider, 또는 BoringSSL·AWS-LC 기반 프록시가 필요하다. 이 부분은 배포판마다 백포트 정책이 달라 반드시 `openssl list` 로 직접 확인해야 한다.

=== nginx 구성

```nginx
# /etc/nginx/conf.d/tls.conf — OpenSSL 3.5 이상으로 빌드된 nginx 1.25+
ssl_protocols TLSv1.2 TLSv1.3;              # 1.2는 레거시 클라이언트용으로만 유지
ssl_ecdh_curve X25519MLKEM768:X25519:prime256v1:secp384r1;
ssl_prefer_server_ciphers off;              # 1.3에서는 클라이언트 선호(ChaCha 모바일)
ssl_ciphers ECDHE-ECDSA-AES128-GCM-SHA256:ECDHE-RSA-AES128-GCM-SHA256:ECDHE-ECDSA-CHACHA20-POLY1305;
ssl_conf_command Ciphersuites TLS_AES_128_GCM_SHA256:TLS_AES_256_GCM_SHA384:TLS_CHACHA20_POLY1305_SHA256;

ssl_session_cache shared:TLS:20m;
ssl_session_timeout 1d;
ssl_session_tickets off;                    # 티켓 키 회전 체계가 없으면 끈다
ssl_early_data off;

ssl_stapling off;                           # OCSP URL 없는 인증서가 늘어 의미 감소
add_header Strict-Transport-Security "max-age=63072000; includeSubDomains" always;

server {
    listen 443 ssl;
    listen 443 quic reuseport;              # HTTP/3
    http2 on;
    server_name www.example.kr;
    ssl_certificate     /etc/letsencrypt/live/www.example.kr/fullchain.pem;
    ssl_certificate_key /etc/letsencrypt/live/www.example.kr/privkey.pem;
    add_header Alt-Svc 'h3=":443"; ma=86400' always;
}
```

몇 가지 설계 판단을 설명해 두자. `ssl_ecdh_curve` 에서 하이브리드 그룹을 맨 앞에 두면 지원 클라이언트와는 하이브리드로, 구형 클라이언트와는 X25519로 협상된다. 세션 티켓은 티켓 암호화 키가 장기간 고정되면 *전방 비밀성을 사실상 무너뜨린다*(티켓 키를 훔치면 그 키로 암호화된 모든 재개 세션의 PSK를 얻는다). 여러 서버에 걸친 티켓 키 회전 체계가 없다면 끄고 서버 측 세션 캐시를 쓰는 편이 낫다. HSTS는 TLS 설정이 아무리 좋아도 첫 평문 요청을 가로채는 SSL 스트리핑을 막기 위한 장치다.

=== 시험과 관찰

```sh
# 1) 협상 결과 한 줄 요약
openssl s_client -connect www.example.kr:443 -servername www.example.kr -brief </dev/null
#   Protocol version: TLSv1.3
#   Ciphersuite: TLS_AES_128_GCM_SHA256
#   Negotiated TLS1.3 group: X25519MLKEM768
# 2) 고전 그룹만 제시하는 클라이언트가 여전히 접속되는지(폴백 시험)
openssl s_client -connect www.example.kr:443 -groups X25519 -brief </dev/null
# 3) TLS 1.2 이하 거부 확인
openssl s_client -connect www.example.kr:443 -tls1_1 </dev/null   # handshake failure 기대
# 4) 종합 점검 도구
testssl.sh --protocols --groups --server-defaults https://www.example.kr
```

패킷 수준에서 보면 하이브리드 ClientHello는 key_share 확장만 약 1,216 B(ML-KEM-768 공개키 1,184 B + X25519 32 B)이고, 서버의 key_share는 1,120 B(암호문 1,088 B + 32 B)다. Wireshark에서 `tls.handshake.extensions_key_share_group == 0x11ec` 로 필터링하면 하이브리드 협상을 확인할 수 있다. 서버 쪽에서는 nginx 로그 형식에 `$ssl_curve`(협상된 그룹; nginx 1.21.5 이상)를 추가해 실제로 몇 %의 연결이 하이브리드로 보호되는지 지표로 만든다.

```nginx
log_format tls '$remote_addr "$request" $status $ssl_protocol $ssl_cipher $ssl_curve';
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
  [FIPS 205], [SLH-DSA], [SPHINCS+], [전자서명. 해시 기반, 보수적이지만 서명이 큼(수\~수십 KB)],
  [(FIPS 206 예정)], [FN-DSA], [Falcon], [작은 서명, 구현 난이도 높음(부동소수점)],
  [(선정 2025)], [HQC], [HQC], [코드 기반 KEM, ML-KEM의 백업],
)


=== 알고리즘 크기와 성능 비교

PQC 도입의 실무적 비용은 대부분 *크기* 에서 온다. 연산 속도는 ML-KEM의 경우 오히려 X25519와 비슷하거나 빠르다.

#table(
  columns: (auto, auto, auto, auto, 1fr),
  [알고리즘], [보안 범주], [공개키(B)], [암호문/서명(B)], [비고],
  [X25519], [고전 128비트], [32], [32], [비교 기준],
  [ECDSA P-256], [고전 128비트], [64], [약 72], [현행 웹 인증서 주류],
  [RSA-2048], [고전 112비트], [256], [256], [],
  [ML-KEM-512], [1], [800], [768], [],
  [ML-KEM-768], [3], [1,184], [1,088], [TLS 하이브리드 기본],
  [ML-KEM-1024], [5], [1,568], [1,568], [CNSA 2.0 요구],
  [ML-DSA-44], [2], [1,312], [2,420], [],
  [ML-DSA-65], [3], [1,952], [3,309], [범용 권장],
  [ML-DSA-87], [5], [2,592], [4,627], [CNSA 2.0 요구],
  [SLH-DSA-128s], [1], [32], [7,856], [서명 느림, 검증 빠름],
  [SLH-DSA-128f], [1], [32], [17,088], [서명 빠름, 크기 큼],
  [FN-DSA-512], [1], [897], [약 666], [FIPS 206 초안 단계],
)

보안 범주 1·3·5는 각각 AES-128·AES-192·AES-256 키 탐색과 동등한 난이도를 뜻한다. 표가 말해주는 것은 분명하다. KEM 교체는 수 KB 수준으로 감당할 만하지만, 서명 교체는 인증서 체인에 서명과 공개키가 여러 번 등장하기 때문에 훨씬 무겁다. 웹 PKI 체인 하나에는 리프 서명, 중간 CA 서명, 리프·중간 공개키, SCT 서명 2\~3개, CertificateVerify 서명이 들어간다. 모두 ML-DSA-65로 바꾸면 체인 관련 데이터만 15\~20 KB가 늘어난다.

펌웨어 서명처럼 서명 횟수가 제한적이고 검증만 많은 용도에는 상태 기반 해시 서명 *LMS/XMSS*(NIST SP 800-208)가 이미 표준으로 쓰인다. 상태(사용한 일회용 키 인덱스)를 절대 재사용하면 안 되므로 HSM에서 관리해야 한다. CNSA 2.0은 소프트웨어·펌웨어 서명에 LMS/XMSS를 우선 요구한다.

NIST의 후속 일정도 짚어 두자. Falcon 기반 FN-DSA(FIPS 206)는 2025년 8월 초안이 승인 절차에 들어갔으나, 이 글을 쓰는 시점까지 최종 표준이 확정됐는지는 확인하지 못했다. 2025년 3월에는 코드 기반 KEM HQC가 ML-KEM의 백업으로 선정되었고, 초안은 약 1년 후, 최종 표준은 2027년으로 예고됐다. 별도로 추가 서명 알고리즘 공모(온램프)가 진행 중이다.

NIST는 IR 8547 초안에서 RSA·ECC 기반 알고리즘을 2030년 이후 단계적으로 폐기(deprecated)하고 2035년에는 금지(disallowed)하는 일정을 제시했다. 미국 NSA의 CNSA 2.0도 국가안보 시스템에 대해 2030년대 초반까지 PQC 전환을 요구한다.

=== 국내 KpqC

한국은 2021년부터 *KpqC(Korean Post-Quantum Cryptography)* 공모전을 진행해 2025년 1월 최종 알고리즘을 발표했다. 키 캡슐화에 SMAUG-T와 NTRU+, 전자서명에 HAETAE와 AIMer가 선정됐다. 정부는 2035년 무렵까지 국가 주요 시스템의 양자내성암호 전환을 목표로 하는 계획을 밝혔으며, 공공 부문은 KCMVP 체계에 PQC 알고리즘을 편입하는 방향으로 준비 중인 것으로 알려져 있다. 국제 상호운용이 필요한 웹·VPN은 NIST 표준을, 국내 공공 전용 시스템은 KpqC를 쓰는 이원 구조가 될 가능성이 높다.

KpqC 최종 알고리즘의 성격을 정리하면 다음과 같다(크기는 파라미터에 따라 달라 개략 비교만 한다).

#table(
  columns: (auto, auto, auto, 1fr),
  [알고리즘], [유형], [기반 문제], [특징],
  [SMAUG-T], [KEM], [격자(Module-LWE/LWR 결합)], [희소 비밀과 LWR로 암호문을 줄여 ML-KEM과 비슷하거나 작은 크기],
  [NTRU+], [KEM], [격자(NTRU)], [NTRU 계열을 개선해 복호 실패와 구현 효율 개선],
  [HAETAE], [서명], [격자(Module-LWE/SIS)], [Dilithium 계열 구조에 초구(hyperball) 분포 거부 샘플링을 써 서명 크기 축소],
  [AIMer], [서명], [대칭 프리미티브(MPC-in-the-Head)], [격자와 다른 가정. 공개키가 매우 작고 서명은 상대적으로 큼],
)

KpqC는 NIST 표준과 *다른 가정* 의 알고리즘(AIMer)을 포함해 알고리즘 다양성을 확보했다는 의미가 있다. 다만 국제 TLS 생태계(브라우저, CDN, 클라우드 KMS)는 NIST 표준만 지원하므로, 국내 알고리즘은 우선 공공·국방의 폐쇄망 VPN, 전자서명, 국가용 암호모듈에 먼저 쓰일 것이다.

=== 국내 전환 로드맵과 기관 역할

국내 PQC 전환은 여러 기관이 역할을 나눈다. 세부 일정은 계속 갱신되므로 각 기관의 최신 공고를 확인해야 한다.

#table(
  columns: (auto, 1fr),
  [기관], [역할],
  [과학기술정보통신부·국가정보원], [국가 차원의 양자내성암호 전환 계획을 발표하며 2035년 무렵까지 전환을 목표로 제시. 계획의 정확한 명칭과 세부 일정은 기관 발표 원문 확인],
  [국가정보원(국가보안기술연구소)], [국가·공공기관 암호모듈 검증(KCMVP)과 검증 대상 알고리즘 관리. PQC 알고리즘의 검증 체계 편입 추진],
  [KISA], [민간 암호 이용 가이드, 암호 기술 표준화 지원, 산업계 시범 사업],
  [금융보안원·금융위원회], [금융권의 양자내성암호 전환 준비 관련 연구·안내(세부 계획은 기관 발표 확인)],
  [TTA·국가기술표준원], [KpqC 알고리즘의 단체·국가 표준화],
)

국내 조직이 특히 유념할 지점은 *이원 구조* 다. 인터넷에 노출된 웹·API는 브라우저가 지원하는 NIST 하이브리드를 쓰고, 공공기관 내부 시스템은 KCMVP 검증 모듈과 국가 지정 알고리즘을 따라야 한다. 같은 조직이 두 체계를 모두 운영하게 되므로, 앞서 본 정책 이름 기반 추상화와 암호 인벤토리가 더 중요해진다. 금융권은 전자금융거래의 장기 보존 기록(전자서명된 거래 내역, 인증 로그)이 HNDL과 장기 위조 위험에 함께 노출되어 있어 우선순위가 높은 분야로 꼽힌다.

== 하이브리드 키 교환의 배포

=== 왜 키 교환이 먼저인가

HNDL은 *기밀성* 의 문제다. 녹화된 트래픽을 나중에 복호화하려면 키 교환을 깨면 된다. 반면 *인증(서명)* 은 실시간 공격이므로, CRQC가 실제로 등장하기 전까지는 고전 서명으로도 안전하다. 그래서 업계는 키 교환을 먼저 PQ로 바꾸고, 서명 전환(인증서 체인 전체를 ML-DSA로)은 그 다음 단계로 두었다.

=== X25519MLKEM768

TLS의 하이브리드 키 교환은 고전 ECDH(X25519)와 ML-KEM-768을 동시에 수행하고 두 공유 비밀을 이어 붙여 키를 유도한다. 둘 중 하나만 안전해도 세션 키는 안전하다. 코드포인트 `X25519MLKEM768`(0x11EC)은 IETF draft-ietf-tls-ecdhe-mlkem에 정의되어 있다.

배포 경과는 다음과 같다.

- 2023–2024년: Chrome과 Cloudflare가 초안 버전(X25519Kyber768)으로 대규모 실험
- 2024년 10–11월: Firefox 132(데스크톱, HTTP/3는 135부터)와 Chrome 131이 최종 ML-KEM 기반 `X25519MLKEM768` 을 기본 활성화
- 2025년 4월: OpenSSL 3.5(LTS)가 ML-KEM·ML-DSA·SLH-DSA를 내장하고 기본 key_share에 하이브리드 그룹 포함
- 2025년 3월: Cloudflare 기준 사람(비봇) HTTPS 트래픽의 약 35–38%가 PQ 보호
- 2025년 9월: Apple iOS 26·macOS 26 등이 URLSession·Network 프레임워크의 TLS 1.3에서 하이브리드 키 교환을 기본 제시
- 2025년 10–12월: Cloudflare가 사람 트래픽의 과반이 PQ로 보호된다고 발표, 2025 Year in Review 기준 52%(연초 약 29%)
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


=== 다른 프로토콜의 PQ 전환

TLS 밖의 프로토콜도 같은 방향으로 움직이고 있다. 각 프로토콜의 메시지 크기 제약이 전환 난이도를 결정한다.

#table(
  columns: (auto, 1fr, 1fr),
  [프로토콜], [현황], [난점],
  [SSH], [OpenSSH 9.0이 sntrup761x25519를 기본화, 9.9에 mlkem768x25519-sha256 추가, 10.0부터 기본], [호스트 키 서명은 아직 고전],
  [IPsec IKEv2], [RFC 9370(다중 키 교환)과 ML-KEM 적용 초안, 일부 상용 VPN 지원], [IKE_SA_INIT 단편화(RFC 7383) 필요],
  [QUIC/HTTP3], [TLS 1.3 그대로 사용], [Initial 패킷 1,200 B 제약으로 ClientHello가 여러 패킷에 분할],
  [DNSSEC], [연구 단계], [UDP 응답 크기 한계, 서명 다수 포함],
  [WireGuard], [사전 공유 키(PSK) 혼합으로 임시 대응, Rosenpass 등 외부 PQ 키 교환], [프로토콜 자체 고정 암호 — 민첩성 없음],
)

WireGuard의 사례는 교훈적이다. 알고리즘을 고정해 단순성과 안전성을 얻었지만, 그 대가로 알고리즘 교체가 *프로토콜 버전 교체* 가 되어 버렸다. 민첩성과 단순성은 상충 관계이고, 설계자는 그 비용을 미리 계산해야 한다.

== 암호 민첩성

PQC 전환이 가르쳐준 가장 큰 교훈은 *암호 알고리즘이 코드와 설정 곳곳에 하드코딩되어 있다* 는 사실이다. 암호 민첩성(crypto agility)은 알고리즘을 시스템 재설계 없이 교체할 수 있는 능력이다.

+ *암호 인벤토리(CBOM)*: 어떤 시스템이 어떤 알고리즘·키 길이·라이브러리·인증서를 쓰는지 목록화한다. CycloneDX는 SBOM 확장으로 CBOM(Cryptography Bill of Materials) 형식을 제공한다.
+ *위험 분류*: 데이터 기밀 기간과 외부 노출 여부로 우선순위를 정한다. 외부 TLS, VPN, 장기 보관 암호화 데이터가 최우선이다.
+ *추상화*: 애플리케이션은 "알고리즘 이름"이 아니라 "정책 이름"(예: `tls-default-2026`)을 참조하고, 중앙 설정으로 교체한다.
+ *시험*: 큰 키·서명 크기가 프로토콜(DNSSEC 응답, IKE, 인증서 체인, X.509 파서)에 미치는 영향을 시험한다.
+ *단계적 전환*: 하이브리드 키 교환 → 내부 PKI의 PQ 서명 시범 → 공개 PKI PQ 서명(표준·브라우저 정책 확정 후).


=== 전환 아키텍처와 CBOM 실무

#fig("/figures/p07/ch54-migration.svg", [PQC 전환 아키텍처: 발견 → CBOM → 위험 평가 → 정책 엔진 → 단계 전환])

암호 인벤토리는 한 가지 도구로 완성되지 않는다. *네트워크 스캔* 은 외부에 보이는 TLS·SSH 설정을, *SBOM·코드 분석* 은 애플리케이션이 링크한 암호 라이브러리와 하드코딩된 알고리즘 호출을, *KMS·HSM 목록* 은 저장 데이터 암호화 키를, *CA 발급 기록* 은 인증서를 보여준다. 이 네 출처를 자산 ID로 묶은 것이 CBOM이다. CycloneDX 1.6은 `cryptographic-asset` 구성요소 유형을 정의해 알고리즘, 프로토콜, 인증서, 키 자료를 표현한다.

```json
{
  "type": "cryptographic-asset",
  "name": "payment-api TLS server key exchange",
  "cryptoProperties": {
    "assetType": "protocol",
    "protocolProperties": {
      "type": "tls",
      "version": "1.3",
      "cipherSuites": [ { "name": "TLS_AES_128_GCM_SHA256" } ]
    }
  },
  "properties": [
    { "name": "kex.groups", "value": "X25519MLKEM768,X25519" },
    { "name": "owner", "value": "payments-platform" },
    { "name": "data.confidentiality.years", "value": "10" },
    { "name": "pqc.status", "value": "hybrid-kex" }
  ]
}
```

인벤토리의 진짜 가치는 *변경을 추적* 하는 데 있다. 한 번 만든 목록은 몇 달이면 낡는다. CI 파이프라인에서 SBOM과 함께 CBOM을 자동 생성하고, 주기적 네트워크 스캔 결과와 비교해 "등록되지 않은 엔드포인트", "정책보다 약한 알고리즘", "만료 임박 인증서"를 티켓으로 만드는 흐름이 바람직하다.

전환 우선순위는 대략 다음 순서로 정한다.

+ *외부 노출 + 장기 기밀*: 인터넷 TLS 종단(CDN·로드밸런서), 원격 접속 VPN, 파트너 전용선 암호화. 하이브리드 키 교환을 지금 켤 수 있다.
+ *내부 고가치 통신*: 데이터센터 간 복제, 백업 전송, 서비스 메시. 라이브러리 업그레이드로 대부분 해결된다.
+ *저장 데이터*: 대칭 암호(AES-256)는 이미 안전하지만, 키를 RSA로 감싼(key wrapping) 구조라면 KEK 교체가 필요하다.
+ *장수명 장비*: 10년 이상 교체되지 않는 OT·IoT·차량 장비는 지금 출하하는 펌웨어부터 PQ 서명 검증(LMS 등)과 알고리즘 교체 경로를 넣어야 한다.
+ *PKI 서명 체계*: 사설 PKI부터 ML-DSA 시범, 공개 웹 PKI는 루트 프로그램 정책을 기다린다.

#practice("하이브리드 전환 중 드러난 '숨은' 장비")[
  한 국내 대형 서비스 기업은 CDN 구간을 하이브리드로 전환한 뒤 원본 서버 구간까지 확대하던 중, 특정 데이터센터에서만 TLS 연결이 간헐적으로 지연되는 현상을 겪었다. 원인은 몇 년 전 설치된 뒤 인벤토리에서 빠져 있던 투명 TLS 검사 장비였다. 이 장비는 여러 세그먼트로 나뉜 ClientHello를 재조립하지 못해 연결을 끊었고, 클라이언트 라이브러리는 재시도 끝에 고전 그룹으로 폴백했다. 장애는 크지 않았지만 *하이브리드 협상 비율 지표* 가 없었다면 조용한 폴백으로 묻혔을 것이다. 이 회사는 이후 `$ssl_curve` 기반 하이브리드 비율을 구간별 대시보드로 만들고, 비율이 떨어지면 경로상 장비를 점검하는 절차를 추가했다(사례는 여러 공개 발표를 재구성한 것이다).
]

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
- CT는 추가 전용 머클 트리로 모든 공개 인증서를 공개하며, 포함·일관성 증명과 CAA·모니터링으로 오발급을 탐지한다.
- 브라우저는 CRLSet·CRLite로 폐기 정보를 직접 배포하고, Let's Encrypt는 2025년 OCSP를 종료하고 2026년 6일 인증서를 정식 제공했다.
- TLS 1.3 키 스케줄은 HKDF로 PSK·(EC)DHE·전사 해시를 단계적으로 섞으며, 하이브리드 그룹은 입력 비밀만 바꾼다.
- 서버 구성은 하이브리드 그룹 우선, 세션 티켓·0-RTT 기본 비활성, `$ssl_curve` 로그로 협상 비율 관찰을 원칙으로 한다.
- PQ 서명은 크기 문제로 KEM보다 늦게 전환되며, 펌웨어 서명에는 LMS/XMSS가 먼저 쓰인다.
- 국내는 NIST 하이브리드(인터넷)와 KpqC·KCMVP(공공) 이원 구조에 대비해야 한다.
- 암호 민첩성은 인벤토리(CBOM) → 우선순위 → 추상화 → 시험 → 단계 전환으로 확보한다.

#exercises(
  [인증서의 SAN에 내부 호스트 이름을 넣는 것이 왜 정보 노출인지 CT 관점에서 설명하라.],
  [OCSP soft-fail 정책이 공격자에게 어떤 이점을 주는지 시나리오로 설명하고, 단기 인증서가 이를 어떻게 완화하는지 논하라.],
  [유효기간 47일, 갱신 시작 15일 전일 때 ACME 서버가 3일간 장애가 나도 서비스가 영향받지 않는 이유를 계산으로 보여라.],
  [Mosca 부등식을 이용해, 기밀 유지 기간 15년인 통신 가입자 데이터의 PQ 전환 시급성을 평가하라.],
  [사내 TLS 검사 프록시가 X25519MLKEM768 ClientHello를 처리하는지 확인하는 시험 계획을 작성하라.],
  [TLS 1.3 키 스케줄에서 전사 해시가 다운그레이드 공격을 어떻게 막는지, ServerHello의 그룹을 공격자가 바꾸는 상황을 예로 설명하라.],
  [CDN의 두 POP에 같은 0-RTT 요청이 동시에 도착하는 경우를 그림으로 그리고, 단일 사용 티켓 방식이 이를 막지 못하는 이유와 애플리케이션 계층 대책을 제시하라.],
  [CRLite가 CT 없이는 동작할 수 없는 이유를 집합 U와 R의 관점에서 설명하라.],
  [리프·중간 인증서, SCT 2개, CertificateVerify를 모두 ML-DSA-65로 바꿀 때 늘어나는 바이트 수를 표의 값으로 계산하고, 초기 혼잡 윈도우 10 세그먼트(약 14.6 KB)와 비교하라.],
  [자기 조직의 외부 TLS 엔드포인트 하나를 골라 CycloneDX CBOM 항목을 작성하고, 위험 평가에 필요한 속성을 추가하라.],
  [공공기관 내부망과 대국민 웹 서비스를 함께 운영하는 기관이 NIST와 KpqC 알고리즘을 어떻게 병행 관리할지 정책 이름 기반 설계로 제안하라.],
)
