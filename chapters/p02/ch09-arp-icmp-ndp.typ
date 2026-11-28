#import "/style/theme.typ": *

= ARP·ICMP·NDP

#intro[
  - L3 주소를 L2 주소로 바꾸는 ARP(RFC 826)의 동작과 캐시 관리
  - 네트워크의 "신경계" ICMP(RFC 792)와 ICMPv6(RFC 4443) 메시지 체계
  - ping·traceroute·mtr이 실제로 무엇을 측정하는지
  - IPv6의 NDP(RFC 4861): ARP·ICMP 리다이렉트·라우터 발견의 통합
  - ARP 스푸핑, ICMP 터널, Rogue RA 탐지와 방어
]

== 보이지 않는 조력자들

IP 패킷을 이더넷으로 보내려면 다음 홉의 MAC 주소가 필요하다. 패킷이 버려지면 누군가 출발지에 이유를 알려야 한다. 이 두 일을 하는 것이 각각 ARP와 ICMP다. 둘 다 사용자 눈에 띄지 않지만, 장애의 절반은 이 계층에서 시작된다. "핑은 되는데 서비스가 안 된다", "같은 VLAN인데 간헐적으로 끊긴다", "트레이스라우트에 별표만 나온다" — 모두 이 장의 주제다.

== ARP

=== 동작

#fig("/figures/p02/ch09-arp.svg", [ARP 요청은 브로드캐스트, 응답은 유니캐스트. 빨간 점선은 위조 응답])

ARP(Address Resolution Protocol, RFC 826, 1982)는 이더넷 타입 0x0806을 쓰는 단순한 프로토콜이다. 호스트 A가 같은 서브넷의 10.1.1.20에게 보내려 할 때, ARP 캐시에 항목이 없으면 "10.1.1.20을 가진 자는 MAC을 알려 달라"는 요청을 브로드캐스트한다. 해당 호스트만 자기 MAC으로 유니캐스트 응답한다. 목적지가 다른 서브넷이면 A는 목적지가 아니라 *기본 게이트웨이* 의 MAC을 찾는다. 이 구분을 하는 것이 앞 장의 서브넷 마스크다.

#table(
  columns: (auto, auto, 1fr),
  [필드], [크기], [값(이더넷/IPv4)],
  [Hardware Type], [2 B], [1 (Ethernet)],
  [Protocol Type], [2 B], [0x0800 (IPv4)],
  [HLEN / PLEN], [1 B / 1 B], [6 / 4],
  [Operation], [2 B], [1 = Request, 2 = Reply],
  [Sender MAC / IP], [6 B / 4 B], [보내는 쪽],
  [Target MAC / IP], [6 B / 4 B], [요청에서는 MAC이 0],
)

=== 특수한 ARP

- *Gratuitous ARP(GARP)*: 자기 IP를 대상으로 보내는 ARP. 주소 중복 검사, 그리고 MAC이 바뀌었음을 이웃에게 알리는 용도다. VRRP/HSRP 게이트웨이 페일오버, 클러스터 VIP 이동, VM 라이브 마이그레이션이 모두 GARP에 의존한다. 일부 장비가 GARP를 무시하도록 설정되어 있으면 페일오버 후 수 분간 통신이 끊긴다.
- *ARP Probe/Announce(RFC 5227)*: 주소 사용 전 충돌 검사. Sender IP를 0.0.0.0으로 보낸다.
- *Proxy ARP(RFC 1027)*: 라우터가 다른 서브넷 주소에 대신 응답. 마스크가 잘못 설정된 호스트가 "우연히" 동작하게 만들어 문제를 숨기므로 기본적으로 끄는 것이 권장된다.

=== 캐시와 상태

리눅스는 ARP와 NDP를 같은 *neighbor 테이블* 로 관리한다. 항목은 REACHABLE → STALE → DELAY → PROBE 상태를 거치며, 상위 계층(TCP ACK)이 도달성을 확인해 주면 재요청 없이 REACHABLE을 유지한다.

```sh
$ ip neigh show dev ens5
10.40.8.1 lladdr 00:00:5e:00:01:0a REACHABLE
10.40.8.77 lladdr 3c:fd:fe:12:aa:01 STALE
10.40.8.99  FAILED
$ sudo arping -c 2 -I ens5 10.40.8.1
ARPING 10.40.8.1 from 10.40.9.23 ens5
Unicast reply from 10.40.8.1 [00:00:5E:00:01:0A]  0.712ms
```

`00:00:5e:00:01:xx` 는 VRRP 가상 MAC(RFC 5798)이다. 게이트웨이 MAC이 이 형태라면 이중화가 적용되어 있음을 알 수 있다.

대형 L2 도메인이나 컨테이너 호스트에서는 neighbor 테이블 한계(`net.ipv4.neigh.default.gc_thresh3`, 기본 1024)에 걸려 "neighbor table overflow" 로그와 함께 통신이 끊기기도 한다. 수천 개 Pod가 같은 브리지에 붙는 쿠버네티스 노드에서 자주 보는 문제다.

== ICMP

ICMP(Internet Control Message Protocol, RFC 792)는 IP 프로토콜 번호 1번이다. IP의 일부로 간주되며 모든 IP 구현이 반드시 지원해야 한다. ICMP 메시지는 *오류 보고* 와 *질의* 로 나뉜다.

#table(
  columns: (auto, auto, 1fr),
  [Type], [이름], [주요 Code와 의미],
  [0 / 8], [Echo Reply / Request], [ping],
  [3], [Destination Unreachable], [0 망, 1 호스트, 3 포트, 4 단편화 필요(PMTUD), 13 관리상 금지],
  [5], [Redirect], [더 나은 게이트웨이 안내. 보안상 대부분 무시 설정],
  [11], [Time Exceeded], [0 TTL 만료(traceroute), 1 재조립 시간 초과],
  [12], [Parameter Problem], [헤더 오류],
  [9 / 10], [Router Advertisement / Solicitation], [IRDP(RFC 1256), 거의 쓰이지 않음],
)

