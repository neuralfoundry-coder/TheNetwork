#import "/style/theme.typ": *

= IPv6

#intro[
  - 128비트 주소의 표기법, 주소 유형, 범위(scope)
  - 40바이트 고정 헤더와 확장 헤더 체인의 설계 의도
  - SLAAC·DHCPv6·임시 주소 — 호스트가 주소를 얻는 세 가지 길
  - 듀얼스택, NAT64/DNS64, 464XLAT, 6rd 등 전환 기술
  - 주소 계획 실무와 IPv6 고유의 보안 이슈
]

== 왜 IPv6인가, 그리고 왜 아직인가

IPv6는 1998년 RFC 2460으로 표준화되었고 2017년 *RFC 8200* 으로 인터넷 표준(STD 86)이 되었다. 설계 동기는 명확했다. 32비트 주소 43억 개로는 모든 기기에 전역 주소를 줄 수 없다. IPv6의 128비트는 약 3.4×10#super[38] 개, 사실상 무한이다.

그러나 보급은 더뎠다. NAT가 고갈의 고통을 줄였고, IPv4와 IPv6는 호환되지 않아 전환에 이중 비용이 들기 때문이다. 상황이 바뀐 것은 이동통신이다. 미국·인도 등의 대형 이동통신사가 IPv6 전용 코어와 464XLAT를 채택하면서 Google 측정 IPv6 접속률은 2026년 3월 처음으로 50%를 넘었다. 한국은 유무선 모두 IPv6 서비스가 존재하지만 측정치는 20%대로 세계 평균보다 낮다. 과학기술정보통신부와 KISA는 공공·민간 IPv6 전환을 지속적으로 추진하고 있으며, 클라우드 사업자의 IPv4 과금은 기업에도 경제적 유인을 만들고 있다.

== 주소 표기와 유형

IPv6 주소는 16비트씩 8그룹을 16진수로 쓴다. RFC 5952는 표준 표기를 정한다. 그룹 앞자리 0은 생략하고, 연속된 0 그룹 *가장 긴 하나* 만 `::` 로 줄이며, 소문자를 쓴다.

```text
2001:0db8:0000:0000:0000:ff00:0042:8329   (원형)
2001:db8::ff00:42:8329                    (RFC 5952 표준 표기)
[2001:db8::1]:443                         (URL에서 포트와 함께)
fe80::1%eth0                              (링크로컬 + 존 인덱스)
```

#table(
  columns: (auto, auto, 1fr),
  [유형], [접두사], [설명],
  [글로벌 유니캐스트(GUA)], [2000::/3], [인터넷 라우팅 주소. 문서용은 2001:db8::/32(RFC 3849)],
  [고유 로컬(ULA)], [fc00::/7 (실사용 fd00::/8)], [사설 주소에 해당(RFC 4193). 40비트 랜덤 Global ID],
  [링크로컬], [fe80::/10], [모든 인터페이스에 자동 생성. 라우팅되지 않음, NDP·라우팅 프로토콜이 사용],
  [멀티캐스트], [ff00::/8], [ff02::1 전체 노드, ff02::2 전체 라우터, ff02::1:ffXX:XXXX solicited-node],
  [루프백 / 미지정], [::1 / ::], [IPv4의 127.0.0.1 / 0.0.0.0],
  [IPv4 매핑], [::ffff:0:0/96], [듀얼스택 소켓에서 IPv4 표현],
  [NAT64 잘 알려진 접두사], [64:ff9b::/96], [RFC 6052],
)

IPv6에는 *브로드캐스트가 없다*. 그 역할은 멀티캐스트가 대신한다. 특히 *solicited-node 멀티캐스트* 는 주소 하위 24비트를 붙인 그룹으로, ARP처럼 모든 호스트를 깨우지 않고 해당 주소를 가질 가능성이 있는 노드만 수신하게 한다(9장).

=== 서브넷은 항상 /64

IPv6에서 LAN 서브넷 크기는 사실상 *\/64 고정* 이다(RFC 7421). SLAAC가 64비트 인터페이스 식별자를 전제하기 때문이다. "주소 낭비"라는 걱정은 IPv4 사고방식이다. 하나의 /48 사이트 할당에 /64 서브넷이 65,536개 들어간다. 점대점 링크에는 /127(RFC 6164)을, 루프백에는 /128을 쓴다.

== 헤더 설계

#fig("/figures/p02/ch08-ipv6-header.svg", [IPv6 기본 헤더. 필드 수는 IPv4보다 적고 크기는 40바이트로 고정], width: 92%)

IPv6 헤더는 *빠른 전달* 을 위해 다이어트를 했다. 헤더 체크섬을 없앴다(링크 계층 CRC와 상위 계층 체크섬이 있으므로). 라우터 단편화를 없앴다(출발지만 단편화, 라우터는 ICMPv6 Packet Too Big만 보냄). 가변 옵션을 없애고 *확장 헤더 체인* 으로 옮겼다. 그 결과 고정 길이 40바이트 헤더가 되어 하드웨어 파싱이 단순해졌다.

=== 확장 헤더

#table(
  columns: (auto, auto, 1fr),
  [Next Header 값], [이름], [용도],
  [0], [Hop-by-Hop Options], [모든 라우터가 처리. Router Alert, Jumbo Payload],
  [43], [Routing], [Type 4 = SRH, SRv6(RFC 8754). Type 0은 보안상 폐기(RFC 5095)],
  [44], [Fragment], [출발지 단편화],
  [50 / 51], [ESP / AH], [IPsec],
  [60], [Destination Options], [목적지만 처리],
  [59], [No Next Header], [페이로드 없음],
)

