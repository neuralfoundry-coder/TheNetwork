#import "/style/theme.typ": *

= TLS·HTTP/2·HTTP/3·QUIC

#intro[
  - TLS 1.3 핸드셰이크의 구조, 키 스케줄, 세션 재개와 0-RTT의 위험
  - 인증서 체인 검증, OCSP·CT, 인증서 수명 단축 흐름과 자동화(ACME)
  - 하이브리드 포스트 양자 키 교환(X25519MLKEM768)과 Encrypted Client Hello(ECH)
  - HTTP/2의 바이너리 프레이밍, 스트림 다중화, HPACK, 그리고 TCP 수준 HOL 블로킹
  - QUIC의 패킷·스트림·연결 ID·손실 복구·혼잡 제어와 HTTP/3·QPACK
  - curl, openssl, nginx, dig를 이용한 실전 점검과 운영 시 유의점
  - Rapid Reset 같은 프로토콜 수준 DoS와 TLS 운영 방어
]

== 웹 전송 계층의 30년

1990년대 중반 Netscape가 만든 SSL 2.0·3.0은 "웹 페이지를 도청과 변조로부터 보호한다"는 단순한 목표에서 출발했다. IETF가 이를 넘겨받아 1999년 TLS 1.0(RFC 2246)을 표준화했고, 2006년 TLS 1.1, 2008년 TLS 1.2(RFC 5246)가 뒤따랐다. TLS 1.2는 10년 가까이 인터넷 보안의 기반이었지만, 수많은 선택지(키 교환 방식, 암호 모드, 압축, 재협상)가 서로 엮이며 BEAST, CRIME, Lucky13, POODLE, FREAK, Logjam, ROBOT 같은 공격이 연이어 등장했다. 2018년 발표된 TLS 1.3(RFC 8446)은 "선택지를 줄이는 것이 곧 보안"이라는 교훈을 반영해 구조를 재설계했다.

같은 기간 HTTP도 진화했다. 1997년의 HTTP/1.1(현재는 RFC 9110·9112로 재정리)은 텍스트 기반 요청-응답 프로토콜로, 한 TCP 연결에서 한 번에 하나의 요청만 처리할 수 있었다. 브라우저는 이를 우회하려고 도메인당 6개 정도의 병렬 연결을 열었고, 웹 개발자는 도메인 샤딩, 이미지 스프라이트, 파일 연결(concatenation) 같은 편법을 동원했다. Google의 SPDY 실험이 2015년 HTTP/2(RFC 7540, 현재 RFC 9113)로 표준화되면서 하나의 연결에 여러 요청을 다중화하는 시대가 열렸다.

그러나 HTTP/2는 여전히 TCP 위에서 동작했다. TCP는 바이트 스트림의 순서를 보장하므로 패킷 하나가 손실되면 그 뒤의 모든 데이터가 재전송을 기다린다. 이 *전송 계층 HOL(Head-of-Line) 블로킹* 과, 커널에 박혀 있어 바꾸기 어려운 TCP의 경직성을 해결하기 위해 Google은 2012년경 gQUIC을 실험했고, IETF는 이를 재설계해 2021년 QUIC v1(RFC 9000), 2022년 HTTP/3(RFC 9114)를 발표했다.

#fig("/figures/p03/ch23-stack.svg", [HTTP 버전별 프로토콜 스택. HTTP/3은 TCP 대신 UDP 위의 QUIC을 쓰며, TLS 1.3이 QUIC 내부에 통합된다], width: 92%)

#table(
  columns: (auto, auto, auto, 1fr),
  [프로토콜], [표준], [전송], [핵심 특징],
  [HTTP/1.1], [RFC 9112], [TCP], [텍스트, 연결당 요청 1개(파이프라이닝은 사실상 미사용), keep-alive],
  [HTTP/2], [RFC 9113], [TCP+TLS], [바이너리 프레임, 스트림 다중화, HPACK 헤더 압축],
  [HTTP/3], [RFC 9114], [QUIC(UDP)], [스트림별 독립 전송, QPACK, 연결 이동, 0-RTT],
  [TLS 1.3], [RFC 8446], [TCP/QUIC], [1-RTT 핸드셰이크, PFS 필수, AEAD만 허용],
  [QUIC v1], [RFC 9000·9001·9002], [UDP], [전송·암호·혼잡 제어 통합, 사용자 공간 구현],
)

== TLS 1.3

=== 설계 원칙: 줄이고, 숨기고, 빠르게

TLS 1.3이 TLS 1.2에서 제거한 것을 보면 설계 철학이 드러난다.

- *정적 RSA·정적 DH 키 교환 제거* — 서버 개인키가 유출되면 과거 녹화된 트래픽이 모두 복호화되는 문제를 없앴다. 모든 키 교환은 (EC)DHE 기반의 일회용 키를 쓰므로 *전방 비밀성(PFS)* 이 기본이다.
- *비AEAD 암호 제거* — CBC 모드, RC4, 3DES, 압축, 재협상이 모두 사라졌다. 허용되는 암호 스위트는 `TLS_AES_128_GCM_SHA256`, `TLS_AES_256_GCM_SHA384`, `TLS_CHACHA20_POLY1305_SHA256` 등 다섯 개뿐이다.
- *암호 스위트 분리* — 1.2의 스위트 이름은 키 교환·인증·암호·해시를 모두 묶었지만, 1.3에서는 대칭 암호와 해시만 스위트로 정하고 키 교환 그룹(`supported_groups`)과 서명 알고리즘(`signature_algorithms`)은 별도 확장으로 협상한다.
- *핸드셰이크 암호화* — ServerHello 이후의 모든 메시지(인증서 포함)가 암호화된다. 수동 관찰자는 더 이상 서버 인증서를 볼 수 없다.
- *1-RTT* — 클라이언트가 첫 메시지(ClientHello)에 미리 키 공유값(`key_share`)을 넣어 보내므로, 서버는 한 번의 응답으로 핸드셰이크를 끝낼 수 있다.

=== 핸드셰이크 흐름

TLS 1.3 전체 핸드셰이크는 다음 순서로 진행된다. 괄호 `{}` 는 핸드셰이크 키로 암호화된 메시지, `[]` 는 애플리케이션 트래픽 키로 암호화된 메시지를 뜻한다.

```text
Client                                           Server
ClientHello
  + supported_versions, key_share
  + signature_algorithms, server_name(SNI), ALPN
                        -------->
                                            ServerHello
                                            + key_share
                                  {EncryptedExtensions}
                                  {Certificate}
                                  {CertificateVerify}
                                  {Finished}
                        <--------  [Application Data*]
{Finished}
[Application Data]      <------->  [Application Data]
```

ClientHello에는 클라이언트가 지원하는 그룹 중 서버가 고를 만한 것(예: X25519)의 공개값이 미리 들어간다. 서버가 그 그룹을 지원하지 않으면 `HelloRetryRequest` 로 다른 그룹을 요구하고, 이 경우 1 RTT가 추가된다. 호환성을 위해 ClientHello의 `legacy_version` 필드는 여전히 0x0303(TLS 1.2)으로 표기되고 실제 버전은 `supported_versions` 확장에 들어간다. 중간 장비(미들박스)가 낯선 버전 번호에 오작동하는 문제, 이른바 *프로토콜 경직화(ossification)* 를 피하기 위한 장치다.

`CertificateVerify` 는 지금까지의 핸드셰이크 전체 해시(transcript hash)에 서버 개인키로 서명한 값이다. 이로써 서버는 인증서의 공개키에 대응하는 개인키를 가졌음을 증명하고, 동시에 다운그레이드나 메시지 변조가 없었음을 보장한다. `Finished` 는 transcript에 대한 HMAC으로 양측이 같은 키를 도출했음을 확인한다.

=== 키 스케줄

TLS 1.3의 키 도출은 HKDF(RFC 5869)의 Extract·Expand 두 단계를 사슬처럼 엮는다. 입력 비밀값은 세 단계에서 들어온다.

#table(
  columns: (auto, 1fr, 1fr),
  [단계], [입력], [도출되는 키],
  [Early Secret], [PSK(세션 재개 시) 또는 0], [`client_early_traffic_secret`(0-RTT), binder 키],
  [Handshake Secret], [(EC)DHE 공유 비밀], [클라이언트·서버 핸드셰이크 트래픽 키],
  [Master Secret], [0(추가 입력 없음)], [애플리케이션 트래픽 키, `resumption_master_secret`, exporter],
)

각 트래픽 비밀은 `HKDF-Expand-Label` 에 transcript 해시를 섞어 만들므로, 어느 한 단계의 메시지가 바뀌면 이후 모든 키가 달라진다. 연결 중에는 `KeyUpdate` 메시지로 애플리케이션 키를 갱신해 장시간 연결에서도 키 사용량을 제한할 수 있다. 디버깅 시에는 `SSLKEYLOGFILE` 환경 변수로 이 비밀값들을 파일에 기록해 Wireshark가 복호화하게 할 수 있지만, 운영 환경에서 절대 켜 두어서는 안 된다.

