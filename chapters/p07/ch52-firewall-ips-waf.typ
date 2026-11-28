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

=== conntrack 관찰과 튜닝

이론보다 중요한 것은 운영 중인 테이블을 직접 보는 습관이다. `conntrack-tools` 패키지의 `conntrack` 명령은 테이블의 현재 상태와 이벤트를 보여 준다.

```
# 현재 엔트리 수와 상한
sysctl net.netfilter.nf_conntrack_count net.netfilter.nf_conntrack_max

# 특정 서버로 향하는 TCP 흐름 목록
conntrack -L -p tcp --dst 10.10.20.15 | head

# 새로 생성·소멸되는 흐름을 실시간 관찰(이상 징후 확인용)
conntrack -E -e NEW,DESTROY

# CPU별 통계: insert_failed, drop, early_drop 이 증가하면 고갈 징후
conntrack -S
```

`conntrack -S` 의 `drop` 과 `early_drop` 카운터는 테이블이 가득 차 새 엔트리를 만들지 못했거나, 오래된 미확정 엔트리를 강제로 밀어냈다는 뜻이다. 평시 0이어야 할 값이 증가한다면 공격이든 설정 문제든 즉시 원인을 찾아야 한다. 대표적인 튜닝 값은 다음과 같다.

```
# /etc/sysctl.d/60-conntrack.conf (메모리 16GB 게이트웨이 예시)
net.netfilter.nf_conntrack_max = 2097152
net.netfilter.nf_conntrack_buckets = 524288        # 대개 max/4
net.netfilter.nf_conntrack_tcp_timeout_established = 3600
net.netfilter.nf_conntrack_tcp_timeout_syn_recv = 30
net.netfilter.nf_conntrack_tcp_timeout_time_wait = 30
net.netfilter.nf_conntrack_udp_timeout = 30
net.netfilter.nf_conntrack_udp_timeout_stream = 120
net.netfilter.nf_conntrack_tcp_loose = 0           # 중간부터 잡힌 흐름을 받아들이지 않음
```

`nf_conntrack_tcp_loose = 0` 은 보안상 의미가 크다. 기본값 1에서는 SYN 없이 중간부터 관찰된 TCP 흐름도 ESTABLISHED로 받아들이는데, 이는 HA 전환 직후 기존 세션을 살리는 데는 유리하지만 ACK 플러드가 테이블을 채우는 통로가 된다. 세션 동기화(`conntrackd`)를 갖춘 환경이라면 0으로 두는 편이 안전하다. 엔트리 하나는 대략 300바이트 남짓이므로 200만 엔트리는 수백 MB 수준이다. 메모리는 생각보다 싸고, 테이블 고갈 장애는 생각보다 비싸다.

=== SYN proxy의 동작

SYN 플러드 방어에서 `synproxy` 는 서버 대신 방화벽이 SYN 쿠키로 3-way 핸드셰이크를 먼저 완성하고, 클라이언트가 정상 ACK를 돌려준 경우에만 실제 서버와 연결을 연다. 따라서 위조 출발지 SYN은 상태 테이블에 아무 흔적도 남기지 않는다. nftables에서는 다음처럼 구성한다.

```
table inet syn_guard {
  chain raw_pre {
    type filter hook prerouting priority raw; policy accept;
    tcp dport { 80, 443 } tcp flags syn notrack      # SYN은 추적하지 않음
  }
  chain filter_in {
    type filter hook input priority filter; policy accept;
    tcp dport { 80, 443 } ct state { invalid, untracked } \
        synproxy mss 1460 wscale 7 timestamp sack-perm
    ct state invalid drop
  }
}
```

SYN proxy는 TCP 옵션(MSS, 윈도 스케일)을 서버와 같게 맞춰 줘야 성능 저하가 없다. 또한 이 방법은 *상태 소모형* 공격을 막을 뿐, 회선 대역폭 자체를 채우는 볼류메트릭 공격에는 무력하다. 그런 공격은 상류 스크러빙 센터나 CDN에서 막아야 한다(55장).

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

=== 집합·맵·verdict map으로 규칙 수 줄이기

iptables 시절의 방화벽이 느려진 가장 큰 이유는 규칙을 위에서부터 하나씩 순차 비교했기 때문이다. 규칙이 5,000개면 최악의 경우 패킷마다 5,000번 비교한다. nftables의 집합(set)은 해시나 인터벌 트리로 구현되므로 원소가 10만 개여도 조회 비용이 거의 일정하다. 정책을 "규칙 목록"이 아니라 "데이터 구조"로 표현하는 것이 nftables 설계의 핵심이다.