확장 헤더는 우아한 설계였지만 현실에서는 문젯거리다. 중간 장비는 L4 포트를 찾기 위해 체인을 끝까지 따라가야 하는데, 하드웨어가 읽을 수 있는 깊이에는 한계가 있다. RFC 7872 측정에서는 확장 헤더가 붙은 패킷이 인터넷에서 상당 비율로 버려졌다. RFC 9098, 9288은 운영자가 확장 헤더를 어떻게 필터링할지 지침을 제공한다. Hop-by-Hop 헤더는 라우터 CPU로 올라가므로 경계에서 제한하는 것이 일반적이다.

=== Flow Label

20비트 Flow Label은 오랫동안 쓰이지 않다가 RFC 6437 이후 *ECMP 해싱 입력* 으로 자리를 잡았다. 출발지가 흐름마다 랜덤 값을 넣으면, 터널 안쪽의 L4 헤더를 보지 않고도 부하 분산이 가능하다. 리눅스는 기본으로 흐름 레이블을 자동 생성한다.

== 주소 자동 구성

#fig("/figures/p02/ch08-slaac.svg", [SLAAC: RS/RA로 접두사를 받고 DAD로 중복을 검사한다])

IPv6 호스트가 주소를 얻는 방법은 세 가지다. 라우터 광고(RA)의 플래그가 어떤 방법을 쓸지 알려 준다.

#table(
  columns: (auto, auto, 1fr),
  [방식], [RA 플래그], [동작],
  [SLAAC (RFC 4862)], [A=1, M=0, O=0], [RA의 /64 접두사 + 자체 생성 인터페이스 ID. DNS는 RDNSS 옵션(RFC 8106)],
  [SLAAC + Stateless DHCPv6], [A=1, O=1], [주소는 SLAAC, DNS·NTP 등 옵션만 DHCPv6],
  [Stateful DHCPv6 (RFC 8415)], [M=1], [서버가 주소 할당·기록. 기업 감사 추적에 선호],
)

인터페이스 ID 생성 방식은 프라이버시 문제로 진화했다. 초기에는 MAC 주소로 만든 *EUI-64* 를 썼는데, 이는 기기가 어느 망에 가든 같은 하위 64비트를 노출해 추적을 가능하게 했다. 현재는 두 가지 방식이 기본이다. 안정적 주소에는 *RFC 7217* 의 불투명 식별자(접두사·인터페이스·비밀 키의 해시)를 쓰고, 아웃바운드 연결에는 주기적으로 바뀌는 *임시 주소(RFC 8981)* 를 쓴다. 그래서 한 호스트가 동시에 여러 GUA를 가지는 것이 정상이다.

```sh
$ ip -6 addr show dev ens5
    inet6 2001:db8:40:9:5a1c:3e2f:91b0:7d14/64 scope global temporary dynamic
       valid_lft 86231sec preferred_lft 14231sec
    inet6 2001:db8:40:9:a3b2:11f0:c2d4:6e01/64 scope global dynamic mngtmpaddr
       valid_lft 2591831sec preferred_lft 604631sec
    inet6 fe80::8a4:21ff:fe3c:7b1a/64 scope link
$ rdisc6 ens5 | head -6
Hop limit                 :           64 (      0x40)
Stateful address conf.    :           No
Stateful other conf.      :          Yes
Router lifetime           :         1800 (0x00000708) seconds
 Prefix                   : 2001:db8:40:9::/64
```

#note("Android와 DHCPv6")[
  Android는 오랫동안 상태 기반 DHCPv6 주소 할당을 지원하지 않았다. 따라서 "모든 단말 주소를 DHCPv6로 관리한다"는 기업 무선 정책은 Android 단말에서 IPv6가 동작하지 않는 결과를 낳는다. 무선망은 SLAAC + RDNSS를 기본으로 하고, 감사 추적은 라우터의 NDP 테이블 수집이나 RADIUS 계정 정보와 결합하는 방식이 현실적이다. RFC 9663은 DHCPv6-PD로 단말마다 /64를 위임하는 새로운 모델을 제시한다.
]

== 주소 계획

IPv6 주소 계획은 IPv4와 발상이 다르다. 호스트 수를 세지 않는다. *서브넷 수와 계층* 을 센다. 일반적으로 LIR(통신사·대형 기관)은 RIR로부터 /32 이상을, 최종 사이트는 /48을, 가정 가입자는 /56 또는 /48을 받는다(RIPE-690 권고).

#table(
  columns: (auto, 1fr),
  [비트 구간], [의미(예: 2001:db8::/32를 받은 기관)],
  [/32], [기관 전체],
  [/36], [지역 16개 (니블 경계 = 16진수 한 자리)],
  [/40], [지역 내 캠퍼스 16개],
  [/48], [사이트 1개],
  [/52], [용도 구분(사용자, 서버, 관리, DMZ)],
  [/64], [개별 VLAN],
)

*니블(4비트) 경계* 를 지키는 이유는 사람이 16진수 한 자리로 계층을 읽을 수 있고, 역방향 DNS(`ip6.arpa`)가 니블 단위로 위임되기 때문이다. 또한 IPv4 VLAN 번호를 서브넷 ID에 녹이는 관례(VLAN 120 → `…:120::/64`)는 운영자가 매우 좋아하지만, 16진수로 해석되므로 혼동하지 않도록 문서화해 둔다.

== 전환 기술

