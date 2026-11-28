#import "/style/theme.typ": *

= 방화벽·IPS·WAF

#intro[
  - 패킷 필터에서 상태 기반 방화벽, NGFW까지의 진화와 각 세대의 한계
  - Linux conntrack과 nftables로 구현하는 실전 경계 정책
  - 존(zone) 설계, 정책 위생(hygiene), 고가용성과 세션 동기화
  - Suricata IPS의 구조, 규칙 문법, 인라인 배치와 eve.json 로그
  - WAF와 OWASP CRS v4, 이상 점수 모델과 튜닝, WAAP로의 확장
  - TLS 복호화 검사의 득실
]

== 방화벽의 세대

방화벽은 1980년대 말 라우터의 ACL(Access Control List)에서 출발했다. 이후 기능이 누적되며 다음 세대로 진화했다.

#table(
  columns: (auto, 1fr, 1fr),
  [세대], [판단 근거], [한계],
  [패킷 필터(stateless)], [개별 패킷의 5-tuple과 플래그], [응답 트래픽을 위해 넓은 역방향 허용 필요, 단편화 회피],
  [상태 기반(stateful)], [연결 상태 테이블(세션)], [포트 = 애플리케이션이라는 가정, 443 위의 모든 것 통과],
  [애플리케이션 게이트웨이(프록시)], [L7 프로토콜 종단 후 재생성], [성능, 프로토콜별 개발 필요],
  [UTM], [방화벽+AV+IPS+URL 필터 통합], [기능을 모두 켜면 처리량 급락],
  [NGFW], [App-ID, User-ID, 콘텐츠 검사, 위협 인텔], [암호화 트래픽 가시성, 장비 자체가 공격 표면],
  [클라우드 방화벽·FWaaS], [분산 시행점, API 기반 정책], [정책 일관성, 비용 구조(57장)],
)

중요한 것은 이전 세대가 사라지지 않았다는 점이다. 데이터센터 코어 라우터의 ACL, 하이퍼바이저의 분산 방화벽, 경계 NGFW, 클라우드 보안 그룹이 하나의 패킷 경로 위에 겹쳐 있다. 설계자는 각 층이 무엇을 책임지는지 명확히 해야 한다. "어딘가에서 막겠지"라는 가정이 겹치면 실제로는 아무 데서도 막지 않는 틈이 생긴다.

== 상태 추적의 원리

=== conntrack

상태 기반 방화벽의 핵심은 연결 추적(connection tracking)이다. Linux의 netfilter는 `nf_conntrack` 모듈이 모든 흐름을 테이블에 기록한다. 각 엔트리는 원방향(original)과 응답방향(reply) 튜플, 상태, 타임아웃을 가진다.

#table(
  columns: (auto, 1fr),
  [상태], [의미],
  [NEW], [테이블에 없는 흐름의 첫 패킷(TCP라면 보통 SYN)],
  [ESTABLISHED], [양방향 패킷이 관측된 흐름],
  [RELATED], [기존 흐름과 관련된 새 흐름(FTP 데이터 채널, ICMP 오류)],
  [INVALID], [상태 기계에 맞지 않는 패킷(예: 연결 없는 ACK)],
  [UNTRACKED], [`notrack` 으로 추적 제외된 패킷],
)

TCP의 경우 conntrack은 시퀀스 번호 윈도우까지 검사해 범위를 벗어난 세그먼트를 INVALID로 표시한다. 이것이 단순 ACL로는 막기 어려운 RST 주입이나 ACK 스캔을 걸러내는 근거다. UDP는 상태가 없는 프로토콜이지만, conntrack은 "요청 후 일정 시간 내 응답"을 유사 연결로 취급한다.

=== 테이블 크기와 DoS

상태 테이블은 유한한 자원이다. 대량의 SYN이나 위조 UDP가 들어오면 테이블이 가득 차고, 이후 정상 연결도 거부된다(`nf_conntrack: table full, dropping packet`). 대응 방법은 다음과 같다.

