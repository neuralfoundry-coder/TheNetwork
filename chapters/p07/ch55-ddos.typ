#import "/style/theme.typ": *

= DDoS와 스크러빙

#intro[
  - DDoS 공격의 세 가지 유형: 용량형, 프로토콜형, 애플리케이션형
  - 반사·증폭의 원리와 위조 출발지 차단(BCP38, uRPF)
  - 봇넷의 진화: Mirai에서 2025년 수십 Tbps급 IoT 봇넷까지
  - HTTP/2 Rapid Reset, MadeYouReset 같은 프로토콜 설계 결함형 공격
  - RTBH와 BGP FlowSpec, 애니캐스트 스크러빙, 온프렘·클라우드 하이브리드 방어
  - Rust로 구현하는 토큰 버킷 레이트 리미터와 DDoS 대응 런북
]

== 가용성이라는 보안 속성

기밀성과 무결성 침해는 데이터 유출·변조로 나타나지만, 가용성 침해는 "서비스가 안 된다"는 단순하고 즉각적인 결과로 나타난다. DDoS(Distributed Denial of Service)는 다수의 분산된 출발지로부터 트래픽이나 요청을 쏟아부어 대상의 자원(회선 대역폭, 장비의 패킷 처리 능력, 세션 테이블, 서버 CPU·메모리, 애플리케이션 스레드)을 고갈시키는 공격이다.

DDoS는 기술적으로 오래된 공격이지만 사라지지 않는다. 오히려 규모는 매년 기록을 경신한다. Cloudflare의 공개 보고서에 따르면 2025년 한 해 동안 완화한 DDoS 공격 건수는 이전 해 전체를 상반기에 이미 넘어섰고, 2025년 10월 31일에는 Aisuru로 불리는 IoT 봇넷이 일으킨 29.7 Tbps(69초 지속) 공격이, 2026년 초에는 같은 계열(Aisuru/Kimwolf) 봇넷의 31.4 Tbps 공격이 "공개된 것 중 최대"로 보고됐다. 반면 2026년 3분기 보고서는 1 Tbps 이상 초대형 공격 수가 줄고 10분 미만·1 Gbps 미만의 짧고 작은 공격이 대다수(각 96%, 98%)라고 밝혀, 규모 경쟁과 함께 *빈도와 자동화* 가 새 축이 되고 있음을 보여 준다. 한국은 2009년 7·7 DDoS, 2011년 3·4 DDoS로 국가 차원의 대응 체계를 만든 나라이며, 이후에도 정치적 사건이나 국제 분쟁 시기마다 공공·금융 사이트에 대한 핵티비스트 DDoS가 반복되고 있다.

DDoS의 목적도 다양해졌다. 단순 과시, 정치적 시위, 금전 협박(RDoS, Ransom DDoS), 경쟁 업체 방해, 그리고 *다른 공격을 숨기기 위한 연막* 이다. 보안관제 인력이 DDoS 대응에 몰린 사이 실제 침투가 일어나는 사례가 있어, DDoS 대응 중에도 다른 경보에 대한 감시를 유지하는 것이 원칙이다.

== 공격 유형

#table(
  columns: (auto, 1fr, 1fr, 1fr),
  [유형], [고갈 대상], [예], [측정 단위],
  [용량형(volumetric)], [회선 대역폭], [UDP flood, 반사·증폭(DNS, NTP, memcached, CLDAP)], [bps],
  [프로토콜형(protocol)], [장비 상태·처리 능력], [SYN flood, ACK flood, 단편화, GRE flood], [pps],
  [애플리케이션형(L7)], [서버·앱 자원], [HTTP flood, 로그인·검색 남용, Slowloris, HTTP/2 Rapid Reset], [rps],
)

세 유형은 측정 단위가 다르고, 따라서 방어 위치도 다르다. 용량형은 *내 회선에 도착하기 전에* 막아야 한다. 10 Gbps 회선에 100 Gbps가 몰려오면 내부 장비의 성능은 무의미하다. 프로토콜형은 상태를 유지하는 장비(방화벽, 로드밸런서)의 테이블과 CPU를 노리므로, 상태를 만들기 전에 검증하는 기법(SYN cookie, SYN proxy)이 핵심이다. 애플리케이션형은 트래픽이 정상 요청과 거의 구별되지 않으므로, 행위·평판·챌린지 기반의 판별이 필요하다.

현대의 대형 공격은 대부분 *다중 벡터(multi-vector)* 다. 용량형으로 방어 체계를 흔들고, 동시에 L7 공격으로 서버를 노리며, 방어 측이 규칙을 바꾸면 수 분 내에 벡터를 바꾼다. 자동화된 방어가 필요한 이유다.

=== 공개된 기록 규모의 추이

#table(
  columns: (auto, auto, 1fr),
  [시기], [규모], [내용(보고 주체)],
  [2016.10], [약 1.2 Tbps 추정], [Mirai 봇넷의 Dyn DNS 공격(여러 추정치가 있음)],
  [2018.02], [1.35 Tbps], [memcached 반사로 GitHub 공격(GitHub·Akamai)],
  [2023.08–10], [3억 9,800만 rps], [HTTP/2 Rapid Reset, CVE-2023-44487(Google)],
  [2024.10], [5.6 Tbps], [Mirai 변종의 UDP 공격(Cloudflare)],
  [2025 상반기], [7.3 Tbps], [다중 벡터 UDP 공격(Cloudflare)],
  [2025 3분기], [22.2 Tbps], [Aisuru 추정(Cloudflare)],
  [2025.10.31], [29.7 Tbps], [Aisuru, UDP 카펫 폭격(Cloudflare)],
  [2025 하반기], [15.72 Tbps], [Aisuru 추정, Azure 단일 엔드포인트 대상(Microsoft)],
  [2025.12–2026.1 공개], [31.4 Tbps, 2억 rps], [Aisuru/Kimwolf, 감염 Android TV 등(Cloudflare)],
)

표의 수치는 각 사업자가 *자기 망에서 관측·완화한* 값이므로 서로 직접 비교하기 어렵고, 측정 방식(최대 순간값, 평균, 집계 구간)도 다르다. 그래도 추세는 명확하다. 2018년의 "사상 최대"는 2025년 기준으로 일상적인 공격 규모가 됐고, 국내 기업의 인터넷 회선(대개 수 Gbps\~수십 Gbps)은 이런 공격의 1%도 감당할 수 없다. 용량형 방어를 자체 회선 안에서 해결할 수 없다는 사실이 이 장 후반의 아키텍처 논의의 출발점이다.

=== 카펫 폭격

전통적인 용량형 탐지는 "특정 목적지 IP 하나로 가는 트래픽이 임계값을 넘었는가"를 본다. *카펫 폭격(carpet bombing)* 은 이 가정을 깬다. 공격자는 피해 조직의 /24나 그 이상 프리픽스 전체에 트래픽을 고르게 흩뿌리므로, 개별 IP는 임계값 아래에 머물지만 프리픽스 합계는 회선을 포화시킨다. 29.7 Tbps 기록 공격도 초당 평균 1만 5천 개 목적지 포트를 바꿔 가며 퍼부은 카펫 폭격형 UDP 공격이었다.

카펫 폭격이 방어 측에 주는 문제는 세 가지다.