오류 메시지는 원래 패킷의 IP 헤더와 최소 8바이트(현대 구현은 가능한 한 많이, RFC 1812)를 담아 돌려준다. 그래서 출발지는 어떤 연결의 패킷이 실패했는지 알 수 있다. 무한 루프를 막기 위해 *ICMP 오류에 대한 ICMP 오류는 보내지 않으며*, 멀티캐스트·브로드캐스트에 대해서도 보내지 않는다. 라우터는 ICMP 생성 속도를 제한(rate-limit)한다. 이 마지막 사실이 traceroute 해석에서 중요하다.

=== ping이 알려 주는 것과 알려 주지 않는 것

ping은 도달성과 RTT, 손실률을 알려 준다. 그러나 다음을 기억하자.

- 많은 서버·클라우드 보안 그룹은 Echo를 차단한다. 핑 실패가 곧 서비스 다운은 아니다.
- 라우터는 자기에게 오는 ICMP를 *제어 평면 CPU* 에서 낮은 우선순위로 처리한다. 라우터 인터페이스로의 핑 지연이 커도 그 라우터를 *통과* 하는 트래픽은 정상일 수 있다.
- 경로가 비대칭일 수 있다. RTT는 왕복 합계다.

```sh
$ ping -c 5 -i 0.2 10.20.0.15
5 packets transmitted, 5 received, 0% packet loss, time 803ms
rtt min/avg/max/mdev = 3.012/3.214/3.561/0.191 ms
```

=== traceroute

#fig("/figures/p02/ch09-traceroute.svg", [traceroute는 TTL을 1씩 늘려 각 홉의 Time Exceeded를 받아 경로를 그린다])

traceroute는 TTL 만료를 이용한다. TTL=1 패킷은 첫 라우터에서, TTL=2는 두 번째에서 만료되며 각 라우터가 ICMP Time Exceeded로 자기 주소를 알린다. 유닉스 계열은 기본으로 높은 UDP 포트(33434부터)를, Windows `tracert` 는 ICMP Echo를 쓴다. 방화벽 통과를 위해 TCP SYN을 쓰는 `tcptraceroute` 나 `traceroute -T -p 443` 도 있다.

해석에서 자주 틀리는 점:
- *중간 홉의 높은 지연이나 손실이 뒤 홉으로 이어지지 않으면* 그것은 그 라우터의 ICMP 속도 제한일 뿐이다. 문제는 지연이 그 홉부터 *끝까지* 지속될 때다.
- ECMP 환경에서는 탐침마다 다른 경로를 타서 홉이 뒤섞인다. *Paris traceroute* 는 5-tuple을 고정해 이를 해결한다.
- MPLS 구간은 홉이 숨겨지거나(TTL 전파 끔) RFC 4950 확장으로 레이블 정보가 함께 보인다.

```sh
$ mtr -rwzc 100 -T -P 443 example.co.kr
HOST: client                    Loss%   Snt   Last   Avg  Best  Wrst StDev
  1. AS???  10.40.8.1            0.0%   100    0.4   0.5   0.3   1.2   0.1
  2. AS4766 112.x.x.x           32.0%   100    2.1   2.4   1.9  12.3   1.3
  3. AS4766 112.x.x.x            0.0%   100    3.2   3.3   3.0   4.1   0.2
  4. AS???  203.0.113.80         0.0%   100    5.8   5.9   5.6   6.6   0.2
```

위 결과에서 2번 홉의 32% 손실은 이후 홉에서 사라지므로 *ICMP 속도 제한* 이다. 실제 경로 품질은 정상이다.

== ICMPv6와 NDP

IPv6에서 ICMPv6(RFC 4443, Next Header 58)는 훨씬 더 중요하다. 주소 해석, 라우터 발견, 주소 자동 구성, 멀티캐스트 그룹 관리(MLD)가 모두 ICMPv6 위에서 일어난다. *ICMPv6를 막으면 IPv6가 동작하지 않는다.*

#table(
  columns: (auto, auto, 1fr),
  [Type], [이름], [역할],
  [1 / 2 / 3 / 4], [Dest Unreach / Packet Too Big / Time Exceeded / Param Problem], [오류. Packet Too Big은 PMTUD의 유일한 수단],
  [128 / 129], [Echo Request / Reply], [ping6],
  [133], [Router Solicitation (RS)], [라우터 찾기],
  [134], [Router Advertisement (RA)], [접두사·기본 게이트웨이·MTU·DNS(RDNSS) 광고],
  [135], [Neighbor Solicitation (NS)], [ARP 요청 대응. DAD에도 사용],
  [136], [Neighbor Advertisement (NA)], [ARP 응답 대응],
  [137], [Redirect], [더 나은 다음 홉 안내],
  [130–132, 143], [MLD / MLDv2], [멀티캐스트 리스너 관리(IGMP 대응)],
)

=== NDP가 ARP보다 나은 점

*NDP(Neighbor Discovery Protocol, RFC 4861)* 는 ARP, ICMP Router Discovery, ICMP Redirect를 하나로 통합했다. 몇 가지 개선이 있다.

+ *브로드캐스트 대신 solicited-node 멀티캐스트*: 목적지 주소 하위 24비트로 만든 `ff02::1:ffXX:XXXX` 로 NS를 보낸다. MLD 스누핑을 하는 스위치라면 해당 포트에만 전달된다.
+ *IP 위에서 동작*: L3 프로토콜이므로 IPsec이나 SEND 같은 보안 메커니즘을 적용할 여지가 있다.
+ *NUD(Neighbor Unreachability Detection)*: 이웃 도달성을 능동적으로 확인해 죽은 게이트웨이를 빨리 감지한다.
+ *Hop Limit 255 검사*: NDP 메시지는 Hop Limit이 255여야 수용된다. 라우터를 하나라도 거쳤다면 254 이하가 되므로 원격 위조를 차단한다.