- `nf_conntrack_max` 와 해시 크기를 메모리에 맞게 상향
- SYN 단계에서는 상태를 만들지 않는 SYN proxy(`synproxy`) 사용
- 공개 DNS 서버처럼 상태 추적이 무의미한 트래픽은 `notrack` 처리
- TCP 타임아웃 단축(`established` 기본 5일은 대부분 환경에서 과도함)

== nftables로 구현하는 경계 정책

nftables는 2014년 Linux 3.13에 도입되어 iptables를 대체했다. 단일 문법으로 IPv4/IPv6(inet 패밀리), 브리지, ARP를 다루고, 집합(set)과 맵(map), 원자적 규칙 교체를 지원한다. 다음은 DMZ 웹 서버를 보호하는 호스트 방화벽 예시다.

```
#!/usr/sbin/nft -f
flush ruleset

table inet filter {
  set mgmt_v4 { type ipv4_addr; flags interval; elements = { 10.255.0.0/24 } }
  set blocklist_v4 { type ipv4_addr; flags timeout; timeout 1h; }

  chain input {
    type filter hook input priority 0; policy drop;

    ct state invalid drop
    ct state { established, related } accept
    iif "lo" accept

    ip saddr @blocklist_v4 counter drop

    # ICMP는 PMTUD를 위해 필요한 타입만 허용
    ip protocol icmp icmp type { echo-request, destination-unreachable, time-exceeded } \
       limit rate 20/second accept
    ip6 nexthdr icmpv6 icmpv6 type { echo-request, destination-unreachable, packet-too-big,
       time-exceeded, nd-neighbor-solicit, nd-neighbor-advert, nd-router-advert } accept

    # SSH는 관리망에서만, 새 연결 레이트 제한
    tcp dport 22 ip saddr @mgmt_v4 ct state new limit rate 10/minute accept

    # 웹 서비스: 출발지별 동시 연결 상한
    tcp dport { 80, 443 } ct state new meter web_conn { ip saddr ct count over 200 } \
       add @blocklist_v4 { ip saddr } drop
    tcp dport { 80, 443 } accept
    udp dport 443 accept     # HTTP/3(QUIC)

    log prefix "nft-drop " level info limit rate 5/second
  }

  chain forward { type filter hook forward priority 0; policy drop; }

  chain output {
    type filter hook output priority 0; policy drop;
    ct state { established, related } accept
    oif "lo" accept
    udp dport 53 ip daddr { 10.0.0.53, 10.0.1.53 } accept
    tcp dport 443 ip daddr 10.10.20.0/24 accept   # 내부 API만 허용
    log prefix "nft-egress-drop " limit rate 5/second
  }
}
```

이 정책에서 주목할 점은 *출력(egress) 체인도 기본 거부* 라는 것이다. 웹 서버가 침해되면 공격자는 외부로 C2 채널을 열거나 추가 도구를 내려받으려 한다. 서버가 외부로 나갈 이유가 없다면 egress 기본 거부만으로도 Kill Chain의 C2 단계를 끊을 수 있다. 많은 조직이 인바운드만 정교하게 관리하고 아웃바운드는 전부 허용하는데, 이는 위협 모델 관점에서 가장 비용 효율이 나쁜 선택이다.

규칙 적용은 `nft -c -f rules.nft` 로 문법을 먼저 검사한 뒤 `nft -f` 로 원자적으로 교체한다. 원격 장비라면 적용 후 일정 시간 내 확인하지 않으면 이전 규칙으로 롤백하는 안전장치를 두자(예: `systemd-run --on-active=120 nft -f previous.nft`).

== 존 설계와 NGFW

=== 존과 정책 매트릭스

NGFW는 인터페이스를 *존* 으로 묶고, 존 쌍(from → to)마다 정책을 정의한다. 존 설계는 위협 모델의 신뢰 경계를 물리적으로 구현한 것이다.