```
table inet gw {
  # 연결 형태(concatenation): 출발지 존 대역 . 목적지 . 포트를 한 원소로
  set allowed_flows {
    type ipv4_addr . ipv4_addr . inet_service
    flags interval
    elements = {
      10.20.0.0/16 . 10.10.20.15 . 443,     # 사용자 → 업무 API
      10.10.30.0/24 . 10.10.40.10 . 5432,   # 앱 서버 → DB
      10.255.0.0/24 . 10.10.0.0/16 . 22     # 관리망 → 서버 SSH
    }
  }

  # 위협 인텔 피드: 외부 스크립트가 주기적으로 원소 추가
  set ti_block {
    type ipv4_addr; flags interval, timeout; timeout 24h; auto-merge
  }

  # verdict map: 입력 인터페이스에 따라 존별 체인으로 분기
  map zone_dispatch {
    type ifname : verdict
    elements = { "eth1" : jump from_dmz, "eth2" : jump from_users,
                 "eth3" : jump from_servers }
  }

  chain forward {
    type filter hook forward priority filter; policy drop;
    ct state vmap { invalid : drop, established : accept, related : accept }
    ip saddr @ti_block counter drop
    ip daddr @ti_block counter log prefix "ti-egress " drop
    iifname vmap @zone_dispatch
  }

  chain from_users {
    ip saddr . ip daddr . tcp dport @allowed_flows accept
    counter log prefix "users-deny " limit rate 10/second drop
  }
  chain from_dmz    { ip saddr . ip daddr . tcp dport @allowed_flows accept; drop }
  chain from_servers { ip saddr . ip daddr . tcp dport @allowed_flows accept; drop }
}
```

이렇게 쓰면 정책 변경이 규칙 수정이 아니라 원소 추가·삭제가 된다. `nft add element inet gw ti_block { 198.51.100.7 timeout 6h }` 처럼 런타임에 원소만 갱신하면 규칙셋 전체를 다시 적재할 필요가 없다. 위협 인텔리전스 피드(51장)를 방화벽에 자동 연동할 때 이 방식이 특히 유용하다. 단, 피드 품질이 낮으면 CDN이나 클라우드 공유 IP를 차단해 정상 서비스를 끊는 사고가 생기므로, 피드 원소에는 반드시 만료 시간을 두고 허용 목록(자사 SaaS·CDN 대역)과의 충돌 검사를 자동화해야 한다.

=== flowtable: 확정된 흐름의 고속 경로

게이트웨이 장비에서 모든 패킷이 netfilter의 전체 훅을 지나는 것은 비효율적이다. 이미 허용 판정이 난 ESTABLISHED 흐름이라면 이후 패킷은 라우팅·NAT 결과만 적용하면 된다. nftables의 *flowtable* 은 이런 흐름을 ingress 훅에서 바로 전달하는 소프트웨어 fastpath이며, 지원 NIC에서는 하드웨어 오프로드(`flags offload`)도 가능하다.

```
table inet gw {
  flowtable ft {
    hook ingress priority filter
    devices = { eth0, eth1, eth2 }
    counter
  }
  chain forward {
    type filter hook forward priority filter; policy drop;
    ip protocol { tcp, udp } ct state established flow add @ft
    # ... 이하 일반 정책
  }
}
```

주의할 점은 flowtable로 빠진 흐름은 이후 forward 체인의 규칙, 로그, IPS 큐(NFQUEUE)를 *지나지 않는다* 는 것이다. 즉 성능을 얻는 대가로 가시성을 잃는다. 검사가 필요한 존 쌍(사용자 → 인터넷)은 flowtable 대상에서 빼고, 대용량 백업·복제처럼 신뢰 구간의 굵은 흐름만 오프로드하는 식으로 설계한다. 이는 Suricata의 bypass와 같은 발상이다.

=== 정책을 코드로 관리하기

방화벽 정책은 사람이 GUI에서 고치는 순간 드리프트가 생긴다. 리눅스 방화벽이라면 규칙 파일을 Git 저장소에 두고, 변경 요청은 풀 리퀘스트로 받는다. CI 단계에서 다음을 자동 검사한다.

- `nft -c -f` 문법 검사와, 네임스페이스 안에서 실제 적재 테스트
- "관리망 외 출발지에서 22번 허용 금지" 같은 불변 조건을 스크립트로 검증
- 정책 매트릭스 문서와 `allowed_flows` 원소의 차이 보고
- 배포 후 `nft list ruleset` 결과를 저장소의 기대값과 비교하는 드리프트 감시

상용 NGFW도 대부분 REST API와 Terraform·Ansible 프로바이더를 제공하므로 같은 원칙을 적용할 수 있다. 변경 이력이 곧 감사 증적이 되므로, 전자금융감독규정이나 ISMS-P 심사에서 요구하는 "정책 변경 승인·검토 기록"을 별도 서류 작업 없이 남길 수 있다는 부수 효과도 있다.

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

