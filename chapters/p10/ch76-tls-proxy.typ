#import "/style/theme.typ": *

= TLS 종단 프록시: rustls와 SNI 라우팅

#intro[
  - TLS 1.3 핸드셰이크를 프록시 구현자의 눈으로 다시 읽는다
  - rustls 0.23 의 `ServerConfig`, 암호 프로바이더, SNI별 인증서 선택(`ResolvesServerCertUsingSni`)
  - TLS를 풀어 평문 백엔드로 넘기는 *종단(termination)* 모드
  - ClientHello만 엿보고 암호문을 그대로 넘기는 *패스스루(passthrough)* 모드와 손으로 짠 SNI 파서
  - mTLS, 인증서 교체, ECH 등 운영 주제와 보안 함정
]

== 프록시는 왜 TLS를 푸는가

72장의 `tnproxy` 는 바이트를 해석하지 않고 그대로 옮겼다. 하지만 오늘날 인터넷 트래픽의 대부분은 TLS로 암호화되어 있다. 하나의 공인 IP·포트 443에 수십 개의 서비스가 함께 있다면, 프록시는 "이 연결을 어느 백엔드로 보낼지" 결정해야 한다. 판단 재료는 두 가지다.

/ SNI(Server Name Indication): 클라이언트가 ClientHello에 "나는 `shop.example.com` 에 접속하려 한다"고 적는 TLS 확장(RFC 6066). 핸드셰이크 첫 메시지에 *평문*으로 실리므로 복호화 없이도 읽을 수 있다.
/ 복호화된 내용: TLS를 풀면 HTTP 경로·헤더까지 볼 수 있어 L7 라우팅, WAF, 인증, 로깅이 가능해진다.

전자를 쓰는 것이 패스스루, 후자가 종단이다. 클라우드 로드밸런서(AWS ALB/NLB), Nginx의 `ssl_preread`, HAProxy의 `req.ssl_sni`, Envoy의 TLS Inspector가 모두 이 두 모드를 제공한다. 이 장의 `ch76-tlsproxy` 는 두 모드를 모두 약 300줄로 구현한다.

#fig("/figures/p10/ch76-sni-routing.svg", [두 가지 SNI 라우팅. 종단 모드는 인증서와 개인키를 갖고 평문을 보며, 패스스루 모드는 ClientHello만 엿보고 암호문을 넘긴다])

#table(
  columns: (auto, 1fr, 1fr),
  [항목], [종단(termination)], [패스스루(passthrough)],
  [프록시의 개인키], [필요], [불필요],
  [평문 접근], [가능 (L7 정책·WAF·로그)], [불가 (SNI·IP·바이트 수만)],
  [CPU 비용], [핸드셰이크·암복호화 부담], [거의 없음],
  [종단 간 기밀성], [프록시에서 끊김], [유지 (클라이언트↔백엔드)],
  [백엔드 인증서 관리], [프록시에 집중], [백엔드마다],
  [대표 사용처], [API 게이트웨이, CDN 엣지], [멀티테넌트 L4 LB, 규제상 복호화 금지 구간],
)

== TLS 1.3 핸드셰이크 다시 보기

18장에서 다룬 TLS 1.3을 이번에는 "프록시가 언제 무엇을 알게 되는가"의 관점으로 따라가 보자.

#fig("/figures/p10/ch76-tls13-handshake.svg", [TLS 1.3 1-RTT 핸드셰이크. SNI는 첫 메시지에 평문으로 실리고, 서버는 이를 보고 인증서를 고른다. 중괄호는 핸드셰이크 키로 암호화된 메시지])

+ *ClientHello*: 지원 암호군, `key_share`(X25519 공개키 등), `supported_versions`, SNI, ALPN(`h2`, `http/1.1`)을 담는다. 모두 평문이다.
+ *ServerHello*: 서버가 고른 암호군과 자신의 `key_share`. 이 시점에 양쪽은 ECDHE로 공유 비밀을 계산하고, 이후 메시지는 핸드셰이크 키로 암호화된다.
+ *EncryptedExtensions, Certificate, CertificateVerify, Finished*: 서버는 SNI로 고른 인증서 체인을 보내고, 개인키로 핸드셰이크 기록에 서명해 키 소유를 증명한다.
+ 클라이언트가 *Finished* 를 보내면 양쪽이 애플리케이션 트래픽 키를 갖는다.