=== 세션 재개와 0-RTT

서버는 핸드셰이크가 끝난 뒤 `NewSessionTicket` 을 보내고, 클라이언트는 다음 연결에서 이 티켓을 PSK로 제시한다. PSK에 (EC)DHE를 함께 쓰는 `psk_dhe_ke` 모드가 권장되며, 이 경우 재개된 연결에도 전방 비밀성이 유지된다.

0-RTT(early data)는 한 걸음 더 나아가 ClientHello와 함께 애플리케이션 데이터를 보낸다. 첫 응답까지의 지연이 0 RTT로 줄지만 두 가지 대가가 있다.

+ *재전송(replay) 공격* — 공격자가 0-RTT 패킷을 복사해 다시 보내면 서버는 이를 구분하기 어렵다. 결제나 주문 같은 비멱등(non-idempotent) 요청이 두 번 실행될 수 있다.
+ *전방 비밀성 약화* — 0-RTT 데이터는 PSK에서만 도출된 키로 암호화되므로, 티켓 암호화 키가 유출되면 해당 데이터가 노출된다.

따라서 실무에서는 0-RTT를 GET 같은 멱등 요청에만 허용하고, 서버는 `Early-Data: 1` 헤더(RFC 8470)를 백엔드에 전달해 애플리케이션이 판단하게 한다. 백엔드는 위험한 요청에 `425 Too Early` 로 응답해 클라이언트가 1-RTT로 다시 보내게 할 수 있다. 여러 서버가 티켓을 공유하는 경우 티켓 암호화 키(STEK)를 주기적으로 회전하고, 단일 사용 티켓 캐시나 시간 창 검사로 재전송 범위를 좁혀야 한다.

#fig("/figures/p03/ch23-handshake.svg", [TCP+TLS 1.3은 첫 HTTP 요청까지 2 RTT, QUIC은 1 RTT가 필요하다. 세션 티켓이 있으면 QUIC 0-RTT로 첫 패킷에 요청을 실을 수 있지만 재전송 공격을 고려해야 한다], width: 95%)

=== 인증서와 PKI

TLS 인증은 X.509 인증서 체인에 의존한다. 서버는 리프(leaf) 인증서와 중간 CA 인증서를 보내고, 클라이언트는 자신이 신뢰하는 루트 저장소까지 체인을 구성해 서명, 유효 기간, 이름(SAN), 키 용도, 폐지 상태를 검사한다. 운영에서 자주 겪는 문제는 대부분 이 체인 단계에서 발생한다.

#table(
  columns: (auto, 1fr, 1fr),
  [증상], [원인], [해결],
  [일부 안드로이드·자바 클라이언트만 실패], [중간 인증서 누락(브라우저는 AIA로 보완하지만 다른 클라이언트는 못 함)], [fullchain 파일로 리프+중간을 함께 제공],
  [`certificate has expired`], [갱신 누락, 혹은 오래된 루트 만료(교차 서명 체인)], [ACME 자동 갱신, 만료 모니터링],
  [`hostname mismatch`], [SAN에 해당 이름 없음, 와일드카드 레벨 불일치], [`*.example.com` 은 한 단계만 매칭됨을 확인],
  [핸드셰이크 지연], [OCSP 조회 지연, 큰 체인(RSA 4096 다단)], [OCSP 스테이플링, ECDSA P-256 인증서],
)

*인증서 투명성(CT, RFC 6962)* 은 CA가 발급한 모든 인증서를 공개 로그에 기록하게 해 잘못 발급된 인증서를 사후에 탐지하게 한다. 크롬·사파리는 SCT(Signed Certificate Timestamp)가 없는 공인 인증서를 거부한다. 조직은 crt.sh 같은 CT 검색 서비스나 모니터링 도구로 자기 도메인에 대한 예상치 못한 발급을 감시해야 한다.

폐지 확인은 오랫동안 약점이었다. CRL은 크고, OCSP는 프라이버시 노출과 지연 문제가 있으며, 브라우저 대부분은 OCSP 실패 시 그냥 통과시키는 soft-fail 방식을 썼다. 이런 이유로 CA/Browser Forum은 2023년 이후 OCSP를 선택 사항으로 돌리고 CRL 기반으로 회귀하는 방향을 택했으며, Let's Encrypt는 2025년 OCSP 서비스를 종료했다. 동시에 인증서 수명 자체를 줄여 폐지의 필요성을 낮추는 흐름이 강해졌다. CA/B Forum은 2025년 공인 TLS 인증서 최대 유효 기간을 단계적으로 줄여 2029년에는 47일로 만드는 안을 채택했다. 수동 갱신은 더 이상 현실적인 선택지가 아니며, *ACME(RFC 8555)* 기반 자동 발급·갱신이 사실상 필수가 됐다.

```bash
# 인증서 체인과 만료일 확인
openssl s_client -connect www.example.com:443 -servername www.example.com \
  -showcerts </dev/null 2>/dev/null | openssl x509 -noout -subject -issuer -dates

# 협상된 프로토콜·암호·키 교환 그룹 확인
openssl s_client -connect www.example.com:443 -tls1_3 -brief </dev/null
# 출력 예: Protocol version: TLSv1.3
#          Ciphersuite: TLS_AES_256_GCM_SHA384
#          Negotiated TLS1.3 group: X25519MLKEM768

# OCSP 스테이플링 여부
openssl s_client -connect www.example.com:443 -status </dev/null | grep -A3 "OCSP"
```

=== 포스트 양자 하이브리드 키 교환

대규모 양자 컴퓨터가 등장하면 쇼어 알고리즘으로 RSA와 타원곡선 이산로그 문제가 풀린다. 아직 그런 컴퓨터는 없지만, 공격자가 지금 암호문을 저장해 두었다가 나중에 복호화하는 *"지금 수집, 나중에 해독(Harvest Now, Decrypt Later)"* 위협 때문에 키 교환부터 먼저 교체하는 것이 업계의 합의다. 서명(인증)은 실시간 공격만 막으면 되므로 상대적으로 덜 급하다.

NIST는 2024년 8월 격자 기반 키 캡슐화 메커니즘 ML-KEM(FIPS 203, 구 CRYSTALS-Kyber)을 표준으로 발표했다. TLS에서는 새 알고리즘의 아직 검증되지 않은 위험을 헤지하기 위해 고전 알고리즘과 결합한 *하이브리드* 방식을 쓴다. 대표가 `X25519MLKEM768`(코드포인트 0x11EC)로, X25519 공유 비밀과 ML-KEM-768 공유 비밀을 연결해 키 스케줄에 넣는다. 둘 중 하나만 안전해도 전체가 안전하다.

#table(
  columns: (auto, auto, 1fr),
  [항목], [X25519], [X25519MLKEM768],
  [ClientHello key_share 크기], [32바이트], [약 1,216바이트(32+1,184)],
  [ServerHello key_share 크기], [32바이트], [약 1,120바이트(32+1,088)],
  [양자 내성], [없음], [ML-KEM 부분이 제공],
  [연산 비용], [매우 낮음], [ML-KEM 자체는 X25519와 비슷하게 빠름],
)

Chrome은 2024년 11월(버전 131)부터 X25519MLKEM768을 기본 활성화했고 Firefox, Safari(iOS·macOS 26 계열), 주요 CDN과 클라우드 로드밸런서가 뒤따랐다. Cloudflare는 2025년 말 자사로 들어오는 사람(브라우저) 트래픽의 대략 절반이 포스트 양자 키 교환을 사용한다고 보고했다. OpenSSL 3.5(2025년 4월, LTS)는 ML-KEM을 기본 내장하고 하이브리드 그룹을 기본 목록에 넣었다.

운영 측면에서 가장 큰 변화는 *ClientHello가 커진다* 는 점이다. 키 공유값이 1KB 이상 늘면서 ClientHello가 하나의 TCP 세그먼트(약 1,400바이트)를 넘어 두 개로 쪼개지는 경우가 생긴다. ClientHello가 한 패킷에 들어 있다고 가정하고 SNI를 파싱하던 일부 방화벽, IPS, 로드밸런서가 연결을 끊거나 타임아웃시키는 사례가 실제로 보고됐다. 포스트 양자 전환 전에 사내 보안 장비가 분할된 ClientHello를 재조립할 수 있는지 반드시 시험해야 한다.

```bash
# OpenSSL 3.5 이상: 하이브리드 그룹만 제시해 서버 지원 여부 확인
openssl s_client -connect www.example.com:443 -groups X25519MLKEM768 -brief </dev/null

# nginx(OpenSSL 3.5 링크) 설정 예
# ssl_ecdh_curve X25519MLKEM768:X25519:prime256v1;
```

=== Encrypted Client Hello(ECH)