=== 경계 장비 취약점의 시대

2024–2025년은 "보안 장비가 가장 많이 뚫린 해"로 기억될 만하다. 대표 사례를 정리하면 다음과 같다(CVSS 점수와 세부는 각 업체 권고문 기준이며, 이후 갱신될 수 있다).

#table(
  columns: (auto, auto, 1fr, auto),
  [시기], [장비], [취약점], [특징],
  [2024.2], [Fortinet FortiOS SSL VPN], [CVE-2024-21762, 경계 밖 쓰기로 인증 없는 원격 코드 실행], [공개 직후 KEV 등재],
  [2024.4], [Palo Alto PAN-OS GlobalProtect], [CVE-2024-3400, 명령 삽입(CVSS 10.0)], [제로데이로 악용, 백도어 설치],
  [2024.4], [Cisco ASA/FTD], [CVE-2024-20353·20359 (ArcaneDoor 캠페인)], [국가 배후 행위자, 메모리 상주 임플란트],
  [2025.1], [Fortinet FortiOS·FortiProxy], [CVE-2024-55591, 관리 인터페이스 인증 우회], [노출된 관리 UI가 표적],
  [2025.2], [Palo Alto PAN-OS 관리 웹], [CVE-2025-0108, 인증 우회], [다른 취약점과 연쇄 악용],
  [2025.9], [Cisco ASA/FTD], [CVE-2025-20333(RCE)·20362(인증 없는 접근) 연쇄], [CISA 긴급 지시 ED 25-03],
)

공통 패턴은 분명하다. ① 인터넷에 노출된 SSL VPN 포털이나 관리 웹 인터페이스가 진입점이었다. ② 공격자는 장비를 장악한 뒤 로그를 지우거나, 재부팅·업그레이드 후에도 살아남는 지속성 장치를 심었다. ③ 장비에는 EDR을 설치할 수 없으므로 침해가 수개월간 발견되지 않았다. CISA의 ED 25-03은 연방 기관에 패치뿐 아니라 *포렌식 덤프 수집, 침해 평가, 지원 종료 장비의 즉시 분리* 까지 요구했다. "패치했으니 끝"이 아니라 "패치 전에 이미 들어왔을 수 있다"를 전제로 하라는 뜻이다.

이런 경험에서 나온 아키텍처 교훈은 원격 접속을 경계 장비의 SSL VPN에서 떼어 내는 것이다. ZTNA(53장)처럼 인바운드 포트를 열지 않는 아웃바운드 연결형 브로커를 쓰거나, 최소한 VPN 포털 앞에 별도 인증 프록시를 두어 인증 전 공격 표면을 줄인다. 한국에서도 KISA 보호나라가 같은 기간 위 제품군에 대한 보안 업데이트 권고를 반복 게시했으므로, 국내 운영자는 업체 PSIRT, CISA KEV, KISA 권고 세 채널을 모두 구독해 두는 것이 좋다.

#practice("경계 장비 긴급 패치 런북")[
  KEV 등재 수준의 경계 장비 취약점이 공개되면 다음 순서로 움직인다. ① *노출 확인*: 외부 스캔 결과(자사 ASM 또는 Shodan류 검색)로 해당 포털·관리 UI가 인터넷에서 보이는지 확인한다. ② *임시 완화*: 패치가 늦어지면 관리 UI 접근을 관리망 출발지로 제한하고, 업체가 제시한 위협 시그니처나 기능 비활성화를 적용한다. ③ *침해 평가 우선*: 업그레이드는 메모리와 일부 로그를 지우므로, 업체 무결성 검사 도구와 코어 덤프·설정 백업을 *먼저* 수집한다. ④ *패치와 자격 증명 교체*: 장비에 저장된 로컬 계정, LDAP 바인드 계정, VPN 사용자 세션 토큰을 모두 교체한다. ⑤ *사후 헌팅*: 외부 SIEM에 보관된 장비 로그에서 비정상 관리 로그인, 설정 변경, 장비 발신 외부 연결을 찾는다. 이 런북은 평시에 모의 훈련으로 소요 시간을 측정해 둬야 실제 상황에서 쓸모가 있다.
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

#fig("/figures/p07/ch52-ips-pipeline.svg", [Suricata 인라인 처리 파이프라인과 판정 지점])

Suricata 내부는 캡처 → 디코드 → 흐름·스트림 재조립 → 애플리케이션 계층 파서 → 탐지 엔진 → 판정·출력 순서의 파이프라인이다. 핵심은 *스트림 재조립* 단계다. TCP 세그먼트를 순서대로 재조립하지 않으면 공격자는 페이로드를 여러 세그먼트로 쪼개거나, 겹치는 세그먼트에 서로 다른 내용을 넣어 IPS와 종단 호스트가 서로 다른 데이터를 보게 만들 수 있다(삽입·회피 공격). Suricata는 목적지 운영체제별 재조립 정책(`host-os-policy`)을 두어 종단 호스트와 같은 방식으로 겹침을 해석한다. 인라인 모드에서는 `stream.inline: auto` 로 재조립 후 검사가 끝나기 전에는 데이터를 내보내지 않도록 해야 차단이 실제로 의미를 갖는다.