프록시 구현에 중요한 사실 세 가지가 여기서 나온다. 첫째, 인증서를 고르려면 ClientHello의 SNI를 먼저 읽어야 한다. rustls의 "인증서 리졸버"가 바로 이 지점에서 호출된다. 둘째, TLS 1.3에서는 인증서 자체가 암호화되어 전송되므로, 경로상 관찰자는 SNI는 봐도 인증서는 볼 수 없다(TLS 1.2는 인증서도 평문이었다). 셋째, ALPN도 ClientHello에 있으므로 프록시는 핸드셰이크 단계에서 HTTP/2와 HTTP/1.1 중 무엇을 쓸지 정한다.

=== ECH: SNI마저 숨기기

SNI가 평문이라는 사실은 검열과 감시의 단골 표적이다. 한국을 포함한 여러 나라에서 SNI 필드를 보고 특정 사이트 접속을 차단하는 방식이 쓰였다. 이를 막기 위한 것이 ECH(Encrypted Client Hello)다. 클라이언트는 DNS의 HTTPS 레코드로 받은 공개키로 "내부 ClientHello"(진짜 SNI 포함)를 HPKE로 암호화하고, 바깥 ClientHello에는 공용 이름(예: CDN의 대표 도메인)만 적는다. ECH가 보급되면 패스스루 프록시는 더 이상 진짜 목적지를 알 수 없다. 이 경우 ECH 개인키를 가진 "클라이언트 대면 서버(client-facing server)"가 내부 ClientHello를 풀어 라우팅해야 한다. 보안 장비 관점에서는 SNI 기반 정책이 무력해진다는 뜻이므로, 기업망에서는 명시적 프록시나 단말 에이전트 기반 통제로 옮겨 가는 추세다.

== rustls 0.23 기초

rustls는 순수 Rust TLS 라이브러리다. OpenSSL과 달리 TLS 1.0/1.1, RC4, 재협상 같은 낡은 기능을 아예 구현하지 않았고, 메모리 안전성 덕분에 Heartbleed 같은 버그 부류가 원천적으로 없다. 0.22부터 암호 연산을 "프로바이더"로 분리해, `aws-lc-rs`(기본값, FIPS 빌드 가능)나 `ring` 중 하나를 고를 수 있다.

```toml
rustls = { version = "0.23.46", default-features = false,
           features = ["ring", "std", "tls12", "logging"] }
tokio-rustls = { version = "0.26.4", default-features = false,
                 features = ["ring", "tls12", "logging"] }
```

이 책의 예제는 `ring` 프로바이더를 명시적으로 선택했다. `aws-lc-rs` 는 C 코드와 CMake 빌드가 필요해 처음 빌드가 오래 걸리고 환경 문제를 일으키기 쉽기 때문이다. 기본 기능을 끄고(`default-features = false`) 필요한 기능만 켜는 방식은, 두 프로바이더가 동시에 링크되어 "어느 것을 쓸지 모르겠다"는 런타임 패닉이 나는 문제도 막는다. 실제로 rustls 0.23에서 두 프로바이더가 함께 활성화되었는데 프로세스 기본 프로바이더를 설치하지 않으면 `ServerConfig::builder()` 가 패닉한다. 그래서 우리 코드는 `builder_with_provider` 로 프로바이더를 매번 명시한다.

tokio와의 연결은 `tokio-rustls` 가 맡는다. `TlsAcceptor::accept(tcp)` 는 TCP 스트림을 받아 핸드셰이크를 수행하고, `AsyncRead + AsyncWrite` 를 구현한 `TlsStream` 을 돌려준다. 그 뒤로는 일반 TCP 스트림처럼 `copy_bidirectional` 에 넣을 수 있다.

== 종단 프록시 구현

=== 사이트 설정과 인증서 리졸버

```rust
pub struct Site {
    pub host: String,
    pub chain: Vec<CertificateDer<'static>>,
    pub key: PrivateKeyDer<'static>,
    pub backend: String,
}
```

사이트 하나는 호스트 이름, 인증서 체인(리프 인증서 + 중간 CA), 개인키, 그리고 평문 백엔드 주소로 이뤄진다. `CertificateDer` 와 `PrivateKeyDer` 는 `rustls-pki-types` 크레이트의 타입으로, DER 바이트를 감싼다. 수명 `'static` 은 소유된 데이터라는 뜻이다. PEM 파일에서 읽을 때는 `rustls-pki-types` 의 `PemObject` 트레이트(`CertificateDer::pem_file_iter`, `PrivateKeyDer::from_pem_file`)를 쓴다.