- *탐지*: 호스트 단위 임계값만 쓰면 놓친다. NetFlow/sFlow 분석기에 프리픽스 단위(/24, /22) 집계 임계값을 따로 둬야 한다.
- *RTBH 무력화*: /32 블랙홀로는 막을 수 없고, 프리픽스 전체를 블랙홀하면 공격자가 원하는 결과를 그대로 준다.
- *스크러빙 비용*: on-demand 스크러빙으로 전환할 때 프리픽스 전체를 넘겨야 하므로 BGP 광고 단위(/24 이상)를 사전에 설계해 둬야 한다.

== 반사와 증폭

=== 원리

#fig("/figures/p07/ch55-amplification.svg", [반사·증폭 공격의 구조와 세 가지 차단 지점])

UDP는 연결 수립 없이 요청에 응답한다. 공격자는 출발지 IP를 피해자 주소로 위조한 작은 요청을 인터넷의 개방 서버(반사기)에 보내고, 반사기는 더 큰 응답을 피해자에게 보낸다. 요청 대비 응답의 크기 비율이 *증폭 계수(BAF, Bandwidth Amplification Factor)* 다. 2018년 memcached 반사 공격은 증폭 계수가 수만 배에 달해, 당시 GitHub에 1.35 Tbps 공격이 가해졌다.

이 공격이 가능한 근본 원인은 두 가지다.

+ *출발지 위조가 가능한 네트워크* 가 여전히 존재한다.
+ *인터넷에 노출된 UDP 서비스* 가 인증 없이 큰 응답을 돌려준다.

=== 증폭 계수 비교

#table(
  columns: (auto, auto, auto, 1fr),
  [프로토콜], [포트], [대략적 BAF], [증폭을 만드는 요청],
  [DNS], [53/udp], [28–54], [ANY, 큰 TXT·DNSSEC 레코드 질의],
  [NTP], [123/udp], [약 556], [`monlist`(최근 클라이언트 600개 목록)],
  [SNMPv2], [161/udp], [약 6], [`GetBulk`],
  [SSDP], [1900/udp], [약 30], [`M-SEARCH`],
  [CharGEN], [19/udp], [약 358], [임의 문자 스트림],
  [CLDAP], [389/udp], [56–70], [rootDSE 검색],
  [memcached], [11211/udp], [1만–5만], [미리 심어 둔 큰 값의 `get`],
  [WS-Discovery], [3702/udp], [수십–수백(보고별 상이)], [잘못된 XML 프로브에 대한 오류 응답],
)

수치는 US-CERT(현 CISA)가 2014년 경보 TA14-017A 이후 갱신해 온 값과 연구 논문에서 널리 인용되는 범위이며, 서버 설정과 응답 크기에 따라 크게 달라진다. 표에서 읽어야 할 것은 순위보다 *패턴* 이다. 증폭이 큰 프로토콜은 ① 요청 하나에 상태 목록이나 저장된 값 전체를 돌려주고 ② 인증이 없으며 ③ 원래 내부망용인데 인터넷에 노출된 경우다. memcached가 극단적인 이유는 공격자가 먼저 큰 값을 `set` 해 두고 작은 `get` 으로 꺼내기 때문에 응답 크기를 공격자가 정할 수 있어서다. memcached 1.5.6부터 UDP 리스너가 기본 비활성화된 것이 직접적인 대응이었다.

방어 측 관점에서 BAF보다 중요한 지표는 *반사기의 수* 다. NTP `monlist` 는 증폭 계수가 크지만 2014년 이후 대부분 패치됐고, DNS는 계수가 작아도 개방 리졸버가 압도적으로 많아 지금도 주요 벡터다. 반사 트래픽은 출발지 포트가 고정(53, 123, 11211 등)되어 있어 FlowSpec이나 ACL로 거르기 쉽다는 점이 방어 측의 유일한 이점이다. 그래서 공격자들은 출발지 포트가 고정되지 않은 직접 UDP flood, GRE flood, TCP 반사(SYN-ACK 반사)로 옮겨 가고 있다.

=== TCP 반사와 미들박스 증폭

반사가 UDP만의 문제는 아니다. 위조된 SYN을 다수 TCP 서버에 보내면 각 서버가 피해자에게 SYN-ACK를 여러 번 재전송한다(SYN-ACK 반사). 증폭 계수는 작지만 출발지가 정상 웹 서버라 차단하기 어렵다. 2021년 학계에서는 검열·필터링 미들박스가 특정 HTTP 요청에 대해 큰 차단 페이지를 돌려주는 동작을 악용한 *TCP 미들박스 반사* 를 발표해, 일부 장비에서 수천 배 이상의 증폭이 가능함을 보였다. 위조된 출발지를 막는 BCP38이 UDP·TCP를 가리지 않는 근본 대책인 이유다.

=== BCP38과 uRPF

BCP38(RFC 2827)은 ISP와 기업이 자기 망에서 나가는 패킷의 출발지가 자기 주소 범위인지 검사하라는 권고다. 2000년에 나왔지만 여전히 완전히 이행되지 않았다. CAIDA의 Spoofer 프로젝트는 지금도 상당수 네트워크에서 위조가 가능하다고 보고한다. 라우터에서는 *uRPF(Unicast Reverse Path Forwarding)* 로 구현한다.

```
! Cisco IOS XR: 고객 접속 인터페이스에 strict uRPF
interface TenGigE0/0/0/1
 description CUST-ACME
 ipv4 verify unicast source reachable-via rx
 ipv6 verify unicast source reachable-via rx
!
! 멀티홈 고객/업링크는 loose 모드(경로 존재 여부만 검사)
interface HundredGigE0/0/0/0
 description UPSTREAM-IX
 ipv4 verify unicast source reachable-via any
```

```
# Linux(nftables): 라우팅 테이블 기반 역경로 검사
table inet raw {
  chain prerouting {
    type filter hook prerouting priority raw;
    fib saddr . iif oif missing counter drop
  }
}
```

=== 반사기를 없애는 쪽의 책임

조직이 피해자뿐 아니라 *가해자의 부품* 이 될 수도 있다. 인터넷에 노출된 DNS 리졸버, NTP, SNMP, memcached, SSDP, CLDAP는 반드시 점검해야 한다. 권한 DNS 서버라면 RRL(Response Rate Limiting)을 켠다. 한국인터넷진흥원(KISA)은 국내 개방 반사기를 주기적으로 탐지해 운영자에게 통보하고 있다.

== 봇넷의 진화

2016년 Mirai는 기본 비밀번호를 쓰는 IP 카메라와 DVR 수십만 대를 감염시켜 DNS 사업자 Dyn을 공격했고, 미국 동부의 주요 웹 서비스가 마비됐다. 소스 코드 공개 이후 수많은 변종이 나왔다. 이후 봇넷의 진화 방향은 다음과 같다.

- *표적 장비의 고급화*: IoT 카메라에서 가정용 라우터, 기업용 VPN 장비, 클라우드 VM으로. 클라우드 VM 기반 봇넷은 대수는 적어도 대당 대역폭이 커서 소수 장비로 대형 공격이 가능하다.
- *취약점 무기화 속도*: 새 라우터 취약점이 공개되면 수일 내 봇넷에 편입된다.
- *주거용 프록시화*: 감염 장비를 L7 공격과 크리덴셜 스터핑의 출발지로 임대한다. 주거용 IP라 평판 기반 차단이 어렵다.
- *서비스화(DDoS-for-hire)*: '부터(booter)·스트레서' 서비스로 비전문가도 공격을 구매한다. 각국 수사기관은 국제 공조 작전으로 이런 서비스를 반복적으로 폐쇄하고 있다.