=== suricata.yaml 핵심 설정

다음은 두 인터페이스를 브리지하는 AF_PACKET 인라인 IPS의 핵심 설정이다.

```yaml
vars:
  address-groups:
    HOME_NET: "[10.0.0.0/8]"
    SERVER_NET: "[10.10.0.0/16]"
    USER_NET: "[10.20.0.0/16]"
    DNS_SERVERS: "[10.0.0.53,10.0.1.53]"
    EXTERNAL_NET: "!$HOME_NET"

af-packet:
  - interface: eth1
    threads: 8
    cluster-id: 98
    cluster-type: cluster_flow      # 같은 흐름은 같은 스레드로
    copy-mode: ips
    copy-iface: eth2
    defrag: yes
    use-mmap: yes
    ring-size: 200000
  - interface: eth2
    threads: 8
    cluster-id: 97
    cluster-type: cluster_flow
    copy-mode: ips
    copy-iface: eth1

stream:
  memcap: 4gb
  inline: auto
  reassembly:
    memcap: 8gb
    depth: 1mb                      # 흐름당 검사 깊이
  bypass: yes                       # depth 초과 흐름은 우회

exception-policy: auto              # IPS 모드에서 오류 시 기본 drop 계열

app-layer:
  protocols:
    tls:
      ja4-fingerprints: yes
    http:
      libhtp:
        default-config:
          request-body-limit: 1mb
          response-body-limit: 1mb

outputs:
  - eve-log:
      enabled: yes
      filename: eve.json
      community-id: yes             # Zeek·NDR과 흐름 상관
      types: [alert: {tagged-packets: yes}, flow, dns, tls, http, fileinfo, anomaly, drop]
```

몇 가지를 짚어 보자. `cluster_flow` 는 같은 흐름의 패킷이 같은 워커 스레드로 가도록 보장한다. 이를 어기면 재조립이 깨진다. `stream.reassembly.depth` 는 흐름당 몇 바이트까지 검사할지를 정한다. 대부분의 공격은 흐름 앞부분에 나타나므로 1MB 정도로 제한하고 그 뒤는 bypass로 넘기면 대용량 다운로드가 엔진을 독점하지 않는다. 반대로 이는 "흐름 뒤쪽에 숨긴 페이로드는 보지 않는다"는 의도된 맹점이므로 위협 모델에 기록해 둬야 한다. `exception-policy` 는 Suricata 7에서 도입된 설정으로, 메모리 상한 초과나 파서 오류 같은 예외 상황에서 흐름을 통과시킬지 막을지를 정한다. `community-id` 는 Zeek 등 다른 도구와 같은 흐름 식별자를 공유해 SIEM에서 상관 분석을 쉽게 한다.

=== 규칙셋 운영

수만 개의 공개 규칙을 그대로 인라인 차단에 쓰는 조직은 거의 없다. `suricata-update` 로 규칙셋을 받되, 어떤 규칙을 끄고(disable), 어떤 규칙을 차단으로 승격(drop)하고, 어떤 규칙을 수정(modify)할지 파일로 관리한다.

```
# /etc/suricata/disable.conf — 우리 환경에 무의미한 범주 끄기
group:emerging-games.rules
re:classtype:not-suspicious

# /etc/suricata/drop.conf — 오탐 검증이 끝난 고신뢰 규칙만 차단으로
group:emerging-exploit.rules
re:ET EXPLOIT .* CVE-202[45]-

# /etc/suricata/threshold.config — 특정 스캐너 출발지 경보 억제
suppress gen_id 1, sig_id 2010935, track by_src, ip 10.255.0.40
```

규칙을 차단으로 승격하는 기준은 정량적이어야 한다. 예를 들어 "탐지 모드에서 30일간 경보가 발생했고, 그중 오탐이 0건이며, 해당 서비스 담당자 확인을 받은 규칙"만 drop으로 올린다. 억제(suppress)는 반드시 출발지·목적지를 좁혀서 쓰고, 이유와 만료일을 주석으로 남긴다. 규칙 전체를 끄는 것은 최후의 수단이다.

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