```sh
$ ip -6 neigh
fe80::1 dev ens5 lladdr 00:00:5e:00:02:0a router REACHABLE
2001:db8:40:9::77 dev ens5 lladdr 3c:fd:fe:12:aa:01 STALE
$ sudo tcpdump -ni ens5 'icmp6 and ip6[40] >= 133 and ip6[40] <= 136'
10:02:11.104 IP6 fe80::8a4:21ff:fe3c:7b1a > ff02::1:ff00:77: ICMP6, neighbor solicitation, who has 2001:db8:40:9::77
10:02:11.105 IP6 2001:db8:40:9::77 > fe80::8a4:21ff:fe3c:7b1a: ICMP6, neighbor advertisement, tgt is 2001:db8:40:9::77
```

=== DAD

SLAAC로 주소를 만든 호스트는 사용 전에 *중복 주소 검출(DAD)* 을 한다. 출발지를 `::` 로 하고 자기가 쓸 주소를 대상으로 NS를 보낸다. 응답(NA)이 없으면 주소가 TENTATIVE에서 PREFERRED로 바뀐다. 이 지연(기본 1초 안팎) 때문에 컨테이너나 VM 기동 직후 IPv6 바인드가 실패하는 경우가 있어, 일부 환경은 Optimistic DAD(RFC 4429)를 쓴다.

#practice("데이터센터 게이트웨이 이중화와 GARP")[
  국내 금융·공공 데이터센터에서 흔히 보는 장애 시나리오: L3 스위치 이중화(VRRP)를 운영 중 정기 점검으로 마스터를 전환했는데, 특정 서버 그룹만 수 분간 통신이 끊긴다. 원인은 대개 ① 서버 OS나 보안 장비가 GARP를 무시(`arp_accept=0` 은 새 항목을 만들지 않을 뿐 기존 항목 갱신과는 별개이므로 실제 원인은 장비별 설정을 확인해야 한다) ② 중간에 있는 방화벽·로드밸런서가 MAC을 학습해 고정 ③ 가상 MAC 대신 물리 MAC으로 응답하도록 설정된 이중화. 점검 절차는 전환 전후 `ip neigh` 스냅숏 비교, 스위치 `show mac address-table` 에서 VIP MAC 포트 이동 확인, 패킷 캡처로 GARP 송출 여부 확인이다. 클라우드 환경은 GARP를 지원하지 않으므로 VIP 이동은 API 기반(라우트 테이블 갱신, 보조 IP 재할당)으로 설계해야 한다.
]

== 보안: 신뢰 없이 설계된 프로토콜

ARP와 NDP는 *인증이 없다*. 누구든 "내가 게이트웨이다"라고 말할 수 있고, 대부분의 호스트는 그 말을 믿는다.

#table(
  columns: (auto, 1fr, 1fr),
  [공격], [원리], [방어],
  [ARP 스푸핑/포이즈닝], [위조 Reply로 게이트웨이 MAC을 공격자로 바꿔 중간자], [DHCP Snooping + Dynamic ARP Inspection(DAI), 사설 VLAN],
  [ARP 플러딩], [대량 요청으로 neighbor 테이블·CPU 고갈], [CoPP(제어 평면 정책), ARP 속도 제한],
  [Rogue RA], [가짜 RA로 기본 게이트웨이·DNS 탈취], [RA Guard(RFC 6105), RFC 7113 우회 방지],
  [NDP 고갈], [/64 내 존재하지 않는 주소로 대량 패킷 → 라우터가 NS 남발, 테이블 고갈(RFC 6583)], [NDP 테이블 한계, 미해결 항목 제한, 필요 시 /64 대신 정적 매핑],
  [DAD DoS], [모든 DAD NS에 "이미 사용 중"이라고 응답], [SAVI(RFC 7039), 포트 보안],
  [ICMP 리다이렉트], [더 나은 경로라며 트래픽 유도], [호스트에서 리다이렉트 무시],
  [ICMP 터널], [Echo 페이로드에 데이터를 숨겨 유출·C2], [페이로드 크기·엔트로피·빈도 이상 탐지, 외부 Echo 제한],
)

SEND(RFC 3971)는 암호학적으로 생성된 주소(CGA)로 NDP를 보호하려 했지만 구현이 거의 없다. 실무 방어는 *스위치 접근 포트* 에서 이뤄진다.

#security("L2 경계 방어와 탐지")[
  - *접근 계층 표준 구성*: DHCP Snooping으로 신뢰 포트(업링크)만 DHCP 응답을 허용하고 IP–MAC–포트 바인딩 테이블을 만든 뒤, DAI가 이 테이블로 ARP를 검증한다. IPv6에서는 RA Guard, DHCPv6 Guard, ND Inspection(SAVI)이 같은 역할을 한다.
  - *탐지 신호*: 짧은 시간에 같은 IP의 MAC이 바뀜(arpwatch의 "flip flop"), 게이트웨이 MAC이 VRRP 가상 MAC 형태가 아님, 접근 포트에서 RA 수신, 외부로 나가는 Echo의 페이로드 길이가 일정하지 않고 큼.
  - *ICMP 정책은 "선택적 허용"*: IPv4는 Type 3(특히 Code 4), 11, 0/8(속도 제한) 허용. IPv6는 RFC 4890에 따라 1–4와 NDP·MLD를 링크 범위에서 허용. 전면 차단은 PMTU 블랙홀과 IPv6 불능을 만든다.
  - *제어 평면 보호*: 라우터로 향하는 ARP·ICMP·NDP를 CoPP로 속도 제한해, 플러딩이 라우팅 프로토콜까지 쓰러뜨리지 않게 한다.
]