```rust
pub fn build_router(sites: Vec<Site>) -> Result<Router, rustls::Error> {
    let mut resolver = ResolvesServerCertUsingSni::new();
    let mut routes = HashMap::new();
    for s in sites {
        let signer = provider::sign::any_supported_type(&s.key)?;
        resolver.add(&s.host, CertifiedKey::new(s.chain, signer))?;
        routes.insert(s.host.to_ascii_lowercase(), s.backend);
    }
    let mut cfg = ServerConfig::builder_with_provider(Arc::new(provider::default_provider()))
        .with_protocol_versions(&[&rustls::version::TLS13, &rustls::version::TLS12])?
        .with_no_client_auth()
        .with_cert_resolver(Arc::new(resolver));
    cfg.alpn_protocols = vec![b"http/1.1".to_vec()];
    Ok(Router { acceptor: TlsAcceptor::from(Arc::new(cfg)), routes })
}
```

/ `any_supported_type`: 개인키 DER을 보고 RSA, ECDSA(P-256/P-384), Ed25519 중 알맞은 서명기를 만든다. 지원하지 않는 키면 에러다.
/ `CertifiedKey`: 체인과 서명기의 묶음. 이것이 rustls가 "한 사이트의 신원"을 표현하는 단위다.
/ `ResolvesServerCertUsingSni::add`: 호스트 이름별로 `CertifiedKey` 를 등록한다. `add` 는 인증서가 실제로 그 이름에 유효한지(SAN 확인)도 검사해, 엉뚱한 인증서를 잘못 등록하는 설정 실수를 시작 시점에 잡아 준다.
/ 프로토콜 버전: TLS 1.3과 1.2만 허용한다. 레거시 클라이언트 지원이 필요 없다면 TLS 1.3만 두는 편이 공격 표면이 더 작다.
/ `with_no_client_auth`: 클라이언트 인증서를 요구하지 않는다. mTLS는 뒤에서 다룬다.
/ ALPN: `http/1.1` 만 광고한다. 백엔드가 HTTP/2를 지원하지 않는데 `h2` 를 광고하면, 클라이언트는 HTTP/2로 말하고 백엔드는 알아듣지 못하는 사고가 난다. ALPN은 *백엔드 능력*에 맞춰 설정해야 한다.

리졸버는 SNI가 등록되지 않은 이름이거나 SNI가 아예 없으면 `None` 을 돌려주고, rustls는 핸드셰이크를 실패시킨다. 즉 기본 동작이 "거부"다. 많은 서버가 모르는 SNI에 "기본 인증서"를 내주는데, 이는 내부 호스트 이름이 담긴 인증서를 스캐너에 노출하는 정보 유출 경로가 되곤 한다.

=== 연결 처리

```rust
async fn handle(tcp: TcpStream, router: &Router) -> io::Result<()> {
    tcp.set_nodelay(true)?;
    let mut tls = timeout(HANDSHAKE_TIMEOUT, router.acceptor.accept(tcp))
        .await
        .map_err(|_| io::Error::new(io::ErrorKind::TimedOut, "handshake timeout"))??;
    let (_, conn) = tls.get_ref();
    let sni = conn.server_name().map(str::to_ascii_lowercase);
    let version = conn.protocol_version();
    let Some(backend) = sni.as_deref().and_then(|h| router.routes.get(h)) else {
        tls.shutdown().await.ok();
        return Err(io::Error::new(io::ErrorKind::PermissionDenied, "unknown SNI"));
    };
    ...
    copy_bidirectional(&mut tls, &mut up).await?;
    Ok(())
}
```

/ 핸드셰이크 타임아웃 5초: TCP 연결만 맺고 ClientHello를 보내지 않거나 한 바이트씩 천천히 보내는 클라이언트는 연결 슬롯과 메모리를 점유한다. 핸드셰이크 전체에 상한을 둔다. 72장의 세마포어 동시 연결 제한도 여기에 함께 붙이는 것이 좋다.
/ `get_ref()`: `(TcpStream, ServerConnection)` 의 참조 쌍. `ServerConnection` 에서 협상 결과 — SNI, 프로토콜 버전, 암호군, ALPN, 클라이언트 인증서 — 를 꺼낸다.
/ 이중 확인: 리졸버가 이미 모르는 SNI를 거절했으므로 이 분기는 이론상 도달하지 않는다. 그래도 라우팅 표와 인증서 표가 따로 관리되는 이상, 둘이 어긋나는 설정 실수에 대비해 한 번 더 확인한다. 보안 코드에서 "이미 막혔을 것"이라는 가정은 위험하다.
/ 로그: SNI와 TLS 버전을 남긴다. 운영 환경에서는 암호군, ALPN, 클라이언트 IP, 핸드셰이크 소요 시간, 실패 사유까지 구조화 로그로 남겨 TLS 설정 변경의 영향을 측정한다.