#fig("/figures/p07/ch52-zones.svg", [계층형 경계 보안과 존 구성 예])

정책 매트릭스는 표로 관리하면 검토가 쉬워진다.

#table(
  columns: (auto, auto, auto, auto, auto),
  [From \\ To], [DMZ], [서버], [사용자], [관리],
  [인터넷], [443/80만], [거부], [거부], [거부],
  [DMZ], [—], [지정 API만], [거부], [거부],
  [사용자], [443], [업무 앱(App-ID)], [—], [거부(점프 호스트 경유)],
  [서버], [거부], [존 내부 세분화], [거부], [로그 전송만],
  [관리], [SSH/HTTPS], [SSH/HTTPS], [제한적], [—],
)

=== App-ID와 User-ID

NGFW의 차별점은 포트가 아니라 *애플리케이션* 과 *사용자* 로 정책을 쓴다는 것이다. App-ID는 프로토콜 디코더, 시그니처, 휴리스틱으로 트래픽을 식별한다. 443번 포트 위의 트래픽이라도 "업무용 SaaS", "개인 클라우드 저장소", "원격 제어 도구", "터널링 도구"를 구분할 수 있다. User-ID는 디렉터리 서비스, 인증 로그, 캡티브 포털로 IP를 사용자에 매핑한다.

다만 TLS 1.3과 ECH(Encrypted Client Hello)의 확산으로 SNI 기반 식별의 정확도는 떨어지고 있다. 복호화 없이는 인증서도 보이지 않는다(TLS 1.3에서 서버 인증서는 암호화된다). 이 때문에 NGFW 업체들은 JA4 같은 핸드셰이크 지문, 목적지 평판, 트래픽 패턴 분석을 결합하는 방향으로 이동하고 있다.

=== 정책 위생

수년간 운영된 방화벽에는 정책이 수천 개 쌓인다. 그중 상당수는 아무도 목적을 모른다. 정책 위생 활동은 다음과 같다.

- *섀도 규칙*: 위쪽 규칙에 완전히 가려져 절대 매칭되지 않는 규칙 제거
- *미사용 규칙*: 히트 카운트가 90일 이상 0인 규칙 검토 후 비활성화
- *과도한 허용*: `any` 출발지·목적지·서비스 규칙 축소
- *만료일 부여*: 임시 허용 규칙에 반드시 만료일과 요청자 기록
- *변경 이력*: 모든 변경은 티켓 번호와 연결, 설정은 Git으로 버전 관리

=== 고가용성과 세션 동기화

방화벽 이중화에서 핵심은 *세션 테이블 동기화* 다. 액티브 장비가 실패해 스탠바이로 넘어갈 때 세션이 동기화되어 있지 않으면, 모든 기존 TCP 연결이 INVALID로 판정되어 끊긴다. Linux에서는 `conntrackd` 가 이 역할을 한다. 상용 NGFW는 전용 HA 링크로 세션·IPsec SA·User-ID 매핑을 동기화한다. 비대칭 라우팅(나가는 패킷과 들어오는 패킷이 다른 방화벽을 지나는 경우)은 상태 기반 방화벽의 대표적 장애 원인이므로, 액티브-액티브 구성에서는 반드시 흐름 고정(ECMP 해시 대칭, 세션 소유권 이전)을 설계해야 한다.

#security("방화벽 자체가 공격 표면이다")[
  2024–2025년 CISA KEV 카탈로그에는 주요 방화벽·VPN 업체의 관리 인터페이스·SSL VPN 취약점이 반복적으로 등재됐다. 방어 장비가 인터넷 경계에 있다는 사실 자체가 공격자에게는 최고의 초기 침투 지점이라는 뜻이다. ① 관리 인터페이스는 절대 인터넷에 노출하지 않는다 ② 장비 펌웨어는 KEV 등재 시 즉시 패치하는 별도 절차를 둔다 ③ 장비 로그를 외부 SIEM으로 보내 장비가 장악돼도 기록이 남게 한다 ④ 업체가 제공하는 무결성 검사 도구를 정기 실행한다.
]