== 인터넷 체크섬과 ICMP 메시지 구성

ICMP·IPv4 헤더·UDP·TCP는 모두 같은 *인터넷 체크섬(RFC 1071)* 을 쓴다. 16비트 단위로 1의 보수 덧셈을 하고 결과의 보수를 취한다. 이 방식은 바이트 순서와 무관하게 계산할 수 있고, 일부 필드만 바뀌었을 때 전체를 다시 계산하지 않고 증분 갱신할 수 있다(RFC 1624). 라우터가 TTL을 줄일 때마다 IPv4 헤더 체크섬을 빠르게 고치는 방법이다. 검증은 체크섬 필드를 포함해 다시 계산했을 때 0이 나오는지로 한다.

#raw(read("/code/crates/ch09-inetcsum/src/lib.rs"), lang: "rust", block: true)

이 코드로 만든 Echo Request는 원시 소켓(raw socket)이나 리눅스의 비특권 ICMP 소켓(`SOCK_DGRAM` + `IPPROTO_ICMP`, `net.ipv4.ping_group_range` 허용 시)으로 보낼 수 있다. 비특권 ICMP 소켓에서는 커널이 식별자를 소켓에 맞게 덮어쓰고 체크섬을 다시 계산한다. 인터넷 체크섬은 오류 *검출* 이 약하다는 점도 알아 두자. 16비트 워드의 순서가 바뀌거나 0x0000과 0xFFFF가 바뀌면 검출하지 못한다. 그래서 링크 계층 CRC32와 TLS·QUIC의 암호학적 무결성이 실제 보호를 담당한다.

== ICMP 메시지 실전 해석

=== Destination Unreachable 코드로 원인 좁히기

#table(
  columns: (auto, auto, 1fr),
  [Code], [의미], [현장에서의 해석],
  [0], [Network Unreachable], [라우터에 경로가 없음. 라우팅 누락·요약 Null0 경로],
  [1], [Host Unreachable], [마지막 라우터가 ARP/NDP 해결 실패. 대상 다운 또는 VLAN 오류],
  [3], [Port Unreachable], [대상 호스트가 UDP 포트를 닫음. traceroute 종료 신호이기도 함],
  [4], [Fragmentation Needed], [PMTUD. Next-Hop MTU 필드 값 확인],
  [9 / 10 / 13], [관리상 금지], [ACL·방화벽의 명시적 거부(reject). 조용한 drop과 구별],
)

방화벽 정책을 `drop` 으로 할지 `reject` 로 할지는 오래된 논쟁이다. drop은 스캐너에게 정보를 덜 주지만 정상 클라이언트는 타임아웃까지 기다린다. 내부망에서는 reject(TCP RST 또는 ICMP 관리상 금지)가 장애 분석과 사용자 경험에 유리하고, 인터넷 경계에서는 drop이 일반적이다.

=== 리눅스 ICMP 관련 커널 설정

```sh
$ sysctl -a 2>/dev/null | grep -E 'icmp_(echo_ignore_all|ratelimit|ratemask|errors_use_inbound)|accept_redirects|send_redirects' | head
net.ipv4.icmp_echo_ignore_all = 0
net.ipv4.icmp_ratelimit = 1000
net.ipv4.icmp_ratemask = 6168
net.ipv4.icmp_errors_use_inbound_ifaddr = 0
net.ipv4.conf.all.accept_redirects = 0
net.ipv4.conf.all.send_redirects = 1
```

`icmp_ratelimit` 은 오류 메시지 사이 최소 간격(ms 단위 토큰)이고 `ratemask` 는 제한할 유형의 비트마스크다(기본값은 Dest Unreachable, Source Quench, Time Exceeded, Parameter Problem). 서버에서는 `accept_redirects=0`, 라우터가 아닌 호스트에서는 `send_redirects=0` 이 보안 기준선이다. 리눅스는 2020년 공개된 SAD DNS 공격(ICMP 전역 속도 제한을 부채널로 이용한 DNS 캐시 포이즈닝) 이후 ICMP 속도 제한에 무작위성을 추가했다.

== 실습: ARP·NDP 동작 관찰

```sh
# 같은 브리지에 세 호스트를 붙인다
sudo ip link add br0 type bridge && sudo ip link set br0 up
for n in a b c; do
  sudo ip netns add $n
  sudo ip link add v$n type veth peer name p$n
  sudo ip link set v$n netns $n; sudo ip link set p$n master br0 up
  sudo ip -n $n link set v$n up
done
sudo ip -n a addr add 10.1.1.10/24 dev va
sudo ip -n b addr add 10.1.1.20/24 dev vb
sudo ip -n c addr add 10.1.1.30/24 dev vc

# c에서 관찰, a에서 b로 핑
sudo ip netns exec c tcpdump -eni vc arp &
sudo ip netns exec a ping -c1 10.1.1.20
```

```text
ae:12:..:01 > ff:ff:ff:ff:ff:ff, ARP, Request who-has 10.1.1.20 tell 10.1.1.10, length 28
```

c는 요청(브로드캐스트)은 보지만 응답(유니캐스트)은 보지 못한다. 이번에는 같은 랩에서 IPv6 링크로컬 주소로 핑하면, c에서 NS가 보이지 않는 경우가 있다. 브리지가 MLD 스누핑(`multicast_snooping=1`)으로 solicited-node 그룹에 가입한 포트에만 전달하기 때문이다. 이 차이가 ARP와 NDP의 설계 차이를 그대로 보여 준다.