2024–2025년에는 Aisuru 같은 대형 IoT 봇넷이 수십만 대 규모로 성장해 Tbps급과 수십억 pps급 공격을 반복했다. 일부 보고서는 감염된 소비자 라우터의 업링크가 대용량화(기가비트 가정 회선)되면서, 같은 대수로도 공격 규모가 커진다는 점을 지적한다.

=== Aisuru형 봇넷의 해부

Aisuru는 Mirai 계열 코드에서 출발한 것으로 분석되며, 2024년 무렵부터 소비자용 라우터, DVR·NVR, IP 카메라, 이후에는 Android 기반 TV 박스까지 감염 대상을 넓혀 왔다. Cloudflare는 감염 장비를 100만\~400만 대 규모로 추정했다(추정치는 보고자마다 크게 다르다). 이 계열 봇넷에서 관찰되는 특징은 다음과 같다.

- *펌웨어 공급망 침투*: 일부 보고에 따르면 특정 라우터 제조사의 펌웨어 업데이트 서버가 침해되어 감염이 대량 확산됐다. 사용자가 비밀번호를 바꿔도 막을 수 없는 경로다.
- *짧고 굵은 공격*: 수십 초\~수 분 동안 최대 출력을 낸 뒤 멈춘다. 사람이 경보를 보고 판단할 시간 전에 끝나므로 자동 완화가 아니면 대응이 불가능하다.
- *UDP 위주, 무작위 포트*: 반사기를 쓰지 않고 감염 장비가 직접 보낸다. 출발지가 실제 가정용 IP라 위조가 아니며, 따라서 BCP38로 막히지 않는다.
- *부수 피해*: 감염 장비가 몰려 있는 국가의 가정용 ISP는 *자기 가입자가 내보내는* 아웃바운드 공격 트래픽으로 업링크와 집선 장비가 포화되는 피해를 입는다.
- *다목적화*: 공격이 없을 때는 주거용 프록시로 임대되어 크리덴셜 스터핑·스크래핑 트래픽을 중계한다.

이는 DDoS 방어가 피해자 측만의 문제가 아님을 보여 준다. ISP 입장에서는 가입자 회선의 비정상 아웃바운드 패턴 탐지, 감염 가입자 통보와 격리(walled garden), 제조사 입장에서는 기본 비밀번호 제거와 서명된 자동 업데이트가 봇넷의 공급을 줄이는 수단이다. 한국은 KISA가 감염 IoT 기기 정보를 ISP에 통보하고 ISP가 가입자에게 안내하는 체계를 운영하고 있다.

== 프로토콜 설계 결함형 L7 공격

=== HTTP/2 Rapid Reset

2023년 10월 Google, Cloudflare, AWS는 HTTP/2 프로토콜 자체의 특성을 악용한 *Rapid Reset* 공격(CVE-2023-44487)을 공동 공개했다. HTTP/2는 하나의 연결에서 여러 스트림을 다중화하고, 클라이언트는 언제든 RST_STREAM으로 스트림을 취소할 수 있다. 서버의 동시 스트림 제한(SETTINGS_MAX_CONCURRENT_STREAMS)은 "열려 있는" 스트림만 세기 때문에, 요청을 보내자마자 취소하면 제한에 걸리지 않으면서 서버는 매번 요청 처리를 시작한다. Google은 초당 3억 9,800만 요청 규모의 공격을 관측했다고 밝혔다. 이 공격에 쓰인 봇넷은 약 2만 대 규모였다고 보고됐는데, 이전 기록의 수배에 달하는 rps를 상대적으로 작은 봇넷으로 만들어 냈다는 점이 충격이었다.

#fig("/figures/p07/ch55-rapid-reset.svg", [Rapid Reset과 MadeYouReset의 차이: 리셋 주체가 바뀌면 리셋 횟수 제한이 무력해진다])

공격의 비용 비대칭을 살펴보면 위험성이 분명해진다. 클라이언트는 HEADERS와 RST_STREAM 두 프레임(수십 바이트)만 보내고 응답을 기다리지 않는다. 서버는 HEADERS를 받는 순간 헤더 압축(HPACK)을 풀고, 라우팅을 결정하고, 프록시라면 백엔드 연결을 잡아 요청을 전달한다. RST_STREAM이 도착해도 이미 시작된 백엔드 작업은 취소가 늦거나 불가능하다. 한 TCP·TLS 연결 위에서 왕복 지연 없이 이 과정을 무한히 반복할 수 있으므로, HTTP/1.1 flood와 달리 *연결 수 제한이나 TLS 핸드셰이크 비용* 이 공격자를 제약하지 못한다.

=== MadeYouReset

2025년 8월에는 유사한 계열의 *MadeYouReset*(CVE-2025-8671)이 공개됐다. 이번에는 클라이언트가 직접 RST_STREAM을 보내는 대신, 프로토콜 위반을 유도하는 프레임을 보내 *서버가 스스로 스트림을 리셋* 하게 만든다. Rapid Reset 대응으로 추가된 "클라이언트 리셋 횟수 제한"을 우회하는 방식이다. 여러 HTTP/2 구현이 패치를 배포했다. 공개 당시 CERT/CC 취약점 노트(VU\#767506)에는 Netty, Apache Tomcat, F5 BIG-IP, Varnish, Fastly, Jetty 등 다수의 구현이 영향 대상으로 올랐다.

서버 측 리셋을 유발하는 방법으로는 흐름 제어 윈도를 허용 범위 밖으로 키우는 WINDOW_UPDATE, 이미 반쯤 닫힌(half-closed) 스트림에 DATA 프레임 보내기, 잘못된 PRIORITY 프레임 등이 알려져 있다. 프로토콜 명세상 서버는 이런 위반에 대해 *해당 스트림만* RST_STREAM으로 끝내면 되므로 연결은 유지되고, 공격자는 같은 연결로 계속 반복한다. 취약 여부를 가르는 것은 "스트림이 리셋된 뒤에도 백엔드 작업이 계속 진행되는가"다. 요청 처리를 스트림 수명과 묶어 리셋 시 즉시 취소하는 구현, 그리고 *클라이언트가 보낸 리셋과 서버가 보낸 리셋을 모두* 연결별 비정상 이벤트 예산에 합산하는 구현이 견고하다.

이 두 사례의 교훈은 *레이트 리밋의 대상이 '연결'이나 '요청'만으로는 부족하다* 는 것이다. 서버가 실제로 소비한 작업량(시작했다가 취소된 스트림 포함)을 기준으로 제한하고, 비정상 비율의 연결을 끊는 방어가 필요하다.

#table(
  columns: (auto, 1fr),
  [대상], [권장 대응],
  [nginx], [최신 버전 유지, `http2_max_concurrent_streams`, `keepalive_requests` 조정],
  [Envoy/HAProxy], [스트림 리셋 비율 기반 연결 종료 옵션 사용, 최신 패치],
  [CDN/WAF], [HTTP/2 이상 프레임 비율 감시, 연결 단위 작업량 제한],
  [공통], [오리진은 CDN·스크러버 IP만 허용해 직접 공격 차단],
)

nginx는 1.25.3에서 Rapid Reset 대응으로, 한 이벤트 루프 반복에서 처리하는 새 스트림 수를 제한하는 완화를 넣었다. 버전을 올린 뒤에도 다음 지시어를 서비스 특성에 맞게 조정한다.