백엔드로의 연결은 *평문*이다. 같은 호스트나 신뢰 구간 안이라면 괜찮지만, 네트워크를 건너간다면 프록시→백엔드 구간도 TLS(재암호화, re-encryption)로 보호해야 한다. 제로 트러스트 관점에서는 내부망이라는 이유만으로 평문을 허용하지 않는다(57장).

== 패스스루 모드와 손으로 짠 SNI 파서

패스스루 프록시는 TLS를 모른다. 첫 레코드 몇백 바이트에서 SNI만 꺼내면 된다. 이 정도는 라이브러리 없이 직접 파싱할 만하고, 그 과정에서 TLS 레코드 구조를 정확히 이해하게 된다.

=== ClientHello의 바이트 구조

```
TLS 레코드:      16 03 01 | 길이(2)
핸드셰이크:      01 | 길이(3)
ClientHello:     legacy_version(2) random(32)
                 session_id<0..32>       (1바이트 길이)
                 cipher_suites<2..2^16-2> (2바이트 길이)
                 compression_methods<1..2^8-1> (1바이트 길이)
                 extensions<8..2^16-1>   (2바이트 길이)
확장:            type(2) | length(2) | data
SNI 확장(0):     server_name_list 길이(2) | name_type(1)=0 | host_name 길이(2) | 이름
```

레코드 헤더의 첫 바이트 `0x16` 은 핸드셰이크 레코드, 둘째·셋째 바이트는 레코드 버전이다. TLS 1.3도 호환성 때문에 레코드 버전을 `03 01` 이나 `03 03` 으로 적는다. 그래서 파서는 첫 바이트가 `0x16` 이고 둘째가 `0x03` 인지만 본다.

=== 파서 코드

파서는 `R` 이라는 작은 리더로 쓰여 있다. 슬라이스를 앞에서부터 잘라 먹고, 길이 접두 벡터(`vec8`, `vec16`)를 한 번에 꺼낸다. 모든 함수가 경계 검사 후 `Malformed` 를 돌려주므로 어떤 입력에도 패닉하지 않는다.

```rust
fn vec8(&mut self) -> Result<&'a [u8], SniError> { let n = self.u8()?; self.take(n) }
fn vec16(&mut self) -> Result<&'a [u8], SniError> { let n = self.u16()?; self.take(n) }
```

TLS 명세는 거의 모든 가변 길이 필드를 "길이 + 내용" 으로 표현하므로 이 두 함수만으로 ClientHello 대부분을 건너뛸 수 있다. 흥미로운 것은 에러 종류다.

#table(
  columns: (auto, 1fr),
  [에러], [의미와 프록시의 대응],
  [`Incomplete`], [아직 바이트가 덜 왔다. 더 기다렸다 다시 시도한다],
  [`NotTls`], [첫 바이트가 TLS가 아니다(평문 HTTP 등). 거부하거나 별도 경로로],
  [`NotClientHello`], [핸드셰이크지만 ClientHello가 아니다],
  [`Malformed`], [길이 필드가 어긋나거나 이름에 허용되지 않는 문자],
  [`NoSni`], [SNI 확장이 없다. IP로 직접 접속한 클라이언트 등. 기본 백엔드 또는 거부],
)

`Incomplete` 와 `Malformed` 를 구분하는 것이 중요하다. TCP는 바이트 스트림이므로 ClientHello가 한 번의 `read` 에 다 들어온다는 보장이 없다. 부족하면 기다려야 하고, 틀렸으면 끊어야 한다. 둘을 혼동하면 정상 클라이언트를 끊거나, 악성 입력을 끝없이 기다리게 된다.