#table(
  columns: (auto, 1fr, auto),
  [기술], [원리], [사용처],
  [듀얼스택], [IPv4·IPv6 동시 운영. Happy Eyeballs v2(RFC 8305)로 빠른 쪽 선택], [가장 일반적],
  [NAT64 + DNS64 (RFC 6146/6147)], [IPv6 전용 단말이 64:ff9b::/96 합성 주소로 IPv4 서버 접근], [IPv6 전용망],
  [464XLAT (RFC 6877)], [단말 CLAT이 IPv4 앱 트래픽을 IPv6로 변환, 망 PLAT(NAT64)이 복원], [이동통신 IPv6 전용 코어],
  [DS-Lite (RFC 6333)], [IPv4를 IPv6 터널로 운반, 통신사 AFTR에서 NAT], [유선 일부],
  [6rd (RFC 5969)], [IPv4망 위에 IPv6 무상태 터널], [IPv4 코어 통신사의 과도기],
  [MAP-E/MAP-T (RFC 7597/7599)], [무상태 주소+포트 공유], [일본 등 유선],
)

2020년대 후반의 흐름은 *IPv6-only + NAT64* 다. 듀얼스택은 두 프로토콜을 모두 운영해야 하므로 관리 비용이 2배이고, IPv4 주소도 여전히 필요하다. 대형 IT 기업들은 사내망을 IPv6 전용으로 바꾸고 IPv4 서비스 접근은 NAT64로 처리하는 사례를 공개해 왔다. RFC 8925는 DHCPv4 옵션 108로 "IPv6 전용 선호" 단말이 IPv4 할당을 스스로 포기하게 하는 방법을 정의해, 듀얼스택 망에서 점진적으로 IPv6-only로 이행할 수 있게 한다.

```sh
$ dig +short AAAA ipv4only.arpa @2001:db8:53::64   # DNS64 리졸버
64:ff9b::c000:aa
64:ff9b::c000:ab
$ curl -6 -sI https://example.com | head -1
HTTP/2 200
```

#practice("공공기관 IPv6 전환의 일반적 접근")[
  한국의 공공 부문은 정부 IPv6 확산 계획과 KISA의 IPv6 전환 가이드(공개 자료)를 기준으로 전환을 추진해 왔다. 공개된 지침들이 공통으로 제시하는 순서는 다음과 같다. ① 인터넷 접점(웹·DNS·메일)부터 듀얼스택 적용 — 외부 사용자에게 가장 먼저 효과가 나타나고 내부 영향이 작다. ② 보안 장비(방화벽·IPS·웹방화벽)의 IPv6 정책 동등성 검증 — IPv4 규칙만 있고 IPv6는 "허용 전체"로 열린 상태가 가장 흔한 실수다. ③ 내부망은 이후 단계에서 주소 계획과 IPAM을 먼저 갖춘 다음 확대. 실무 체크리스트로는 로그 시스템이 128비트 주소를 저장·검색할 수 있는지, 접근 통제 목록과 화이트리스트가 IPv6 표기를 정규화해 비교하는지 확인한다. 같은 주소를 `2001:db8::1` 과 `2001:0db8:0:0::1` 로 다르게 저장하면 규칙이 우회된다.
]

#security("IPv6 고유의 공격 표면")[
  - *Rogue RA*: 악성 단말이 RA를 보내 자신을 기본 게이트웨이로 만들면 중간자 공격이 된다. 스위치의 *RA Guard(RFC 6105)* 와 DHCPv6 Guard로 접근 포트에서 차단한다. 9장 NDP 보안과 함께 본다.
  - *"켜져 있는 줄 몰랐던 IPv6"*: 현대 OS는 IPv6를 기본 활성화한다. IPv4만 감시하는 망에서도 링크로컬·SLAAC 통신은 일어나며, 공격자는 이를 횡적 이동 경로로 쓴다. 쓰지 않는다면 끄는 것이 아니라 *감시하고 통제* 해야 한다.
  - *확장 헤더 회피*: 긴 확장 헤더 체인이나 단편화로 L4 헤더를 뒤쪽 단편으로 밀어내 방화벽을 회피한다. RFC 7112는 첫 단편에 전체 헤더 체인을 포함하도록 요구하며, 이를 어기는 패킷은 버린다.
  - *스캐닝*: /64 전수 스캔은 불가능하지만 공격자는 `::1`, `::10` 같은 수동 주소 패턴, DNS 역방향 열거, 인증서 투명성 로그로 목표를 찾는다. 서버에 예측 가능한 하위 주소를 쓰지 않는 것도 방법이다.
  - *ICMPv6 과잉 차단*: Packet Too Big, NDP를 막으면 IPv6 자체가 작동하지 않는다. RFC 4890의 필터링 권고를 따른다.
]

== 확장 헤더 체인 따라가기

IPv6 패킷의 상위 프로토콜을 알려면 Next Header 값을 따라 체인을 끝까지 걸어야 한다. 예를 들어 단편화된 ESP 패킷의 체인은 `IPv6(NH=44) → Fragment(NH=50) → ESP` 다. 각 확장 헤더는 8바이트 단위 길이 필드를 가지며(Fragment는 고정 8바이트, AH는 4바이트 단위라는 예외가 있다), 처리 순서도 RFC 8200 §4.1이 권고한다: Hop-by-Hop → Destination Options(라우팅 헤더 앞) → Routing → Fragment → AH → ESP → Destination Options → 상위 계층.

```sh
$ sudo tcpdump -nn -v -i ens5 'ip6 and ip6[6] != 6 and ip6[6] != 17 and ip6[6] != 58' -c 2
IP6 (flowlabel 0x3a1b2, hlim 64, next-header Fragment (44) payload length: 1240)
    2001:db8:40:9::23 > 2001:db8:99::5: frag (0x5c1f20a3:0|1232) 51515 > 443: UDP, length 2400
IP6 (flowlabel 0x3a1b2, hlim 64, next-header Fragment (44) payload length: 1176)
    2001:db8:40:9::23 > 2001:db8:99::5: frag (0x5c1f20a3:1232|1168)
```