#table(
  columns: (auto, 1fr, 1fr),
  [증상], [확인 지표], [대응],
  [패킷 드롭], [`capture.kernel_drops` 증가(stats.log)], [ring-size·스레드 증설, RSS 큐와 워커 수 일치],
  [메모리 상한 도달], [`tcp.reassembly_memuse`, `memcap` 경보], [memcap 상향, depth 축소, bypass 확대],
  [특정 규칙 지연], [rule-perf.log 상위 항목], [fast_pattern 지정, pcre 앞에 content 배치],
  [인라인 지연 증가], [p99 왕복 지연 모니터링], [CPU 격리(`cpu-affinity`), NUMA 정렬],
)

=== 탐지에서 대응까지: 한 사례의 흐름

방어 관점에서 방화벽과 IPS가 어떻게 맞물리는지 가상의 사례로 따라가 보자.

+ *초기 신호*: 새벽 2시, 앞의 규칙 sid 9000003("서버 존 미승인 외부 TLS")이 앱 서버 10.30.4.17에서 경보를 낸다. eve.json의 SNI는 처음 보는 도메인이고 JA4 지문은 사내 표준 런타임과 다르다.
+ *맥락 수집*: 같은 `flow_id` 와 `community_id` 로 dns 이벤트를 조회하니, 수 분 전 같은 호스트가 해당 도메인을 질의했다. 위협 인텔 조회 결과 등록 3일 된 도메인이다. 같은 서버의 웹 접근 로그에는 직전에 파일 업로드 엔드포인트로 비정상 요청이 있었다(WAF 탐지 전용 로그).
+ *격리*: 운영 절차에 따라 SOAR(58장)가 해당 IP를 nftables의 `quarantine` 집합에 시간 제한 원소로 추가한다. 이 집합에 든 호스트는 관리망과 로그 수집기로만 통신할 수 있다. 서비스는 로드밸런서에서 해당 노드를 빼 가용성을 유지한다.
+ *확산 확인*: 같은 JA4 지문, 같은 도메인을 조회한 다른 호스트가 있는지 SIEM에서 검색한다. Suricata 규칙에 해당 도메인을 임시 drop 규칙으로 추가해 다른 서버의 시도도 막는다.
+ *근본 원인*: 업로드 기능의 검증 결함이 원인으로 확인되면, WAF에 해당 경로의 확장자·콘텐츠 유형 포지티브 규칙을 추가하고 애플리케이션을 수정한다.
+ *교훈 반영*: 서버 존 egress가 기본 거부였다면 1단계 연결 자체가 실패했을 것이다. 경보 규칙을 차단 정책으로 바꾸는 것이 사후 조치의 핵심 항목이 된다.

이 흐름에서 각 장비의 역할은 다르다. WAF는 진입 시도를, IPS는 행위의 이상을, 방화벽은 격리의 집행을 맡는다. 어느 하나라도 로그가 빠지면 연결 고리가 끊기므로, 세 장비의 시계 동기화(NTP)와 공통 흐름 식별자는 탐지 품질의 기본 조건이다.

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

=== CRS v4에서 달라진 것

CRS v4.0.0은 2024년 2월에 출시됐다. v3 대비 주요 변화는 다음과 같다.

#table(
  columns: (auto, 1fr),
  [항목], [내용],
  [플러그인 구조], [애플리케이션별 예외(WordPress, Drupal, Nextcloud 등)와 부가 기능을 코어에서 분리. `plugins/` 디렉터리에 `*-before.conf`, `*-after.conf`, `*-config.conf` 로 끼워 넣는다],
  [조기 차단], [`tx.early_blocking` 으로 요청 헤더 단계(phase 1/2) 점수만으로도 먼저 차단 가능],
  [편집증 수준 정리], [PL1은 오탐 최소화, PL2 이상에서 점진적 강화라는 원칙에 맞게 규칙 재배치],
  [보고 기능], [임계값 미만 요청의 점수를 기록하는 보고 수준(reporting level) 설정],
  [유지보수], [규칙 소스를 정규식 조립 도구(crs-toolchain)로 생성, 정규식 회귀 테스트 강화],
)

플러그인 구조 덕분에 "WordPress 관리자 화면 때문에 코어 규칙을 고친다" 같은 일이 줄었다. 예외는 플러그인이 맡고 코어는 업그레이드할 수 있는 상태로 유지된다. 반대로 v3에서 쓰던 `tx.crs_exclusions_wordpress=1` 같은 설정은 v4에서 동작하지 않으므로, 마이그레이션 시 해당 플러그인을 설치해야 한다.

=== nginx + ModSecurity v3 / Coraza 구성

nginx에 libmodsecurity를 연결하는 구성은 다음과 같다(Coraza는 Caddy 모듈이나 Envoy·Proxy-Wasm 필터, Go 라이브러리로 붙이며 지시어 문법은 거의 같다).