```nginx
http {
    # 연결당 동시 스트림(기본 128). API 게이트웨이라면 더 낮게
    http2_max_concurrent_streams 64;
    # 한 연결에서 처리할 최대 요청 수. 도달하면 연결을 닫아 재협상 비용을 지우게 한다
    keepalive_requests 1000;
    keepalive_timeout 30s;
    # Slowloris 계열: 헤더·본문을 천천히 보내는 연결을 빨리 끊는다
    client_header_timeout 10s;
    client_body_timeout 10s;
    send_timeout 10s;
    large_client_header_buffers 4 8k;
}
```

HTTP/3(QUIC)도 같은 위험에서 자유롭지 않다. QUIC은 스트림 수를 MAX_STREAMS 프레임으로 누적 관리하므로 HTTP/2의 "열린 스트림만 센다"는 약점은 구조적으로 덜하지만, 연결 수립이 UDP 위에서 이뤄지므로 초기 패킷 flood와 반사(서버가 클라이언트 주소를 검증하기 전에 보내는 응답)에 대비해 *Retry 토큰을 통한 주소 검증* 과 응답 크기 3배 제한(anti-amplification limit, RFC 9000) 같은 장치를 갖추고 있다.

== 망 사업자 수준의 방어: RTBH와 FlowSpec

=== RTBH

*RTBH(Remotely Triggered Black Hole)* 는 공격 대상 IP로 가는 모든 트래픽을 업스트림에서 버리는 방법이다. 고객이 특정 BGP 커뮤니티(RFC 7999의 `BLACKHOLE`, 65535:666)를 붙여 /32 경로를 광고하면, ISP는 그 목적지를 null로 라우팅한다.

```
! 고객 라우터(Cisco IOS): 공격 대상 /32를 블랙홀 커뮤니티로 광고
ip route 203.0.113.10 255.255.255.255 Null0 tag 666
route-map RTBH permit 10
 match tag 666
 set community 65535:666 no-export
!
router bgp 64512
 redistribute static route-map RTBH
 neighbor 192.0.2.1 send-community
```

`no-export` 를 함께 붙여 블랙홀 경로가 업스트림을 넘어 인터넷 전체로 퍼지지 않게 하는 것이 관례다. 대부분의 ISP는 고객 프리픽스 범위 안의 /32(IPv6는 /128)에 한해서만 블랙홀 요청을 받는다. IX(인터넷 교환 노드)도 같은 커뮤니티로 피어링 회선에서의 블랙홀 서비스를 제공하는 곳이 많다.

변형으로 *출발지 기반 RTBH(S/RTBH)* 가 있다. 블랙홀 넥스트홉으로 가는 경로를 만들고 loose uRPF를 함께 켜 두면, 블랙홀된 주소에서 *오는* 패킷이 역경로 검사에 실패해 폐기된다. 공격 출발지가 소수일 때 대상 대신 출발지를 차단할 수 있지만, 수십만 개 출발지를 갖는 현대 봇넷에는 경로 수가 감당되지 않아 FlowSpec이나 스크러빙으로 넘어가게 된다.

RTBH는 *공격자의 목표를 대신 달성해 주는* 방어다. 대상 IP는 완전히 도달 불가가 된다. 그래도 쓰는 이유는 공격이 회선 전체를 마비시켜 같은 회선의 다른 서비스까지 죽는 것을 막기 위해서다. 즉, 하나를 희생해 나머지를 살린다.

=== BGP FlowSpec

FlowSpec(RFC 8955)은 BGP로 *필터 규칙* 을 배포한다. 목적지·출발지 프리픽스, 프로토콜, 포트, 패킷 길이, TCP 플래그, 단편화 여부 등을 조합해 "목적지 203.0.113.10으로 가는 UDP 출발지 포트 123, 길이 468바이트 이상은 폐기" 같은 정밀한 규칙을 업스트림 라우터 전체에 몇 초 만에 뿌릴 수 있다.

```
# ExaBGP: 반사 공격 완화 FlowSpec 규칙 광고(방어 목적 예시)
neighbor 192.0.2.1 {
  router-id 192.0.2.254;
  local-as 64512;
  peer-as 64500;
  family { ipv4 flow; }

  flow {
    route ntp-reflection {
      match {
        destination 203.0.113.10/32;
        protocol udp;
        source-port =123;
        packet-length >=400;
      }
      then { rate-limit 0; }           # 폐기
    }
    route memcached-reflection {
      match { destination 203.0.113.0/24; protocol udp; source-port =11211; }
      then { discard; }
    }
    route dns-any-large {
      match { destination 203.0.113.53/32; protocol udp; source-port =53; packet-length >1200; }
      then { rate-limit 125000; }      # 약 1 Mbps로 제한(바이트/초)
    }
  }
}
```

FlowSpec은 강력한 만큼 위험하다. 잘못된 규칙 하나가 업스트림 전체에서 정상 트래픽을 지운다. 2013년과 이후 여러 차례 FlowSpec 규칙 오류나 구현 버그로 사업자 망 전체가 장애를 겪은 사례가 있다. 다음을 지켜야 한다.

- 고객이 보낸 FlowSpec은 고객 자신의 프리픽스를 목적지로 하는 규칙만 수용(RFC 8955의 검증 규칙)
- 규칙 수 상한과 자동 만료
- 라우터의 TCAM 용량 감시
- 변경 전 시뮬레이션과 승인 절차

#table(
  columns: (auto, 1fr, 1fr, 1fr),
  [기법], [정밀도], [반응 속도], [부작용],
  [ACL(엣지 라우터)], [5-튜플 수준], [수동 설정, 수 분], [내 회선 앞에서만 동작 — 회선 포화엔 무력],
  [RTBH], [목적지 IP 단위], [초 단위], [대상 서비스 완전 중단],
  [S/RTBH], [출발지 IP 단위], [초 단위], [출발지 수가 많으면 불가능],
  [FlowSpec], [포트·길이·플래그 조합], [초 단위], [잘못된 규칙이 망 전체 장애, TCAM 소모],
  [스크러빙 전환], [L3–L7, 행위 분석], [on-demand는 수 분], [지연 증가, 비용, 트래픽 경로 위탁],
)

== 스크러빙 센터와 클라우드 방어

=== 구조

#fig("/figures/p07/ch55-scrubbing.svg", [애니캐스트 클라우드 스크러빙의 트래픽 흐름])

스크러빙 서비스는 공격 시 고객 프리픽스를 대신 광고해 트래픽을 자신의 정화 센터로 끌어온다. 애니캐스트로 여러 거점(PoP)에서 같은 프리픽스를 광고하므로, 전 세계에 분산된 봇넷 트래픽은 각자 가까운 PoP로 흩어져 흡수된다. 정화 단계는 대략 다음과 같다.

+ *엣지 필터*: 알려진 반사 포트, 비정상 단편, 위조 의심 패킷을 하드웨어 속도로 폐기
+ *상태 검증*: SYN proxy, TCP 상태 검증, UDP 서비스별 검증
+ *L7 분석*: TLS 종단 후 요청 패턴, JS·PoW 챌린지, 평판, 봇 지문
+ *반환*: 정상 트래픽만 GRE 터널이나 전용 회선(clean pipe)으로 고객에게 전달

=== 배치 모델

#table(
  columns: (auto, 1fr, 1fr),
  [모델], [장점], [단점],
  [온프렘 장비], [L7·상태 공격에 즉각 대응, 낮은 지연], [회선 용량 이상은 무력],
  [ISP 클린 파이프], [회선 앞단에서 차단, 국내 회선 품질], [ISP 용량 한계, 사업자 종속],
  [클라우드 스크러빙(on-demand)], [Tbps급 흡수], [BGP 전환 시간(수 분), 평시 비용 저렴],
  [클라우드 스크러빙(always-on)/CDN], [전환 시간 없음, L7 통합], [모든 트래픽이 경유, 비용, 데이터 경로 통제 상실],
  [하이브리드], [온프렘이 탐지·신호, 클라우드가 흡수], [구성 복잡, 상호 신호(DOTS, RFC 9132) 필요],
)