두 번째 단편에는 UDP 헤더가 없다. 포트 기반 방화벽 규칙은 첫 단편에서만 판단할 수 있으므로, 상태 기반 장비는 단편을 재조립(또는 첫 단편의 판단을 후속 단편에 적용)해야 한다. BPF 필터에서 `ip6[6]` 은 *기본 헤더* 의 Next Header만 보기 때문에, 확장 헤더가 있으면 `tcp port 443` 같은 필터가 매칭되지 않는다는 점도 캡처 실무에서 자주 놓친다.

#table(
  columns: (auto, 1fr),
  [경계 필터 권고(요약)], [근거],
  [Type 0 Routing 헤더 폐기], [RFC 5095 — 증폭·경로 조작],
  [Hop-by-Hop은 인터넷 경계에서 속도 제한 또는 폐기], [제어 평면 부하, RFC 9098],
  [첫 단편에 상위 계층 헤더가 없으면 폐기], [RFC 7112],
  [원자적 단편(Offset 0, M=0) 정상 처리], [RFC 6946],
  [NDP 메시지는 링크 범위 외에서 폐기], [Hop Limit 255 검사와 별개로],
  [SRH(Type 4)는 SR 도메인 경계에서 폐기], [RFC 8754 — 도메인 외부 유입 차단],
)

== 실습: IPv6 랩과 SLAAC 관찰

8장 본문의 SLAAC 과정을 네임스페이스에서 직접 확인하자. 라우터 역할은 `radvd` 가 맡는다.

```sh
sudo ip netns add r6; sudo ip netns add h6
sudo ip link add rv type veth peer name hv
sudo ip link set rv netns r6; sudo ip link set hv netns h6
sudo ip -n r6 addr add 2001:db8:40:9::1/64 dev rv
sudo ip -n r6 link set rv up; sudo ip -n h6 link set hv up
sudo ip netns exec r6 sysctl -qw net.ipv6.conf.all.forwarding=1
cat > /tmp/radvd.conf <<'CONF'
interface rv {
  AdvSendAdvert on;  MinRtrAdvInterval 3;  MaxRtrAdvInterval 10;
  AdvOtherConfigFlag on;
  prefix 2001:db8:40:9::/64 { AdvOnLink on; AdvAutonomous on; };
  RDNSS 2001:db8:53::53 { };
};
CONF
sudo ip netns exec r6 radvd -C /tmp/radvd.conf -n &
```

호스트 쪽에서 몇 초 뒤 주소와 경로를 보면 RA 하나로 주소·기본 경로·DNS가 모두 설정된 것을 알 수 있다.

```sh
$ sudo ip -n h6 -6 addr show dev hv | grep inet6
    inet6 2001:db8:40:9:9c41:6aff:fe2e:11d0/64 scope global dynamic mngtmpaddr
    inet6 fe80::9c41:6aff:fe2e:11d0/64 scope link
$ sudo ip -n h6 -6 route
2001:db8:40:9::/64 dev hv proto kernel metric 256 expires 86394sec
default via fe80::d4b0:3ff:fe71:a2c1 dev hv proto ra metric 1024 expires 1794sec
```

기본 게이트웨이가 *링크로컬 주소* 라는 점에 주목하자. IPv6에서 라우터의 다음 홉은 항상 링크로컬이며, 그래서 라우터의 글로벌 주소를 바꿔도 호스트 설정에 영향이 없다. 위 출력은 기본 EUI-64 방식(`ff:fe` 가 가운데 들어간 형태)으로 생성되었다. `sysctl net.ipv6.conf.hv.addr_gen_mode=3`(안정적 프라이버시 주소)과 `use_tempaddr=2` 로 바꾸고 다시 관찰해 보라.

이 랩에서 공격자 네임스페이스를 하나 더 붙여 다른 접두사의 RA를 보내면 호스트가 즉시 두 번째 기본 경로를 받아들이는 것을 볼 수 있다. Rogue RA가 얼마나 쉬운지, 그리고 왜 RA Guard가 스위치에 필요한지 이해하는 데 충분하다(공격 도구 없이 radvd 설정만 바꿔도 재현된다).

== IPv6 운영 체크리스트

#table(
  columns: (auto, 1fr),
  [영역], [점검 항목],
  [주소], [/48 이상 확보, 니블 경계 계획, IPAM 등록, 역방향 DNS 위임],
  [라우팅], [OSPFv3 또는 IS-IS 멀티토폴로지, BGP IPv6 세션, IPv6 ROA 발행],
  [보안 장비], [IPv4와 동등한 정책, ICMPv6 RFC 4890 허용, 확장 헤더 정책],
  [L2 보안], [RA Guard, DHCPv6 Guard, ND Inspection, MLD 스누핑],
  [서비스], [AAAA 레코드, 로드밸런서·WAF 듀얼스택, 인증서 SAN 확인],
  [로그·모니터링], [128비트 주소 저장, 정규화 비교(RFC 5952), 흐름 수집(IPFIX IPv6 템플릿)],
  [단말], [OS별 임시 주소 정책, Android SLAAC 전제, VPN 클라이언트의 IPv6 누수 방지],
  [애플리케이션], [IP 리터럴·IPv4 하드코딩 제거, 소켓 `AF_INET6` 듀얼스택, 로그 파서],
)

마지막 항목이 의외로 가장 오래 걸린다. 사내 애플리케이션이 IP를 `VARCHAR(15)` 로 저장하거나, 정규식으로 IPv4만 검증하거나, 접근 통제 화이트리스트를 IPv4로만 관리하는 경우가 많다. IPv6 전환 계획은 네트워크팀만의 일이 아니라 애플리케이션 인벤토리 작업이다.