TLS 1.3이 인증서를 암호화했지만 ClientHello는 여전히 평문이다. 특히 SNI(Server Name Indication) 확장에는 접속하려는 호스트명이 그대로 들어 있어, 망 사업자나 검열 장비가 사용자가 방문하는 사이트를 알 수 있고 SNI 기반 차단도 가능하다. 국내에서도 2019년 불법 사이트 차단에 SNI 필드 검사가 도입되며 논란이 된 바 있다.

ECH(RFC 9849, 2026년 3월 Proposed Standard로 발행)는 ClientHello를 둘로 나눈다. 바깥 *ClientHelloOuter* 에는 CDN 같은 공용 이름(예: `cloudflare-ech.com`)만 넣고, 진짜 SNI와 민감한 확장을 담은 *ClientHelloInner* 는 서버의 공개키로 HPKE(RFC 9180) 암호화해 바깥 메시지의 확장에 싣는다. 클라이언트는 서버의 ECH 공개키 설정(ECHConfig)을 DNS의 HTTPS 레코드(RFC 9460)에서 얻는다. 같은 IP 뒤에 수많은 사이트가 있는 CDN에서 가장 효과가 크며, 공용 이름이 하나뿐이면 관찰자는 "어떤 CDN 고객 사이트에 접속했다" 이상을 알 수 없다.

ECH가 제대로 동작하려면 DNS 조회 자체도 보호돼야 한다. 평문 DNS로 HTTPS 레코드를 조회하면 그 질의에서 호스트명이 노출되므로, DoH(DNS over HTTPS)나 DoT와 함께 쓰는 것이 전제다. 기업 보안 측면에서는 반대로 SNI 기반 URL 필터링, DLP, 섀도 IT 탐지가 무력화된다. 기업망은 관리 단말에 정책으로 ECH를 끄거나, 사내 DNS 리졸버에서 HTTPS 레코드의 `ech` 파라미터를 제거하거나, 명시적 프록시·TLS 검사 장비를 사용하는 방식으로 대응한다. 이런 선택은 사용자 고지와 개인정보 보호 정책 안에서 이뤄져야 한다.

```bash
# HTTPS 레코드 조회: ALPN, ECH 설정, IP 힌트 확인
dig +short HTTPS crypto.cloudflare.com
# 1 . alpn="http/1.1,h2" ipv4hint=... ech=AEX+DQBB... ipv6hint=...
```

== HTTP/2

=== 바이너리 프레이밍과 스트림

HTTP/2는 HTTP 의미론(메서드, 상태 코드, 헤더)은 그대로 두고 전송 형식만 바꾼다. 모든 통신은 9바이트 헤더를 가진 *프레임* 단위로 이뤄진다.

#table(
  columns: (auto, auto, 1fr),
  [필드], [크기], [의미],
  [Length], [24비트], [페이로드 길이(기본 최대 16KB, `SETTINGS_MAX_FRAME_SIZE` 로 확장)],
  [Type], [8비트], [DATA, HEADERS, PRIORITY, RST_STREAM, SETTINGS, PUSH_PROMISE, PING, GOAWAY, WINDOW_UPDATE, CONTINUATION],
  [Flags], [8비트], [END_STREAM, END_HEADERS, PADDED 등],
  [Stream ID], [31비트], [클라이언트 시작 스트림은 홀수, 서버 시작은 짝수, 0은 연결 제어],
)

하나의 TCP 연결 안에서 요청마다 새 스트림이 생기고, 서로 다른 스트림의 프레임이 섞여(interleave) 전송된다. 덕분에 브라우저는 도메인당 한 연결만으로 수십 개 리소스를 동시에 받는다. 도메인 샤딩은 오히려 연결 설정 비용과 혼잡 제어 분산 때문에 해가 되며, HTTP/2 시대에는 하나의 출처로 통합하는 편이 낫다.

연결은 클라이언트가 보내는 24바이트 *연결 프리페이스*(`PRI * HTTP/2.0` 으로 시작하는 문자열)와 SETTINGS 교환으로 시작한다. TLS 위에서는 ALPN 확장으로 `h2` 를 협상하며, 평문 HTTP/2(`h2c`)는 브라우저가 지원하지 않아 주로 내부 gRPC 통신에서 쓰인다.

=== 흐름 제어와 우선순위

HTTP/2는 TCP의 흐름 제어와 별개로 스트림별·연결별 흐름 제어 창을 가진다. 기본 창은 65,535바이트이며 수신자가 `WINDOW_UPDATE` 로 늘린다. 대용량 다운로드가 느리다면 서버나 프록시의 초기 창 크기가 작게 설정되지 않았는지 확인해야 한다. 고지연 회선에서는 창 크기가 BDP(대역폭×지연)보다 작으면 처리량이 창에 묶인다.

RFC 7540의 트리 기반 우선순위는 구현이 복잡하고 서버마다 동작이 달라 사실상 실패했다. RFC 9113은 이를 폐기(deprecated)했고, 대신 RFC 9218 *확장 가능한 우선순위* 가 `Priority: u=3, i` 같은 간단한 헤더(긴급도 0\~7, 점진적 여부)를 정의했다. 이 방식은 HTTP/3에서도 동일하게 쓰인다.

서버 푸시(PUSH_PROMISE)는 클라이언트가 요청하기 전에 리소스를 밀어 넣는 기능이었지만, 이미 캐시에 있는 리소스를 중복 전송하는 문제가 잦았다. Chrome은 2022년 서버 푸시를 제거했고, 대안으로 `103 Early Hints`(RFC 8297) 응답으로 `Link: rel=preload` 를 먼저 보내는 방식이 권장된다.

=== HPACK

HTTP 헤더는 요청마다 반복되는 내용(쿠키, User-Agent, Accept 등)이 많다. HPACK(RFC 7541)은 61개 항목의 *정적 테이블*, 연결마다 쌓이는 *동적 테이블*, 그리고 허프만 부호화로 헤더를 압축한다. 이미 보낸 헤더는 테이블 인덱스 하나(1\~2바이트)로 대체된다. TLS 압축을 노린 CRIME 공격을 피하기 위해 HPACK은 일반 압축이 아니라 "완전히 같은 값만 인덱스로 대체"하는 보수적 방식을 쓰고, 민감한 헤더는 `never indexed` 로 표시할 수 있다.

=== TCP HOL 블로킹의 한계

HTTP/2의 스트림 다중화는 애플리케이션 계층의 HOL 블로킹(앞 요청이 끝나야 뒤 요청을 처리)을 없앴지만, 모든 스트림이 하나의 TCP 바이트 스트림을 공유하므로 패킷 하나가 손실되면 모든 스트림이 멈춘다. 손실률 1\~2%의 모바일 망에서는 오히려 HTTP/1.1의 6개 병렬 연결보다 느려지는 경우가 측정됐다. 또한 TCP 핸드셰이크와 TLS 핸드셰이크가 순차적으로 일어나 최소 2 RTT가 필요하고, Wi-Fi에서 LTE로 바뀌면 IP 주소가 달라져 연결이 끊긴다. 이 세 가지가 QUIC을 만든 직접적인 동기다.

== QUIC

=== 왜 UDP 위에 새로 만들었나

TCP를 고치려는 시도는 여럿 있었다. TCP Fast Open(TFO)은 SYN에 데이터를 싣지만, 미들박스가 낯선 옵션을 떨어뜨려 배포가 거의 실패했다. SCTP는 다중 스트림을 지원하지만 NAT와 방화벽을 통과하지 못했다. 인터넷에서 새 전송 프로토콜이 살아남으려면 이미 통과되는 UDP 위에 올리고, 미들박스가 볼 수 있는 헤더를 최소화해 *다시는 경직되지 않게* 해야 한다는 결론이었다.

QUIC의 주요 설계 결정은 다음과 같다.

- *사용자 공간 구현* — 커널이 아닌 애플리케이션 라이브러리(quiche, ngtcp2, msquic, quic-go, lsquic, s2n-quic 등)로 구현돼 브라우저·서버 업데이트만으로 진화한다.
- *TLS 1.3 통합(RFC 9001)* — TLS 레코드 계층 대신 QUIC 패킷 보호를 쓰고, TLS 핸드셰이크 메시지만 CRYPTO 프레임으로 운반한다. 전송 파라미터도 TLS 확장으로 함께 인증된다.
- *거의 모든 것을 암호화* — 패킷 번호와 대부분의 헤더 비트, ACK, 스트림 정보가 암호화돼 미들박스가 해석하거나 조작할 수 없다.
- *연결 ID* — 연결은 IP·포트 4-튜플이 아니라 연결 ID(CID)로 식별된다. 주소가 바뀌어도 연결이 유지된다.

=== 패킷 구조와 암호화 수준