GARP의 효과도 확인할 수 있다. b의 주소를 c로 옮기고 c에서 `arping -U -I vc 10.1.1.20` 을 보내면, a의 neighbor 테이블에서 10.1.1.20의 MAC이 즉시 c로 바뀐다. 이것이 페일오버의 원리이자, 동시에 인증 없는 ARP가 스푸핑에 취약한 이유다. 같은 실험을 하며 a에서 `arpwatch` 나 `ip monitor neigh` 를 실행하면 변경 이벤트가 기록되는 것을 볼 수 있다. 탐지 시스템의 기본 신호가 바로 이 이벤트다.

```sh
$ sudo ip -n a monitor neigh
10.1.1.20 dev va lladdr 5e:c2:..:33 STALE
10.1.1.20 dev va lladdr 7a:9d:..:41 STALE     # MAC 변경 → 경보 대상
```

== 대규모 L2에서의 ARP/ND 부하

가상화·컨테이너 환경에서는 하나의 L2 도메인에 수천–수만 개의 IP가 몰린다. 이때 생기는 문제와 대응은 다음과 같다.

#table(
  columns: (auto, 1fr),
  [문제], [대응],
  [브로드캐스트 ARP 폭증], [EVPN의 ARP/ND 억제(ARP suppression): 리프 스위치가 BGP로 학습한 IP–MAC으로 대리 응답(4부)],
  [게이트웨이 neighbor 테이블 한계], [하드웨어 호스트 테이블 크기 확인, L3 to-the-host(호스트마다 /32 경로) 설계],
  [쿠버네티스 노드의 gc_thresh 초과], [`gc_thresh1/2/3` 상향, CNI의 라우팅 모드(오버레이 대신 BGP/eBPF) 검토],
  [클라우드의 ARP 비지원], [클라우드 VPC는 가상 라우터가 모든 ARP에 응답(프록시 ARP와 유사). GARP 기반 VIP 이동 불가 → API로 경로 변경],
)

== ARP 패킷을 바이트로 읽기

ARP 메시지는 이더넷 프레임의 EtherType 0x0806 뒤에 오는 28바이트(IPv4·이더넷 기준)에 불과하다. 캡처 도구가 보여 주는 한 줄 요약 뒤의 실제 바이트를 한 번 읽어 두면, 벤더 장비의 디버그 출력이나 이상한 패킷을 만났을 때 당황하지 않는다.

```text
# 예시 출력 — tcpdump -xx로 본 ARP Request (이더넷 헤더 14바이트 포함)
ffff ffff ffff ae12 3c4d 0001 0806      # 목적지 MAC(브로드캐스트), 출발지 MAC, EtherType
0001 0800 06 04 0001                    # HTYPE=1(이더넷) PTYPE=0x0800 HLEN=6 PLEN=4 OPER=1(요청)
ae12 3c4d 0001 0a01 010a                # SHA=송신자 MAC, SPA=10.1.1.10
0000 0000 0000 0a01 0114                # THA=0(모름),   TPA=10.1.1.20
0000 0000 0000 0000 0000 0000 0000 0000 0000  # 최소 프레임 60바이트를 맞추는 패딩
```

#table(
  columns: (auto, auto, 1fr),
  [필드], [값], [해설],
  [OPER], [1 / 2], [요청 / 응답. RARP(3/4)와 InARP(8/9, 프레임 릴레이)는 역사적 유물],
  [SPA = TPA], [같은 주소], [*Gratuitous ARP*. 주소 변경 알림 또는 중복 검사],
  [SPA = 0.0.0.0], [—], [*ARP Probe*(RFC 5227). 주소를 쓰기 전 중복 확인. 응답이 오면 충돌],
  [THA], [요청에서 0], [일부 구현은 ff:ff:...로 채운다. 둘 다 표준 위반은 아님],
)

패딩이 붙는다는 점도 기억하자. 28바이트 ARP에 14바이트 이더넷 헤더를 더하면 42바이트이므로, 이더넷 최소 프레임(FCS 제외 60바이트)을 맞추려고 18바이트 0이 붙는다. 일부 오래된 장비가 이 패딩에 직전 프레임의 메모리 내용을 흘리는 *Etherleak* 류 취약점(CVE-2003-0001)이 있었다.

=== 리눅스 ARP 동작을 바꾸는 sysctl

L4 로드밸런서의 Direct Server Return(DSR)이나 같은 서브넷에 인터페이스가 여러 개인 서버에서는 리눅스의 기본 ARP 동작이 문제를 일으킨다. 리눅스는 기본적으로 *호스트 모델(weak host)* 이라서, 어떤 인터페이스로 들어온 ARP 요청이든 자신이 가진 아무 주소에 대해 응답한다.

#table(
  columns: (auto, 1fr),
  [설정], [효과],
  [`arp_ignore=1`], [요청이 들어온 인터페이스에 설정된 주소에 대해서만 응답. DSR 서버의 루프백 VIP가 ARP에 응답하지 않게 함],
  [`arp_announce=2`], [ARP 요청을 보낼 때 출구 인터페이스의 주소를 SPA로 사용. 잘못된 주소 광고 방지],
  [`arp_filter=1`], [라우팅 테이블상 그 인터페이스로 응답이 나가는 경우에만 응답],
  [`proxy_arp=1`], [다른 인터페이스 너머의 주소에 대신 응답. 이행기 임시 수단으로만],
  [`gc_stale_time`, `base_reachable_time_ms`], [neighbor 항목의 STALE 전환·재확인 주기],
)

```sh
# DSR 백엔드 서버의 전형적 설정
$ sudo ip addr add 203.0.113.50/32 dev lo           # VIP를 루프백에
$ sudo sysctl -w net.ipv4.conf.all.arp_ignore=1
$ sudo sysctl -w net.ipv4.conf.all.arp_announce=2
```

== ICMP 오류 메시지의 인용 규칙과 확장