#note("IPv6와 VPN 누수")[
  IPv4만 터널링하는 VPN 클라이언트를 IPv6가 가능한 망에서 쓰면, 듀얼스택 웹사이트로 가는 트래픽은 *IPv6로 터널 밖* 을 지나간다. 사용자는 VPN 안에 있다고 믿지만 실제 출발지는 공개 IPv6 주소다. 기업 VPN은 IPv6도 터널링하거나, 최소한 터널 활성 시 IPv6 기본 경로를 차단하도록 설정해야 한다.
]

== 라우터 광고(RA) 패킷 해부

SLAAC의 모든 결정은 RA 한 개에 담긴다. ICMPv6 Type 134인 RA는 링크로컬 출발지 주소(라우터의 fe80::)에서 전체 노드 멀티캐스트 ff02::1로, Hop Limit 255로 보내진다. 수신 호스트는 Hop Limit이 255가 아니면 RA를 버린다. 다른 링크에서 라우터를 거쳐 온 위조 RA를 막는 간단하지만 효과적인 장치다(RFC 4861의 "GTSM식" 검사).

#table(
  columns: (auto, auto, 1fr),
  [필드·옵션], [크기], [의미와 운영 포인트],
  [Cur Hop Limit], [8 bit], [호스트가 보낼 패킷의 기본 Hop Limit. 0이면 "지정 안 함"],
  [M / O 플래그], [1 bit 씩], [Managed(주소를 DHCPv6로), Other(옵션만 DHCPv6로)],
  [Router Lifetime], [16 bit], [초 단위. *0이면 "나는 기본 라우터가 아니다"* — 접두사만 알리는 라우터나 유지 보수 중 우아한 퇴장에 사용],
  [Reachable / Retrans Timer], [32 bit 씩], [NUD 시간 값. 0이면 호스트 기본값 사용],
  [PIO(Prefix Information)], [32바이트], [접두사, L(온링크)·A(자동 구성) 플래그, Valid·Preferred Lifetime],
  [RDNSS / DNSSL (RFC 8106)], [가변], [DNS 서버 주소와 검색 도메인],
  [RIO(Route Information, RFC 4191)], [가변], [특정 접두사에 대한 경로와 우선순위(High/Medium/Low)],
  [PREF64 (RFC 8781)], [16바이트], [NAT64 접두사를 RA로 알려 CLAT이 DNS64 없이도 변환 접두사를 알게 함],
  [MTU], [8바이트], [링크 MTU. 점보 프레임·터널 구간에서 중요],
)

*Preferred Lifetime* 이 지나면 주소는 "deprecated" 상태가 되어 새 연결에는 쓰이지 않지만 기존 연결은 유지된다. *Valid Lifetime* 이 지나면 주소가 제거된다. 접두사를 바꿀 때(통신사 PD 접두사 변경 등) 이전 접두사를 Preferred 0, Valid 짧게 광고하면 호스트가 자연스럽게 새 접두사로 옮겨 간다. 이 과정을 무시하고 옛 접두사를 그냥 광고 중단하면 호스트는 최대 Valid Lifetime(기본 30일) 동안 죽은 주소를 붙들고 있는다. RFC 9096은 이 문제를 다루며 CPE의 기본 수명을 짧게(Valid 5400초 수준) 권고한다.

```text
# 예시 출력 — tcpdump로 본 RA
$ sudo tcpdump -ni ens5 -vv 'icmp6 and ip6[40] == 134'
fe80::d4b0:3ff:fe71:a2c1 > ff02::1: [icmp6 sum ok] ICMP6, router advertisement, length 88
  hop limit 64, Flags [other stateful], pref medium, router lifetime 1800s,
  reachable time 0ms, retrans timer 0ms
    prefix info option (3), length 32 (4): 2001:db8:40:9::/64, Flags [onlink, auto],
      valid time 2592000s, pref. time 604800s
    rdnss option (25), length 24 (3):  lifetime 1800s, addr: 2001:db8:53::53
    pref64 option (38), length 16 (2): 64:ff9b::/96, lifetime 1800s
    source link-address option (1), length 8 (1): d6:b0:03:71:a2:c1
```

여러 라우터가 같은 링크에서 RA를 보내면 호스트는 각각을 기본 라우터 목록에 넣고, 라우터 우선순위(pref High/Medium/Low, RFC 4191)와 도달성(NUD)으로 고른다. 이중화된 L3 스위치 쌍에서 한쪽만 pref High로 두면 대칭적인 장애 전환을 설계할 수 있다. VRRPv3(RFC 5798)는 IPv6도 지원하지만, IPv6에서는 RA 자체가 다중 게이트웨이를 다루므로 VRRP 없이 운영하는 경우도 많다.

== 라우터 설정 예: RA와 DHCPv6-PD

=== FRR과 Junos의 RA 설정

```text
! FRR (zebra) — 서버 VLAN에 RA, RDNSS, 기본 라우터 우선순위 High
interface vlan120
 ipv6 address 2001:db8:40:120::1/64
 no ipv6 nd suppress-ra
 ipv6 nd prefix 2001:db8:40:120::/64 2592000 604800
 ipv6 nd ra-interval 30
 ipv6 nd router-preference high
 ipv6 nd rdnss 2001:db8:53::53 1800
 ipv6 nd other-config-flag

# Junos — 같은 의도
set protocols router-advertisement interface irb.120 prefix 2001:db8:40:120::/64
set protocols router-advertisement interface irb.120 default-lifetime 1800
set protocols router-advertisement interface irb.120 other-stateful-configuration
set protocols router-advertisement interface irb.120 dns-server-address 2001:db8:53::53
```

