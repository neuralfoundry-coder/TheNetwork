#import "/style/theme.typ": *

= DNS·DHCP·NTP

#intro[
  - DNS의 계층 구조, 위임, 재귀·반복 질의, 캐시와 TTL
  - 레코드 유형과 메시지 형식, EDNS(0), 응답 코드
  - DNSSEC 신뢰 체인과 암호화 DNS(DoT·DoH·DoQ)
  - DHCP(RFC 2131) DORA, 릴레이, 옵션, DHCPv6 접두사 위임
  - NTP(RFC 5905)의 계층, 오프셋·지연 계산, NTS 보안
  - 세 서비스를 겨냥한 공격과 탐지
]

== 기반 서비스 삼총사

사용자가 주소창에 이름을 치는 순간 세 가지 서비스가 이미 일했다. 단말은 *DHCP* 로 주소와 DNS 서버를 받았고, *DNS* 로 이름을 주소로 바꾸며, 인증서 유효성 검사와 로그 타임스탬프는 *NTP* 로 맞춘 시계를 믿는다. 이 셋은 화려하지 않지만 하나라도 멈추면 모든 것이 멈춘다. 2021년 대형 SNS의 6시간 장애도, 수많은 기업의 "인터넷이 안 돼요" 민원도 결국 DNS로 귀결되는 경우가 많다. 운영자들 사이의 농담 "It's always DNS"는 농담만은 아니다.

== DNS

=== 계층과 위임

DNS는 1983년 Paul Mockapetris가 설계했고 *RFC 1034/1035(1987)* 가 기본 명세다. 이름 공간은 루트(`.`)에서 시작하는 트리이며, 각 노드의 관리 권한은 *위임(delegation)* 으로 아래로 나뉜다. 루트 영역은 IANA가 관리하고, 13개 이름(a–m.root-servers.net)의 루트 서버는 애니캐스트로 전 세계 1,900개 이상의 인스턴스로 운영된다. `.kr` 은 KISA가 관리하는 국가 코드 최상위 도메인(ccTLD)이며, `.한국` 국제화 도메인도 KISA가 운영한다.

#fig("/figures/p02/ch15-dns-resolve.svg", [재귀 리졸버가 루트 → TLD → 권한 서버를 차례로 질의하는 과정])

=== 질의의 흐름

+ 단말의 *스텁 리졸버* 는 설정된 *재귀 리졸버* (통신사·사내·공용 1.1.1.1, 8.8.8.8 등)에 재귀 질의를 보낸다(RD 비트).
+ 재귀 리졸버는 캐시에 없으면 루트 서버에 묻는다. 루트는 답 대신 `.kr` 의 NS와 글루(주소)를 알려 준다(위임 응답).
+ `.kr` 서버는 `co.kr` 또는 `example.co.kr` 의 NS를 알려 준다.
+ 권한 서버가 최종 답(AA 비트)을 준다.
+ 리졸버는 각 응답을 TTL만큼 캐시하고 스텁에 답을 돌려준다.

리졸버는 개인정보 보호를 위해 *QNAME 최소화(RFC 9156)* 를 적용해 루트에는 `kr.` 만, TLD에는 필요한 만큼만 묻는다. 존재하지 않는 이름에 대한 부정 응답(NXDOMAIN)도 SOA의 minimum 필드 기준으로 캐시된다(RFC 2308).

```sh
$ dig +trace www.example.co.kr | grep -E 'IN\s+(NS|A)\s' | head -6
.                       518400  IN  NS  a.root-servers.net.
kr.                     172800  IN  NS  b.dns.kr.
example.co.kr.          86400   IN  NS  ns1.example.co.kr.
www.example.co.kr.      300     IN  A   203.0.113.80
$ dig @1.1.1.1 www.example.co.kr +noall +answer +stats
www.example.co.kr.      287     IN  A   203.0.113.80
;; Query time: 3 msec
```

=== 레코드 유형

#table(
  columns: (auto, 1fr),
  [유형], [용도],
  [A / AAAA], [IPv4 / IPv6 주소],
  [CNAME], [별칭. 영역 꼭대기(apex)에는 쓸 수 없고 다른 레코드와 공존 불가],
  [NS / SOA], [위임 / 영역 권한 정보(시리얼, 리프레시, 만료, 부정 캐시 TTL)],
  [MX], [메일 교환기(우선순위)],
  [TXT], [임의 텍스트. SPF, DKIM, DMARC, 도메인 소유 검증],
  [PTR], [역방향(`in-addr.arpa`, `ip6.arpa`)],
  [SRV], [서비스 위치(SIP, LDAP, Kerberos)],
  [CAA (RFC 8659)], [이 도메인에 인증서를 발급할 수 있는 CA 지정],
  [SVCB / HTTPS (RFC 9460)], [서비스 엔드포인트, ALPN(h3), ECH 키 등을 한 번에 → HTTP/3 발견],
  [DNSKEY, DS, RRSIG, NSEC/NSEC3], [DNSSEC],
)

=== 메시지와 전송

DNS 메시지는 헤더(ID, QR, Opcode, AA, TC, RD, RA, RCODE)와 Question·Answer·Authority·Additional 네 섹션으로 구성된다. 기본 전송은 UDP 53이며, 응답이 크면 TC 비트를 세우고 클라이언트가 TCP 53으로 재시도한다. 현재는 *TCP 지원이 필수* 다(RFC 7766). *EDNS(0)(RFC 6891)* 는 OPT 의사 레코드로 UDP 버퍼 크기, DNSSEC OK(DO) 비트, 클라이언트 서브넷(ECS, RFC 7871), 확장 오류 코드(EDE, RFC 8914) 등을 싣는다.

#table(
  columns: (auto, auto, 1fr),
  [RCODE], [이름], [의미],
  [0], [NOERROR], [정상(답이 없을 수도 있음: NODATA)],
  [2], [SERVFAIL], [리졸버가 답을 얻지 못함. DNSSEC 검증 실패도 여기로],
  [3], [NXDOMAIN], [이름이 존재하지 않음],
  [5], [REFUSED], [정책상 거부(외부의 재귀 요청 등)],
)

=== 운영 실무