SNI 값은 ASCII 영숫자, 하이픈, 점만 허용하고 길이를 253자로 제한한 뒤 소문자로 정규화한다. RFC 6066은 SNI에 IP 주소 리터럴을 넣는 것을 금지하고, 국제화 도메인은 A-label(`xn--…`) 형태로만 보내도록 한다. 따라서 이 검사는 정상 클라이언트를 막지 않는다. 반대로 검사하지 않으면 SNI 값이 로그나 라우팅 표 조회를 거치며 로그 주입이나 경로 혼동의 원인이 될 수 있다.

#note("ClientHello가 레코드 여러 개로 쪼개질 때")[
  예제 파서는 ClientHello가 TLS 레코드 하나에 들어 있다고 가정한다. 지금까지는 거의 항상 그랬지만, X25519MLKEM768 같은 포스트 양자 하이브리드 키 공유가 보급되면서 ClientHello가 1,200바이트를 넘고 여러 TCP 세그먼트, 드물게는 여러 TLS 레코드로 나뉘는 일이 생겼다. 실제로 일부 미들박스가 이 경우를 처리하지 못해 연결 실패를 일으켰다. 운영용 파서는 레코드를 이어 붙여 핸드셰이크 메시지를 재조립해야 한다. 연습문제로 다룬다.
]

=== peek로 엿보기

```rust
let n = timeout(HANDSHAKE_TIMEOUT, client.peek(&mut buf)).await ...??;
match sni::parse_sni(&buf[..n]) {
    Ok(h) => break h,
    Err(sni::SniError::Incomplete) if n < buf.len() => {
        if n == 0 { return Ok(()); }
        tokio::time::sleep(Duration::from_millis(5)).await;
    }
    Err(e) => return Err(...),
}
```

`peek` 는 소켓 수신 버퍼의 데이터를 *지우지 않고* 복사한다(`MSG_PEEK`). 덕분에 SNI를 읽은 뒤에도 ClientHello 원본이 커널 버퍼에 그대로 남아 있고, `copy_bidirectional` 이 이를 백엔드로 넘긴다. 직접 `read` 했다면 읽은 바이트를 백엔드에 먼저 써 주는 처리가 따로 필요하다.

`peek` 는 데이터가 하나도 없을 때만 대기하고, 조금이라도 있으면 즉시 돌아온다. 그래서 데이터가 더 필요할 때는 짧게 쉬었다가 다시 엿본다. 이 폴링은 단순하지만 우아하지 않다. 운영 코드라면 직접 `read` 로 버퍼에 모으고, 백엔드 연결 후 그 버퍼를 먼저 쓰는 방식이 효율적이다. 바깥의 `timeout` 은 매 `peek` 에만 걸려 있으므로, 조금씩 바이트를 흘려보내는 클라이언트를 확실히 끊으려면 전체 루프에 마감 시각(deadline)을 두어야 한다. 이것도 연습문제다.

== 테스트: 자체 서명 인증서와 가짜 백엔드

테스트에서는 `rcgen` 으로 즉석에서 자체 서명 인증서를 만든다.

```rust
fn self_signed(host: &str) -> (CertificateDer<'static>, PrivateKeyDer<'static>) {
    let ck = rcgen::generate_simple_self_signed(vec![host.to_string()]).unwrap();
    let key = PrivateKeyDer::Pkcs8(PrivatePkcs8KeyDer::from(ck.key_pair.serialize_der()));
    (ck.cert.der().clone(), key)
}
```

`rcgen` 은 기본으로 ECDSA P-256 키를 만들고, 주어진 이름을 SAN에 넣는다. 클라이언트 쪽은 이 인증서를 신뢰 루트(`RootCertStore`)에 직접 넣는다. 자체 서명 인증서는 자기 자신이 곧 루트이기 때문이다. `rcgen` 은 개발 의존성(`[dev-dependencies]`)으로만 두었다. 라이브러리 본체는 인증서 생성 코드를 포함하지 않는다.

백엔드는 접속하면 자기 태그(`A:` 또는 `B:`)를 먼저 보내고 나머지를 에코한다. 그래서 응답의 첫 두 글자만 보면 어느 백엔드로 라우팅됐는지 알 수 있다. 테스트는 네 개다.