ICMP 오류 메시지는 "어떤 패킷 때문에 오류가 났는지"를 알리기 위해 *원래 패킷의 일부를 인용* 한다. 인용 범위는 시대에 따라 늘었다.

#table(
  columns: (auto, 1fr),
  [문서], [인용 범위와 의미],
  [RFC 792 (1981)], [원 IP 헤더 + 데이터 처음 8바이트. 8바이트면 TCP/UDP 포트까지 들어가 송신 소켓을 찾을 수 있음],
  [RFC 1812 (라우터 요구사항)], [576바이트를 넘지 않는 범위에서 가능한 한 많이],
  [RFC 4443 (ICMPv6)], [최소 IPv6 MTU 1280바이트를 넘지 않는 범위에서 가능한 한 많이],
  [RFC 4884], [인용 길이 필드와 *확장 구조(multi-part)* 정의 — 뒤에 추가 객체를 붙일 수 있게 함],
  [RFC 4950], [확장 객체로 MPLS 레이블 스택 인용 → traceroute에 `MPLS Label` 표시],
  [RFC 5837], [확장 객체로 오류를 낸 *인터페이스 이름·주소·MTU* 전달],
)

인용이 중요한 이유는 *운영체제가 ICMP 오류를 해당 소켓에 전달* 하기 때문이다. 커널은 인용된 헤더의 5-tuple로 소켓을 찾아 TCP라면 PMTU를 갱신하고, UDP라면 `ECONNREFUSED` 를 애플리케이션에 돌려준다. 반대로 NAT 장비는 인용된 내부 헤더의 주소·포트까지 역변환해야 한다. 이것이 빠진 구형 NAT 뒤에서는 PMTUD가 동작하지 않는다.

```text
# 예시 출력 — MPLS 코어를 지나는 traceroute (RFC 4950 확장)
$ traceroute -e -n 198.51.100.200
 3  203.0.113.9   4.112 ms
 4  203.0.113.21  9.847 ms <MPLS:L=24015,E=0,S=1,T=1>
 5  203.0.113.33  9.902 ms <MPLS:L=24102,E=0,S=1,T=1>
 6  198.51.100.200  10.211 ms
```

=== traceroute의 변형과 해석의 함정

#table(
  columns: (auto, 1fr, 1fr),
  [방식], [탐침], [특징],
  [전통 UDP (리눅스 기본)], [UDP 33434+ 포트, TTL 증가], [목적지는 Port Unreachable로 종료 신호. 방화벽에 잘 막힘],
  [ICMP (`-I`, Windows `tracert`)], [Echo Request], [Echo를 허용하는 망에서 잘 통과],
  [TCP (`-T -p 443`, `tcptraceroute`)], [SYN], [웹 서비스 경로 확인에 가장 현실적],
  [Paris traceroute], [5-tuple 고정, 체크섬 필드로 식별], [ECMP 때문에 홉마다 다른 경로를 섞어 보여 주는 문제 해소],
  [mtr], [반복 탐침 + 통계], [홉별 손실률·지터. 단, 중간 홉 손실은 CoPP일 수 있음],
)

*중간 홉의 `* * *` 나 손실률이 곧 장애는 아니다.* 라우터는 TTL 만료 패킷 처리를 제어 평면(CPU)에서 하므로 CoPP(Control Plane Policing)로 초당 처리량을 제한한다. 중간 홉에서 30% 손실이 보여도 최종 목적지 손실이 0%이면 그 홉은 단지 ICMP 생성을 아끼고 있을 뿐이다. *손실이 그 홉부터 끝까지 계속 이어질 때만* 실제 손실이다.

```text
# IOS-XR — ICMP 생성 속도 제한과 확인 (명령 형식은 플랫폼·버전에 따라 다름)
RP/0/RP0/CPU0:pe1(config)# icmp ipv4 rate-limit unreachable 1000
RP/0/RP0/CPU0:pe1# show lpts pifib hardware police location 0/0/CPU0 | include ICMP

# Junos — 루프백 필터로 ICMP를 허용하되 폴리서 적용
set firewall policer ICMP-1M if-exceeding bandwidth-limit 1m burst-size-limit 15k
set firewall policer ICMP-1M then discard
set firewall family inet filter PROTECT-RE term icmp from protocol icmp
set firewall family inet filter PROTECT-RE term icmp then policer ICMP-1M
set firewall family inet filter PROTECT-RE term icmp then accept
```

비대칭 경로도 흔한 함정이다. traceroute는 *가는 길* 만 보여 준다. 4번 홉의 지연이 갑자기 늘었다면, 그 라우터가 보낸 ICMP 응답이 *다른 경로로 돌아오며* 늦어진 것일 수 있다. 양방향 traceroute(가능하면 상대 측의 looking glass나 RIPE Atlas 탐침)로 교차 확인하는 습관이 필요하다.

== L2 해석 장애 트러블슈팅 순서

+ `ip neigh show dev <인터페이스>` — 대상의 상태가 `REACHABLE/STALE` 인지 `INCOMPLETE/FAILED` 인지.
+ `arping -I <인터페이스> <대상>` — L3 정책과 무관하게 L2 도달성만 확인. 응답 MAC이 두 개면 주소 충돌.
+ 같은 VLAN의 다른 호스트에서 `tcpdump -eni <if> arp or icmp6` — 요청이 퍼지는지, 응답이 오는지.
+ 스위치에서 MAC 테이블(`show mac address-table address <mac>`)과 DAI·포트 보안 차단 카운터 확인.
+ 게이트웨이의 ARP 테이블과 하드웨어 adjacency(`show adjacency`, `show arp`)가 일치하는지. 소프트웨어에는 있는데 하드웨어에 프로그래밍되지 않은 경우(테이블 초과)가 있다.
+ IPv6라면 MLD 스누핑과 Solicited-Node 그룹 가입(`ip -6 maddr show`)까지 확인.