- *TTL 전략*: 변경이 잦거나 장애 전환에 쓰는 레코드는 60–300초, NS·MX는 길게. 이전 작업 전에 TTL을 미리 낮춰 두고 작업 후 복원한다.
- *권한 서버 이중화*: 서로 다른 네트워크(가능하면 다른 사업자)에 최소 2대. 2016년 Dyn DDoS 사건 이후 다중 DNS 사업자 구성이 확산되었다.
- *스플릿 호라이즌*: 내부 사용자에게는 사설 주소를, 외부에는 공인 주소를 응답. 구성 실수로 내부 레코드가 외부에 유출되지 않게 뷰(view)를 분리 관리한다.
- *애니캐스트*: 같은 주소를 여러 지역에서 BGP로 광고(14장)해 가까운 인스턴스가 응답하게 한다. 공용 리졸버와 루트·TLD의 기본 설계다.

=== DNSSEC

DNS 응답에는 원래 인증이 없다. 2008년 Dan Kaminsky가 공개한 *캐시 포이즈닝* 기법은 트랜잭션 ID(16비트)만 맞히면 리졸버 캐시에 위조 레코드를 심을 수 있음을 보였다. 즉각 대책은 출발지 포트 랜덤화(엔트로피 약 32비트로 증가)였고, 근본 대책은 *DNSSEC(RFC 4033–4035)* 이다.

DNSSEC은 각 영역이 레코드 집합에 서명(RRSIG)하고, 공개키(DNSKEY)의 해시(DS)를 *부모 영역* 에 등록해 루트까지 신뢰 체인을 만든다. 루트의 키(KSK)는 IANA가 엄격한 의식(key ceremony)으로 관리하며(2026년 10월 11일 KSK-2017에서 KSK-2024로 교체, 뒤의 "DNSSEC 신뢰 체인" 절 참조), 검증 리졸버는 루트 트러스트 앵커만 알면 된다. 존재하지 않음의 증명은 NSEC(정렬된 다음 이름)이나 영역 열거를 어렵게 한 NSEC3(해시)로 한다.

```sh
$ dig +dnssec +multi example.com A | grep -E 'flags|RRSIG'
;; flags: qr rd ra ad; QUERY: 1, ANSWER: 2       # ad = 검증 성공
example.com.  300 IN RRSIG A 13 2 300 ( 20261210000000 20261126000000 ...
$ delv @1.1.1.1 example.com A
; fully validated
```

DNSSEC은 *무결성* 을 주지만 *기밀성* 은 주지 않는다. 운영 위험도 있다. 서명 만료나 DS 불일치가 생기면 검증 리졸버에서 영역 전체가 SERVFAIL이 된다. 키 롤오버를 자동화하고(RFC 7583), 서명 만료를 감시해야 한다. `.kr` 은 DNSSEC 서명이 적용되어 있으나 하위 도메인 서명률은 여전히 낮다.

=== 암호화 DNS

#table(
  columns: (auto, auto, auto, 1fr),
  [프로토콜], [RFC], [포트], [특징],
  [DoT], [7858], [TCP 853], [TLS 위 DNS. 포트로 쉽게 식별·차단 가능],
  [DoH], [8484], [TCP 443(HTTP/2·3)], [HTTPS와 구별 불가. 브라우저 내장],
  [DoQ], [9250], [UDP 853], [QUIC 위 DNS, 낮은 지연],
  [ODoH], [9230(실험)], [443], [프록시로 질의자와 내용을 분리],
)

기업 관점에서 DoH는 양날의 검이다. 사용자 프라이버시는 높아지지만, 단말이 사내 리졸버를 우회해 외부 DoH로 질의하면 DNS 기반 보안 정책(악성 도메인 차단, 로그)이 무력화된다. 관리 단말은 MDM·그룹 정책으로 사내 DoH 리졸버를 지정하고, 브라우저의 "카나리아 도메인"(`use-application-dns.net`)과 *DDR(RFC 9462)* 로 사내 암호화 리졸버를 자동 발견하게 하는 것이 권장 접근이다.

== DHCP

=== DORA

#fig("/figures/p02/ch15-dhcp.svg", [DHCP DORA 교환. 클라이언트 UDP 68, 서버 UDP 67], width: 88%)

*DHCP(RFC 2131)* 는 BOOTP를 확장해 주소를 *임대(lease)* 한다. 주소가 없는 클라이언트는 출발지 0.0.0.0, 목적지 255.255.255.255로 DISCOVER를 보낸다. 서버는 OFFER로 주소와 옵션을 제안하고, 클라이언트는 여러 OFFER 중 하나를 골라 REQUEST로 확정을 요청하며, 서버가 ACK로 확정한다. 클라이언트는 임대 시간의 50%(T1)에 서버에 직접 갱신을, 87.5%(T2)에 아무 서버에나 브로드캐스트로 재바인딩을 시도한다. 주소를 쓰기 전 ARP로 중복을 확인하고 충돌이면 DECLINE을 보낸다.

=== 주요 옵션과 릴레이

#table(
  columns: (auto, 1fr),
  [옵션], [내용],
  [1 / 3 / 6], [서브넷 마스크 / 기본 게이트웨이 / DNS 서버],
  [15 / 119], [도메인 이름 / 검색 목록],
  [42], [NTP 서버],
  [51 / 58 / 59], [임대 시간 / T1 / T2],
  [60 / 61], [벤더 클래스(단말 종류 식별) / 클라이언트 ID],
  [66 / 67, 43], [TFTP 서버 / 부트 파일(PXE·IP 전화 프로비저닝), 벤더 특정 정보],
  [82], [Relay Agent Information(RFC 3046): 스위치·포트 정보 → 위치 기반 정책],
  [108], [IPv6-Only Preferred(RFC 8925)],
  [121], [클래스리스 정적 경로(RFC 3442)],
)

DHCP는 브로드캐스트이므로 라우터를 넘지 못한다. 서버를 중앙에 두고 각 VLAN의 게이트웨이에 *릴레이 에이전트* (`ip helper-address`)를 설정한다. 릴레이는 브로드캐스트를 받아 giaddr 필드에 자기 인터페이스 주소를 적고 서버에 유니캐스트로 전달한다. 서버는 giaddr로 어느 서브넷의 풀에서 줄지 결정한다.