FRR에서 RA는 기본적으로 억제되어 있다(`ipv6 nd suppress-ra`). 라우터 간 연결 링크에서는 RA를 끈 상태로 두고, 호스트가 있는 VLAN에서만 켜는 것이 원칙이다. 반대로 서버가 정적 주소를 쓰는 VLAN이라도 RA는 기본 경로를 알려 주므로 꺼서는 안 된다. 서버가 정적 기본 경로를 쓰더라도 RA Router Lifetime 0으로 접두사만 알리는 구성이 깔끔하다.

=== DHCPv6 Prefix Delegation

통신사가 가정용 CPE에, 또는 데이터센터 라우터가 컨테이너 호스트에 접두사 덩어리를 넘겨줄 때 *DHCPv6-PD(RFC 8415)* 를 쓴다. 요청 라우터(RR)가 IA\_PD를 요청하면 위임 라우터(DR)가 /56 같은 접두사를 할당하고, DR은 그 접두사로 가는 경로를 RR의 링크로컬 주소로 설치한다. 이 *경로 설치* 단계가 빠지면 할당은 되었는데 트래픽이 돌아오지 않는 고전적 장애가 생긴다.

```text
# Kea DHCPv6 — /48 풀에서 /56을 위임 (kea-dhcp6.conf 일부)
"subnet6": [{
  "subnet": "2001:db8:100::/48", "interface": "ens6",
  "pd-pools": [{ "prefix": "2001:db8:100::", "prefix-len": 48,
                 "delegated-len": 56 }]
}]

# 예시 출력 — 클라이언트 쪽 systemd-networkd 상태
$ networkctl status wan0 | grep -A1 -i delegat
      DHCPv6 Delegated Prefix: 2001:db8:100:4d00::/56
```

RFC 9663은 같은 방식을 *단말마다 /64 위임* 으로 확장해, 한 단말이 여러 주소(컨테이너, 테더링, 가상 머신)를 쓰더라도 망은 /64 하나만 추적하면 되게 한다. 또 DHCPv4 옵션 108("IPv6-Only Preferred", RFC 8925)은 IPv6만으로 충분한 단말에게 IPv4 주소 할당을 생략하게 해, 듀얼스택 SSID에서도 IPv4 풀을 아끼며 IPv6-only로 이행할 수 있게 한다.

== IPv6 트러블슈팅 흐름

IPv6 장애는 IPv4와 같은 순서로 보되, 다음 IPv6 특유의 지점을 확인한다.

+ *링크로컬 주소와 DAD*: `ip -6 addr` 에 `tentative` 나 `dadfailed` 가 보이면 중복 주소 문제다.
+ *RA 수신*: `rdisc6 <인터페이스>` 로 RA가 오는지, 플래그·수명이 의도대로인지 확인. 기본 경로 `proto ra` 가 없으면 RA가 차단(RA Guard 오설정)되었거나 `accept_ra=0` 이다. 포워딩이 켜진 리눅스는 `accept_ra=2` 가 필요하다.
+ *이웃 해석*: `ip -6 neigh show` 에서 게이트웨이가 `FAILED` 이면 NS/NA가 막혔다. MLD 스누핑 스위치가 Solicited-Node 멀티캐스트 그룹을 잘못 다루는 경우가 많다.
+ *경로*: `ip -6 route get 2001:4860:4860::8888`, `traceroute6`, `mtr -6`.
+ *PMTU*: ICMPv6 Packet Too Big이 경계에서 차단되면 IPv6에서는 라우터가 단편화하지 않으므로 대형 패킷이 완전히 사라진다. `ping -6 -M do -s 1452` 로 확인.
+ *DNS*: AAAA가 있는지(`dig AAAA`), DNS64 합성인지(`64:ff9b::` 접두사), 앱이 Happy Eyeballs로 IPv4로 빠지는지.

```text
# 예시 출력 — accept_ra 문제 진단
$ sysctl net.ipv6.conf.ens5.forwarding net.ipv6.conf.ens5.accept_ra
net.ipv6.conf.ens5.forwarding = 1
net.ipv6.conf.ens5.accept_ra = 1      # forwarding=1이면 RA 무시 → 2로 변경 필요
$ ndisc6 2001:db8:40:9::1 ens5
Soliciting 2001:db8:40:9::1 (2001:db8:40:9::1) on ens5...
Target link-layer address: D6:B0:03:71:A2:C1
 from fe80::d4b0:3ff:fe71:a2c1
```

"IPv6가 켜지면서 느려졌다"는 신고의 상당수는 IPv6 경로가 *완전히 죽은 것이 아니라 일부만 깨진 것* 이다. 핸드셰이크는 되지만 큰 패킷만 사라지는 PMTU 문제가 대표적이며, Happy Eyeballs는 연결 수립 단계만 경쟁시키므로 이런 문제를 가려 주지 못한다.

== 사례 연구: IPv6-only 사내 무선망 전환

#fig("/figures/p02/ch08-dualstack.svg", [IPv6-only 망에서 DNS64·NAT64·CLAT로 IPv4 서비스에 접근하는 흐름])

공개 발표된 여러 대형 IT 기업·대학의 사례는 비슷한 경로를 밟았다. 듀얼스택 무선망에서 IPv4 주소 풀이 부족해지자 *IPv6-only + NAT64* SSID를 별도로 만들어 시범 운영하고, 문제 앱 목록을 모은 뒤 기본 SSID를 전환한다. 2020년대 들어서는 RFC 8925(DHCPv4 옵션 108)로 하나의 SSID에서 "IPv6-only 가능 단말"만 IPv4를 포기하게 하는 방식이 표준적이다. 최신 iOS·macOS·Android는 이 옵션을 지원한다.

전환 중 흔히 발견되는 문제는 다음과 같다.