국내 금융·공공 기관은 대개 *ISP 클린 파이프 + 온프렘 장비 + 클라우드 스크러빙(대형 공격 대비)* 을 조합한다. 금융권은 금융보안원의 DDoS 대응 체계, 중소기업은 KISA의 사이버 대피소를 활용할 수 있다.

=== 오리진 보호

클라우드 방어의 가장 흔한 실패는 *오리진 IP 노출* 이다. 공격자가 과거 DNS 기록, CT 로그의 서브도메인, 메일 헤더, 서버의 직접 응답 등으로 실제 서버 IP를 찾으면 스크러버를 우회해 직접 공격한다. 오리진 방화벽은 스크러버·CDN의 IP 대역만 허용하고, 가능하면 오리진 IP를 교체하며, mTLS나 전용 헤더로 CDN 경유를 강제한다.

== 호스트와 애플리케이션 계층 방어

=== SYN cookie와 커널 설정

```sh
# Linux 커널: SYN flood 대응 기본값 점검
sysctl -w net.ipv4.tcp_syncookies=1
sysctl -w net.ipv4.tcp_max_syn_backlog=65536
sysctl -w net.core.somaxconn=65535
sysctl -w net.ipv4.tcp_synack_retries=2
```

SYN cookie는 SYN 큐가 가득 찼을 때 상태를 저장하지 않고, 연결 정보를 SYN-ACK의 시퀀스 번호에 암호학적으로 인코딩한다. 정상 클라이언트의 ACK가 돌아오면 그 값으로 연결을 복원한다(12장 참고).

고전적인 SYN cookie(D. J. Bernstein, 1996)에서 32비트 초기 시퀀스 번호(ISN)는 대략 다음처럼 구성된다.

#table(
  columns: (auto, auto, 1fr),
  [필드], [비트], [의미],
  [t], [상위 5], [64초 단위 시간 카운터의 하위 5비트 — 오래된 쿠키 거부],
  [m], [3], [클라이언트가 보낸 MSS를 8개 대표값 중 하나로 양자화],
  [s], [하위 24], [비밀키·4-튜플·t에 대한 해시 — 위조 방지],
)

서버는 ACK의 확인 번호에서 1을 빼 쿠키를 얻고, 해시를 다시 계산해 일치하면 MSS를 복원해 연결을 만든다. 이 방식의 한계는 *SYN에 담긴 옵션을 대부분 잃는다* 는 점이다. MSS는 8단계로 근사되고, 윈도 스케일과 SACK 허용 여부는 32비트 안에 넣을 자리가 없다. 리눅스는 클라이언트가 TCP 타임스탬프를 쓰면 타임스탬프 값의 하위 비트에 윈도 스케일·SACK·ECN 정보를 담아 이 손실을 줄인다. 그래서 `tcp_syncookies=1`(큐가 넘칠 때만 사용)이 기본이며, 평시에는 정상 SYN 큐를 쓰고 공격 시에만 쿠키로 전환한다. 또한 SYN cookie는 *SYN 큐 고갈* 을 막을 뿐, 회선이나 CPU가 SYN 패킷 처리 자체로 포화되는 것은 막지 못한다. 그 경우는 더 앞단(XDP, 하드웨어, 업스트림)에서 걸러야 한다.

=== SYNPROXY

상태 기반 방화벽이나 로드밸런서 *뒤에* 서버가 있으면, SYN flood는 서버보다 먼저 방화벽의 연결 추적(conntrack) 테이블을 채운다. 리눅스 netfilter의 SYNPROXY는 방화벽이 클라이언트와의 핸드셰이크를 SYN cookie로 대신 완료하고, 검증된 연결만 conntrack에 넣은 뒤 서버와 별도로 핸드셰이크를 맺는다.

```
table inet synproxy {
  chain prerouting {
    type filter hook prerouting priority raw; policy accept;
    # 보호 대상 포트의 SYN은 conntrack에 넣지 않는다
    tcp dport { 80, 443 } tcp flags syn notrack
  }
  chain input {
    type filter hook input priority filter; policy accept;
    # 추적되지 않은 SYN과 그에 대한 ACK를 SYNPROXY가 처리
    tcp dport { 80, 443 } ct state invalid,untracked \
        synproxy mss 1460 wscale 7 timestamp sack-perm
    ct state invalid drop
  }
}
```

`mss`, `wscale` 값은 뒤쪽 서버가 실제로 협상하는 값과 맞춰야 한다. 다르면 연결은 맺어지지만 성능이 떨어지거나 일부 클라이언트에서 전송이 멈춘다.

=== XDP: 커널 네트워크 스택 이전의 폐기

초당 수천만 패킷이 몰리면 nftables조차 부담이 된다. 패킷이 소켓 버퍼(`sk_buff`)로 할당되고 netfilter 훅을 지나는 비용 자체가 크기 때문이다. *XDP(eXpress Data Path)* 는 NIC 드라이버가 패킷을 받은 직후, 메모리 할당 전에 eBPF 프로그램을 실행해 `XDP_DROP`, `XDP_PASS`, `XDP_TX`(되돌려 보내기)를 결정하게 한다. 지원 NIC에서는 코어당 수천만 pps를 폐기할 수 있어, Cloudflare와 Meta 등이 대형 L3/L4 공격 완화의 첫 단으로 써 왔다. 개념만 보면 다음과 같다.

```c
// XDP 개념 예시: 고정 출발지 포트의 반사 트래픽 폐기(검증·바운드 체크 단순화)
SEC("xdp")
int drop_reflection(struct xdp_md *ctx) {
    void *data = (void *)(long)ctx->data, *end = (void *)(long)ctx->data_end;
    struct ethhdr *eth = data;
    if ((void *)(eth + 1) > end || eth->h_proto != bpf_htons(ETH_P_IP)) return XDP_PASS;
    struct iphdr *ip = (void *)(eth + 1);
    if ((void *)(ip + 1) > end || ip->protocol != IPPROTO_UDP) return XDP_PASS;
    struct udphdr *udp = (void *)ip + ip->ihl * 4;
    if ((void *)(udp + 1) > end) return XDP_PASS;
    __u16 sport = bpf_ntohs(udp->source);
    if (sport == 11211 || sport == 123 || sport == 19) return XDP_DROP;
    return XDP_PASS;
}
```

실전 XDP 필터는 규칙을 eBPF 맵에 두고 사용자 공간 제어기가 탐지 결과에 따라 갱신하며, 출발지별 카운터로 레이트 제한도 수행한다. 다만 XDP는 *호스트의 NIC까지 도착한* 트래픽만 처리할 수 있으므로, 회선 포화형 공격에는 여전히 업스트림 방어가 필요하다.

=== nftables 레이트 제한

```
table inet ddos {
  chain prerouting {
    type filter hook prerouting priority raw; policy accept;
    # 단편화된 UDP는 거의 공격 — 서비스에 필요 없으면 폐기
    ip frag-off & 0x1fff != 0 meta l4proto udp counter drop
    # 출발지별 신규 TCP 연결 레이트
    tcp flags syn meter syn_per_src { ip saddr limit rate over 50/second burst 100 packets } \
        counter drop
    # DNS 서버: 출발지별 질의 레이트
    udp dport 53 meter dns_per_src { ip saddr limit rate over 100/second } counter drop
  }
}
```