```sh
$ sudo dhclient -v ens5 2>&1 | tail -4
DHCPDISCOVER on ens5 to 255.255.255.255 port 67 interval 3
DHCPOFFER of 10.40.9.23 from 10.40.0.10
DHCPREQUEST for 10.40.9.23 on ens5 to 255.255.255.255 port 67
DHCPACK of 10.40.9.23 from 10.40.0.10 (xid=0x5f2a91c3)
```

=== DHCPv6

*DHCPv6(RFC 8415)* 는 UDP 546/547과 멀티캐스트 ff02::1:2를 쓰며 Solicit–Advertise–Request–Reply(빠른 경우 Rapid Commit 2단계)로 동작한다. 기본 게이트웨이는 주지 않는다(RA의 몫, 8장). 특히 중요한 기능은 *접두사 위임(DHCPv6-PD)* 이다. 통신사가 가정용 공유기에 /56 같은 접두사를 위임하면 공유기가 내부 LAN마다 /64를 자동 배정한다. 클라이언트 식별은 MAC이 아니라 DUID여서 IPv4 DHCP와 단말 매칭이 어긋나는 점에 유의한다.

== NTP

=== 시간은 보안 인프라다

시계가 틀리면 TLS 인증서 검증(유효 기간), Kerberos 인증(기본 5분 허용 오차), TOTP 일회용 비밀번호, 분산 데이터베이스의 일관성, 그리고 *침해 대응의 로그 상관 분석* 이 모두 무너진다. 금융 거래 시각 기록에는 규제 요구도 있다. 유럽 MiFID II는 고빈도 거래의 UTC 대비 100 µs 정확도를 요구한다.

=== NTP의 구조

*NTPv4(RFC 5905)* 는 UDP 123을 쓰는 계층 구조다. *Stratum 0* 은 원자시계·GNSS 수신기 같은 기준 시계, Stratum 1은 이에 직결된 서버, 이후 한 단계씩 증가한다(최대 15, 16은 동기화 안 됨). 한국 표준시는 한국표준과학연구원(KRISS)이 유지하며, KRISS는 공개 NTP 서비스를 제공한다.

NTP는 4개의 타임스탬프로 오프셋과 왕복 지연을 계산한다. 클라이언트 송신 T1, 서버 수신 T2, 서버 송신 T3, 클라이언트 수신 T4라 하면,

```text
offset θ = ((T2 − T1) + (T3 − T4)) / 2
delay  δ = (T4 − T1) − (T3 − T2)
```

이 식은 *경로가 대칭* 이라고 가정한다. 비대칭 경로(위성·일부 무선 구간)는 오프셋 오차를 만든다. 클라이언트는 여러 서버를 질의해 이상치를 제거(선택·클러스터링 알고리즘)하고, 시계를 갑자기 바꾸지 않고 주파수를 조절해 *천천히 맞춘다(slew)*. 큰 차이일 때만 한 번에 건너뛴다(step).

```sh
$ chronyc tracking
Reference ID    : D2D74A33 (time.kriss.re.kr)
Stratum         : 2
System time     : 0.000013455 seconds fast of NTP time
RMS offset      : 0.000021902 seconds
Frequency       : 4.211 ppm slow
Root delay      : 0.004811 seconds
Leap status     : Normal
$ chronyc sources
MS Name/IP address     Stratum Poll Reach LastRx Last sample
^* time.kriss.re.kr          1   6   377    21   -12us[ -14us] +/- 2231us
^+ time.google.com           1   6   377    19   +41us[ +39us] +/- 9012us
```

정확도 요구가 µs 이하라면 *PTP(IEEE 1588)* 를 쓴다. 하드웨어 타임스탬핑과 경계 시계(BC)·투명 시계(TC) 스위치로 수십 ns 정밀도를 낸다. 5G 기지국(TDD 동기화), 증권 거래 시스템, 방송 장비(SMPTE 2110)가 PTP를 쓴다.

#practice("사내 시간·이름 인프라의 참조 설계")[
  공개된 보안 가이드(KISA 주요정보통신기반시설 기술적 취약점 분석·평가 기준 등)는 서버·네트워크 장비의 시각 동기화와 로그 관리를 점검 항목으로 둔다. 일반적인 참조 설계는 다음과 같다. ① *NTP*: 외부 Stratum 1(KRISS 등) 2–3개와 GNSS 수신 장비를 소스로 하는 내부 NTP 서버 2대 이상 → 모든 서버·장비는 내부 서버만 참조. 망 분리 환경에서 업무망은 인터넷 NTP를 직접 볼 수 없으므로 GNSS 기반 내부 시간 서버나 단방향 중계를 둔다. ② *DNS*: 내부 권한 서버와 재귀 리졸버를 역할 분리하고, 재귀 리졸버는 사내 대역에만 응답하며 질의 로그를 SIEM에 보낸다. 외부 권한 DNS는 클라우드 DNS나 전문 사업자 + 자체 서버의 다중 구성. ③ *DHCP*: 이중화(장애 조치 프로토콜이나 분할 범위 80/20), 임대 로그를 보존해 "그 시각 그 IP는 어느 단말"을 답할 수 있게 한다. 세 서비스 모두 장애 시 영향이 전사적이므로 변경 관리 대상 1순위다.
]

#security("기반 서비스 공격과 탐지")[
  - *DNS 증폭·랜덤 서브도메인(Water Torture)*: 개방형 리졸버를 닫고, 권한 서버에 RRL을 적용한다. 존재하지 않는 무작위 하위 도메인 질의 폭주는 권한 서버를 마비시키므로 리졸버 측 NXDOMAIN 비율 감시와 공격적 NSEC 캐시(RFC 8198)가 도움이 된다.
  - *DNS 터널링·DGA*: 악성코드는 DNS 질의로 데이터를 유출하거나(긴 무작위 하위 레이블, TXT 질의 다량) 도메인 생성 알고리즘으로 C2를 찾는다. 질의 길이·엔트로피·도메인당 고유 하위 이름 수·NXDOMAIN 비율이 대표 탐지 지표이며, ML 분류기가 잘 동작하는 영역이다. KISA는 악성 도메인 접속을 차단하는 DNS 싱크홀을 운영해 왔다.
  - *도메인 하이재킹*: 등록 기관 계정 탈취로 NS를 바꾸는 공격. 등록 기관 잠금(Registry Lock), 2단계 인증, NS·DS 변경 감시.
  - *댕글링 레코드와 서브도메인 탈취*: 삭제된 클라우드 리소스를 가리키는 CNAME을 공격자가 같은 이름으로 생성해 가로챈다. 리소스 폐기 절차에 DNS 정리를 포함한다.
  - *Rogue DHCP*: 가짜 서버가 게이트웨이·DNS를 공격자 주소로 배포. DHCP Snooping(9장)으로 접근 포트의 서버 응답을 차단한다. *DHCP 고갈*: 위조 MAC으로 풀을 소진 — 포트 보안과 Snooping 속도 제한.
  - *NTP 공격*: monlist 증폭(CVE-2013-5211)은 `ntpd` 구버전 설정 문제이므로 `noquery` 와 최신 데몬(chrony, ntpsec)으로 해결한다. 시간 위조는 인증서 만료 우회 등에 쓰이므로 *NTS(Network Time Security, RFC 8915)* 로 서버 인증을 적용한다. 공용 NTS 서버(Cloudflare, Netnod 등)가 운영 중이며 chrony가 지원한다.
]