```nginx
load_module modules/ngx_http_modsecurity_module.so;

http {
  server {
    listen 443 ssl;
    http2 on;
    server_name bank.example.kr;

    modsecurity on;
    modsecurity_rules_file /etc/nginx/modsec/main.conf;

    client_max_body_size 10m;     # WAF 본문 한도와 맞출 것

    location / {
      proxy_pass http://app_upstream;
      proxy_set_header X-Request-ID $request_id;   # WAF 감사 로그와 앱 로그 상관
    }
    location /healthz {
      modsecurity off;            # 헬스체크는 검사 제외(출발지 제한 필수)
      allow 10.10.0.0/16; deny all;
      proxy_pass http://app_upstream;
    }
  }
}
```

```
# /etc/nginx/modsec/main.conf
Include /etc/nginx/modsec/modsecurity.conf      # SecRuleEngine, 감사 로그 등 엔진 설정
Include /etc/crs/crs-setup.conf
Include /etc/crs/plugins/*-config.conf
Include /etc/crs/plugins/*-before.conf
Include /etc/nginx/modsec/REQUEST-900-EXCLUSION-RULES-BEFORE-CRS.conf
Include /etc/crs/rules/*.conf
Include /etc/nginx/modsec/RESPONSE-999-EXCLUSION-RULES-AFTER-CRS.conf
Include /etc/crs/plugins/*-after.conf

# modsecurity.conf 중 운영상 중요한 값
SecRuleEngine DetectionOnly
SecRequestBodyAccess On
SecRequestBodyLimit 10485760
SecRequestBodyLimitAction Reject          # 한도 초과 시 검사 없이 통과시키지 않음
SecAuditEngine RelevantOnly
SecAuditLogFormat JSON
SecAuditLogParts ABIJDEFHZ
```

`SecRequestBodyLimitAction` 을 `ProcessPartial` 로 두면 한도를 넘는 본문은 앞부분만 검사하고 통과시킨다. 공격자는 이를 노려 본문 앞을 쓰레기 데이터로 채운다. 반드시 `Reject` 로 두고, 업로드처럼 큰 본문이 필요한 경로만 따로 한도를 올린다. 감사 로그 부분 `I` 는 파일 업로드 본문을 제외한 요청 본문을 기록하므로, 개인정보가 담긴 필드는 `sanitiseArg` 계열 액션으로 가려야 한다.

=== 예외 작성의 기술

예외는 넓게 쓸수록 쉽고, 좁게 쓸수록 안전하다. 같은 오탐을 해결하는 네 가지 방법을 안전한 순서로 나열하면 다음과 같다.

```
# (1) 가장 좁음: 특정 경로의 특정 파라미터에서 특정 규칙만 제외(실행 시점)
SecRule REQUEST_URI "@beginsWith /api/v1/sign" \
    "id:1000200,phase:1,pass,nolog,\
     ctl:ruleRemoveTargetById=942100;ARGS:signedData"

# (2) 특정 파라미터를 모든 경로에서 제외(설정 시점) — 파라미터명이 고유할 때만
SecRuleUpdateTargetById 942100 "!ARGS:signedData"

# (3) 특정 경로에서 규칙 태그 전체 제외 — 범위가 넓어짐
SecRule REQUEST_URI "@beginsWith /admin/editor" \
    "id:1000210,phase:1,pass,nolog,ctl:ruleRemoveByTag=attack-xss"

# (4) 규칙 전체 제거 — 최후의 수단
SecRuleRemoveById 942100
```

예외를 쓸 때는 감사 로그의 `matched_data` 와 규칙 ID를 근거로 하고, 예외 ID 범위(예: 1,000,000번대)를 조직 내에서 정해 두며, 각 예외에 티켓 번호를 주석으로 남긴다. 국내 금융권 웹에서 흔한 오탐 원인은 전자서명 값, 보안 키패드가 만든 암호화 입력값, 화면 상태를 담은 긴 Base64 필드, 위지윅 편집기 본문이다. 이 필드들은 공격 문자열처럼 보이는 바이트 배열을 정상적으로 포함하므로 필드 단위 예외가 필요하다.

=== 검증: WAF도 테스트한다

WAF 규칙이 실제로 공격을 막는지, 정상 트래픽은 통과시키는지 자동으로 확인해야 한다. CRS 프로젝트는 규칙 회귀 테스트 도구 `go-ftw` 를 제공하며, YAML로 "이 요청은 규칙 X를 발동시켜야 한다/하지 않아야 한다"를 기술한다. 조직은 자사 애플리케이션의 정상 요청 샘플(로그인, 이체, 파일 업로드)을 테스트로 만들어, 규칙 업데이트나 예외 변경 때마다 CI에서 돌린다.