/ `routes_by_sni`: `a.test` 로 접속하면 `A:ping`, `b.test` 로 접속하면 `B:ping` 이 돌아온다. 하나의 리슨 소켓, 두 인증서, 두 백엔드가 SNI로 갈린다.
/ `unknown_sni_fails_handshake`: `evil.test` 로 접속하면 인증서 리졸버가 거절해 핸드셰이크 자체가 실패한다.
/ `sni_parser_on_real_client_hello`: 실제 rustls 클라이언트가 만든 ClientHello를 받아 손수 짠 파서를 검증한다. 클라이언트는 아무 인증서도 신뢰하지 않으므로 핸드셰이크는 어차피 실패하지만, ClientHello만 있으면 된다. 대문자가 섞인 `Shop.Example.test` 가 소문자로 정규화되는지, 평문 HTTP는 `NotTls`, 3바이트는 `Incomplete` 인지도 함께 본다. "내가 만든 바이트"가 아니라 "실제 구현이 만든 바이트"로 파서를 시험하는 것이 핵심이다.
/ `passthrough_routes_without_decrypting`: 패스스루 프런트 → TLS 종단 서버 → 평문 백엔드의 3단 구성을 만든다. 프런트는 키가 없지만 클라이언트는 `a.test` 인증서 검증에 성공하고 `A:ping` 을 받는다. 즉 프런트는 정말로 바이트를 건드리지 않았다.

#raw(read("/code/crates/ch76-tlsproxy/src/sni.rs"), lang: "rust", block: true)

#raw(read("/code/crates/ch76-tlsproxy/src/lib.rs"), lang: "rust", block: true)

```sh
$ cargo test -p ch76-tlsproxy
running 4 tests
test tests::sni_parser_on_real_client_hello ... ok
test tests::unknown_sni_fails_handshake ... ok
test tests::routes_by_sni ... ok
test tests::passthrough_routes_without_decrypting ... ok
test result: ok. 4 passed; 0 failed
```

명령줄에서 직접 확인하려면 `openssl s_client` 가 편하다.

```sh
$ openssl s_client -connect 127.0.0.1:8443 -servername a.test -alpn http/1.1 </dev/null
$ openssl s_client -connect 127.0.0.1:8443 -servername nope.test </dev/null   # 실패해야 정상
$ curl --resolve a.test:8443:127.0.0.1 --cacert a.pem https://a.test:8443/
```

== mTLS: 클라이언트도 인증하기

서버 인증만으로는 "누가 접속했는가"를 알 수 없다. 서비스 간 통신, 금융 대외계 연계, 관리 콘솔처럼 클라이언트도 식별해야 하는 곳에서는 상호 TLS(mTLS)를 쓴다. rustls에서는 `with_no_client_auth()` 대신 클라이언트 인증서 검증기를 넣는다.

```rust
use rustls::server::WebPkiClientVerifier;

let mut client_roots = RootCertStore::empty();
client_roots.add(internal_ca_der)?;
let verifier = WebPkiClientVerifier::builder_with_provider(
        Arc::new(client_roots), Arc::new(provider::default_provider()))
    .build()?;   // 인증서 없는 클라이언트는 거부
let cfg = ServerConfig::builder_with_provider(...)
    .with_safe_default_protocol_versions()?
    .with_client_cert_verifier(verifier)
    .with_cert_resolver(resolver);
```

핸드셰이크 뒤 `conn.peer_certificates()` 로 클라이언트 인증서 체인을 얻고, 그 주체(SAN의 URI나 DNS 이름)를 꺼내 백엔드에 전달한다. 흔한 방법은 `X-Client-Cert-Subject` 같은 헤더를 붙이는 것인데, *클라이언트가 보낸 같은 이름의 헤더를 반드시 먼저 지워야 한다*. 그렇지 않으면 클라이언트가 헤더를 위조해 다른 신원을 사칭할 수 있다. SPIFFE(`spiffe://trust-domain/workload`) 형식의 URI SAN을 쓰면 서비스 메시와 호환되는 작업 부하 신원 체계를 만들 수 있다.

== 인증서 교체와 운영

=== 무중단 교체

Let's Encrypt 인증서의 유효 기간은 90일이고, CA/브라우저 포럼 결정에 따라 공인 인증서의 최대 유효 기간은 2026년부터 단계적으로 줄어 2029년에는 47일이 된다. 인증서 교체는 "가끔 하는 작업"이 아니라 상시 자동화되어야 하는 작업이다. 프록시를 재시작하지 않고 교체하려면 인증서 리졸버를 직접 구현한다.