== 코드로 보는 DNS 메시지

DNS 메시지는 바이트 단위로 직접 다뤄 볼 가치가 있다. 특히 *이름 압축* 은 보안 버그의 단골 원천이다. 이름은 길이 접두 레이블의 연속(`3www7example2co2kr0`)이고, 메시지 크기를 줄이기 위해 앞서 나온 이름을 가리키는 2바이트 포인터(상위 2비트 11)를 쓴다. 파서가 포인터 루프나 메시지 범위 밖 포인터를 검사하지 않으면 무한 루프나 메모리 오류가 생긴다. 실제로 2020–2021년 공개된 여러 임베디드 TCP/IP 스택 취약점 묶음(NAME:WRECK 등)이 바로 이 지점에서 나왔다. 아래 코드는 질의 생성, 헤더 파싱, 포인터를 안전하게 따라가는 이름 읽기를 구현한다.

#raw(read("/code/crates/ch15-dnsparse/src/lib.rs"), lang: "rust", block: true)

`read_name` 은 반복 횟수 상한(64)으로 루프를 끊고, 모든 인덱싱을 `get()` 으로 해서 범위 밖 접근을 `None` 으로 만든다. 실무 파서는 여기에 레이블 63바이트·전체 이름 255바이트 제한(RFC 1035 §2.3.4)과 "포인터는 현재 위치보다 앞만 가리켜야 한다"는 검사를 더한다. 이 코드로 만든 질의를 UDP 53으로 보내면 실제 리졸버의 응답을 받을 수 있다(`std::net::UdpSocket` 몇 줄이면 충분하다).

== 실습: 권한 서버와 리졸버를 직접 운영하기

```sh
# 권한 서버(NSD 또는 BIND)용 영역 파일
$ cat lab.example.zone
$ORIGIN lab.example.
$TTL 300
@     IN SOA ns1 hostmaster ( 2026112801 3600 900 1209600 60 )
      IN NS  ns1
ns1   IN A   10.53.0.2
www   IN A   10.53.0.80
      IN AAAA 2001:db8:53::80
_https._tcp IN SVCB 1 www alpn="h2,h3"
# 재귀 리졸버(Unbound)에 사설 영역을 스텁으로 연결
$ cat /etc/unbound/unbound.conf.d/lab.conf
server:
  interface: 10.53.0.1
  access-control: 10.0.0.0/8 allow
  qname-minimisation: yes
  harden-glue: yes
  aggressive-nsec: yes
  log-queries: yes
stub-zone:
  name: "lab.example."
  stub-addr: 10.53.0.2
```

```sh
$ dig @10.53.0.1 www.lab.example AAAA +noall +answer
www.lab.example.        300     IN      AAAA    2001:db8:53::80
$ dig @10.53.0.1 nonexist.lab.example +noall +comments | grep status
;; ->>HEADER<<- opcode: QUERY, status: NXDOMAIN, id: 33102
$ unbound-control stats_noreset | grep -E 'num.query.type.A=|num.answer.rcode.NXDOMAIN|total.num.cachehits'
total.num.cachehits=812
num.query.type.A=1033
num.answer.rcode.NXDOMAIN=57
```

SOA 레코드의 마지막 값 60은 부정 응답 캐시 TTL이다. NXDOMAIN 응답을 60초 캐시하므로, 레코드를 새로 만든 직후 "아직 안 보인다"는 현상의 흔한 원인이다. 이 랩에서 `ldns-signzone` 이나 BIND의 `dnssec-policy` 로 영역에 서명하고 리졸버에 트러스트 앵커를 넣으면 DNSSEC 검증까지 실험할 수 있다. 서명 만료일을 과거로 만들어 SERVFAIL과 EDE(Extended DNS Error) 코드 7 "Signature Expired"가 반환되는 것을 확인해 보라.

```sh
$ dig @10.53.0.1 www.lab.example +dnssec | grep -E 'status|EDE'
;; ->>HEADER<<- opcode: QUERY, status: SERVFAIL, id: 5120
; EDE: 7 (Signature Expired): (for lab.example/soa)
```

== DNS 장애 분석 흐름

#table(
  columns: (auto, 1fr, auto),
  [증상], [확인 순서], [대표 명령],
  [특정 사용자만 실패], [단말 리졸버 설정, 로컬 캐시, hosts 파일, VPN 분할 DNS], [`resolvectl status`, `scutil --dns`],
  [전사 실패], [재귀 리졸버 상태, 업스트림 도달성, 포워더], [`unbound-control status`],
  [특정 도메인만 SERVFAIL], [DNSSEC 검증, 권한 서버 응답, lame delegation], [`dig +cd`, `delv`, `dig +trace`],
  [변경이 반영 안 됨], [TTL·부정 캐시, SOA 시리얼, 보조 서버 전송(AXFR/IXFR)], [`dig +nssearch`],
  [간헐적 타임아웃], [UDP 단편 손실(큰 응답), TCP 53 차단, 방화벽 conntrack], [`dig +bufsize=1232`, `+tcp`],
)

`dig +cd`(Checking Disabled)로는 성공하고 기본 질의는 SERVFAIL이면 거의 확실히 DNSSEC 문제다. `dig +nssearch` 는 모든 권한 서버의 SOA 시리얼을 한 번에 보여 주므로 보조 서버 동기화 실패를 바로 찾을 수 있다.