`meter`(최근 nftables 문법으로는 동적 세트 `set ... { flags dynamic; }` 에 `limit` 을 붙이는 형태)는 출발지별 상태를 커널 메모리에 만든다. 위조 출발지가 무작위로 바뀌는 flood에서는 이 세트 자체가 커지므로 `size` 와 `timeout` 으로 상한을 둬야 한다. 출발지 위조가 가능한 공격에 출발지별 제한은 효과가 없고, 오히려 목적지·프로토콜 단위의 총량 제한이 더 낫다는 점도 기억하자.

```
table inet ddos2 {
  set syn_src {
    type ipv4_addr; size 65536; timeout 60s; flags dynamic;
  }
  chain input {
    type filter hook input priority filter; policy accept;
    tcp flags syn add @syn_src { ip saddr limit rate over 20/second burst 40 packets } \
        counter drop
    # ICMP는 전면 차단하지 말고 총량만 제한(PMTUD 유지)
    meta l4proto icmp limit rate over 200/second counter drop
  }
}
```

=== 애플리케이션 레이트 리미터

L7 공격에는 애플리케이션이 이해하는 단위(사용자, API 키, 엔드포인트)로 제한해야 한다. 가장 널리 쓰는 알고리즘은 *토큰 버킷* 이다. 버킷에 초당 r개 토큰이 채워지고 최대 b개까지 쌓이며, 요청마다 토큰을 소비한다. 평균 속도는 r로 제한하면서 순간 버스트는 b까지 허용한다. 다음은 출발지 IP별 토큰 버킷을 std만으로 구현한 예다. 추적 테이블 자체가 공격으로 고갈되지 않도록 *엔트리 상한과 유휴 엔트리 정리* 를 포함한 점에 주목하자.

#raw(read("/code/crates/ch55-ratelimit/src/lib.rs"), lang: "rust", block: true)

```sh
$ cd code && cargo test -p ch55-ratelimit
test tests::burst_then_refill ... ok
test tests::tokens_capped_at_burst ... ok
test tests::per_ip_isolation ... ok
test tests::table_full_and_eviction ... ok
```

=== nginx `limit_req` 와 `limit_conn`

웹 서버 계층에서는 nginx의 누출 버킷(leaky bucket) 기반 `limit_req` 가 가장 흔한 도구다.

```nginx
http {
    # 클라이언트 IP별 10 r/s, 상태 저장 공간 10 MB(약 16만 개 키)
    limit_req_zone  $binary_remote_addr zone=perip:10m rate=10r/s;
    # 비용이 큰 엔드포인트는 별도 영역에 더 엄격하게
    limit_req_zone  $binary_remote_addr zone=login:10m rate=1r/s;
    limit_conn_zone $binary_remote_addr zone=connip:10m;
    limit_req_status 429;

    server {
        location / {
            limit_req  zone=perip burst=20 nodelay;
            limit_conn connip 20;
        }
        location = /api/login {
            limit_req zone=login burst=5;
        }
    }
}
```

`burst` 는 순간적으로 대기열에 허용하는 초과 요청 수이고, `nodelay` 는 버스트 안의 요청을 지연 없이 바로 처리한다. CDN 뒤에 있다면 `$binary_remote_addr` 가 CDN 엣지 주소가 되므로, `real_ip_header` 와 `set_real_ip_from` 으로 *신뢰하는 CDN 대역에서 온 경우에만* 원 클라이언트 IP를 복원해야 한다. 아무 클라이언트의 `X-Forwarded-For` 를 믿으면 공격자가 헤더를 바꿔 가며 제한을 우회한다.

=== HAProxy stick-table

HAProxy의 stick-table은 키(IP 등)별로 요청률, 오류율, 동시 연결 수를 추적해 조건부로 차단·지연·챌린지할 수 있다.

```
frontend fe_web
    bind :443 ssl crt /etc/haproxy/site.pem alpn h2,http/1.1
    # IP별 10초 창의 요청률, 오류율, 동시 연결
    stick-table type ipv6 size 1m expire 10m store http_req_rate(10s),http_err_rate(10s),conn_cur
    http-request track-sc0 src
    # 10초에 200건 초과 → 429
    http-request deny deny_status 429 if { sc_http_req_rate(0) gt 200 }
    # 404 등 오류 남발(스캐닝·캐시 우회형 flood) → 차단
    http-request deny if { sc_http_err_rate(0) gt 50 }
    tcp-request connection reject if { sc_conn_cur(0) gt 100 }
    default_backend be_app
```

IPv4 주소도 IPv6 매핑 형식으로 저장되도록 `type ipv6` 를 쓴 예다. 여러 HAProxy 인스턴스는 `peers` 섹션으로 테이블을 동기화할 수 있다. L7 flood에서 흔한 *캐시 우회* 기법(`/?q=무작위값` 처럼 쿼리 문자열을 바꿔 CDN 캐시를 회피)에는 요청률보다 오류율·캐시 미스율 같은 지표가 더 잘 맞는다.

#table(
  columns: (auto, 1fr, 1fr),
  [도구], [알고리즘·단위], [적합한 위치],
  [nftables meter/set], [토큰 버킷, 패킷 단위], [호스트·경계, L3/L4],
  [XDP/eBPF], [사용자 정의, 패킷 단위], [고성능 L3/L4, 드라이버 단계],
  [nginx `limit_req`], [누출 버킷, 요청 단위], [웹 서버·리버스 프록시],
  [HAProxy stick-table], [슬라이딩 창 카운터, 요청·연결·오류], [L7 로드밸런서],
  [CDN/WAF 레이트 리밋], [사업자별, 전역 분산], [엣지, 대규모 L7],
  [애플리케이션 리미터], [사용자·API 키·비즈니스 단위], [앱 내부, 비용 큰 기능],
)

실서비스에서는 여러 인스턴스가 상태를 공유해야 하므로 Redis 같은 공유 저장소나 엣지(CDN) 레이트 리밋을 쓴다. 또한 IPv6에서는 공격자가 /64 안의 주소를 무한히 바꿀 수 있으므로 *출발지를 /64 또는 /56 단위로 집계* 해야 한다.

== 애니캐스트와 아키텍처 패턴

=== 애니캐스트가 DDoS를 흡수하는 원리

애니캐스트는 같은 IP 프리픽스를 여러 지역의 PoP에서 동시에 BGP로 광고한다. 각 출발지의 트래픽은 BGP 경로 선택에 따라 *가장 가까운* PoP로 간다. 봇넷이 전 세계에 흩어져 있으면 공격 트래픽도 수백 개 PoP로 나뉘므로, 30 Tbps 공격이라도 PoP 하나가 받는 양은 그 일부다. 단일 데이터센터(유니캐스트)라면 모든 공격이 한 지점의 회선으로 수렴한다. 애니캐스트의 약점은 봇넷이 한 지역에 몰려 있을 때다. 감염 장비가 특정 국가에 집중되면 그 지역 PoP만 과부하되므로, 대형 사업자는 지역별 용량을 공격 분포에 맞춰 늘리고 과부하 PoP의 광고를 조정한다.

=== 패턴별 선택