```rust
use arc_swap::ArcSwap;

#[derive(Debug)]
struct Reloadable(ArcSwap<HashMap<String, Arc<CertifiedKey>>>);

impl rustls::server::ResolvesServerCert for Reloadable {
    fn resolve(&self, hello: rustls::server::ClientHello<'_>) -> Option<Arc<CertifiedKey>> {
        let name = hello.server_name()?;
        self.0.load().get(&name.to_ascii_lowercase()).cloned()
    }
}
// 파일 변경 감지 시: reloadable.0.store(Arc::new(new_map));
```

`ArcSwap` 은 읽기 쪽이 잠금 없이 현재 표를 가져가게 하고, 쓰기 쪽은 새 표로 원자적으로 바꿔치기한다. 진행 중인 핸드셰이크는 옛 인증서로 끝나고 새 핸드셰이크부터 새 인증서가 쓰인다. 새 인증서를 적용하기 전에 (1) 개인키와 인증서가 짝이 맞는지, (2) 유효 기간 안인지, (3) 체인이 완전한지를 검사하고, 실패하면 옛 표를 유지한 채 경보를 낸다. 잘못된 인증서로 바꿔치기해 전체 서비스가 멈추는 것이 가장 흔한 인증서 사고다.

=== 세션 재개와 0-RTT

TLS 1.3은 세션 티켓으로 재접속 시 인증서 교환을 생략한다(PSK 재개). rustls 서버는 기본으로 티켓을 발급하지 않으므로 `cfg.ticketer = provider::Ticketer::new()?` 로 켠다. 프록시를 여러 대 두는 경우 티켓 키를 공유해야 다른 인스턴스에서도 재개된다. 하지만 공유 키가 유출되면 과거 세션까지 복호화될 위험이 있으니 주기적으로 교체한다.

0-RTT(early data)는 첫 메시지에 애플리케이션 데이터를 실을 수 있어 지연을 줄이지만 *재전송(replay) 공격*에 취약하다. 공격자가 0-RTT 데이터를 복사해 다시 보내면 서버가 같은 요청을 두 번 처리할 수 있다. 결제 같은 비멱등(non-idempotent) 요청에는 절대 허용하지 않는다. 프록시가 0-RTT를 받는다면 백엔드에 `Early-Data: 1` 헤더(RFC 8470)를 붙여 백엔드가 판단하게 한다.

=== 성능 감각

TLS 종단의 비용은 대부분 핸드셰이크에 있다. 서명 한 번(ECDSA P-256은 수십 µs, RSA 2048은 약 1ms)과 ECDHE 한 번이 연결마다 든다. 대칭 암호(AES-GCM, ChaCha20-Poly1305)는 현대 CPU에서 코어당 수 GB/s를 처리하므로 대량 전송에서는 큰 병목이 아니다. 따라서 (1) ECDSA 인증서를 우선 쓰고, (2) 세션 재개를 켜고, (3) 연결 재사용(HTTP keep-alive, HTTP/2)으로 핸드셰이크 횟수를 줄이는 것이 가장 효과적인 최적화다. 82장에서 측정 방법을 다룬다.

#practice("SNI 라우팅으로 레거시 시스템 분리하기")[
  한 공공기관은 대외 서비스 20여 개가 한 대의 웹 서버 뒤에 가상 호스트로 묶여 있었다. 서비스별로 보안 등급과 담당 부서가 달랐지만 인증서와 TLS 설정이 한 파일에 섞여 있어, 한 서비스의 인증서 교체가 전체 재시작으로 이어졌다. 개선안은 앞단에 SNI 패스스루 프록시를 두는 것이었다. 등급이 높은 서비스는 패스스루로 전용 백엔드에 연결해 개인키를 해당 서버에만 두고, 나머지는 종단 프록시에서 공통 WAF 정책을 적용했다. 라우팅 표에 없는 SNI는 모두 거부하고 그 시도를 로그로 남겼더니, 내부 개발용 호스트 이름을 추측하는 스캐닝 시도가 하루 수천 건 드러났다. 이 장의 두 모드와 "모르는 SNI는 거부" 원칙이 그대로 쓰인 사례다.
]