== 사례 연구: 접근 스위치 보안 기능 도입

#fig("/figures/p02/ch09-dai.svg", [DHCP Snooping 바인딩 테이블을 이용한 Dynamic ARP Inspection])

한 캠퍼스망이 감사 지적으로 접근 스위치에 DHCP Snooping과 DAI를 일괄 적용하자 다음 날 일부 강의실 장비와 프린터가 통신 불능이 되었다. 원인은 *정적 IP를 쓰는 장비* 였다. 이들은 DHCP 교환이 없으므로 바인딩 테이블에 없고, DAI는 이들의 ARP를 위조로 판단해 버렸다. 도입 절차는 다음과 같이 다시 설계되었다.

+ 모니터 모드(로그만)로 1–2주 운영하며 위반 로그를 수집해 정적 장비 목록을 만든다.
+ 정적 장비에는 *ARP ACL* 로 IP–MAC 정적 바인딩을 등록하거나, 해당 포트만 예외 처리한다.
+ DHCP 서버·릴레이 방향 업링크를 신뢰 포트로 지정하고, Option 82 삽입 여부를 서버 설정과 맞춘다(서버가 Option 82가 있는 패킷을 거부하는 경우가 있다).
+ DAI 속도 제한(기본 15 pps 수준)을 넘는 정상 장비(대량 ARP를 보내는 서버)는 예외 처리.
+ 적용 후 위반 로그를 SIEM으로 보내 ARP 스푸핑 시도 탐지 지표로 활용.

이 사례는 보안 기능이 "켜는 것"보다 "운영 데이터를 먼저 모으는 것"이 중요함을 보여 준다. IPv6의 RA Guard·SAVI도 같은 절차로 도입한다.

== 더 읽을거리: 핵심 RFC

#table(
  columns: (auto, 1fr),
  [RFC], [제목·의의],
  [826 / 5227], [ARP / IPv4 주소 충돌 감지],
  [792 / 1812], [ICMP / 라우터의 ICMP 생성 규칙],
  [1071 / 1624], [인터넷 체크섬 계산 / 증분 갱신],
  [4443 / 4890], [ICMPv6 / ICMPv6 필터링 권고],
  [4861 / 4429], [NDP / Optimistic DAD],
  [3971 / 6105 / 7039], [SEND / RA Guard / SAVI 프레임워크],
  [6583], [NDP 운영 문제(고갈 공격)],
  [4950], [ICMP 확장: MPLS 레이블 정보],
)

== 깊이 읽기: 제어 메시지의 신뢰 문제

ARP와 ICMP, NDP는 모두 *같은 링크 또는 같은 경로 위의 상대를 믿는다* 는 가정 위에 설계되었다. 1980년대 연구망에서 이 가정은 합리적이었다. 링크에 붙은 장비는 모두 기관이 관리하는 컴퓨터였고, 악의적인 내부자는 상정하지 않았다. 오늘날의 링크는 다르다. 공용 Wi-Fi, 기숙사망, 공유 오피스, 그리고 침해된 내부 단말 하나가 모든 이웃을 공격할 수 있는 환경이다. 그래서 이 계층의 보안은 프로토콜 자체가 아니라 *주변 장치* — 스위치의 검사 기능, 호스트의 엄격한 설정, 모니터링 — 로 보완된다.

이 접근에는 근본적인 한계가 있다. 스위치가 DAI와 RA Guard를 지원하지 않는 소규모 사무실, 무선 AP가 클라이언트 간 통신을 허용하는 환경, 가상 스위치가 보안 기능을 구현하지 않은 하이퍼바이저에서는 여전히 같은 공격이 가능하다. 그래서 현대 보안 아키텍처는 *L2를 신뢰하지 않는다* 는 쪽으로 이동했다. 제로 트러스트 모델(8부)에서는 같은 VLAN에 있다는 이유만으로 통신을 허용하지 않으며, 애플리케이션 계층에서 상호 인증(mTLS)과 암호화를 한다. ARP 스푸핑으로 트래픽을 가로채도 TLS로 암호화되어 있고 인증서 검증이 엄격하다면 공격자가 얻는 것은 제한적이다. 즉 L2 보호는 여전히 중요한 방어 계층이지만 *유일한* 방어여서는 안 된다.

ICMP는 또 다른 종류의 신뢰 문제를 가진다. ICMP 오류 메시지는 원래 패킷의 일부를 담아 돌아오므로, 수신 호스트는 이를 통해 연결 상태를 바꾼다(PMTU 감소, 연결 중단). 공격자가 위조 ICMP로 "목적지 도달 불가"나 "패킷이 너무 크다"를 보내면 정상 연결을 끊거나 성능을 떨어뜨릴 수 있다. RFC 5927은 이런 ICMP 공격에 대한 TCP의 방어를 정리했다. 핵심은 ICMP에 담긴 TCP 순서 번호가 현재 윈도우 안에 있는지 검사하는 것이고, 하드 오류(포트 도달 불가 등)로 이미 수립된 연결을 바로 끊지 않는 것이다. 현대 OS는 이 권고를 구현하고 있다.

진단 도구로서 ICMP의 가치는 앞으로도 줄어들지 않는다. 다만 측정 방법은 진화하고 있다. 대규모 망 운영자는 개별 ping보다 *능동 측정 플랫폼* — RIPE Atlas 같은 분산 탐침, 자체 구축한 TWAMP(RFC 5357)·STAMP(RFC 8762) 측정 — 으로 지연과 손실을 상시 감시한다. STAMP는 단방향 지연을 측정할 수 있어 비대칭 경로 문제를 찾는 데 유리하다. 클라우드 환경에서는 ICMP를 차단하는 보안 그룹이 기본값인 경우가 많으므로, TCP 기반 측정(`tcping`, `hping3 -S`)과 애플리케이션 수준 헬스 체크를 함께 쓰는 것이 현실적이다.