QUIC 패킷은 *긴 헤더(Long Header)* 와 *짧은 헤더(Short Header)* 로 나뉜다. 긴 헤더는 핸드셰이크 단계에서 쓰이며 버전과 출발지·목적지 CID를 모두 담는다. 핸드셰이크가 끝나면 목적지 CID만 담은 짧은 헤더(1-RTT 패킷)를 쓴다.

#table(
  columns: (auto, auto, 1fr),
  [패킷 유형], [암호화 키], [용도],
  [Initial], [목적지 CID와 버전별 공개 솔트로 도출(사실상 난독화)], [ClientHello·ServerHello 운반. 최소 1,200바이트로 패딩],
  [0-RTT], [재개 PSK에서 도출], [early data],
  [Handshake], [핸드셰이크 비밀], [인증서·Finished],
  [Retry], [무결성 태그만], [주소 검증 토큰 전달],
  [1-RTT(짧은 헤더)], [애플리케이션 비밀], [모든 데이터],
)

Initial 패킷의 키는 공개된 값으로 누구나 도출할 수 있으므로 기밀성은 없다. Wireshark가 QUIC의 ClientHello와 SNI를 보여 줄 수 있는 이유이며, ECH가 QUIC에서도 의미를 갖는 이유다. 클라이언트 Initial을 1,200바이트 이상으로 채우는 규칙은 경로 MTU가 최소한 이 크기를 지원하는지 확인하고, *증폭 공격* 을 막기 위한 것이다. 서버는 주소가 검증되기 전까지 받은 바이트의 3배 이상을 보내지 않는다(anti-amplification limit). 포스트 양자 키 공유처럼 ClientHello가 커지면 Initial이 여러 패킷으로 나뉜다.

=== 스트림과 프레임

QUIC 연결 안에는 여러 *스트림* 이 있다. 스트림 ID의 하위 2비트가 시작 주체(클라이언트·서버)와 방향(양방향·단방향)을 나타낸다. 각 스트림은 독립적으로 순서가 보장되므로, 한 스트림의 패킷이 손실돼도 다른 스트림은 계속 전달된다. 이것이 전송 계층 HOL 블로킹 해소의 핵심이다.

주요 프레임으로는 STREAM, ACK(최대 256개 범위까지 SACK과 유사하게 표현), CRYPTO, MAX_DATA·MAX_STREAM_DATA(흐름 제어), MAX_STREAMS, NEW_CONNECTION_ID, PATH_CHALLENGE·PATH_RESPONSE, CONNECTION_CLOSE, HANDSHAKE_DONE, DATAGRAM(RFC 9221, 신뢰성 없는 전송) 등이 있다. 하나의 UDP 데이터그램에 여러 QUIC 패킷을, 하나의 패킷에 여러 프레임을 담을 수 있다.

=== 손실 복구와 혼잡 제어

RFC 9002는 TCP의 교훈을 반영해 손실 복구를 개선했다.

- *단조 증가 패킷 번호* — 재전송 시 같은 번호를 다시 쓰지 않으므로 TCP의 재전송 모호성(원본 ACK인지 재전송 ACK인지) 문제가 없다. RTT 측정이 정확해진다.
- *ACK 지연 명시* — 수신자가 ACK를 얼마나 늦췄는지 알려 주어 RTT 추정에서 제외한다.
- *PTO(Probe Timeout)* — TCP의 RTO와 TLP를 통합한 타이머로, 타임아웃 시 혼잡 창을 붕괴시키지 않고 탐침 패킷을 보낸다.
- *플러그블 혼잡 제어* — 기본 권고는 NewReno 유사 알고리즘이지만 구현체는 CUBIC, BBRv1·v2·v3 등을 자유롭게 쓴다. 사용자 공간이므로 서비스별로 다르게 설정하기도 쉽다.

=== 연결 이동과 NAT 재바인딩

스마트폰이 Wi-Fi에서 셀룰러로 넘어가면 출발지 IP가 바뀐다. TCP라면 연결이 끊기고 다시 핸드셰이크해야 하지만, QUIC은 같은 연결 ID로 새 주소에서 패킷을 보낸다. 서버는 PATH_CHALLENGE로 새 경로를 검증한 뒤 계속 통신한다. 관찰자가 이동 전후 연결을 연결 짓지 못하도록 클라이언트는 이동 시 새 연결 ID로 바꾼다(NEW_CONNECTION_ID로 미리 여러 개를 받아 둔다).

이 기능은 로드밸런서 설계를 어렵게 한다. 4-튜플 해시로 백엔드를 고르는 L4 로드밸런서는 주소가 바뀐 패킷을 다른 서버로 보내 버린다. 그래서 대규모 사업자는 *연결 ID 안에 서버 식별 정보를 인코딩* 하고(IETF QUIC-LB 초안), 로드밸런서가 CID를 읽어 라우팅하게 한다. Katran, Envoy, 각 클라우드의 UDP 로드밸런서가 이런 방식을 지원한다. NAT 타임아웃도 중요하다. 많은 가정용 공유기와 통신사 CGNAT는 UDP 매핑을 30초~2분 만에 지우므로, QUIC 구현은 유휴 타임아웃과 PING 간격을 이에 맞춰 조정한다.

=== 버전과 확장

QUIC은 버전 협상을 처음부터 내장했다. RFC 9369는 QUIC v2를 정의했는데, 기능은 v1과 같고 버전 번호와 Initial 솔트만 다르다. 미들박스가 v1 값에 고착되지 않도록 *일부러 바꿔 보는* 버전이다. 같은 취지로 GREASE(RFC 8701·9287) 값을 무작위로 섞어 보내 낯선 값에 대한 관용성을 유지한다. 이 밖에 Multipath QUIC, ACK 빈도 조절, 신뢰성 없는 DATAGRAM을 이용한 MASQUE(CONNECT-UDP, RFC 9298) 프록시, WebTransport 등이 QUIC 위에서 발전하고 있다. Apple의 iCloud Private Relay와 각종 VPN 대체 서비스가 MASQUE를 쓴다.

== HTTP/3

=== HTTP/3 매핑과 QPACK

HTTP/3(RFC 9114)은 HTTP/2의 의미를 QUIC 스트림에 대응시킨다. 요청 하나가 클라이언트 시작 양방향 스트림 하나를 쓰고, HEADERS·DATA 프레임이 그 안에 들어간다. 스트림 다중화와 흐름 제어는 QUIC이 담당하므로 HTTP/3 프레임 종류는 HTTP/2보다 단순하다. 연결 수준 설정은 별도의 단방향 *제어 스트림* 으로 보낸다.

헤더 압축은 HPACK을 그대로 쓸 수 없다. HPACK의 동적 테이블은 헤더 블록이 순서대로 도착한다고 가정하는데, QUIC에서는 스트림 간 도착 순서가 보장되지 않기 때문이다. QPACK(RFC 9204)은 동적 테이블 갱신을 별도의 *인코더 스트림* 으로 보내고, 디코더가 처리 상태를 *디코더 스트림* 으로 알린다. 인코더는 아직 상대가 받지 못한 항목을 참조할지(압축률↑, 블로킹 위험↑) 말지를 `SETTINGS_QPACK_BLOCKED_STREAMS` 범위 안에서 결정한다.

=== HTTP/3 발견: Alt-Svc와 HTTPS 레코드

클라이언트는 처음부터 서버가 HTTP/3을 지원하는지 알 수 없다. 두 가지 발견 방법이 있다.

+ *Alt-Svc 헤더* — 서버가 HTTP/1.1이나 HTTP/2 응답에 `Alt-Svc: h3=":443"; ma=86400` 을 붙인다. 브라우저는 이를 기억했다가 다음 연결부터 QUIC을 시도한다. 첫 방문은 항상 TCP다.
+ *DNS HTTPS 레코드(RFC 9460)* — DNS 응답에 `alpn="h3,h2"` 가 있으면 첫 연결부터 QUIC을 시도할 수 있다. ECH 설정과 IP 힌트도 같은 레코드에 담긴다.

UDP 443이 막힌 망도 여전히 많다. 기업 방화벽 다수가 "알 수 없는 UDP"를 차단하며, 일부 보안 솔루션은 QUIC을 의도적으로 막아 브라우저가 TCP로 내려오게 한 뒤 TLS 검사를 수행한다. 브라우저는 QUIC과 TCP를 동시에 시도하거나(Happy Eyeballs와 유사한 경주) QUIC 실패를 기억해 일정 기간 TCP만 쓴다. 따라서 HTTP/3을 도입하더라도 *HTTP/2·HTTP/1.1 폴백은 반드시 유지* 해야 한다.

=== 도입 현황과 성능 효과