#table(
  columns: (auto, 1fr),
  [문제], [원인과 대응],
  [IP 리터럴로 IPv4 서버에 접속하는 앱], [DNS64가 개입할 수 없음 → 단말 CLAT(464XLAT)이 해결. CLAT이 없는 OS(일부 Windows 버전)는 듀얼스택 유지],
  [VPN 클라이언트 연결 실패], [VPN 게이트웨이 주소를 IPv4로 하드코딩 → 게이트웨이 AAAA 추가 또는 NAT64 경유 확인],
  [DNSSEC 검증 실패], [DNS64가 합성한 AAAA는 서명이 없음 → 검증 단말은 로컬 합성(RFC 6147 §5.5) 필요],
  [사내 전용 이름 해석], [스플릿 DNS 뷰에도 DNS64 적용 여부 결정],
  [로그·과금 시스템], [NAT64 변환 로그를 CGNAT처럼 보존],
)

Windows 11은 2024년 이후 CLAT 지원 계획을 공개하고 단계적으로 적용 중이므로, 기업 PC 환경에서는 OS 버전별 지원 현황을 확인하고 전환 범위를 정해야 한다.

== 더 읽을거리: 핵심 RFC

#table(
  columns: (auto, 1fr),
  [RFC], [제목·의의],
  [8200], [IPv6 명세(STD 86)],
  [4291 / 5952], [주소 구조 / 텍스트 표기 권고],
  [4861 / 4862], [NDP / SLAAC],
  [7217 / 8981], [안정적 불투명 IID / 임시 주소],
  [8415], [DHCPv6(PD 포함)],
  [6146 / 6147 / 6877 / 8925], [NAT64 / DNS64 / 464XLAT / IPv6-only 선호 옵션],
  [8305], [Happy Eyeballs v2],
  [7112 / 9098 / 9288], [확장 헤더 체인 / 확장 헤더 운영 문제 / 필터링 권고],
  [6105 / 4890], [RA Guard / ICMPv6 필터링 권고],
)

== 깊이 읽기: IPv6는 왜 이렇게 오래 걸렸나

IPv6 표준화가 시작된 1990년대 중반, 많은 사람이 2000년대 초에 전환이 끝날 것으로 예상했다. 실제로는 30년 가까이 걸리고 있다. 그 이유를 이해하면 IPv6 프로젝트를 현실적으로 계획할 수 있다.

가장 큰 이유는 *네트워크 효과의 역설* 이다. IPv6의 이득(충분한 주소)은 모두가 전환했을 때 나타나지만, 비용(장비 교체, 교육, 이중 운영)은 먼저 움직인 쪽이 치른다. 콘텐츠 사업자는 사용자가 IPv6가 없으니 서두를 이유가 없고, 통신사는 콘텐츠가 IPv4로도 다 되니 서두를 이유가 없었다. 이 교착을 깬 것은 이동통신의 *규모* 였다. 수억 가입자에게 IPv4 공인 주소를 줄 수 없게 된 통신사는 IPv6-only 코어로 비용을 줄였고, 대형 콘텐츠 사업자(Google, Meta, Netflix, Akamai 등)는 2012년 World IPv6 Launch를 계기로 IPv6를 기본 활성화했다. 오늘날 측정되는 IPv6 트래픽의 상당 부분은 이 두 집단 사이에서 흐른다.

두 번째 이유는 *IPv6만의 매력적인 기능이 부족했다* 는 점이다. 초기 홍보는 "IPv6는 보안이 내장되어 있다(IPsec 필수)", "QoS가 더 좋다", "자동 설정이 된다"였다. 하지만 IPsec 필수 요건은 RFC 6434에서 권장으로 완화되었고, QoS 필드는 IPv4와 사실상 같으며, 자동 설정은 DHCP가 이미 해결한 문제였다. 결국 IPv6의 유일한 결정적 장점은 *주소* 하나였고, NAT가 그 고통을 덜어 주는 동안에는 동기가 약했다.

세 번째 이유는 *운영 지식의 부족* 이다. IPv6는 "주소가 긴 IPv4"가 아니다. NDP가 ARP를 대체하고, 한 인터페이스에 여러 주소가 있으며, 링크로컬 다음 홉, 임시 주소, 접두사 위임 같은 새로운 개념이 있다. 많은 조직이 IPv6 도입을 미룬 실제 이유는 장비가 아니라 *장애가 나면 고칠 수 있는 사람이 없어서* 였다. 이 장과 9장의 실습을 직접 해 보는 것이 그래서 중요하다.

전환이 느렸던 이유를 뒤집으면 성공 전략이 된다. ① 경제적 동기를 찾는다 — 클라우드 IPv4 과금, NAT 장비 비용, 사설 대역 충돌 해소. ② 새로운 가능성을 찾는다 — 컨테이너·IoT처럼 대량의 주소가 필요한 곳, 주소 계획을 다시 할 수 있는 신규 데이터센터. ③ 사람에 투자한다 — 랩 환경, 운영 매뉴얼, 모니터링 도구의 IPv6 대응. 한국의 경우 이동통신망에서 IPv6가 이미 상당 부분 동작하고 있으므로, 기업 서비스가 AAAA 레코드를 제공하는 것만으로 모바일 사용자의 상당수가 IPv6로 접속하게 된다. 외부 서비스의 듀얼스택은 가장 저렴하고 효과가 확실한 첫걸음이다.

IPv6에는 덜 알려진 장점도 있다. 첫째, NAT가 없으므로 *로그의 IP가 실제 단말을 가리킨다*. 임시 주소 때문에 시간에 따라 바뀌지만, 같은 /64는 같은 링크를 뜻하므로 침해 대응이 오히려 단순해지는 측면이 있다. 둘째, 서브넷이 충분히 크므로 *주소 계획을 목적 중심으로* 할 수 있다. 서비스·환경·보안 등급을 주소 비트에 직접 인코딩하면 방화벽 정책을 접두사 몇 개로 표현할 수 있다. 셋째, 쿠버네티스의 Pod마다 전역 주소를 주면 오버레이와 SNAT 없이 평면적인 라우팅이 가능하다. 대형 클라우드와 하이퍼스케일러가 내부 망을 IPv6-only로 옮긴 이유가 여기에 있다.