#table(
  columns: (auto, 1fr, 1fr),
  [패턴], [구성], [적합한 조직],
  [CDN 전면 배치], [모든 웹 트래픽이 always-on CDN·WAF 경유, 오리진은 CDN 대역만 허용], [웹·API 중심 서비스, 스타트업],
  [BGP 기반 on-demand 스크러빙], [평시 직접 라우팅, 공격 시 스크러버가 /24 광고 후 GRE 반환], [자체 AS·프리픽스를 가진 기업, 비 HTTP 서비스],
  [DNS 기반 전환], [공격 시 DNS 레코드를 스크러버 IP로 변경], [AS 없는 조직(TTL·캐시로 전환이 느림)],
  [ISP 클린 파이프 + 온프렘], [회선 사업자가 앞단 정화, 내부 장비가 L7], [국내 공공·금융],
  [클라우드 네이티브], [클라우드 사업자의 기본 L3/L4 보호 + 관리형 WAF + 오토스케일], [클라우드 워크로드],
)

클라우드 네이티브 구성에서 흔한 함정은 *오토스케일이 DDoS 비용 증폭기* 가 된다는 점이다. L7 flood에 맞춰 인스턴스와 서버리스 호출이 늘어나면 서비스는 살아 있어도 청구서가 공격의 결과가 된다(EDoS, Economic Denial of Sustainability). 스케일 상한, 비용 경보, 엣지 레이트 리밋을 함께 설계해야 한다.

=== 상태를 덜 갖는 설계

방어 장비보다 근본적인 대책은 *공격받아도 덜 무너지는 구조* 다.

- 정적·준정적 콘텐츠는 CDN 캐시로 서비스하고, 공격 시 "정적 비상 페이지 모드"로 전환할 수 있게 한다.
- 검색, 로그인, 장바구니처럼 비싼 작업은 별도 엔드포인트·별도 자원 풀로 분리해 한 기능의 포화가 전체로 번지지 않게 한다(벌크헤드).
- 권한 DNS는 애니캐스트 DNS 사업자를 하나 이상 함께 쓴다. 2016년 Dyn 사건에서 DNS 사업자를 하나만 쓴 서비스들이 함께 쓰러졌다.
- 관리 접속(VPN, 배스천)과 공개 서비스를 다른 회선·주소 대역에 둬, 공격 중에도 운영자가 들어갈 수 있게 한다.

== 한국의 DDoS 대응 체계

=== 7·7과 3·4 DDoS

2009년 7월 7일부터 사흘간 청와대, 국회, 주요 포털·은행 등 국내외 수십 개 사이트가 악성코드에 감염된 좀비 PC를 통한 DDoS 공격을 받았다(감염 PC는 당시 발표 기준 수만\~십수만 대 규모로 추정). 공격 대상 목록이 악성코드에 내장되어 차례로 갱신됐고, 마지막에는 감염 PC의 하드디스크를 파괴하는 기능까지 실행됐다. 2011년 3월 4일의 3·4 DDoS도 P2P 사이트 업데이트 파일을 통해 퍼진 악성코드로 정부·금융기관 수십 곳을 공격했고, 역시 디스크 파괴 기능을 포함했다. 두 사건은 국내 DDoS가 "봇넷 대 서버"의 문제일 뿐 아니라 *감염 PC의 대규모 파괴* 로 이어지는 복합 사이버 공격이었다는 점에서 이후 정책에 영향을 줬다.

이 사건들을 계기로 다음과 같은 체계가 정비됐다.

- *좀비 PC 대응*: 「정보통신망법」에 근거한 악성프로그램 확산 방지 체계, ISP를 통한 감염 PC 이용자 통보, C&C 차단(DNS 싱크홀).
- *DDoS 사이버 대피소*: KISA가 2010년부터 운영하는 무료 방어 서비스. 자체 방어가 어려운 영세·중소기업 웹사이트의 트래픽을 KISA 대피소로 우회시켜 정화한 뒤 전달한다. 대상·신청 요건과 용량은 정책에 따라 바뀌므로 KISA 보호나라(boho.or.kr)의 최신 안내를 확인한다.
- *금융권 통합 대응*: 금융보안원(2015년 금융보안연구원·금융결제원·코스콤의 보안 기능을 통합해 출범)이 금융권 DDoS 대응센터를 운영해 회원사 트래픽 우회·정화, 공동 관제, 훈련을 지원한다.
- *공공*: 국가정보원 국가사이버안보센터와 정부 통합 데이터센터의 회선·방어 체계.

=== 국내 조직의 실무 포인트

국내 서비스는 이용자가 대부분 국내에 있어 *해외 트래픽 비중이 낮다* 는 특성이 있다. 공격 시 국외 출발 트래픽에 챌린지를 걸거나 대역폭을 제한하는 지역 기반 완화가 효과적인 이유다. 반대로 국내 감염 기기·국내 클라우드를 출발지로 쓰는 공격에는 이 방법이 통하지 않으므로, 행위 기반 판별을 함께 준비해야 한다. 또한 전자금융업자는 「전자금융감독규정」에 따른 DDoS 대비 의무(대응 체계, 비상 계획, 훈련)를 지므로, 런북과 훈련 기록이 감독 대응의 증빙이 된다.

== 대응 런북

DDoS는 *사전 준비가 대응의 90%* 다. 공격이 시작된 뒤에 계약하고, 연락처를 찾고, 라우팅을 공부하면 이미 늦다.

#table(
  columns: (auto, 1fr),
  [단계], [활동],
  [준비], [평시 트래픽 기준선(bps/pps/rps), ISP·스크러빙 업체 연락처와 전환 절차, FlowSpec/RTBH 사전 협의, 오리진 IP 보호, 정기 모의 훈련],
  [탐지], [NetFlow/sFlow 기반 임계값·이상 탐지, 서비스 지표(오류율·지연)와 상관, 외부 모니터링],
  [분류], [유형(용량·프로토콜·L7), 벡터(포트·프로토콜·패킷 크기), 대상, 규모],
  [완화], [온프렘 필터 → ISP 필터·FlowSpec → 클라우드 전환 → 최후 수단 RTBH],
  [커뮤니케이션], [경영진·고객 공지, 규제기관 신고(금융사는 금융보안원 등), 협박 메일은 수사기관에 전달],
  [사후], [타임라인 정리, 탐지·전환 시간 측정, 규칙 정비, 다른 침해 연막 여부 확인],
)

#fig("/figures/p07/ch55-runbook.svg", [DDoS 대응 에스컬레이션: 가까운 곳의 되돌릴 수 있는 조치부터 확대한다])

=== 탐지: 무엇을 볼 것인가

```sh
# 호스트에서 SYN 큐 이상: SYN_RECV 상태 소켓 수와 쿠키 발동 여부
ss -n state syn-recv | wc -l
nstat -az TcpExtSyncookiesSent TcpExtListenOverflows TcpExtListenDrops

# 인터페이스 pps 급증 확인(1초 간격)
sar -n DEV 1 5

# conntrack 테이블 포화 여부
sysctl net.netfilter.nf_conntrack_count net.netfilter.nf_conntrack_max

# 상위 출발지·목적지 포트(샘플링 캡처, 방어 분석용)
tcpdump -ni eth0 -c 20000 -w /var/tmp/ddos-sample.pcap
tshark -r /var/tmp/ddos-sample.pcap -q -z conv,udp | head -30
```