HTTP/3은 2022년 표준화 이후 빠르게 확산됐다. 측정 방식에 따라 수치가 다르다. Cloudflare Radar의 요청 기준으로는 HTTP/3 비중이 수년째 20\~30% 수준에서 완만하게 움직이고(2025년 연간 리뷰는 "소폭 증가"로 기술), HTTP/2가 절반가량, HTTP/1.x가 나머지다. 웹사이트 기준인 W3Techs 집계로는 2025년 말 전체 사이트의 약 36%, 2026년 중반 약 40%가 HTTP/3을 지원한다. "지원 사이트 비율"과 "실제 HTTP/3으로 처리된 요청 비율"은 다른 지표라는 점에 주의한다. Google(검색·YouTube), Meta(앱 트래픽 대부분), Cloudflare, Akamai, Fastly, AWS CloudFront가 HTTP/3을 지원한다. 국내에서도 네이버·카카오 등 대형 포털과 글로벌 CDN을 쓰는 커머스·미디어 사이트를 중심으로 HTTP/3 응답이 관찰된다.

성능 이득은 균일하지 않다. 유선망의 짧은 RTT·낮은 손실 환경에서는 HTTP/2와 차이가 작고, 오히려 CPU 사용량은 QUIC이 더 높다. TCP는 커널의 TSO·GRO와 NIC 오프로드, kTLS의 혜택을 받지만 QUIC은 사용자 공간에서 패킷마다 암호화·복호화하고 시스템 콜을 부른다. 이를 줄이기 위해 UDP GSO/GRO, `sendmmsg`, 배치 처리, 심지어 eBPF·AF_XDP 경로가 쓰인다. 반대로 고지연·고손실 모바일 망, 잦은 망 전환, 연결 수립 비중이 큰 짧은 요청에서는 HTTP/3이 꼬리 지연(p95·p99)을 크게 줄인다. 영상 스트리밍 사업자들이 재버퍼링 감소를 보고한 것도 이 영역이다.

#table(
  columns: (auto, 1fr, 1fr),
  [환경], [HTTP/3 효과], [비고],
  [유선·데이터센터 내부], [작음], [CPU 비용 증가가 더 클 수 있음. 내부 RPC는 HTTP/2(gRPC) 유지가 일반적],
  [모바일·해외 고지연], [큼], [연결 수립 RTT 절감, HOL 블로킹 제거],
  [Wi-Fi↔셀룰러 전환], [큼], [연결 이동으로 끊김 없음],
  [UDP 차단 기업망], [없음(폴백)], [폴백 지연이 추가되지 않도록 브라우저 경주 동작 확인],
)

== 실전 점검과 서버 설정

=== curl로 프로토콜 확인

curl은 7.66부터 HTTP/3을 실험 지원했고, 현재는 ngtcp2·nghttp3 또는 OpenSSL 3.5의 QUIC 스택과 빌드된 배포판에서 안정적으로 쓸 수 있다. `curl -V` 출력의 Features에 `HTTP3` 이 있는지 먼저 확인한다.

```bash
# HTTP/3만 사용(실패하면 에러)
curl --http3-only -sI https://www.example.com/ | head -1
# HTTP/3 200

# HTTP/3 시도 후 실패 시 폴백
curl --http3 -sI -o /dev/null -w '%{http_version} %{time_connect} %{time_appconnect}\n' \
  https://www.example.com/

# HTTP/2로 Alt-Svc 광고 확인
curl --http2 -sI https://www.example.com/ | grep -i alt-svc
# alt-svc: h3=":443"; ma=86400

# 연결 단계별 시간 비교(DNS, TCP, TLS, 첫 바이트)
curl -so /dev/null -w 'dns=%{time_namelookup} tcp=%{time_connect} \
tls=%{time_appconnect} ttfb=%{time_starttransfer}\n' https://www.example.com/
```

QUIC에서는 TCP 핸드셰이크가 없으므로 `time_connect` 와 `time_appconnect` 의 의미가 TCP와 다르다는 점에 주의한다. 비교할 때는 `time_starttransfer`(TTFB)를 기준으로 삼는다.

=== nginx QUIC 설정

nginx는 1.25.0부터 메인라인에 HTTP/3 모듈(`ngx_http_v3_module`)을 포함한다. OpenSSL 3.5 이상, BoringSSL, LibreSSL, quictls 등 QUIC API를 제공하는 TLS 라이브러리와 빌드해야 한다.

```nginx
http {
    server {
        listen 443 quic reuseport;      # UDP 443 (reuseport는 한 번만)
        listen 443 ssl;                 # TCP 443 폴백
        http2 on;
        http3 on;
        server_name www.example.com;

        ssl_certificate     /etc/ssl/example/fullchain.pem;
        ssl_certificate_key /etc/ssl/example/privkey.pem;
        ssl_protocols TLSv1.2 TLSv1.3;
        ssl_ecdh_curve X25519MLKEM768:X25519:prime256v1;
        ssl_early_data on;              # 0-RTT 허용

        quic_retry on;                  # 주소 검증(증폭 공격 완화)
        quic_gso on;                    # UDP GSO 오프로드

        add_header Alt-Svc 'h3=":443"; ma=86400' always;
        proxy_set_header Early-Data $ssl_early_data;   # 백엔드가 425 판단

        location / { proxy_pass http://backend; }
    }
}
```

설정 후 점검 순서는 다음과 같다. 첫째, 방화벽과 보안 그룹에서 UDP 443 인바운드를 허용했는지 확인한다(TCP만 열어 두는 실수가 가장 흔하다). 둘째, 여러 워커 프로세스가 있을 때 `reuseport` 와 커널의 eBPF 기반 CID 라우팅이 동작하는지 확인한다. nginx는 워커 간 QUIC 패킷 라우팅에 eBPF를 쓰며(`quic_bpf on`), 이것이 없으면 재로드 시 연결이 끊길 수 있다. 셋째, 브라우저 개발자 도구의 Protocol 열이나 `chrome://net-export` 로 실제로 `h3` 가 쓰이는지 본다.

=== Wireshark와 qlog

QUIC은 거의 전부 암호화돼 패킷 캡처만으로는 분석이 어렵다. 클라이언트에서 `SSLKEYLOGFILE` 을 지정하면 Wireshark가 복호화할 수 있다. 서버 측 분석에는 IETF가 표준화 중인 *qlog* 형식이 유용하다. quiche, ngtcp2, quic-go 등 주요 구현이 qlog JSON을 내보내고, qvis 같은 시각화 도구로 혼잡 창, RTT, 손실, 스트림 흐름을 볼 수 있다. 커널 TCP처럼 `ss -ti` 로 상태를 보는 방법이 없으므로, QUIC 서비스를 운영할 때는 처음부터 qlog 샘플링과 메트릭 수집을 설계해 두어야 한다.

=== TLS 설정 권고

#table(
  columns: (auto, 1fr),
  [항목], [권고],
  [프로토콜], [TLS 1.3 우선, 호환이 필요하면 TLS 1.2까지. TLS 1.0·1.1과 SSLv3 비활성화],
  [TLS 1.2 스위트], [ECDHE + AEAD(AES-GCM, ChaCha20-Poly1305)만. CBC·RSA 키 교환 제거],
  [키 교환 그룹], [X25519MLKEM768, X25519, P-256 순],
  [인증서], [ECDSA P-256 기본, 구형 클라이언트용 RSA 2048 이중 인증서 선택적],
  [HSTS], [`Strict-Transport-Security: max-age=31536000; includeSubDomains`, 충분히 검증 후 preload],
  [세션 티켓], [STEK 주기적 회전(예: 24시간 이내), 다수 서버 간 안전하게 배포],
  [0-RTT], [멱등 요청만, 백엔드에 Early-Data 전달],
  [자동화], [ACME 자동 갱신과 만료 30일·7일 전 경보],
)

=== 장애 유형별 진단

#table(
  columns: (auto, 1fr, 1fr),
  [증상], [가능한 원인], [확인 방법],
  [브라우저가 h3를 전혀 쓰지 않음], [UDP 443 차단, Alt-Svc 누락, HTTPS 레코드 미설정], [`curl --http3-only`, 방화벽 로그, `dig HTTPS`],
  [h3 연결 후 대용량 전송만 멈춤], [경로 MTU 문제로 1,200바이트 초과 패킷 손실, 터널 구간 단편화], [PMTUD 로그, `max_udp_payload_size` 조정, 캡처로 큰 패킷 유실 확인],
  [수십 초 유휴 뒤 요청 실패], [NAT·CGNAT UDP 매핑 만료], [유휴 타임아웃·keep-alive PING 간격 단축],
  [재배포 때마다 일부 연결 끊김], [워커·서버 교체 시 CID 라우팅 실패], [CID 기반 LB, 드레이닝, `quic_bpf` 확인],
  [TLS 핸드셰이크만 간헐 실패], [분할된 ClientHello를 미들박스가 처리 못함, 체인 누락], [보안 장비 우회 테스트, `openssl s_client -groups`],
  [HTTP/2 업로드 느림], [작은 초기 흐름 제어 창], [`SETTINGS_INITIAL_WINDOW_SIZE`, 프록시 버퍼 설정],
)