== 점검 질문과 해설

*Q1. IPv6에도 NAT가 필요한가?* \
주소 부족을 위한 NAT는 필요 없다. 일부 조직은 "내부 주소 숨김"이나 다중 회선 출구 선택을 위해 *NPTv6(RFC 6296, 접두사 변환)* 을 쓴다. NPTv6는 포트를 바꾸지 않는 1:1 접두사 변환이라 상태가 없고 종단 간 투명성을 상당 부분 유지한다. 다만 보안 효과는 NAT44와 마찬가지로 제한적이며, 상태 기반 방화벽이 실제 보호를 맡는다.

*Q2. 서버에 SLAAC 주소를 써도 되나?* \
서버는 예측 가능하고 안정적인 주소가 필요하므로 정적 할당(또는 DHCPv6 예약)이 일반적이다. 서비스 주소를 `::1`, `::80` 처럼 지나치게 단순하게 두면 스캐너가 쉽게 추측하므로, 서비스용 주소는 DNS로만 공개하고 하위 64비트에 약간의 무작위성을 두는 조직도 있다.

*Q3. 링크로컬 주소만으로 통신할 수 있나?* \
같은 링크 안에서는 가능하다. 다만 어느 인터페이스인지 알려 주는 *존 인덱스* (`fe80::1%eth0`)가 필요하다. 라우팅 프로토콜(OSPFv3, BGP 링크로컬 피어링)과 NDP가 이 방식으로 동작한다. 애플리케이션이 존 인덱스를 처리하지 못해 링크로컬 주소로는 접속이 안 되는 경우가 흔하다.

*Q4. IPv6 서브넷을 /64보다 작게 쓰면 안 되나?* \
점대점(/127)과 루프백(/128)을 제외하면 /64를 지키는 것이 원칙이다. /64보다 긴 접두사에서는 SLAAC가 동작하지 않고, 일부 OS·장비 기능(임시 주소, 일부 하드웨어 포워딩 최적화)이 /64를 가정한다. 주소 공간이 부족해서 /64를 쪼개야 한다면 할당을 더 큰 블록으로 다시 받는 것이 맞다.

*Q5. 듀얼스택 단말은 IPv4와 IPv6 중 무엇을 먼저 쓰나?* \
RFC 6724의 기본 정책 테이블에 따라 일반적으로 IPv6를 선호하지만, Happy Eyeballs(RFC 8305)는 IPv6 시도에 짧은 지연(약 250 ms)을 준 뒤 IPv4를 병렬로 시도해 먼저 성공한 쪽을 쓴다. 그래서 IPv6 경로가 고장 나도 사용자는 약간의 지연만 느끼고, 운영자는 장애를 *놓치기 쉽다*. IPv6 전용 모니터링이 필요한 이유다.

== 핵심 용어

#table(
  columns: (auto, 1fr),
  [용어], [정의],
  [GUA / ULA / LLA], [전역 유니캐스트 / 고유 로컬 / 링크로컬 주소],
  [Solicited-node 멀티캐스트], [주소 하위 24비트로 만든 그룹. NDP 주소 해석에 사용],
  [SLAAC], [RA의 접두사로 호스트가 스스로 주소를 생성하는 방식],
  [DAD], [사용 전 주소 중복 검사],
  [RDNSS], [RA에 DNS 서버를 싣는 옵션],
  [DHCPv6-PD], [라우터에 접두사를 위임하는 DHCPv6 기능],
  [NAT64 / DNS64 / CLAT], [IPv6↔IPv4 변환 / AAAA 합성 / 단말 측 변환기],
  [Happy Eyeballs], [IPv6·IPv4 연결을 경쟁시켜 빠른 쪽을 선택하는 알고리즘],
)

== 요약

- IPv6는 128비트 주소, 40바이트 고정 헤더, 확장 헤더 체인, 브로드캐스트 없는 멀티캐스트 중심 설계를 갖는다.
- LAN 서브넷은 /64 고정. 계획은 호스트 수가 아니라 계층과 니블 경계로 한다.
- 호스트는 SLAAC(RFC 4862), DHCPv6(RFC 8415), 또는 둘의 조합으로 주소를 얻고, 프라이버시를 위해 임시 주소를 쓴다.
- 전환의 방향은 듀얼스택에서 IPv6-only + NAT64/464XLAT로 이동 중이다.
- RA Guard, 확장 헤더 정책, IPv4와 동등한 보안 정책이 IPv6 도입의 전제 조건이다.

#exercises(
  [`2001:0db8:0000:0000:0001:0000:0000:0001` 을 RFC 5952 표준 표기로 줄여라. 왜 두 번째 0 묶음이 아니라 첫 번째를 줄이는가?],
  [/48 사이트 하나에 건물 10개, 건물당 층 20개, 층당 VLAN 4개를 니블 경계로 배정하는 계획을 세워라.],
  [EUI-64 방식과 RFC 7217 방식의 인터페이스 ID가 프라이버시 측면에서 어떻게 다른지 설명하라.],
  [IPv6 전용 단말이 DNS64를 쓰는데 서버 주소를 IP 리터럴(예: `http://198.51.100.10`)로 받으면 어떻게 되는가? 464XLAT는 이를 어떻게 해결하는가?],
  [방화벽에 IPv4 규칙만 있고 IPv6 기본 정책이 허용인 상황을 탐지하는 점검 절차를 작성하라.],
)