망 단위에서는 라우터의 NetFlow/IPFIX·sFlow를 수집기(오픈소스로 FastNetMon, pmacct, 상용 DDoS 탐지 장비)에 보내 목적지 IP·프리픽스·프로토콜별 기준선 대비 이상을 본다. 탐지 기준은 *절대 임계값* (예: 단일 목적지 2 Gbps 초과)과 *상대 변화* (평시 대비 10배)를 함께 쓰고, 카펫 폭격을 위해 프리픽스 합계 임계값을 둔다. 탐지 장비가 공격 시 업스트림에 FlowSpec·RTBH를 자동으로 광고하게 연동할 수 있지만, 자동 완화는 범위와 만료 시간을 엄격히 제한하고 운영자에게 즉시 알려야 한다.

=== 시나리오별 처리

#table(
  columns: (auto, 1fr, 1fr),
  [시나리오], [탐지 신호], [1차 대응 → 확대],
  [NTP·memcached 반사], [출발지 포트 123/11211 고정, 큰 UDP 패킷, 회선 포화], [엣지 ACL → 업스트림 FlowSpec(출발지 포트·길이) → 스크러빙],
  [SYN flood], [SYN_RECV 급증, `SyncookiesSent` 증가, pps 급증], [SYN cookie·SYNPROXY → XDP 폐기 → 스크러빙],
  [UDP 카펫 폭격], [프리픽스 전체 bps 상승, 개별 IP는 임계 미만], [즉시 프리픽스 단위 스크러빙 전환(RTBH 불가)],
  [HTTP flood(봇넷)], [rps·오류율 상승, 특정 URL 편중, UA·TLS 지문 편중], [CDN 레이트 리밋·챌린지 → 비싼 엔드포인트 차단 → 정적 비상 모드],
  [HTTP/2 리셋 계열], [연결당 리셋·스트림 비율 비정상, 백엔드 부하 대비 응답 적음], [리셋 비율 기반 연결 종료, 패치 확인, HTTP/2 일시 비활성화 검토],
  [RDoS 협박], [소규모 시연 공격 + 협박 메일], [지불하지 않음, 방어 강화, 수사기관·KISA 신고],
)

#practice("핵티비스트 DDoS에 대한 공공기관 대응")[
  국제 분쟁 시기 친러 성향 핵티비스트 그룹이 국내 공공·금융 사이트를 공격 대상으로 공개 지목한 사례들이 있었다. 이런 공격은 대개 대규모 용량형이라기보다 *L7 HTTP flood와 다중 벡터* 이며, 텔레그램 등으로 예고되는 경우가 많다. 대응에 성공한 기관들의 공통점은 ① 예고 정보를 위협 인텔로 받아 사전에 클라우드 방어를 always-on으로 전환 ② 검색·로그인처럼 비용이 큰 엔드포인트에 별도 레이트 리밋과 챌린지 적용 ③ 정적 콘텐츠는 CDN 캐시로 오리진 부하 제거 ④ 해외 트래픽 비중이 낮은 서비스는 공격 기간 중 지역 기반 챌린지를 적용한 것이다.
]

#security("DDoS 테스트는 합법적으로")[
  자체 방어 능력 검증을 위한 DDoS 모의 훈련은 반드시 ① 회선 제공 ISP와 클라우드·CDN 사업자에 사전 통보 및 승인 ② 전문 업체의 통제된 트래픽 발생원 사용 ③ 범위·시간·중단 조건을 명시한 계획서로 수행한다. 이른바 스트레서 서비스를 구매해 자기 사이트를 공격하는 것은 해당 서비스가 범죄 인프라일 뿐 아니라, 경로상의 제3자에게 피해를 주어 법적 책임이 생길 수 있다.
]

#note("측정 단위를 혼동하지 말자")[
  "100G 공격"이라는 보고만으로는 대응을 결정할 수 없다. 100 Gbps의 대형 UDP 패킷과 100 Mpps의 64바이트 SYN은 전혀 다른 장비를 쓰러뜨린다. 탐지 체계는 bps, pps, rps, 그리고 신규 연결/초를 모두 기준선으로 관리해야 한다.
]

== 요약

- DDoS는 용량형(bps), 프로토콜형(pps), 애플리케이션형(rps)으로 나뉘며, 방어 위치가 각각 다르다.
- 반사·증폭은 출발지 위조와 개방 UDP 서비스 때문에 가능하며, BCP38/uRPF와 반사기 제거가 근본 대책이다.
- 봇넷은 IoT에서 고성능 라우터·클라우드로 진화했고 2025년 수십 Tbps급 공격이 등장했다.
- HTTP/2 Rapid Reset과 MadeYouReset은 프로토콜 설계 결함이 L7 DDoS가 될 수 있음을 보여줬다.
- RTBH는 희생을 통한 보호, FlowSpec은 정밀하지만 위험한 도구다.
- 스크러빙은 애니캐스트로 흡수하고 GRE로 반환하며, 오리진 IP 보호가 성패를 가른다.
- 토큰 버킷 레이트 리미터는 추적 테이블 자체의 고갈까지 고려해 설계해야 한다.
- 카펫 폭격은 호스트 단위 임계값과 RTBH를 무력화하므로 프리픽스 단위 탐지와 스크러빙 전환 설계가 필요하다.
- 2025–2026년 Aisuru 계열 봇넷은 30 Tbps 안팎의 공격을 짧고 자동화된 형태로 반복했다.
- SYN cookie는 SYN 큐만 지키며, conntrack은 SYNPROXY, 패킷 처리량은 XDP나 업스트림으로 지킨다.
- nginx `limit_req`, HAProxy stick-table, CDN 리밋은 단위와 위치가 다르므로 계층별로 조합한다.
- 한국은 7·7, 3·4 DDoS 이후 KISA 사이버 대피소, 금융보안원 대응센터, 좀비 PC 대응 체계를 갖췄다.
- 대응 런북과 사전 훈련이 실제 대응 속도를 결정한다.

#exercises(
  [10 Gbps 회선에서 64바이트 SYN flood의 최대 pps를 계산하고(이더넷 프레이밍 오버헤드 포함), 방화벽 사양과 비교하라.],
  [strict uRPF를 멀티홈 고객 인터페이스에 적용하면 어떤 문제가 생기는가? loose 모드와 비교하라.],
  [FlowSpec 규칙 하나가 업스트림 전체에 잘못 적용되는 사고를 막기 위한 검증 절차를 설계하라.],
  [`PerIpLimiter` 를 IPv6 /64 단위로 집계하도록 수정하는 방법을 제시하라.],
  [클라우드 스크러빙을 도입한 웹 서비스의 오리진 IP가 노출될 수 있는 경로 다섯 가지를 들어라.],
  [고전적 SYN cookie가 잃어버리는 TCP 옵션은 무엇이며, 리눅스는 이를 어떻게 보완하는가? 타임스탬프를 끈 클라이언트에서는 어떤 영향이 있는가?],
  [/22 프리픽스를 가진 조직이 카펫 폭격을 받았다. 호스트 단위 임계값 탐지가 실패하는 이유와, 대신 설정할 탐지 규칙 및 스크러빙 전환 절차를 설계하라.],
  [MadeYouReset이 Rapid Reset 대응 패치를 우회할 수 있었던 이유를 리셋 주체 관점에서 설명하고, 연결별 "비정상 이벤트 예산" 설계를 제안하라.],
  [CDN 뒤의 nginx에서 `limit_req` 를 설정할 때 원 클라이언트 IP를 안전하게 복원하는 방법과, 잘못 설정했을 때의 우회 방법을 설명하라.],
  [오토스케일링 클라우드 서비스가 L7 flood를 받을 때 생기는 EDoS 위험을 줄이기 위한 설정 세 가지를 제시하라.],
)