마지막으로 NDP의 미래도 짚어 두자. IETF에서는 대규모 무선망·IoT 환경에서 멀티캐스트에 의존하는 NDP의 비효율(무선 멀티캐스트는 느리고 신뢰성이 낮다)을 줄이기 위해, 라우터가 등록 기반으로 이웃 정보를 관리하는 방식(RFC 8505 등 6LoWPAN 계열 확장)과 *호스트마다 고유 /64를 주는* 모델(RFC 8273, 9663)을 논의해 왔다. 호스트별 /64는 같은 링크의 다른 호스트를 NDP로 직접 찾을 필요가 없게 만들어, 공유 링크의 NDP 공격 표면을 크게 줄이는 효과도 있다.

== 점검 질문과 해설

*Q1. ARP 캐시 타임아웃은 짧을수록 좋은가?* \
짧으면 MAC 변경(페일오버)을 빨리 반영하지만 ARP 트래픽이 늘고, 길면 그 반대다. 장비 간 불일치가 더 큰 문제다. 라우터의 ARP 타임아웃(Cisco 기본 4시간)이 스위치의 MAC 테이블 에이징(기본 5분)보다 훨씬 길면, 조용한 호스트로 가는 트래픽이 MAC 테이블에서 사라진 뒤 *유니캐스트 플러딩* 이 발생한다. 비대칭 라우팅 환경에서 특히 자주 보이는 문제로, ARP 타임아웃을 MAC 에이징보다 짧게 맞추는 것이 일반적인 권고다.

*Q2. traceroute에서 같은 홉 번호에 주소가 두 개 이상 보이면?* \
ECMP나 링크 묶음으로 탐침마다 다른 경로를 탄 것이다. 이 경우 홉 사이의 지연 비교는 의미가 없을 수 있다. Paris traceroute나 `mtr --udp --port` 로 흐름을 고정해 다시 측정한다.

*Q3. ping RTT가 1 ms인데 애플리케이션 응답은 200 ms다. 망 문제인가?* \
대개 아니다. 망 RTT가 1 ms면 TCP 핸드셰이크와 데이터 전송의 망 지연은 수 ms 이내다. 남은 시간은 서버 처리, DNS 지연, TLS 핸드셰이크, Nagle–Delayed ACK 상호작용(12장) 같은 종단 요인이다. `curl -w` 의 단계별 시간(16장)으로 분해하면 책임 소재가 분명해진다.

*Q4. IPv6에서 ARP를 쓰지 않는데 왜 이더넷 스위치가 여전히 브로드캐스트를 처리하나?* \
멀티캐스트 프레임은 MLD 스누핑을 하지 않는 스위치에서 브로드캐스트처럼 플러딩된다. 또한 같은 망의 IPv4 ARP, DHCP, 각종 디스커버리 프로토콜(mDNS, SSDP, LLMNR)이 브로드캐스트·멀티캐스트를 계속 만든다. 대규모 L2에서 이 트래픽을 줄이는 것이 VLAN 분할과 EVPN ARP 억제의 목적이다.

*Q5. ICMP Echo를 막으면 보안이 좋아지나?* \
스캐너가 호스트 존재를 확인하는 한 가지 방법을 막을 뿐이다. TCP SYN 스캔이나 ARP 스캔(같은 링크)으로 쉽게 대체된다. 인터넷 경계에서 Echo를 제한하는 것은 합리적이지만, 내부망의 진단 능력을 희생하면서까지 일괄 차단할 이유는 크지 않다.

== 핵심 용어

#table(
  columns: (auto, 1fr),
  [용어], [정의],
  [GARP], [자기 IP에 대한 ARP로 MAC 변경을 알림. 페일오버 핵심],
  [Proxy ARP], [라우터가 다른 서브넷 주소에 대신 응답],
  [NUD], [IPv6 이웃 도달성 감지],
  [DAI], [DHCP Snooping 바인딩으로 ARP를 검증하는 스위치 기능],
  [RA Guard], [접근 포트에서 RA를 차단하는 스위치 기능],
  [Paris traceroute], [흐름 식별자를 고정해 ECMP 혼선을 피하는 traceroute],
  [CoPP], [제어 평면으로 향하는 트래픽을 분류·속도 제한하는 정책],
)

== 요약

- ARP는 IP→MAC 해석을 브로드캐스트 요청·유니캐스트 응답으로 수행하며, GARP는 페일오버의 핵심이다.
- ICMP는 오류 보고와 진단의 기반이다. traceroute 중간 홉의 손실은 대개 속도 제한일 뿐이다.
- IPv6에서는 NDP가 주소 해석·라우터 발견·DAD를 맡으며, ICMPv6 없이는 IPv6가 작동하지 않는다.
- ARP와 NDP는 인증이 없으므로 접근 스위치의 DAI·RA Guard·SAVI로 보호하고, MAC 변동과 비정상 ICMP를 감시한다.

#exercises(
  [호스트 10.1.1.10/24가 10.1.2.5로 패킷을 보낼 때 ARP 요청의 Target IP는 무엇인가? 마스크가 /16으로 잘못 설정되어 있다면 어떻게 되는가?],
  [mtr 결과에서 중간 홉 손실과 실제 경로 손실을 구별하는 기준을 설명하라.],
  [IPv6 주소 `2001:db8::abcd:1234` 의 solicited-node 멀티캐스트 주소를 구하라.],
  [NDP 메시지의 Hop Limit 255 검사가 막는 공격과 막지 못하는 공격을 각각 하나씩 들어라.],
  [ICMP 터널링을 탐지하기 위한 NetFlow/패킷 기반 지표 세 가지를 제안하라.],
)