== IPS: Suricata

=== 구조와 배치

IDS(Intrusion Detection System)는 트래픽 사본을 받아 탐지만 하고, IPS(Intrusion Prevention System)는 트래픽 경로에 인라인으로 들어가 차단까지 한다. 오픈소스 엔진의 대표는 OISF의 *Suricata* 다. 멀티스레드 구조, 프로토콜 자동 인식(포트와 무관하게 HTTP·TLS·DNS·SMB 등 식별), Lua 스크립트, JSON 로그(eve.json)를 특징으로 한다.

#table(
  columns: (auto, 1fr, 1fr),
  [모드], [구성], [고려사항],
  [IDS(passive)], [SPAN/TAP 미러], [장애 영향 없음, 차단 불가, 미러 드롭 감시 필요],
  [IPS(NFQUEUE)], [netfilter가 패킷을 사용자 공간으로 전달], [판정 지연, 큐 넘침 시 fail-open/closed 결정],
  [IPS(AF_PACKET inline)], [두 인터페이스를 브리지], [고성능, 브리지 장애 대비 바이패스 NIC],
  [IPS(DPDK/XDP)], [커널 우회 고속 경로], [수십 Gbps급, 운영 복잡도],
)

인라인 배치에서 가장 중요한 결정은 *fail-open과 fail-closed* 다. IPS가 과부하되거나 죽었을 때 트래픽을 통과시킬 것인가 막을 것인가. 대부분의 서비스망은 가용성을 위해 fail-open을, 고위험 격리망은 fail-closed를 택한다. 어느 쪽이든 "IPS가 우회 상태다"라는 사실이 즉시 경보로 올라와야 한다.

=== 규칙 문법

Suricata 규칙은 Snort와 호환되는 문법을 기반으로 한다. 형식은 `동작 프로토콜 출발지 포트 방향 목적지 포트 (옵션)` 이다. 다음은 방어 목적의 예시다.

```
# 1) 내부 서버가 외부 DNS로 비정상적으로 긴 질의를 보냄(터널 의심)
alert dns $HOME_NET any -> !$DNS_SERVERS 53 (msg:"TN 내부망 직접 외부 DNS 질의";
    flow:to_server; threshold:type both, track by_src, count 20, seconds 60;
    classtype:policy-violation; sid:9000001; rev:1;)

alert dns $HOME_NET any -> any any (msg:"TN 긴 DNS 레이블(터널링 의심)";
    dns.query; pcre:"/^[a-z0-9]{50,}\./i";
    classtype:bad-unknown; sid:9000002; rev:1;)

# 2) 서버 존에서 외부로 나가는 TLS, 승인되지 않은 SNI
alert tls $SERVER_NET any -> $EXTERNAL_NET 443 (msg:"TN 서버 존 미승인 외부 TLS";
    flow:established,to_server; tls.sni; content:!".corp.example.kr"; endswith;
    classtype:policy-violation; sid:9000003; rev:1;)

# 3) 관리 프로토콜이 사용자 존에서 서버 존으로 향함
drop tcp $USER_NET any -> $SERVER_NET [22,3389,5985,5986] (msg:"TN 사용자존 관리포트 접근";
    flow:to_server; flags:S; classtype:policy-violation; sid:9000004; rev:1;)

# 4) JA4 지문 기반(Suricata 7 이상, ja4 활성화 시)
alert tls any any -> any any (msg:"TN 알려진 원격제어 도구 TLS 지문";
    ja4.hash; content:"t13d1516h2_8daaf6152771_e5627efa2ab1";
    classtype:trojan-activity; sid:9000005; rev:1;)
```