진단의 기본 원칙은 *계층을 하나씩 떼어 보는 것* 이다. 같은 요청을 `--http1.1`, `--http2`, `--http3-only` 로 반복해 문제가 특정 프로토콜에서만 나타나는지 확인하고, 다음으로 CDN을 우회해 오리진에 직접 요청해 구간을 좁힌다. 클라이언트 쪽에서는 Chrome의 `chrome://net-export` 로그를 NetLog Viewer로 열면 QUIC 핸드셰이크, 폴백 결정, 브로큰 대체 서비스(broken alternative service) 표시 여부를 볼 수 있다. 한 번 QUIC이 실패하면 브라우저가 해당 출처의 QUIC을 일정 시간 비활성화하므로, 설정을 고친 직후 바로 h3가 보이지 않더라도 캐시를 비우고 다시 시험해야 한다.

== TLS 종단 아키텍처

=== 어디서 암호를 풀 것인가

대규모 서비스에서 TLS를 어느 지점에서 종단(termination)하느냐는 성능·보안·운영 책임을 동시에 결정한다. 대표적인 구조는 세 가지다.

#table(
  columns: (auto, 1fr, 1fr),
  [구조], [동작], [장단점],
  [엣지 종단 후 평문], [CDN·L7 로드밸런서에서 복호화, 내부는 HTTP], [가장 단순하고 빠르지만 내부망 도청·횡적 이동에 취약. 규제 환경에서는 대개 허용되지 않음],
  [엣지 종단 후 재암호화], [엣지에서 복호화해 WAF·캐시 처리 후 오리진까지 새 TLS], [가장 일반적. 엣지와 오리진의 인증서를 따로 관리하며 오리진은 엣지만 신뢰(mTLS)],
  [패스스루(L4)], [로드밸런서는 SNI만 보고 TCP·UDP를 그대로 전달, 서버가 종단], [종단 간 암호화 유지, 개인키가 서버에만 존재. 대신 L7 기능(WAF, 캐시, 헤더 기반 라우팅) 불가],
)

엣지 종단 구조에서는 개인키를 CDN이나 클라우드 사업자에 맡겨야 한다. 이를 꺼리는 금융·공공 고객을 위해 *키리스(Keyless) SSL* 같은 방식이 있다. 엣지는 핸드셰이크를 수행하되, 서명 연산만 고객 데이터센터의 키 서버에 원격 요청한다. TLS 1.3에서는 `CertificateVerify` 서명 한 번만 원격으로 하면 되므로 지연 부담이 비교적 작다. 또 다른 방법은 *위임 자격 증명(Delegated Credentials, RFC 9345)* 으로, 원 인증서의 키로 짧은 수명(최대 7일)의 하위 키를 서명해 엣지에 배포하는 방식이다. 엣지가 침해돼도 피해가 며칠로 한정된다.

=== 서비스 메시와 내부 mTLS

마이크로서비스 환경에서는 내부 통신도 TLS로 보호하는 *제로 트러스트* 원칙이 확산됐다. Istio, Linkerd, Cilium 같은 서비스 메시는 각 워크로드에 SPIFFE ID(`spiffe://cluster.local/ns/pay/sa/api` 형태)를 담은 짧은 수명의 인증서를 자동 발급하고, 사이드카 프록시나 노드 단위 프록시가 상호 인증 TLS(mTLS)를 수행한다. 인증서 수명은 보통 수 시간~하루이며 자동 회전되므로 폐지 목록이 사실상 필요 없다. 이때 내부 통신은 대부분 HTTP/2(gRPC)이며, 데이터센터 내부의 짧은 RTT·낮은 손실 환경에서는 QUIC의 이점이 작아 TCP 기반이 유지되는 경우가 많다.

내부 mTLS를 도입할 때 자주 마주치는 함정은 다음과 같다. 첫째, 클라이언트 인증서 검증을 켜고도 인가(authorization) 정책을 두지 않으면 "인증된 아무 서비스나 접근 가능"한 상태가 된다. 인증서의 신원과 접근 정책을 반드시 함께 설계해야 한다. 둘째, 루트 CA의 수명과 회전 절차를 미리 정하지 않으면 수년 뒤 만료 시점에 전사 장애가 난다. 셋째, 프록시가 TLS를 종단하면 애플리케이션은 원래 클라이언트의 신원을 헤더(`X-Forwarded-Client-Cert` 등)로만 알 수 있으므로, 외부에서 이 헤더를 위조해 주입하지 못하게 엣지에서 제거해야 한다.

=== kTLS와 하드웨어 오프로드

TLS 암호화 비용을 줄이는 기술도 발전했다. 리눅스 *kTLS* 는 핸드셰이크는 사용자 공간 라이브러리가 하고, 도출된 대칭 키를 커널에 넘겨 레코드 암호화를 커널이 수행하게 한다. 이렇게 하면 `sendfile()` 로 파일을 복사 없이 암호화 전송할 수 있어 대용량 정적 파일을 서빙하는 CDN 노드에서 효과가 크다. Netflix는 FreeBSD kTLS와 NIC 오프로드를 결합해 단일 서버에서 수백 Gbps의 TLS 영상 전송을 달성했다고 발표한 바 있다. 최신 SmartNIC·DPU는 TLS 레코드 암호화를 NIC에서 처리하는 인라인 오프로드를 지원하며, QUIC에 대해서도 패킷 암호화 오프로드 연구와 제품화가 진행 중이다.

#practice("국내 서비스의 HTTP/3·TLS 전환 흐름")[
  공개된 기술 블로그와 발표 자료를 보면 국내 대형 서비스의 전환은 비슷한 경로를 밟았다. 먼저 2010년대 후반 전 구간 HTTPS 전환과 HTTP/2 활성화가 이뤄졌고, 이후 글로벌 CDN을 사용하는 서비스부터 HTTP/3이 켜졌다. CDN 사업자가 엣지에서 QUIC을 종단하고 오리진까지는 HTTP/1.1이나 HTTP/2를 쓰는 구조이므로, 오리진을 바꾸지 않고도 사용자 구간의 이득을 얻을 수 있었기 때문이다.

  자체 엣지를 운영하는 포털·메신저·동영상 서비스는 모바일 앱 트래픽에서 효과를 측정해 단계적으로 확대하는 방식을 택했다. 앱은 브라우저와 달리 QUIC 라이브러리(Cronet, msquic 등)를 직접 내장하므로 Alt-Svc 발견 지연 없이 처음부터 QUIC을 쓸 수 있고, 지하철·이동 중 망 전환 상황에서 연결 이동의 이점이 크게 나타난다. 반면 사내 업무망이나 금융권 내부망은 UDP 443을 차단하고 TLS 검사 장비를 통과시키는 정책이 일반적이어서, 같은 서비스라도 접속 환경에 따라 HTTP/2로 폴백되는 비율이 높다.

  금융권은 전자금융감독규정과 보안성 심의 요건에 맞춰 TLS 1.2 이상 강제, 취약 암호 제거, 국가 표준 암호(ARIA 등) 지원 요구가 겹치는 경우가 많아, 대외 채널은 CDN·WAF에서 최신 TLS를 종단하고 내부 구간은 별도 인증서 체계로 재암호화하는 구조가 흔하다. 포스트 양자 전환은 국가 차원의 양자내성암호 전환 로드맵에 따라 시범 사업과 검증 단계에 있으며, 실무에서는 우선 보안 장비의 큰 ClientHello 처리 능력을 점검하는 것부터 시작한다.
]

== 프로토콜 수준 공격과 방어

=== HTTP/2 Rapid Reset과 후속 공격

2023년 10월 공개된 *HTTP/2 Rapid Reset(CVE-2023-44487)* 은 클라이언트가 요청(HEADERS)을 보내자마자 RST_STREAM으로 취소하기를 반복하는 공격이다. `SETTINGS_MAX_CONCURRENT_STREAMS` 는 동시에 열린 스트림 수만 제한하므로, 바로 취소된 스트림은 제한에 걸리지 않는다. 서버는 요청마다 백엔드 작업을 시작하고 버리기를 반복하며 자원을 소모한다. Google은 초당 3억 9,800만 요청, Cloudflare는 초당 2억 100만 요청 규모의 공격을 보고했고, 이는 당시 기록을 몇 배 넘었다. 비교적 작은 봇넷(약 2만 대)으로 이 규모를 만들었다는 점이 충격이었다.

2025년 8월에는 서버가 프로토콜 오류를 일으키도록 유도해 서버 스스로 스트림을 리셋하게 만드는 변형 *MadeYouReset(CVE-2025-8671)* 이 공개됐다. 이 밖에 CONTINUATION 프레임을 끝없이 보내 헤더 버퍼를 소모하는 *CONTINUATION Flood*(2024), HPACK 압축 폭탄, 작은 WINDOW_UPDATE로 서버 버퍼를 묶는 *Slow Read* 류 공격도 있다. 공통점은 "적은 바이트로 서버에 큰 작업을 시키는" 비대칭성이다.