#security("TLS 프록시의 보안 체크리스트")[
  - *개인키 보호*: 종단 프록시는 모든 사이트의 키를 갖는 고가치 표적이다. 키 파일 권한(0600), 전용 사용자, 가능하면 HSM/KMS 서명 위임(rustls의 `SigningKey` 트레이트로 구현 가능)을 쓴다.
  - *기본 거부*: 모르는 SNI, SNI 없음, 평문 접속은 거부한다. "기본 인증서"로 내부 이름을 노출하지 않는다.
  - *SNI와 Host 불일치(도메인 프런팅)*: 종단 모드에서 SNI는 `a.test` 인데 HTTP `Host` 헤더는 `b.test` 일 수 있다. L7 라우팅은 반드시 둘이 일치하는지 검사한다. 그렇지 않으면 공개 사이트의 인증서로 접속해 내부 사이트에 요청을 보내는 우회가 가능하다.
  - *헤더 위조 방지*: mTLS 신원이나 클라이언트 IP를 헤더로 넘길 때 클라이언트가 보낸 같은 이름의 헤더를 먼저 지운다.
  - *타임아웃과 상한*: 핸드셰이크 타임아웃, 동시 연결 상한, ClientHello 크기 상한. 패스스루 모드도 SNI를 읽는 전체 시간에 마감 시각을 둔다.
  - *백엔드 구간 암호화*: 프록시 뒤가 신뢰 구간이 아니라면 재암호화한다.
  - *0-RTT 제한*: 비멱등 요청에 early data를 허용하지 않는다.
  - *TLS 가시성 장비와 법규*: 사내 TLS 검사(복호화) 장비를 운영한다면 개인정보·통신비밀 관련 법규와 내부 규정을 검토하고, 금융·의료 등 복호화 예외 범주를 정의한다.
]

== 요약

- TLS 프록시는 SNI로 백엔드를 고른다. *종단*은 키를 갖고 평문을 보며, *패스스루*는 ClientHello만 엿보고 암호문을 넘긴다.
- TLS 1.3에서 SNI·ALPN은 평문인 ClientHello에, 인증서는 암호화된 메시지에 실린다. ECH는 SNI까지 숨기며 SNI 기반 통제를 무력화한다.
- rustls 0.23은 `builder_with_provider` 로 암호 프로바이더를 명시하고, `ResolvesServerCertUsingSni` 로 사이트별 인증서를 고르며, 모르는 이름은 핸드셰이크를 실패시킨다.
- 손으로 짠 SNI 파서는 길이 접두 벡터만으로 ClientHello를 건너뛰며, `Incomplete` 와 `Malformed` 를 구분해야 한다. `peek` 로 원본을 보존한 채 엿본다.
- 테스트는 rcgen 자체 서명 인증서, 태그를 붙이는 가짜 백엔드, 실제 rustls ClientHello로 구성한다.
- 운영에서는 mTLS, 무중단 인증서 교체(`ArcSwap` 리졸버), 세션 재개, 0-RTT 재전송 위험, 개인키 보호를 챙긴다.

#exercises(
  [`ResolvesServerCert` 를 직접 구현해, 지정한 디렉터리의 `<호스트>.pem`/`<호스트>.key` 파일이 바뀌면 재시작 없이 인증서를 교체하라. 잘못된 키 쌍을 넣었을 때 옛 인증서가 유지되는지 테스트하라.],
  [`parse_sni` 를 확장해 ClientHello가 여러 TLS 레코드로 나뉘어 와도 핸드셰이크 메시지를 재조립해 SNI를 찾도록 하라. 레코드 경계를 임의로 쪼갠 입력으로 테스트하고, 재조립 버퍼에 상한(예: 16KiB)을 둬라.],
  [패스스루 모드의 `peek` 폴링을 "직접 read로 모으고, 백엔드 연결 후 모은 바이트를 먼저 쓰는" 방식으로 바꾸고, SNI 판정 전체에 마감 시각을 둬라. 한 바이트씩 100ms 간격으로 보내는 느린 클라이언트로 검증하라.],
  [mTLS를 적용하라: 테스트용 내부 CA를 rcgen으로 만들어 클라이언트 인증서를 발급하고, 인증서가 없거나 다른 CA가 발급한 클라이언트는 거부되는지, 허용된 클라이언트의 SAN이 로그에 남는지 확인하라.],
  [종단 모드에서 복호화된 HTTP 요청의 `Host` 헤더를 읽어 SNI와 다르면 `421 Misdirected Request` 를 돌려주도록 하라. 이 검사가 없을 때 가능한 공격 시나리오를 설명하라.],
  [`openssl s_client` 와 tcpdump로 이 프록시에 TLS 1.2와 1.3으로 각각 접속해 캡처하고, 두 버전에서 경로상 관찰자가 볼 수 있는 정보(SNI, 인증서, ALPN)의 차이를 표로 정리하라.],
)