위 규칙들은 공격 페이로드 시그니처가 아니라 *정책 위반* 을 탐지한다는 점에 주목하자. "서버는 외부로 TLS를 열지 않는다", "사용자 단말은 서버에 RDP를 직접 하지 않는다" 같은 우리 망의 불변 조건을 규칙으로 쓰면, 공격자가 어떤 도구를 쓰든 행위를 잡을 수 있다. Pyramid of Pain(51장)의 위쪽을 겨냥하는 방법이다. 공개 규칙셋으로는 ET Open(Proofpoint), 유료로는 ET Pro 등이 있으며, `suricata-update` 로 관리한다.

=== eve.json

Suricata의 모든 이벤트는 eve.json에 한 줄씩 JSON으로 기록된다. 경보(alert)뿐 아니라 flow, dns, tls, http, fileinfo, anomaly 이벤트가 같은 `flow_id` 로 연결되므로, NDR·SIEM(58장)의 1차 데이터로 쓰인다.

```json
{"timestamp":"2026-03-14T02:11:09.512+0900","flow_id":1834227719201,
 "event_type":"alert","src_ip":"10.30.4.17","src_port":51022,
 "dest_ip":"203.0.113.50","dest_port":443,"proto":"TCP",
 "alert":{"action":"allowed","signature_id":9000003,
          "signature":"TN 서버 존 미승인 외부 TLS","category":"Potential Corporate Privacy Violation"},
 "tls":{"sni":"cdn-update.example.net","version":"TLS 1.3",
        "ja4":"t13d1516h2_8daaf6152771_e5627efa2ab1"}}
```

=== 성능과 튜닝

IPS 성능은 규칙 수보다 규칙 품질에 좌우된다. `content` 없이 `pcre` 만 있는 규칙은 모든 패킷에 정규식을 돌린다. 빠른 패턴 매칭(fast_pattern)을 위해 고유한 고정 문자열을 먼저 두고, `flow`, `dsize` 같은 저렴한 조건으로 범위를 좁힌다. `suricata --engine-analysis` 와 `rule-perf.log` 로 비싼 규칙을 찾는다. 대용량 백업, 스토리지 복제처럼 검사 가치가 낮은 대역폭은 bypass(흐름 단위 우회)로 엔진 부하를 덜어낸다.

== WAF

=== 왜 별도의 WAF인가

IPS는 네트워크·프로토콜 수준을 넓게 보고, WAF(Web Application Firewall)는 HTTP 요청을 완전히 파싱해 애플리케이션 계층 공격(SQL 삽입, XSS, 경로 조작, SSRF, 역직렬화 등)을 좁고 깊게 본다. WAF는 TLS를 종단하는 리버스 프록시, 로드밸런서, CDN 엣지에 위치한다. 오픈소스 엔진으로는 *ModSecurity*(v3, libmodsecurity)와 Go로 다시 쓴 *Coraza* 가 있으며, 둘 다 OWASP *Core Rule Set(CRS)* 을 사용한다. ModSecurity는 2024년 Trustwave에서 OWASP로 이관됐다.

=== CRS v4와 이상 점수 모델

CRS는 개별 규칙이 즉시 차단하는 방식이 아니라 *이상 점수(anomaly scoring)* 를 누적하는 방식이다.

#fig("/figures/p07/ch52-crs.svg", [CRS 이상 점수 모델과 편집증 수준])

각 규칙은 심각도에 따라 점수를 더한다(critical 5, error 4, warning 3, notice 2). 요청 처리 끝에 규칙 949110이 누적 점수를 임계값과 비교해 차단 여부를 결정한다. 이 구조 덕분에 "애매한 신호 하나"로는 막지 않고 "여러 신호의 합"으로 판단해 오탐을 줄인다. 2024년 정식 출시된 CRS v4는 플러그인 구조를 도입해 WordPress, Drupal 등 애플리케이션별 예외를 플러그인으로 분리했고, 규칙 번호 체계와 편집증 수준(PL) 정의를 정비했다.