=== QUIC 고유의 위협

- *증폭·반사* — 위조된 출발지 IP로 Initial을 보내 서버가 큰 응답을 피해자에게 보내게 하는 공격. 3배 제한과 Retry 토큰으로 완화된다.
- *Initial 폭주* — 핸드셰이크 상태와 암호 연산을 소모시키는 공격. TCP의 SYN 쿠키에 해당하는 것이 Retry이며, 부하가 높을 때만 Retry를 켜는 적응형 정책이 쓰인다.
- *Stateless Reset 오용* — 서버가 상태를 잃었을 때 보내는 리셋 토큰이 유출되면 제3자가 연결을 끊을 수 있다. 토큰은 CID와 비밀 키로 도출해야 한다.
- *가시성 저하* — 패킷 번호와 ACK가 암호화돼 망 운영자가 RTT·손실을 수동 측정하기 어렵다. 이를 위해 헤더에 *스핀 비트*(spin bit) 1비트를 두어 선택적으로 RTT를 관측할 수 있게 했다.

#security("TLS·HTTP/2·HTTP/3 운영 방어 체크리스트")[
  - *패치와 완화 설정*: 웹 서버·프록시·CDN을 Rapid Reset, MadeYouReset, CONTINUATION Flood 패치 버전으로 유지한다. 연결당 스트림 리셋 비율, 초당 새 스트림 수, 헤더 총량에 상한을 두고 초과 시 GOAWAY로 연결을 끊는다.
  - *QUIC 주소 검증*: 부하 기반으로 Retry를 활성화하고, UDP 443에 출발지별 속도 제한을 둔다. 사용하지 않는 서버는 UDP 443을 아예 열지 않는다.
  - *0-RTT 통제*: 결제·로그인·상태 변경 API는 0-RTT를 거부(425)하고, 티켓 키를 회전한다.
  - *인증서 위생*: CT 모니터링으로 부정 발급을 탐지하고, CAA 레코드로 발급 가능한 CA를 제한한다. 개인키는 HSM·KMS에 보관하고 접근을 감사한다.
  - *다운그레이드 방지*: TLS 1.0·1.1과 취약 스위트를 제거하고 HSTS를 적용한다. 내부 시스템의 TLS 1.2 이하 사용 현황을 정기 스캔한다.
  - *포스트 양자 준비*: 암호 자산 목록(CBOM)을 만들고, 하이브리드 키 교환 시 분할된 ClientHello를 보안 장비가 처리하는지 사전 시험한다.
  - *가시성 확보*: ECH·QUIC 환경에서 패킷 기반 탐지가 약해지므로, 엔드포인트·프록시 로그, qlog, CDN 로그 기반 탐지로 무게중심을 옮긴다.
]

== QUIC 패킷 해부: 비트 수준으로 보기

앞에서 QUIC의 암호화 수준과 스트림을 개념으로 살펴봤다. 이 절에서는 와이어샤크 화면에 실제로 보이는 필드를 RFC 9000·9001 기준으로 따라가며, 운영자가 패킷 캡처에서 무엇을 읽을 수 있고 무엇을 읽을 수 없는지 정리한다.

=== 롱 헤더와 쇼트 헤더

QUIC 패킷의 첫 바이트 최상위 비트(Header Form)가 1이면 *롱 헤더*, 0이면 *쇼트 헤더* 다. 롱 헤더는 연결 수립 단계(Initial, 0-RTT, Handshake, Retry)에서 쓰이고, 버전 번호와 양쪽 연결 ID를 모두 싣는다. 핸드셰이크가 끝나면 1-RTT 키로 보호되는 쇼트 헤더만 쓰이며, 헤더에는 목적지 연결 ID와 패킷 번호만 남는다.

#fig("/figures/p03/ch23-quic-header.svg", [QUIC 롱 헤더(Initial)와 쇼트 헤더(1-RTT)의 필드 배치. 음영 필드는 헤더 보호로 마스킹되거나 AEAD로 암호화된다], width: 95%)

#table(
  columns: (auto, auto, 1fr),
  [필드], [크기], [설명],
  [Header Form / Fixed Bit], [1+1비트], [롱/쇼트 구분. Fixed Bit는 항상 1(RFC 9287의 grease 확장으로 0이 될 수 있음)],
  [Long Packet Type], [2비트], [00 Initial, 01 0-RTT, 10 Handshake, 11 Retry (QUIC v1 기준, v2는 값이 다름)],
  [Reserved / PN Length], [2+2비트], [헤더 보호로 마스킹. 패킷 번호 길이는 1\~4바이트],
  [Version], [32비트], [0x00000001(v1), 0x6b3343cf(v2, RFC 9369). 0이면 Version Negotiation],
  [DCID Len / DCID], [8비트 + 0\~160비트], [목적지 연결 ID. 로드밸런서가 라우팅에 쓰는 값],
  [SCID Len / SCID], [8비트 + 0\~160비트], [출발지 연결 ID. 상대가 이후 DCID로 사용],
  [Token], [가변], [Initial에만. Retry나 NEW_TOKEN으로 받은 주소 검증 토큰],
  [Length], [가변 정수], [패킷 번호와 페이로드 길이. 한 UDP 데이터그램에 여러 패킷을 합칠(coalesce) 수 있게 한다],
  [Packet Number], [1\~4바이트], [헤더 보호로 암호화. 전체 62비트 값의 하위 바이트만 전송],
)

쇼트 헤더의 첫 바이트에는 *Spin Bit* 와 *Key Phase* 비트가 있다. Spin Bit는 RFC 9000이 정의한 선택적 기능으로, 클라이언트와 서버가 RTT마다 한 번씩 값을 뒤집어 경로 중간의 관찰자가 수동적으로 RTT를 추정할 수 있게 한다. 프라이버시를 위해 구현은 연결의 일부(최소 16개 중 1개 정도)에서 무작위로 끄도록 권고된다. Key Phase는 1-RTT 키 갱신(key update) 시점을 알리는 비트로, TLS 1.3의 KeyUpdate 메시지를 대체한다.

=== 가변 길이 정수와 패킷 번호 공간

QUIC은 길이·스트림 ID·오프셋 등을 *가변 길이 정수(varint)* 로 인코딩한다. 첫 바이트의 상위 2비트가 길이를 나타내며 00은 1바이트(최대 63), 01은 2바이트(16383), 10은 4바이트, 11은 8바이트(최대 2^62-1)다. 예를 들어 `0x40 0x25` 는 2바이트 varint로 값 37이다.

패킷 번호는 세 개의 *독립된 공간* 을 갖는다. Initial, Handshake, Application Data(0-RTT와 1-RTT가 공유)다. 각 공간은 0부터 시작해 단조 증가하며 *절대 재사용되지 않는다*. TCP가 재전송 시 같은 시퀀스 번호를 다시 쓰는 것과 달리 QUIC은 재전송 데이터를 새 패킷 번호로 보내므로, ACK가 원본에 대한 것인지 재전송에 대한 것인지 헷갈리는 *재전송 모호성* 이 없다. 그래서 RTT 샘플이 정확하고 Karn 알고리즘 같은 우회가 필요 없다. ACK 프레임은 범위(ACK Range) 목록으로 최대 수백 개의 구간을 한꺼번에 알릴 수 있어 TCP SACK의 블록 수 제한(옵션 공간상 3\~4개)도 없다.

=== 헤더 보호

패킷 번호와 첫 바이트의 일부 비트는 *헤더 보호(header protection)* 로 마스킹된다. 송신자는 이미 암호화된 페이로드에서 16바이트 샘플을 떼어 헤더 보호 키로 AES-ECB(또는 ChaCha20)를 돌려 마스크를 만들고, 그 마스크를 첫 바이트의 하위 비트와 패킷 번호 바이트에 XOR한다. 목적은 중간 장비가 패킷 번호 패턴을 보고 손실·재정렬을 추론하거나 이를 근거로 "도움이 되는" 개입을 하는 *경직화(ossification)* 를 막는 것이다. 결과적으로 경로 중간에서 볼 수 있는 정보는 헤더 형식, 버전(롱 헤더), 연결 ID, 그리고 Spin Bit 정도뿐이다.

=== Initial 패킷 하나를 따라가기

클라이언트가 보내는 첫 데이터그램을 와이어샤크로 열면 다음과 같은 구조가 보인다.

```text
UDP 443, 길이 1252
QUIC IETF
  Header Form: Long (1), Fixed Bit: 1, Packet Type: Initial (0)
  Version: 1 (0x00000001)
  DCID Length: 8   DCID: 8394c8f03e515708     # 클라이언트가 고른 무작위 값
  SCID Length: 0                               # 클라이언트 쪽 CID 없음(허용)
  Token Length: 0
  Length: 1226
  Packet Number: 0                             # Initial 공간의 첫 패킷
  CRYPTO frame  offset=0 len=301  -> TLS ClientHello(SNI, ALPN=h3,
                                     quic_transport_parameters)
  PADDING frames ...                           # 1200바이트 최소 크기 채움
```