```yaml
# tests/signin-nofp.yaml — 정상 전자서명 요청은 차단되면 안 된다
meta: { author: secops, description: "전자서명 정상 요청 오탐 회귀" }
tests:
  - test_id: 1
    stages:
      - input:
          method: POST
          uri: /api/v1/sign
          headers: { Host: bank.example.kr, Content-Type: application/x-www-form-urlencoded }
          data: "signedData=MIIGgwYJKoZIhvcNAQcCoIIGdDCCBnAC..."
        output:
          log:
            no_expect_ids: [949110]
```

=== 튜닝 절차

WAF 도입 실패의 대부분은 튜닝 없이 바로 차단 모드로 켜서 업무가 마비되고, 결국 탐지 전용으로 영원히 방치되는 경우다. 권장 절차는 다음과 같다.

+ 탐지 전용(`SecRuleEngine DetectionOnly`)으로 2–4주 운영해 정상 트래픽의 점수 분포를 수집
+ 오탐을 일으키는 규칙·파라미터를 식별해 *좁은 범위의* 예외를 작성(규칙 전체 비활성화 금지)
+ 임계값을 높게(예: 100) 두고 차단 모드 시작 — 명백한 공격만 차단
+ 주 단위로 임계값을 50 → 20 → 10 → 5로 낮추며 오탐 확인
+ 신규 배포 시 회귀 테스트에 WAF 통과 여부를 포함

=== 배치 아키텍처 비교

#table(
  columns: (auto, 1fr, 1fr),
  [배치], [장점], [주의점],
  [CDN·클라우드 WAF], [엣지에서 대용량 공격 흡수, 관리 부담 적음], [원본 서버 IP 노출 시 우회 — 원본은 CDN 대역만 허용해야 함],
  [전용 리버스 프록시], [규칙 완전 통제, 내부 로그 보존], [이중화·인증서 관리를 직접 수행],
  [인그레스·사이드카(Coraza·Envoy)], [서비스별 정책, GitOps 배포], [파드마다 메모리 비용, 정책 분산 관리],
  [애플리케이션 내장(RASP)], [실행 문맥을 앎(쿼리 생성 지점)], [언어·프레임워크 종속, 성능 영향],
)

가장 흔한 실수는 CDN WAF를 도입하고도 원본 서버가 인터넷 전체에서 접근 가능하게 두는 것이다. 공격자는 과거 DNS 기록이나 인증서 투명성 로그(Certificate Transparency)로 원본 IP를 찾아 WAF를 건너뛴다. 원본의 방화벽은 CDN 제공자가 공개하는 대역만 허용하고, 가능하면 CDN과 원본 사이에 mTLS나 비밀 헤더 검증을 추가한다.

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

== 한국의 규제 환경과 경계 보안

국내 경계 보안 설계는 기술만큼 규제의 영향을 받는다. 2013년 전산망 마비 사태 이후 금융권은 전자금융감독규정으로 내부 업무망과 인터넷망의 *물리적 망분리* 를 의무화했고, 공공 부문도 국가정보원 보안 지침에 따라 망분리를 운영해 왔다. 이 환경에서 방화벽은 "인터넷 경계" 하나가 아니라 업무망·인터넷망·망연계 구간마다 존재하며, 두 망 사이 자료 전송은 망연계 솔루션이 담당한다.

망분리는 외부 침투의 직접 경로를 끊는 데 효과가 컸지만, 클라우드 SaaS와 생성형 AI를 쓰기 어렵게 만들고 개발 생산성을 떨어뜨린다는 비판을 받아 왔다. 금융위원회는 2024년 8월 「금융분야 망분리 개선 로드맵」을 발표해 ① 규제 샌드박스를 통한 생성형 AI 활용 허용 ② SaaS 이용 범위를 비중요 업무에서 보안관리·고객관리(CRM) 등으로 확대 ③ 연구·개발 환경의 망분리 완화를 추진하고, 중장기적으로 별도의 금융보안법(가칭 디지털 금융보안법)을 통해 규칙 중심에서 *자율보안·결과책임* 체계로 전환하겠다고 밝혔다. 공공 부문에서도 국가정보원이 데이터 중요도에 따라 등급을 나눠 보안 통제를 차등 적용하는 국가 망 보안체계(N2SF)를 추진하고 있다. 세부 시행 일정과 요건은 개정 규정과 가이드라인에 따라 계속 바뀌고 있으므로, 실제 설계 시점에 금융보안원·국가정보원의 최신 문서를 확인해야 한다.

이 변화가 경계 보안 설계에 주는 의미는 분명하다. 망을 물리적으로 나누는 대신 *논리적 분리와 강한 통제* 를 증명해야 하는 방향이다.