```
# crs-setup.conf 핵심 설정(발췌)
SecAction "id:900000,phase:1,pass,nolog,setvar:tx.blocking_paranoia_level=2"
SecAction "id:900001,phase:1,pass,nolog,setvar:tx.detection_paranoia_level=3"
SecAction "id:900110,phase:1,pass,nolog,\
    setvar:tx.inbound_anomaly_score_threshold=5,\
    setvar:tx.outbound_anomaly_score_threshold=4"
SecAction "id:900200,phase:1,pass,nolog,\
    setvar:'tx.allowed_methods=GET HEAD POST OPTIONS PUT DELETE'"

# 애플리케이션별 예외: 게시판 본문 필드의 XSS 규칙 일부 제외
SecRule REQUEST_FILENAME "@beginsWith /board/write" \
    "id:1000100,phase:1,pass,nolog,\
     ctl:ruleRemoveTargetById=941100;ARGS:content,\
     ctl:ruleRemoveTargetById=941160;ARGS:content"
```

`blocking_paranoia_level` 과 `detection_paranoia_level` 을 분리하는 기법에 주목하자. PL2 규칙으로 차단하되 PL3 규칙은 로그만 남겨, 다음 단계로 강화할 때의 오탐을 미리 측정할 수 있다.

=== 튜닝 절차

WAF 도입 실패의 대부분은 튜닝 없이 바로 차단 모드로 켜서 업무가 마비되고, 결국 탐지 전용으로 영원히 방치되는 경우다. 권장 절차는 다음과 같다.

+ 탐지 전용(`SecRuleEngine DetectionOnly`)으로 2–4주 운영해 정상 트래픽의 점수 분포를 수집
+ 오탐을 일으키는 규칙·파라미터를 식별해 *좁은 범위의* 예외를 작성(규칙 전체 비활성화 금지)
+ 임계값을 높게(예: 100) 두고 차단 모드 시작 — 명백한 공격만 차단
+ 주 단위로 임계값을 50 → 20 → 10 → 5로 낮추며 오탐 확인
+ 신규 배포 시 회귀 테스트에 WAF 통과 여부를 포함

=== WAAP와 API 보호

현대 웹 서비스의 트래픽 대부분은 브라우저 페이지가 아니라 API 호출이다. WAF는 *WAAP(Web Application and API Protection)* 로 확장되며 다음 기능을 포함하게 됐다.

- *API 스키마 검증*: OpenAPI 명세에 없는 엔드포인트·파라미터·타입을 거부(포지티브 보안 모델)
- *봇 관리*: 크리덴셜 스터핑, 스크래핑, 재고 선점 봇을 행위·지문·챌린지로 식별
- *레이트 리밋*: 사용자·토큰·엔드포인트별 호출 한도
- *BOLA 탐지*: 객체 ID를 순차 열거하는 패턴 — OWASP API Security Top 10(2023)의 1위 항목
- *DDoS L7 방어*: 55장에서 다룬다

#practice("인터넷뱅킹 WAF 도입")[
  국내 한 금융사는 인터넷뱅킹 WAF를 PL1, 임계값 5로 바로 차단 모드에 넣었다가, 전자서명 플러그인이 보내는 Base64 인코딩된 긴 파라미터가 SQL 삽입 규칙에 걸려 이체 기능이 30분간 중단되는 사고를 겪었다. 이후 ① 스테이징 환경에 운영 트래픽 사본을 재생해 2주간 점수 분포를 측정 ② 전자서명·보안 키패드 파라미터에 대해서만 필드 단위 예외 작성 ③ 이체·인증 경로는 포지티브 모델(허용 파라미터 목록)로 별도 보호 ④ 배포 파이프라인에 WAF 회귀 테스트를 추가했다. 이후 1년간 WAF로 인한 장애는 없었다.
]

== TLS 복호화 검사

