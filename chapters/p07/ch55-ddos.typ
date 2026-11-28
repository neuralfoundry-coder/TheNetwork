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

DDoS는 기술적으로 오래된 공격이지만 사라지지 않는다. 오히려 규모는 매년 기록을 경신한다. Cloudflare의 공개 보고서에 따르면 2025년 한 해 동안 완화한 DDoS 공격 건수는 이전 해 전체를 상반기에 이미 넘어섰고, 같은 해 3분기에는 Aisuru로 불리는 IoT 봇넷이 일으킨 29.7 Tbps급 공격이 보고됐다. 한국은 2009년 7·7 DDoS, 2011년 3·4 DDoS로 국가 차원의 대응 체계를 만든 나라이며, 이후에도 정치적 사건이나 국제 분쟁 시기마다 공공·금융 사이트에 대한 핵티비스트 DDoS가 반복되고 있다.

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

== 반사와 증폭

=== 원리

#fig("/figures/p07/ch55-amplification.svg", [반사·증폭 공격의 구조와 세 가지 차단 지점])

UDP는 연결 수립 없이 요청에 응답한다. 공격자는 출발지 IP를 피해자 주소로 위조한 작은 요청을 인터넷의 개방 서버(반사기)에 보내고, 반사기는 더 큰 응답을 피해자에게 보낸다. 요청 대비 응답의 크기 비율이 *증폭 계수(BAF, Bandwidth Amplification Factor)* 다. 2018년 memcached 반사 공격은 증폭 계수가 수만 배에 달해, 당시 GitHub에 1.35 Tbps 공격이 가해졌다.

이 공격이 가능한 근본 원인은 두 가지다.

+ *출발지 위조가 가능한 네트워크* 가 여전히 존재한다.
+ *인터넷에 노출된 UDP 서비스* 가 인증 없이 큰 응답을 돌려준다.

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

== 프로토콜 설계 결함형 L7 공격

=== HTTP/2 Rapid Reset

2023년 10월 Google, Cloudflare, AWS는 HTTP/2 프로토콜 자체의 특성을 악용한 *Rapid Reset* 공격(CVE-2023-44487)을 공동 공개했다. HTTP/2는 하나의 연결에서 여러 스트림을 다중화하고, 클라이언트는 언제든 RST_STREAM으로 스트림을 취소할 수 있다. 서버의 동시 스트림 제한(SETTINGS_MAX_CONCURRENT_STREAMS)은 "열려 있는" 스트림만 세기 때문에, 요청을 보내자마자 취소하면 제한에 걸리지 않으면서 서버는 매번 요청 처리를 시작한다. Google은 초당 3억 9,800만 요청 규모의 공격을 관측했다고 밝혔다.

=== MadeYouReset

2025년 8월에는 유사한 계열의 *MadeYouReset*(CVE-2025-8671)이 공개됐다. 이번에는 클라이언트가 직접 RST_STREAM을 보내는 대신, 프로토콜 위반을 유도하는 프레임을 보내 *서버가 스스로 스트림을 리셋* 하게 만든다. Rapid Reset 대응으로 추가된 "클라이언트 리셋 횟수 제한"을 우회하는 방식이다. 여러 HTTP/2 구현이 패치를 배포했다.

이 두 사례의 교훈은 *레이트 리밋의 대상이 '연결'이나 '요청'만으로는 부족하다* 는 것이다. 서버가 실제로 소비한 작업량(시작했다가 취소된 스트림 포함)을 기준으로 제한하고, 비정상 비율의 연결을 끊는 방어가 필요하다.

#table(
  columns: (auto, 1fr),
  [대상], [권장 대응],
  [nginx], [최신 버전 유지, `http2_max_concurrent_streams`, `keepalive_requests` 조정],
  [Envoy/HAProxy], [스트림 리셋 비율 기반 연결 종료 옵션 사용, 최신 패치],
  [CDN/WAF], [HTTP/2 이상 프레임 비율 감시, 연결 단위 작업량 제한],
  [공통], [오리진은 CDN·스크러버 IP만 허용해 직접 공격 차단],
)

== 망 사업자 수준의 방어: RTBH와 FlowSpec

=== RTBH

*RTBH(Remotely Triggered Black Hole)* 는 공격 대상 IP로 가는 모든 트래픽을 업스트림에서 버리는 방법이다. 고객이 특정 BGP 커뮤니티(RFC 7999의 `BLACKHOLE`, 65535:666)를 붙여 /32 경로를 광고하면, ISP는 그 목적지를 null로 라우팅한다.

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

실서비스에서는 여러 인스턴스가 상태를 공유해야 하므로 Redis 같은 공유 저장소나 엣지(CDN) 레이트 리밋을 쓴다. 또한 IPv6에서는 공격자가 /64 안의 주소를 무한히 바꿀 수 있으므로 *출발지를 /64 또는 /56 단위로 집계* 해야 한다.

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
- 대응 런북과 사전 훈련이 실제 대응 속도를 결정한다.

#exercises(
  [10 Gbps 회선에서 64바이트 SYN flood의 최대 pps를 계산하고(이더넷 프레이밍 오버헤드 포함), 방화벽 사양과 비교하라.],
  [strict uRPF를 멀티홈 고객 인터페이스에 적용하면 어떤 문제가 생기는가? loose 모드와 비교하라.],
  [FlowSpec 규칙 하나가 업스트림 전체에 잘못 적용되는 사고를 막기 위한 검증 절차를 설계하라.],
  [`PerIpLimiter` 를 IPv6 /64 단위로 집계하도록 수정하는 방법을 제시하라.],
  [클라우드 스크러빙을 도입한 웹 서비스의 오리진 IP가 노출될 수 있는 경로 다섯 가지를 들어라.],
)