Initial의 보호 키는 *Initial salt와 클라이언트가 고른 DCID* 로부터 HKDF로 도출된다. salt는 RFC 9001에 공개돼 있으므로 누구나 복호화할 수 있고, 와이어샤크도 별도 키 없이 ClientHello를 보여 준다. 서버는 응답 Initial(ServerHello)과 Handshake 패킷(EncryptedExtensions, Certificate, CertificateVerify, Finished)을 *한 UDP 데이터그램에 합쳐* 보내는 경우가 많다. 이 시점부터는 TLS 키 로그(`SSLKEYLOGFILE`)가 있어야만 내용을 볼 수 있다.

ClientHello에 담기는 *QUIC 전송 파라미터* 는 연결의 운영 특성을 정한다. 대표적으로 `initial_max_data`(연결 전체 흐름 제어 한도), `initial_max_stream_data_bidi_local`, `initial_max_streams_bidi`, `max_idle_timeout`, `max_udp_payload_size`, `active_connection_id_limit`, `disable_active_migration` 이 있다. 서버만 보내는 `original_destination_connection_id` 와 `stateless_reset_token` 은 Retry를 거쳤는지 검증하고, 상태를 잃어버린 서버가 연결을 안전하게 끊게 해 준다.

=== 연결 ID의 수명과 로드밸런서

연결 ID는 연결당 하나가 아니라 *여러 개* 다. 각 엔드포인트는 `NEW_CONNECTION_ID` 프레임으로 상대에게 예비 CID를 미리 발급하고(시퀀스 번호와 stateless reset 토큰 포함), 상대는 경로를 바꿀 때 새 CID로 갈아탄다. 같은 CID를 새 경로에서 쓰면 관찰자가 두 경로를 연결 지을 수 있으므로, 마이그레이션 시 CID 교체는 프라이버시 요구사항이다. 다 쓴 CID는 `RETIRE_CONNECTION_ID` 로 폐기한다.

서버 쪽에서 CID는 *라우팅 키* 이기도 하다. 클라이언트 주소가 NAT 재바인딩으로 바뀌어도 같은 백엔드에 도착하려면, 로드밸런서가 CID만 보고 백엔드를 찾을 수 있어야 한다. IETF QUIC-LB 초안은 서버 ID를 CID 앞부분에 평문 또는 암호화된 형태로 심는 방식을 정의한다. 첫 Initial의 DCID는 클라이언트가 무작위로 고르므로, 로드밸런서는 초기에는 4-튜플 해시로 분산하고 서버가 자기 서버 ID를 담은 SCID를 내려준 뒤부터 CID 기반으로 라우팅한다. 25장에서 다룬 Katran·Maglev류 L4 로드밸런서가 QUIC을 위해 CID 파싱 기능을 추가한 이유가 이것이다.

=== 0-RTT와 Retry의 패킷 흐름

재방문 클라이언트는 이전 연결에서 받은 세션 티켓과 서버가 기억한 전송 파라미터로 *Initial과 0-RTT 패킷을 한 데이터그램에* 실어 보낸다. 0-RTT 패킷은 롱 헤더 타입 01이며 Application Data 패킷 번호 공간을 쓴다. 서버가 0-RTT를 거부하면 클라이언트는 그 데이터를 1-RTT로 재전송해야 한다. 앞서 TLS 1.3 절에서 강조했듯이 0-RTT 데이터는 재전송 공격에 취약하므로 서버는 GET처럼 멱등한 요청만 허용하고, HTTP 계층에서는 `Early-Data: 1` 헤더와 `425 Too Early` 응답(RFC 8470)으로 백엔드에 위험을 알린다.

서버가 부하 상황이거나 출발지 주소를 신뢰할 수 없으면 *Retry* 패킷으로 응답한다. Retry는 서버가 상태를 만들지 않고 주소 검증 토큰만 내려주는 무상태 왕복으로, TCP SYN 쿠키에 해당한다. 클라이언트는 토큰을 실어 Initial을 다시 보내야 하므로 1 RTT가 추가된다. 대형 사업자들은 평소에는 Retry를 끄고, 초당 Initial 수가 임계치를 넘을 때만 켜는 적응형 정책을 쓴다.

#practice("QUIC 장애 분석의 기본 도구")[
  - *qlog/qvis*: 서버·클라이언트가 내부 이벤트(패킷 송수신, 혼잡 창, 손실 판정)를 JSON으로 기록하고, qvis에서 시퀀스 다이어그램과 혼잡 그래프로 본다. 암호화 때문에 패킷 캡처만으로 알 수 없는 정보를 엔드포인트가 직접 남기는 방식이다.
  - *SSLKEYLOGFILE*: 크롬·curl·대부분의 QUIC 라이브러리가 지원한다. 테스트 단말에서만 사용하고 키 로그 파일은 캡처와 함께 엄격히 관리한다.
  - *UDP 443 차단 여부 확인*: 기업 방화벽이 UDP 443을 막으면 브라우저는 조용히 TCP로 폴백한다. "HTTP/3이 안 된다"는 문의의 상당수가 이 경우다. `curl --http3-only` 로 폴백 없이 시험하면 원인을 빠르게 가를 수 있다.
  - *MTU 블랙홀*: 1,200바이트 Initial이 터널(GRE, IPsec) 구간에서 잘리면 핸드셰이크가 멈춘다. DPLPMTUD(RFC 8899) 로그와 경로 MTU를 함께 확인한다.
]

== 요약

- TLS 1.3은 정적 키 교환과 비AEAD 암호를 제거하고 핸드셰이크를 암호화해 1-RTT로 줄였다. 0-RTT는 빠르지만 재전송 공격 때문에 멱등 요청에만 써야 한다.
- 인증서 수명은 47일을 향해 짧아지고 OCSP는 퇴조하고 있다. ACME 자동화와 CT 모니터링이 필수다.
- X25519MLKEM768 하이브리드 키 교환이 주요 브라우저와 CDN의 기본값이 됐다. ClientHello 크기 증가에 따른 미들박스 호환성을 점검해야 한다.
- ECH(RFC 9849)는 SNI를 암호화해 프라이버시를 높이지만 SNI 기반 기업 보안 정책을 무력화한다.
- HTTP/2는 바이너리 프레임과 스트림 다중화로 애플리케이션 HOL 블로킹을 없앴지만 TCP HOL 블로킹은 남았다.
- QUIC은 UDP 위 사용자 공간에서 TLS 1.3을 통합하고 스트림별 독립 전송, 연결 ID 기반 이동, 개선된 손실 복구를 제공한다. HTTP/3과 QPACK이 그 위에서 동작한다.
- HTTP/3 이득은 모바일·고지연 환경에서 크며 CPU 비용과 UDP 차단 망을 고려해 항상 TCP 폴백을 유지한다.
- Rapid Reset 같은 프로토콜 비대칭 공격에는 스트림·리셋 속도 제한, 패치, Retry 같은 방어를 적용한다.

#exercises(
  [TLS 1.3 핸드셰이크에서 서버 인증서가 암호화되어 전달되는데도 수동 관찰자가 접속 대상 호스트를 알 수 있는 경로를 두 가지 이상 들고, 각각을 막는 기술을 설명하라.],
  [0-RTT를 활성화한 쇼핑몰 API에서 재전송 공격으로 발생할 수 있는 피해 시나리오를 작성하고, nginx와 백엔드 애플리케이션에서 이를 막는 구체적인 설정·코드 정책을 제시하라.],
  [X25519MLKEM768 도입 후 특정 지사에서만 HTTPS 접속이 간헐적으로 실패한다. 가능한 원인과 진단 절차(패킷 캡처 위치, 확인할 필드)를 단계별로 서술하라.],
  [손실률 2%, RTT 80ms인 모바일 망에서 HTTP/2와 HTTP/3으로 30개 리소스를 받을 때의 동작 차이를 HOL 블로킹 관점에서 설명하라.],
  [QUIC 연결 이동이 4-튜플 해시 기반 L4 로드밸런서에서 실패하는 이유와, 연결 ID 기반 라우팅이 이를 해결하는 방법을 그림으로 설명하라.],
  [HTTP/2 Rapid Reset 공격이 `MAX_CONCURRENT_STREAMS` 제한을 우회하는 원리를 설명하고, 서버가 적용할 수 있는 탐지 지표와 완화책을 세 가지씩 제시하라.],
  [기업 보안팀 입장에서 ECH와 QUIC 확산이 가져오는 가시성 문제를 정리하고, 사용자 프라이버시를 존중하면서 보안 정책을 유지하는 설계안을 제안하라.],
)