암호화 트래픽 비율이 95%를 넘으면서, 복호화 없이 IPS·WAF·DLP가 볼 수 있는 것은 크게 줄었다. 해결책은 두 가지다.

- *인바운드 복호화*: 자사 서버의 인증서·개인키를 WAF·로드밸런서에 두고 TLS를 종단한다. 기술적으로 단순하며 사실상 표준이다.
- *아웃바운드 복호화(SSL inspection)*: 사용자 단말에 사내 CA를 신뢰시키고, 프록시가 목적지 인증서를 즉석에서 재발급해 중간자처럼 동작한다.

아웃바운드 복호화는 득실이 분명하다.

#table(
  columns: (1fr, 1fr),
  [얻는 것], [잃는 것·위험],
  [악성 파일·C2 페이로드 가시성], [인증서 고정(pinning) 앱 오동작],
  [DLP 정책 적용], [프록시가 TLS 검증을 잘못하면 오히려 보안 약화],
  [피싱 사이트 콘텐츠 분석], [개인정보·금융·의료 사이트 복호화의 법적 문제],
  [], [프록시 자체가 모든 평문을 보는 고가치 표적],
  [], [TLS 1.3·ECH·QUIC 확산에 따른 우회 증가],
)

실무 원칙은 *복호화 예외 목록* 을 명확히 두는 것이다. 금융·의료·정부 사이트, 인증서 고정 앱, 소프트웨어 업데이트 서버는 복호화하지 않는다. 또한 QUIC(UDP 443)을 차단해 TCP로 폴백시켜야 프록시가 검사할 수 있다는 점도 설계에 반영해야 한다.

#note("성능 수치를 읽는 법")[
  방화벽 데이터시트의 "방화벽 처리량 100 Gbps"는 대개 대형 UDP 패킷, 단일 규칙 조건의 값이다. 실제 설계에는 *위협 방지 처리량*(IPS+AV+App-ID 모두 활성, 혼합 트래픽)과 *TLS 복호화 처리량*, *초당 신규 세션 수* 를 봐야 한다. 복호화를 켜면 처리량이 1/3–1/5로 떨어지는 경우가 흔하다.
]

== 요약

- 방화벽은 패킷 필터 → 상태 기반 → NGFW → 클라우드로 진화했고, 실제 망에는 여러 세대가 겹쳐 있다.
- conntrack은 상태 기반 방화벽의 핵심이며, 테이블 고갈은 그 자체로 DoS 표면이다.
- nftables 정책은 인바운드뿐 아니라 egress도 기본 거부로 설계해야 C2 단계를 끊을 수 있다.
- 존 설계는 위협 모델의 신뢰 경계를 구현한 것이며, 정책 위생과 세션 동기화가 운영 품질을 결정한다.
- Suricata 규칙은 공격 시그니처뿐 아니라 "우리 망의 불변 조건" 위반을 탐지하는 데 강력하다.
- CRS의 이상 점수 모델은 단계적 튜닝을 전제로 하며, 탐지 전용 → 고임계값 차단 → 점진적 강화가 정석이다.
- TLS 복호화는 가시성과 프라이버시·안정성의 득실을 따져 예외 목록과 함께 설계한다.

#exercises(
  [위 nftables 예시에서 `ct state invalid drop` 을 제거하면 어떤 공격·이상 트래픽이 통과할 수 있는지 설명하라.],
  [액티브-액티브 방화벽에서 비대칭 라우팅이 발생했을 때의 증상과 세 가지 해결 방법을 제시하라.],
  ["DB 서버는 외부와 어떤 TLS 연결도 맺지 않는다"는 불변 조건을 Suricata 규칙으로 작성하라.],
  [CRS에서 PL2 차단·PL3 탐지 구성을 운영할 때, PL3로 올려도 되는지 판단하는 정량 기준을 제안하라.],
  [아웃바운드 TLS 복호화 예외 목록에 반드시 포함해야 할 범주 다섯 가지와 그 이유를 들어라.],
)