== DHCP와 NTP 운영 심화

=== DHCP 서버 이중화

Kea(ISC DHCP의 후속, ISC DHCP는 2022년 지원 종료)는 *HA 훅* 으로 load-balancing 또는 hot-standby 모드를 제공하고 임대 데이터베이스를 MySQL/PostgreSQL에 둘 수 있다. 소규모에서는 두 서버가 풀을 나눠 갖는 *분할 범위(80/20)* 가 가장 단순하다. 어느 방식이든 *임대 로그 보존* 과 *예약(reservation) 관리* 를 IPAM과 연동하는 것이 핵심이다.

```sh
$ kea-shell --host 127.0.0.1 --port 8000 --service dhcp4 lease4-get <<< '{"ip-address":"10.40.9.23"}'
[ { "arguments": { "hw-address": "3c:fd:fe:12:aa:01", "valid-lft": 28800,
    "cltt": 1795651200, "hostname": "nb-sales-031", "state": 0 }, "result": 0 } ]
```

=== NTP 데몬 설정 예

```text
# /etc/chrony.conf — 내부 Stratum 2 서버
server time.kriss.re.kr iburst
server time.cloudflare.com iburst nts
pool 2.kr.pool.ntp.org iburst maxsources 2
makestep 1.0 3             # 기동 직후 1초 이상 차이는 3회까지 step
rtcsync
allow 10.0.0.0/8           # 사내 클라이언트에만 서비스
ntsdumpdir /var/lib/chrony
leapsectz right/UTC
```

윤초 처리도 운영 이슈였다. 2012년 6월 윤초 때 리눅스 커널 버그로 다수의 Java·MySQL 서버가 CPU 100%가 되었다. 대형 클라우드는 윤초를 하루에 걸쳐 조금씩 나누는 *leap smear* 를 쓴다. 다만 스미어링 서버와 일반 서버를 섞어 쓰면 최대 0.5초 차이가 생기므로 한 가지 방식으로 통일해야 한다. 국제도량형총회는 2022년 2035년까지 윤초를 폐지하기로 결의했다.

#fig("/figures/p02/ch15-ntp.svg", [NTP 4-타임스탬프 교환과 오프셋·지연 계산], width: 88%)

== dig 출력을 줄 단위로 읽기

`dig` 의 기본 출력은 DNS 메시지의 구조(헤더, 질문, 답, 권한, 추가 섹션)를 거의 그대로 보여 준다. 한 번 줄 단위로 읽어 두면 어떤 리졸버 문제든 출발점이 분명해진다.

```text
# 예시 출력
$ dig @10.53.0.1 www.example.co.kr A
;; ->>HEADER<<- opcode: QUERY, status: NOERROR, id: 41873
;; flags: qr rd ra ad; QUERY: 1, ANSWER: 2, AUTHORITY: 0, ADDITIONAL: 1

;; OPT PSEUDOSECTION:
; EDNS: version: 0, flags: do; udp: 1232
; COOKIE: 6f1c2e0a9b7d3c41010000006758a3f1c0de1a7b55e2a0c1 (good)
;; QUESTION SECTION:
;www.example.co.kr.             IN      A

;; ANSWER SECTION:
www.example.co.kr.      287     IN      CNAME   web.cdn.example.net.
web.cdn.example.net.    17      IN      A       203.0.113.80

;; Query time: 3 msec
;; SERVER: 10.53.0.1#53(10.53.0.1) (UDP)
;; MSG SIZE  rcvd: 128
```

#table(
  columns: (auto, 1fr),
  [항목], [읽는 법],
  [`status`], [NOERROR(성공, 답이 비어 있으면 NODATA), NXDOMAIN(이름 없음), SERVFAIL(리졸버가 답을 만들지 못함), REFUSED(정책상 거부)],
  [`qr rd ra`], [응답이며, 재귀를 요청했고(rd), 서버가 재귀를 제공함(ra). ra가 없으면 권한 서버에 직접 물은 것],
  [`aa`], [권한 있는 답(Authoritative Answer). 캐시 리졸버의 답에는 없음],
  [`ad`], [리졸버가 DNSSEC 검증에 성공함. *리졸버를 신뢰할 때만* 의미 있음],
  [`tc`], [응답이 잘림 → 클라이언트는 TCP로 재질의해야 함],
  [`udp: 1232`], [EDNS 버퍼 크기. 2020년 DNS Flag Day 이후 단편화를 피하는 1232가 사실상 기본],
  [`COOKIE`], [DNS Cookie(RFC 7873). 출발지 위조 기반 반사 공격·오프패스 공격 완화],
  [TTL 287 / 17], [캐시에서 남은 시간. 같은 질의를 반복하면 줄어든다. CDN 레코드의 짧은 TTL이 보임],
)

CNAME 체인을 따라갈 때 *각 단계의 TTL이 다르다* 는 점이 실무에서 중요하다. 위 예에서 CNAME은 287초 남았지만 최종 A는 17초 남았다. CDN이 트래픽을 다른 엣지로 옮길 때 사용자가 따라오는 속도는 가장 짧은 TTL이 아니라 *리졸버가 체인을 어떻게 캐시하는가* 에 좌우된다. SERVFAIL의 원인은 RFC 8914의 *확장 DNS 오류(EDE)* 가 알려 준다. `; EDE: 7 (Signature Expired)` 나 `; EDE: 22 (No Reachable Authority)` 같은 줄이 보이면 추측할 필요가 없다.

== DNSSEC 신뢰 체인을 손으로 따라가기

검증 리졸버가 `www.example.kr` 의 A 레코드를 검증하는 과정은 *루트 트러스트 앵커에서 시작해 한 단계씩 DS → DNSKEY → RRSIG* 를 확인하는 사슬이다.

#fig("/figures/p02/ch15-dnssec-chain.svg", [DNSSEC 신뢰 체인. 각 영역의 KSK는 부모 영역의 DS로, ZSK는 같은 영역의 KSK 서명으로 보증된다], width: 94%)