#table(
  columns: (auto, 1fr, 1fr),
  [영역], [물리적 망분리 시대], [망분리 완화 이후 요구되는 통제],
  [인터넷 접근], [업무 단말은 인터넷 불가], [SWG·CASB로 허용 SaaS만 접근, TLS 검사와 DLP],
  [SaaS·AI 연동], [사실상 금지], [목적지별 egress 허용 목록, API 게이트웨이, 데이터 반출 통제],
  [내부 이동], [망 단위 신뢰], [마이크로 세분화, 존 간 IPS, 사용자 기반 정책],
  [증적], [망분리 구성도], [정책-로그-탐지 규칙의 연결, 지속적 모니터링 결과],
)

즉 앞에서 다룬 egress 기본 거부, 존 정책 매트릭스, 정책 코드화, 불변 조건 기반 IPS 규칙이 망분리 완화의 *전제 조건* 이 된다. 망분리를 풀었는데 egress가 전부 허용이라면, 규제가 막던 위험을 그대로 들여오는 셈이다.

#note("KISA와 금융보안원의 역할")[
  KISA는 보호나라(KrCERT/CC)를 통해 국내외 보안 장비 취약점 권고와 침해사고 대응을 담당하고, 주요정보통신기반시설 취약점 점검 가이드에 방화벽·네트워크 장비 점검 항목을 제시한다. 금융보안원은 금융권 보안관제(금융 ISAC), 취약점 분석·평가, 클라우드·망분리 관련 가이드를 맡는다. 경계 장비 운영자라면 두 기관의 권고를 업체 PSIRT와 함께 정기 확인하는 체계를 둬야 한다.
]

== 요약

- 방화벽은 패킷 필터 → 상태 기반 → NGFW → 클라우드로 진화했고, 실제 망에는 여러 세대가 겹쳐 있다.
- conntrack은 상태 기반 방화벽의 핵심이며, 테이블 고갈은 그 자체로 DoS 표면이다.
- nftables 정책은 인바운드뿐 아니라 egress도 기본 거부로 설계해야 C2 단계를 끊을 수 있다.
- 존 설계는 위협 모델의 신뢰 경계를 구현한 것이며, 정책 위생과 세션 동기화가 운영 품질을 결정한다.
- Suricata 규칙은 공격 시그니처뿐 아니라 "우리 망의 불변 조건" 위반을 탐지하는 데 강력하다.
- CRS의 이상 점수 모델은 단계적 튜닝을 전제로 하며, 탐지 전용 → 고임계값 차단 → 점진적 강화가 정석이다.
- TLS 복호화는 가시성과 프라이버시·안정성의 득실을 따져 예외 목록과 함께 설계한다.
- nftables 집합·verdict map은 정책을 데이터로 표현해 규칙 수와 변경 위험을 줄이고, flowtable은 성능을 얻는 대신 가시성을 잃는다.
- 2024–2025년 경계 장비 취약점은 방어 장비가 최우선 표적임을 보여 줬다. 패치보다 침해 평가가 먼저다.
- Suricata 인라인 운영의 품질은 흐름 고정, 재조립 깊이, 예외 정책, 정량적 차단 승격 기준에 달려 있다.
- CRS v4는 플러그인과 조기 차단을 도입했고, 예외는 가장 좁은 범위로 쓰며 회귀 테스트로 검증한다.
- 망분리 규제 완화는 egress 통제·세분화·증적이라는 논리적 통제를 전제로 한다.

#exercises(
  [위 nftables 예시에서 `ct state invalid drop` 을 제거하면 어떤 공격·이상 트래픽이 통과할 수 있는지 설명하라.],
  [액티브-액티브 방화벽에서 비대칭 라우팅이 발생했을 때의 증상과 세 가지 해결 방법을 제시하라.],
  ["DB 서버는 외부와 어떤 TLS 연결도 맺지 않는다"는 불변 조건을 Suricata 규칙으로 작성하라.],
  [CRS에서 PL2 차단·PL3 탐지 구성을 운영할 때, PL3로 올려도 되는지 판단하는 정량 기준을 제안하라.],
  [아웃바운드 TLS 복호화 예외 목록에 반드시 포함해야 할 범주 다섯 가지와 그 이유를 들어라.],
  [flowtable 오프로드를 사용자 → 인터넷 흐름에 적용하면 안 되는 이유를 IPS·로그 관점에서 설명하라.],
  [`conntrack -S` 에서 `early_drop` 이 증가하고 있다. 원인 가설 세 가지와 각각의 확인 방법을 제시하라.],
  [경계 VPN 장비에 KEV 등재 취약점이 공개됐다. 패치 전에 수행해야 할 작업과 그 순서를 근거와 함께 쓰라.],
  [WAF의 `SecRequestBodyLimitAction ProcessPartial` 설정이 어떤 회피를 허용하는지, 안전한 대안과 함께 설명하라.],
  [망분리 완화 후 업무 단말이 특정 생성형 AI 서비스만 쓰도록 허용할 때 필요한 방화벽·SWG·DLP 통제를 설계하라.],
)