```text
# 예시 출력 — 단계별로 직접 확인 (출력은 줄임)
$ dig . DNSKEY +multi | grep -E 'DNSKEY|key id'
.   172800 IN DNSKEY 257 3 8 ( AwEAA... ) ; KSK; alg = RSASHA256 ; key id = 38696
.   172800 IN DNSKEY 256 3 8 ( ... ) ; ZSK; alg = RSASHA256 ; key id = (주기적으로 교체)
$ dig kr. DS +short
19443 8 2 3D1F4A6C...                     # .kr KSK의 해시가 루트 영역에 있음
$ dig kr. DNSKEY +multi | grep 'key id'
   ; KSK; alg = RSASHA256 ; key id = 19443
$ drill -S www.example.kr A               # 체인 전체를 한 번에 추적
;; Chasing: www.example.kr. A
DNSSEC Trust tree:
www.example.kr. (A)
|---example.kr. (DNSKEY keytag: 40211 alg: 13 flags: 256)
    |---example.kr. (DNSKEY keytag: 5521 alg: 13 flags: 257)
    |---example.kr. (DS keytag: 5521 digest type: 2)
        |---kr. (DNSKEY keytag: 19443 alg: 8 flags: 257)
            |---. (DNSKEY keytag: 38696 alg: 8 flags: 257)
;; Chase successful
```

플래그 257은 SEP 비트가 켜진 KSK, 256은 ZSK다. 알고리즘 8은 RSA/SHA-256, 13은 ECDSA P-256/SHA-256이다. 새로 서명하는 영역은 응답 크기가 작은 알고리즘 13이 권장된다(RFC 8624). 위 출력의 키 태그 19443·5521·40211과 해시 값은 설명용 예시이지만, 루트 KSK의 키 태그 *38696* 은 실제 값이다.

=== 2026년 10월 루트 KSK 롤오버

루트 영역의 KSK는 2018년 10월 KSK-2010에서 KSK-2017(키 태그 20326)로 처음 교체되었고, 2026년 10월 11일 *KSK-2024(키 태그 38696)* 로 두 번째 교체가 이루어졌다. ICANN은 같은 달 롤오버가 계획대로 완료되었다고 발표했고, APNIC 등의 측정에서도 검증 실패는 의미 있는 수준으로 늘지 않았다. 새 키는 2024년에 생성되어 2025년부터 루트 DNSKEY 집합에 미리 게시되었으므로, RFC 5011 자동 갱신을 지원하는 리졸버는 그동안 새 키를 트러스트 앵커로 받아들였다. 이전 키 KSK-2017은 2027년 초 폐기(revoke) 비트가 켜진 상태로 게시된 뒤 루트 영역에서 제거될 예정이다.

운영자가 확인할 것은 두 가지다. 첫째, 검증 리졸버의 트러스트 앵커에 38696이 있는가. 둘째, 컨테이너 이미지·어플라이언스처럼 *오래된 정적 앵커 파일* 을 들고 다니는 시스템이 없는가.

```sh
$ unbound-anchor -v -a /var/lib/unbound/root.key    # 예시 출력
/var/lib/unbound/root.key has content
success: the anchor is ok
$ grep -o 'id = [0-9]*' /var/lib/unbound/root.key
id = 38696
id = 20326
$ rndc managed-keys status | grep -E 'keyid|trusted'      # BIND
keyid 38696, algorithm RSASHA256: trusted since: 11-Jan-2025
```

== DHCP와 NTP를 패킷·출력으로 진단하기

=== DORA 한 사이클의 실제 내용

```text
# 예시 출력 — 릴레이를 거친 DHCPv4 (tcpdump -vvn port 67 or 68 요약)
0.0.0.0.68 > 255.255.255.255.67: BOOTP/DHCP, Request from 3c:7d:0a:11:22:33, xid 0x6c1f
    DHCP-Message (53), length 1: Discover
    Parameter-Request (55): Subnet-Mask, Default-Gateway, Domain-Name-Server, NTP
10.20.30.1.67 > 10.0.5.10.67: BOOTP/DHCP, Request, xid 0x6c1f, Gateway-IP 10.20.30.1
    Agent-Information (82): Circuit-ID "Gi1/0/14", Remote-ID "acc-sw-3F"
10.0.5.10.67 > 10.20.30.1.67: BOOTP/DHCP, Reply, xid 0x6c1f, Your-IP 10.20.30.57
    DHCP-Message (53): Offer, Server-ID (54): 10.0.5.10, Lease-Time (51): 28800
... Request(50: 10.20.30.57, 54: 10.0.5.10) → ACK
```

릴레이(10.20.30.1)는 브로드캐스트를 유니캐스트로 바꾸면서 *giaddr* 를 채우고 Option 82를 붙인다. 서버는 giaddr로 어느 서브넷 풀에서 줄지 결정하고, Option 82의 회선 ID로 포트 단위 정책을 적용할 수 있다. 응답의 Option 82는 릴레이가 떼어 내고 단말에 전달한다. Request 단계에서 Option 54(Server Identifier)를 넣는 이유는, 여러 서버가 Offer를 보냈을 때 *선택하지 않은 서버* 가 자기 예약을 풀게 하기 위해서다.

임대 갱신 타이머는 T1(임대의 50%, 원래 서버에 유니캐스트 Request)과 T2(87.5%, 아무 서버에나 브로드캐스트)다. 8시간 임대라면 4시간마다 갱신을 시도하므로, DHCP 서버가 3시간 멈춰도 사용자는 알아채지 못한다. 반대로 임대 시간을 너무 짧게(5분 등) 잡으면 서버 장애가 곧바로 전사 장애로 번진다.

=== chrony 출력 깊이 읽기

```text
# 예시 출력
$ chronyc sourcestats
Name/IP Address            NP  NR  Span  Frequency  Freq Skew  Offset  Std Dev
time.kriss.re.kr           22  12   23m     -0.002      0.031    -11us    18us
time.google.com            20   9   21m     +0.015      0.090    +43us    52us
$ chronyc -N authdata
Name/IP address             Mode KeyID Type KLen Last Atmp  NAK Cook CLen
time.cloudflare.com          NTS     1   15  256  21h    0    0    8  100
$ chronyc ntpdata time.kriss.re.kr | grep -E 'Stratum|Root|Offset|Peer delay'
Stratum         : 1
Root delay      : 0.000000 seconds
Offset          : -0.000011403 seconds
Peer delay      : 0.004102 seconds
```

`sources` 의 `Reach 377` 은 최근 8회 폴링이 모두 성공했다는 8진수 비트맵이다(377 = 11111111). 값이 `377 → 376 → 375` 처럼 흔들리면 간헐적 손실이다. `sourcestats` 의 Std Dev는 그 소스의 *안정성* 을 보여 주므로, 오프셋이 작아도 표준편차가 큰 소스는 신뢰도가 낮다. `authdata` 의 `Mode NTS`, `NAK 0`, `Cook 8` 은 NTS-KE로 받은 쿠키 8개를 보유하고 인증 실패가 없다는 뜻이다. NTS가 실패하면 chrony는 그 소스를 선택하지 않으므로, NTS 소스만 두면 TLS 인증서 검증 문제(예: 시계가 크게 틀린 상태에서 인증서 유효기간 검사 실패)로 *닭과 달걀* 상황이 생길 수 있다. 내부망에서는 인증된 소스 여러 개와 `makestep` 설정을 함께 설계한다.

== 사례 연구: 인증서는 멀쩡한데 TLS 오류

어느 날 한 공장의 생산 관리 단말 수십 대가 동시에 사내 웹 시스템에 "인증서가 유효하지 않습니다" 오류를 냈다. 인증서는 정상이었다. 단말의 시계가 *몇 년 전* 으로 되돌아가 있었다. 해당 라인의 단말들은 내부 NTP 서버를 참조했는데, 그 서버의 GNSS 수신기가 펌웨어 문제로 잘못된 날짜를 내보냈고(GPS 주 번호 롤오버 류 문제), NTP 서버는 이를 Stratum 1 소스로 믿었다. 단말들은 기동 시 큰 차이를 그대로 step했다.

재발 방지책은 ① NTP 서버마다 서로 다른 독립 소스(GNSS + 외부 Stratum 1 여러 개)를 두어 하나가 틀리면 선택 알고리즘이 배제하게 하기 ② 클라이언트에 최소 3–4개 서버 지정 ③ 시계 변화량이 임계치를 넘으면 경보 ④ 중요 시스템의 `makestep` 정책 검토였다. 시간은 "하나의 진실"이 아니라 *다수결* 로 지켜야 한다는 교훈이다.

== 더 읽을거리: 핵심 RFC

#table(
  columns: (auto, 1fr),
  [RFC], [제목·의의],
  [1034 / 1035], [DNS 개념 / 구현과 명세],
  [2308 / 6891 / 7766], [부정 캐시 / EDNS(0) / TCP 전송 요구],
  [4033–4035 / 5155], [DNSSEC / NSEC3],
  [7858 / 8484 / 9250 / 9462], [DoT / DoH / DoQ / DDR],
  [9156 / 8198 / 8914], [QNAME 최소화 / 공격적 NSEC 캐시 / 확장 DNS 오류],
  [9460 / 8659], [SVCB·HTTPS 레코드 / CAA],
  [2131 / 3046 / 8415], [DHCP / Option 82 / DHCPv6],
  [5905 / 8915], [NTPv4 / NTS],
)

== 깊이 읽기: DNS의 중앙화와 프라이버시

DNS는 원래 철저히 분산된 시스템으로 설계되었다. 누구나 자기 영역의 권한 서버를 운영할 수 있고, 각 조직과 ISP가 자체 재귀 리졸버를 운영했다. 2020년대의 현실은 상당히 다르다. 권한 DNS는 소수의 대형 클라우드·CDN·DNS 전문 사업자에 집중되었고, 재귀 질의 역시 소수의 공용 리졸버(Google, Cloudflare, Quad9 등)와 브라우저 내장 DoH로 몰리고 있다. 이 *중앙화* 는 성능과 보안(DNSSEC 검증, 악성 도메인 차단, DDoS 내성)을 높였지만, 동시에 단일 장애점과 프라이버시 문제를 만들었다.

2016년 Dyn 사건은 권한 DNS 중앙화의 위험을 보여 준 대표 사례다. IoT 봇넷(Mirai)의 DDoS로 Dyn의 서비스가 마비되자 그 고객이었던 대형 웹 서비스들이 동시에 접속 불가가 되었다. 이후 중요한 서비스는 *복수의 DNS 사업자* 를 함께 쓰는 구성을 채택하기 시작했다. 두 사업자의 영역 데이터를 동기화하는 것은 생각보다 까다롭다. 특히 DNSSEC을 쓰면 두 사업자가 각자 서명하는 "멀티 서명자" 모델(RFC 8901)이 필요하다. 그럼에도 서비스 가용성이 중요한 조직이라면 검토할 가치가 있다.

프라이버시 측면에서 DNS 질의는 사용자가 방문하는 거의 모든 사이트를 드러낸다. 평문 UDP 53 질의는 같은 망의 누구든, 그리고 경로상의 모든 사업자가 볼 수 있다. DoT·DoH·DoQ는 경로상 관찰을 막지만, 이번에는 *리졸버 운영자* 가 모든 질의를 보게 된다. 리졸버를 어디에 둘 것인가 — 통신사, 공용 리졸버, 기업 리졸버 — 는 결국 누구를 신뢰할 것인가의 문제다. ODoH(Oblivious DoH)는 프록시와 리졸버를 분리해, 프록시는 질의자를 알지만 내용을 모르고 리졸버는 내용을 알지만 질의자를 모르게 한다. Apple의 iCloud Private Relay 같은 서비스도 비슷한 분리 원칙을 쓴다.

기업 보안 관점에서는 이 흐름이 *가시성 상실* 로 이어진다. 많은 보안 조직이 DNS 질의 로그를 악성코드 탐지의 핵심 데이터로 쓰는데, 단말이 외부 DoH를 쓰면 이 데이터가 사라진다. 대응 전략은 ① 관리 단말의 리졸버 설정을 정책으로 강제(브라우저 엔터프라이즈 정책, OS 설정) ② 사내 리졸버 자체를 DoH/DoT로 제공해 암호화의 이점은 유지하면서 가시성 확보 ③ 알려진 공용 DoH 엔드포인트로의 접속을 방화벽에서 통제 ④ 엔드포인트 에이전트(EDR) 수준의 DNS 텔레메트리 수집이다. 이 중 ②가 장기적으로 가장 바람직하다. "암호화를 막는" 것이 아니라 "신뢰할 수 있는 암호화 리졸버를 제공하는" 쪽이 사용자 프라이버시와 기업 보안을 모두 만족시킨다.

DNS는 또한 *보안 정책의 집행 지점* 으로도 쓰인다. 보호 DNS(Protective DNS)는 위협 인텔리전스 피드에 등록된 악성 도메인 질의를 차단하거나 싱크홀로 유도한다. 국내에서는 KISA가 악성코드 C&C 도메인을 싱크홀로 유도하는 사업을 오래 운영해 왔고, 미국 CISA와 영국 NCSC도 공공 기관용 보호 DNS 서비스를 운영한다. 기업에서는 RPZ(Response Policy Zone)로 같은 기능을 자체 리졸버에 구현할 수 있다. 다만 DNS 차단은 IP 직접 접속이나 외부 리졸버 사용으로 우회되므로, 다른 통제와 함께 쓰는 *다층 방어* 의 한 층으로 보아야 한다.

== 점검 질문과 해설

*Q1. CNAME을 도메인 꼭대기(apex)에 쓸 수 없는 이유는?* \
CNAME은 "이 이름의 모든 레코드는 저쪽을 보라"는 뜻이므로 같은 이름에 다른 레코드가 공존할 수 없다. 그런데 apex에는 SOA와 NS가 반드시 있어야 한다. 그래서 CDN을 apex에 연결할 때는 DNS 사업자의 ALIAS/ANAME(비표준, 서버 측 해석) 기능이나 HTTPS 레코드의 alias 모드(RFC 9460)를 쓴다.

*Q2. TTL을 아주 짧게(예: 5초) 하면 문제는?* \
리졸버 캐시 효과가 사라져 권한 서버 부하와 사용자 지연이 늘고, 권한 서버 장애 시 영향이 즉시 전파된다. 또한 일부 리졸버는 최소 TTL을 강제해 의도대로 동작하지 않는다. 장애 전환용 레코드라도 30–60초 정도가 현실적인 하한이다.

*Q3. DHCP 서버가 두 대면 같은 주소를 두 단말에 줄 수 있나?* \
두 서버가 같은 풀을 동기화 없이 운영하면 그럴 수 있다. 그래서 풀을 나누거나(분할 범위), 장애 조치 프로토콜·HA로 임대 상태를 공유한다. 클라이언트의 ARP 중복 검사(DECLINE)가 마지막 방어선이다.

*Q4. NTP 대신 단말이 HTTPS 서버의 Date 헤더로 시간을 맞추면 안 되나?* \
초 단위 정밀도밖에 없고 지연 보정이 없으며, TLS 인증서 검증에 시간이 필요한데 시간을 TLS로 얻는 순환 문제가 있다. 일부 OS가 부팅 시 대략적 시간 확보용으로 쓰기도 하지만(tlsdate 류), 정식 동기화는 NTP/NTS가 맡는다. Roughtime 같은 새 프로토콜은 서명된 대략적 시간으로 이 순환을 깨려는 시도다.

*Q5. DNS 응답이 가끔 늦다(수 초). 흔한 원인은?* \
리졸버가 응답하지 않는 권한 서버(lame, 장애)를 시도하다 타임아웃 후 다른 서버로 넘어가는 경우, 단말의 첫 리졸버가 죽어서 두 번째 리졸버로 넘어가는 경우(OS 기본 타임아웃 수 초), IPv6 AAAA 질의가 방화벽에서 버려지는 경우가 대표적이다. `dig` 의 Query time과 패킷 캡처로 어느 단계에서 지연되는지 확인한다.

== 핵심 용어

#table(
  columns: (auto, 1fr),
  [용어], [정의],
  [스텁 / 재귀 / 권한 서버], [질의 시작자 / 대신 찾아 주는 서버 / 영역의 원본 서버],
  [위임 / 글루], [하위 영역 관리권 이전 / 위임된 NS의 주소 레코드],
  [EDNS(0)], [DNS 메시지 확장 메커니즘],
  [DNSSEC / DS / RRSIG], [DNS 무결성 체계 / 위임 서명자 / 서명 레코드],
  [DoT / DoH / DoQ], [TLS / HTTPS / QUIC 위 DNS],
  [DORA], [DHCP Discover–Offer–Request–Ack],
  [Stratum], [NTP 기준 시계로부터의 계층 거리],
  [NTS], [NTP 보안 확장(인증)],
)

== 요약

- DNS는 위임으로 나뉜 분산 데이터베이스이며, 재귀 리졸버가 루트→TLD→권한 서버를 질의하고 TTL만큼 캐시한다.
- EDNS(0)·TCP 지원·SVCB/HTTPS 레코드가 현대 DNS의 필수 요소다.
- DNSSEC은 무결성, DoT/DoH/DoQ는 기밀성을 제공한다. 기업은 DDR·정책으로 사내 암호화 리졸버를 유도한다.
- DHCP는 DORA로 주소를 임대하고 릴레이로 VLAN을 넘으며, DHCPv6는 접두사 위임이 핵심이다.
- NTP는 대칭 경로 가정 아래 4개 타임스탬프로 오프셋을 계산한다. 시간은 인증·로그의 기반이므로 NTS와 내부 계층 구조로 보호한다.
- DNS 터널·DGA, Rogue DHCP, 증폭 공격은 로그와 L2 보호, 서비스 노출 최소화로 막는다.

#exercises(
  [`dig +trace` 출력에서 위임 응답과 최종 권한 응답을 구별하는 플래그와 섹션을 설명하라.],
  [웹 서비스 IP를 이전하려 한다. 현재 A 레코드 TTL이 86400초일 때 무중단 이전 일정을 세워라.],
  [DNSSEC 검증 리졸버에서 특정 도메인만 SERVFAIL이 날 때 원인 후보와 확인 명령을 나열하라.],
  [NTP에서 T1=0, T2=110, T3=112, T4=20(ms)일 때 오프셋과 지연을 계산하라. 경로가 비대칭이면 어떤 오차가 생기는가?],
  [DNS 질의 로그에서 터널링을 탐지하는 규칙 세 가지를 설계하라.],
  [다수 VLAN을 가진 캠퍼스에서 DHCP 서버를 중앙화할 때 필요한 구성과 Option 82의 활용법을 설명하라.],
)
