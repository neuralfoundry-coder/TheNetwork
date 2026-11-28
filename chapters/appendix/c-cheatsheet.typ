#import "common.typ": *
#show: appendix.with("C")
= 명령어 치트시트

이 부록은 본문에서 다룬 도구들의 자주 쓰는 명령을 한곳에 모은 참조표다. 각 표는 "무엇을 확인하려는가"를 기준으로 묶었으며, 옵션은 실무에서 가장 흔한 형태만 실었다. 플랫폼·버전에 따라 출력 형식이나 일부 옵션이 다를 수 있으므로, 처음 쓰는 명령은 반드시 `man` 페이지나 벤더 문서로 확인하고, 운영 장비에서 `debug` 계열이나 설정 변경 명령을 실행할 때는 영향 범위를 먼저 따져 보기 바란다. 표 안의 `<IF>`, `<IP>` 같은 꺾쇠 표기는 실제 값으로 바꿔 넣을 자리다.

#set text(8.8pt)
#let cmd(..rows) = table(
  columns: (52%, 1fr),
  inset: (x: 5pt, y: 3.5pt),
  stroke: 0.4pt + luma(180),
  [*명령*], [*설명*],
  ..rows,
)

== Linux `ip` (iproute2)

=== 주소와 링크

#cmd(
  [`ip -br addr`], [모든 인터페이스의 주소를 한 줄씩 간략히 표시],
  [`ip -c addr show dev eth0`], [특정 인터페이스 주소를 색상과 함께 상세 표시],
  [`ip addr add 10.0.0.5/24 dev eth0`], [IPv4 주소 추가(재부팅 시 사라짐)],
  [`ip addr del 10.0.0.5/24 dev eth0`], [주소 삭제],
  [`ip addr flush dev eth0`], [인터페이스의 모든 주소 제거],
  [`ip -6 addr show scope global`], [전역 범위 IPv6 주소만 표시],
  [`ip -br link`], [링크 상태(UP/DOWN)와 MAC을 간략히 표시],
  [`ip -s -s link show eth0`], [송수신 통계와 오류·드롭 카운터 상세 표시],
  [`ip link set eth0 up` / `down`], [인터페이스 활성화·비활성화],
  [`ip link set eth0 mtu 9000`], [MTU 변경(점보 프레임)],
  [`ip link set eth0 address 02:00:00:00:00:01`], [MAC 주소 변경],
  [`ip link add br0 type bridge`], [리눅스 브리지 생성],
  [`ip link set eth1 master br0`], [인터페이스를 브리지 포트로 편입],
  [`ip link add link eth0 name eth0.100 type vlan id 100`], [802.1Q VLAN 하위 인터페이스 생성],
  [`ip link add veth0 type veth peer name veth1`], [veth 쌍 생성(컨테이너 연결용)],
  [`ip link add vx0 type vxlan id 42 dstport 4789 remote 192.0.2.2 dev eth0`], [VXLAN 터널 인터페이스 생성],
  [`ip link add bond0 type bond mode 802.3ad`], [LACP 본딩 인터페이스 생성],
  [`ip -d link show vx0`], [드라이버·터널 파라미터 등 상세 속성 표시],
  [`ip monitor link addr route`], [링크·주소·경로 변경 이벤트 실시간 감시],
)

=== 라우팅과 정책 라우팅

#cmd(
  [`ip route`], [메인 라우팅 테이블 표시],
  [`ip route get 8.8.8.8`], [특정 목적지로 실제 선택되는 경로·소스 주소 확인],
  [`ip route get 8.8.8.8 from 10.0.0.5 iif eth1`], [소스·입력 인터페이스를 지정한 경로 조회(정책 라우팅 검증)],
  [`ip route add 10.10.0.0/16 via 10.0.0.1 dev eth0`], [정적 경로 추가],
  [`ip route replace default via 10.0.0.254`], [기본 경로를 추가하거나 교체],
  [`ip route add 10.20.0.0/16 nexthop via 10.0.0.1 nexthop via 10.0.0.2`], [ECMP 다중 경로 추가],
  [`ip route add blackhole 203.0.113.0/24`], [블랙홀 경로(패킷 폐기)],
  [`ip route show table all`], [모든 테이블(local, main, 사용자 정의)의 경로 표시],
  [`ip route show table local`], [로컬·브로드캐스트 주소용 local 테이블 확인],
  [`ip -6 route`], [IPv6 라우팅 테이블],
  [`ip rule`], [정책 라우팅 규칙 목록(우선순위 순)],
  [`ip rule add from 10.1.0.0/16 table 100 pref 1000`], [소스 기반 규칙 추가],
  [`ip rule add fwmark 0x1 table 200`], [방화벽 마크 기반 규칙 추가],
  [`ip route add default via 192.0.2.1 table 100`], [사용자 정의 테이블에 경로 추가],
  [`ip route flush cache`], [경로 캐시 비우기(구형 커널 호환)],
)

=== 이웃 테이블과 네임스페이스

#cmd(
  [`ip neigh`], [ARP·NDP 이웃 테이블 표시(REACHABLE, STALE, FAILED 등 상태 포함)],
  [`ip neigh show dev eth0 nud failed`], [해석 실패한 이웃만 표시],
  [`ip neigh add 10.0.0.9 lladdr 02:00:00:00:00:09 dev eth0 nud permanent`], [정적 ARP 항목 추가],
  [`ip neigh flush dev eth0`], [이웃 캐시 비우기],
  [`ip -s neigh`], [이웃 항목별 사용·확인 시각 통계],
  [`ip netns add red`], [네트워크 네임스페이스 생성],
  [`ip netns list`], [네임스페이스 목록],
  [`ip link set veth1 netns red`], [인터페이스를 네임스페이스로 이동],
  [`ip netns exec red ip addr`], [네임스페이스 안에서 명령 실행],
  [`ip netns exec red bash`], [네임스페이스 안의 셸 진입],
  [`ip netns identify <PID>`], [프로세스가 속한 네임스페이스 이름 확인],
  [`nsenter -t <PID> -n ip addr`], [컨테이너 프로세스의 네트워크 네임스페이스에 진입],
  [`ip -n red route`], [`-n` 옵션으로 네임스페이스 지정 단축형],
  [`bridge fdb show br br0`], [브리지 MAC 학습 테이블(FDB) 표시],
  [`bridge vlan show`], [브리지 포트별 VLAN 설정 표시],
)

== 소켓 상태: `ss`

#cmd(
  [`ss -tulpn`], [수신 대기 중인 TCP/UDP 소켓과 프로세스(숫자 주소)],
  [`ss -tan`], [모든 TCP 소켓과 상태],
  [`ss -s`], [소켓 상태별 요약 통계],
  [`ss -ti`], [TCP 내부 정보: cwnd, rtt, rto, retrans, 혼잡 제어 알고리즘 등],
  [`ss -tm`], [소켓 메모리(skmem) 사용량],
  [`ss -tn state established`], [ESTABLISHED 상태만 필터],
  [`ss -tn state time-wait | wc -l`], [TIME-WAIT 소켓 수 세기],
  [`ss -tn 'dport = :443'`], [목적지 포트가 443인 연결],
  [`ss -tn 'sport = :22 and dst 10.0.0.0/8'`], [소스 포트와 목적지 대역 결합 필터],
  [`ss -tn '( dport = :80 or dport = :443 )'`], [괄호를 이용한 OR 필터],
  [`ss -ltn`], [LISTEN 소켓의 Recv-Q(대기 큐 길이)·Send-Q(backlog 한도) 확인],
  [`ss -K dst 10.0.0.9`], [조건에 맞는 소켓 강제 종료(커널 지원 필요)],
  [`ss -xp`], [유닉스 도메인 소켓과 소유 프로세스],
  [`ss -E`], [소켓 생성·종료 이벤트 실시간 감시],
  [`ss -tnoi`], [타이머(재전송·keepalive) 정보 포함],
)

== 패킷 캡처: `tcpdump`

=== 기본 옵션

#cmd(
  [`tcpdump -D`], [캡처 가능한 인터페이스 목록],
  [`tcpdump -i eth0 -nn`], [이름·포트 해석 없이 캡처],
  [`tcpdump -i any -nn -c 100`], [모든 인터페이스에서 100개만 캡처],
  [`tcpdump -i eth0 -w out.pcap`], [파일로 저장(Wireshark 분석용)],
  [`tcpdump -r out.pcap -nn`], [저장된 파일 읽기],
  [`tcpdump -i eth0 -s 128 -w hdr.pcap`], [snaplen 128바이트로 헤더 위주 저장],
  [`tcpdump -i eth0 -w 'cap-%H%M.pcap' -G 300 -W 12`], [5분마다 파일 순환, 최대 12개],
  [`tcpdump -i eth0 -w cap.pcap -C 100 -W 10`], [100MB 단위 링 버퍼],
  [`tcpdump -e`], [이더넷 헤더(MAC, VLAN 태그) 표시],
  [`tcpdump -v` / `-vv` / `-vvv`], [상세도 증가(TTL, IP ID, 옵션 등)],
  [`tcpdump -X` / `-A`], [페이로드를 hex와 ASCII로 / ASCII로 표시],
  [`tcpdump -tttt`], [사람이 읽기 쉬운 날짜·시각 타임스탬프],
  [`tcpdump -ttt`], [직전 패킷과의 시간 차 표시],
  [`tcpdump -Q in` / `-Q out`], [수신 또는 송신 방향만 캡처],
  [`tcpdump -l | tee log.txt`], [줄 버퍼링으로 파이프에 실시간 전달],
  [`tcpdump -i eth0 -nn -d 'tcp port 80'`], [필터를 컴파일한 BPF 명령어 출력],
)

=== BPF 캡처 필터 표현식

#cmd(
  [`host 10.0.0.5`], [송신 또는 수신 주소가 일치],
  [`src host 10.0.0.5` / `dst host 10.0.0.5`], [방향을 지정한 주소 일치],
  [`net 10.0.0.0/8`], [네트워크 대역 일치],
  [`port 53` / `portrange 8000-8100`], [포트 또는 포트 범위],
  [`tcp`, `udp`, `icmp`, `icmp6`, `arp`], [프로토콜 지정],
  [`ip6` / `ip`], [IPv6 / IPv4 패킷만],
  [`ether host 02:00:00:00:00:01`], [MAC 주소 일치],
  [`vlan 100 and tcp`], [VLAN 100 태그 패킷(이후 조건은 태그 뒤 헤더에 적용)],
  [`not port 22`], [SSH 제외(원격 접속 중 캡처 시 필수)],
  [`host 10.0.0.5 and (port 80 or port 443)`], [괄호로 조건 결합(셸에서는 따옴표로 감쌀 것)],
  [`tcp[tcpflags] & tcp-syn != 0`], [SYN 플래그가 설정된 세그먼트],
  [`tcp[tcpflags] & (tcp-syn|tcp-ack) == tcp-syn`], [순수 SYN(연결 시도)만],
  [`tcp[tcpflags] & tcp-rst != 0`], [RST 세그먼트],
  [`tcp[13] & 0x02 != 0`], [플래그 바이트 오프셋으로 SYN 검사(동일 의미)],
  [`icmp[icmptype] == icmp-unreach`], [ICMP 목적지 도달 불가 메시지],
  [`icmp[icmptype] == 3 and icmp[icmpcode] == 4`], [Fragmentation Needed(PMTUD 문제 추적)],
  [`ip[6:2] & 0x1fff != 0 or ip[6] & 0x20 != 0`], [IPv4 단편화 패킷],
  [`greater 1400` / `less 100`], [패킷 길이 조건],
  [`udp port 4789`], [VXLAN 캡슐화 트래픽],
  [`tcp port 443 and (tcp[((tcp[12] & 0xf0) >> 2)] = 0x16)`], [TLS 핸드셰이크 레코드(Content Type 22)],
  [`udp port 443`], [QUIC/HTTP3 트래픽],
  [`ether broadcast` / `multicast`], [브로드캐스트·멀티캐스트 프레임],
)

== 패킷 필터: nftables와 iptables

=== `nft`

#cmd(
  [`nft list ruleset`], [전체 규칙셋 표시],
  [`nft -a list ruleset`], [규칙별 핸들 번호 포함(삭제 시 필요)],
  [`nft list tables`], [테이블 목록],
  [`nft add table inet filter`], [IPv4·IPv6 공용 inet 테이블 생성],
  [`nft add chain inet filter input '{ type filter hook input priority 0; policy drop; }'`], [기본 정책 drop인 input 체인 생성],
  [`nft add rule inet filter input ct state established,related accept`], [기존 연결의 응답 트래픽 허용],
  [`nft add rule inet filter input iif lo accept`], [루프백 허용],
  [`nft add rule inet filter input tcp dport '{ 22, 80, 443 }' accept`], [익명 집합으로 여러 포트 허용],
  [`nft add rule inet filter input ip saddr 192.0.2.0/24 counter drop`], [특정 대역 차단과 카운터],
  [`nft insert rule inet filter input position 5 tcp dport 8080 accept`], [핸들 5 앞에 규칙 삽입],
  [`nft delete rule inet filter input handle 7`], [핸들로 규칙 삭제],
  [`nft add set inet filter blk '{ type ipv4_addr; flags interval; }'`], [대역을 담을 명명 집합 생성],
  [`nft add element inet filter blk '{ 198.51.100.0/24 }'`], [집합에 원소 추가],
  [`nft add rule inet filter input ip saddr @blk drop`], [명명 집합 참조 규칙],
  [`nft add table ip nat`], [NAT 테이블 생성],
  [`nft add chain ip nat post '{ type nat hook postrouting priority 100; }'`], [SNAT용 postrouting 체인],
  [`nft add rule ip nat post oifname eth0 masquerade`], [마스커레이드(동적 SNAT)],
  [`nft add rule ip nat pre tcp dport 8080 dnat to 10.0.0.10:80`], [포트 포워딩(DNAT, prerouting 체인 필요)],
  [`nft add rule inet filter input meta nftrace set 1`], [패킷 추적 표시 설정],
  [`nft monitor trace`], [추적 표시된 패킷의 규칙 평가 경로 실시간 출력],
  [`nft -f /etc/nftables.conf`], [파일에서 규칙셋을 원자적으로 적용],
  [`nft flush ruleset`], [모든 규칙 삭제(원격 작업 시 주의)],
)

=== `iptables` (레거시) 및 conntrack

#cmd(
  [`iptables -L -n -v --line-numbers`], [filter 테이블 규칙과 패킷·바이트 카운터],
  [`iptables -t nat -L -n -v`], [NAT 테이블 표시],
  [`iptables -S`], [규칙을 명령 형태로 출력],
  [`iptables -A INPUT -p tcp --dport 22 -j ACCEPT`], [체인 끝에 규칙 추가],
  [`iptables -I INPUT 1 -s 192.0.2.9 -j DROP`], [1번 위치에 규칙 삽입],
  [`iptables -D INPUT 3`], [번호로 규칙 삭제],
  [`iptables -A INPUT -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT`], [상태 기반 허용],
  [`iptables -P INPUT DROP`], [체인 기본 정책 설정],
  [`iptables -t nat -A POSTROUTING -o eth0 -j MASQUERADE`], [마스커레이드],
  [`iptables -t nat -A PREROUTING -p tcp --dport 8080 -j DNAT --to-destination 10.0.0.10:80`], [DNAT 포트 포워딩],
  [`iptables -t raw -A PREROUTING -p tcp --dport 80 -j TRACE`], [규칙 평가 추적(로그는 nft monitor trace 또는 dmesg)],
  [`iptables-save` / `iptables-restore`], [규칙 저장·복원],
  [`iptables -V`], [백엔드 확인: (nf_tables) 또는 (legacy)],
  [`iptables-translate -A INPUT -p tcp --dport 22 -j ACCEPT`], [iptables 규칙을 nft 문법으로 변환],
  [`conntrack -L`], [연결 추적 테이블 목록],
  [`conntrack -L -p tcp --dport 443`], [조건별 conntrack 항목],
  [`conntrack -S`], [CPU별 conntrack 통계(insert_failed, drop 등)],
  [`conntrack -E`], [연결 추적 이벤트 실시간 감시],
  [`conntrack -D -s 10.0.0.9`], [특정 항목 삭제(NAT 변경 후 정리)],
)

== NIC 진단: `ethtool`

#cmd(
  [`ethtool eth0`], [링크 속도, 듀플렉스, 자동 협상, 링크 감지 상태],
  [`ethtool -i eth0`], [드라이버 이름·버전, 펌웨어, 버스 주소],
  [`ethtool -S eth0`], [드라이버별 상세 통계(rx_missed, crc 오류, 큐별 카운터)],
  [`ethtool -k eth0`], [오프로드 기능 상태(TSO, GSO, GRO, LRO, 체크섬)],
  [`ethtool -K eth0 gro off tso off`], [오프로드 끄기(캡처·디버깅 시 유용)],
  [`ethtool -g eth0`], [링 버퍼 현재값과 최댓값],
  [`ethtool -G eth0 rx 4096 tx 4096`], [링 버퍼 크기 조정],
  [`ethtool -l eth0` / `-L eth0 combined 8`], [큐(채널) 수 확인 / 변경],
  [`ethtool -c eth0` / `-C eth0 rx-usecs 50`], [인터럽트 병합(coalescing) 확인 / 조정],
  [`ethtool -a eth0` / `-A eth0 rx off tx off`], [이더넷 흐름 제어(PAUSE) 확인 / 설정],
  [`ethtool -x eth0`], [RSS 해시 키와 간접 테이블],
  [`ethtool -n eth0`], [ntuple 흐름 분류 규칙],
  [`ethtool -m eth0`], [SFP/QSFP 모듈 정보와 광 수신 세기(DOM)],
  [`ethtool -T eth0`], [하드웨어 타임스탬핑(PTP) 지원 여부],
  [`ethtool --show-fec eth0`], [FEC 모드 확인],
  [`ethtool -s eth0 speed 1000 duplex full autoneg off`], [속도·듀플렉스 강제 설정],
  [`ethtool -p eth0 10`], [포트 LED를 10초간 깜빡여 물리 위치 확인],
)

== 커널 네트워크 파라미터: `sysctl`

#cmd(
  [`sysctl -a | grep net.ipv4`], [IPv4 관련 파라미터 전체 확인],
  [`sysctl -w net.ipv4.ip_forward=1`], [IPv4 포워딩(라우터 동작) 활성화],
  [`net.ipv6.conf.all.forwarding`], [IPv6 포워딩],
  [`net.ipv4.conf.all.rp_filter`], [역경로 필터: 0 끔, 1 엄격, 2 느슨(비대칭 경로에서 주의)],
  [`net.ipv4.tcp_congestion_control`], [혼잡 제어 알고리즘(cubic, bbr 등)],
  [`net.ipv4.tcp_available_congestion_control`], [사용 가능한 알고리즘 목록(읽기 전용)],
  [`net.core.default_qdisc`], [기본 큐 규칙(fq, fq_codel); BBR은 fq 권장],
  [`net.core.somaxconn`], [listen backlog 상한],
  [`net.ipv4.tcp_max_syn_backlog`], [SYN 대기 큐 크기],
  [`net.ipv4.tcp_syncookies`], [SYN 쿠키(SYN 플러드 방어)],
  [`net.core.rmem_max` / `wmem_max`], [소켓 버퍼 최대 크기(setsockopt 한도)],
  [`net.ipv4.tcp_rmem` / `tcp_wmem`], [TCP 버퍼 최소·기본·최대(자동 튜닝 범위)],
  [`net.ipv4.tcp_mtu_probing`], [PMTUD 블랙홀 대응용 MTU 탐색(1 또는 2)],
  [`net.ipv4.ip_local_port_range`], [임시(ephemeral) 포트 범위],
  [`net.ipv4.tcp_tw_reuse`], [송신 측 TIME-WAIT 소켓 재사용],
  [`net.ipv4.tcp_fin_timeout`], [FIN-WAIT-2 유지 시간],
  [`net.ipv4.tcp_keepalive_time`], [keepalive 첫 탐색까지의 유휴 시간(초)],
  [`net.ipv4.tcp_ecn`], [ECN 협상 정책],
  [`net.ipv4.tcp_fastopen`], [TCP Fast Open 클라이언트·서버 활성 비트마스크],
  [`net.core.netdev_max_backlog`], [NIC 수신 후 처리 대기 큐 길이],
  [`net.netfilter.nf_conntrack_max`], [conntrack 테이블 최대 항목 수],
  [`net.ipv4.neigh.default.gc_thresh3`], [ARP 테이블 하드 상한(대규모 L2에서 조정)],
  [`net.ipv6.conf.eth0.accept_ra`], [라우터 광고(RA) 수용 여부],
  [`net.ipv4.icmp_echo_ignore_all`], [ping 응답 끄기],
  [`sysctl -p /etc/sysctl.d/99-net.conf`], [설정 파일을 적용(영구 반영)],
)

== 경로·성능 측정: traceroute, mtr, iperf3

#cmd(
  [`traceroute -n 8.8.8.8`], [UDP 프로브로 경로 추적(이름 해석 없음)],
  [`traceroute -I 8.8.8.8`], [ICMP Echo 프로브 사용],
  [`traceroute -T -p 443 example.com`], [TCP SYN 프로브(방화벽 통과에 유리)],
  [`traceroute -6 example.com`], [IPv6 경로 추적],
  [`traceroute --mtu example.com`], [경로 MTU 탐색],
  [`tracepath -n example.com`], [권한 없이 경로와 PMTU 탐색],
  [`mtr -n example.com`], [대화형 실시간 홉별 손실·지연 통계],
  [`mtr -rwbzc 100 example.com`], [보고서 모드, 넓은 출력, 주소와 AS 번호, 100회],
  [`mtr -T -P 443 example.com`], [TCP 프로브 사용],
  [`mtr -u example.com`], [UDP 프로브 사용],
  [`iperf3 -s`], [서버 모드(기본 포트 5201)],
  [`iperf3 -c 10.0.0.5`], [기본 TCP 처리량 측정(10초)],
  [`iperf3 -c 10.0.0.5 -P 8 -t 30`], [8개 병렬 스트림, 30초],
  [`iperf3 -c 10.0.0.5 -R`], [역방향(서버가 송신)],
  [`iperf3 -c 10.0.0.5 --bidir`], [양방향 동시 측정],
  [`iperf3 -c 10.0.0.5 -u -b 500M`], [UDP 500Mbps 송신, 손실·지터 측정],
  [`iperf3 -c 10.0.0.5 -C bbr`], [혼잡 제어 알고리즘 지정(Linux)],
  [`iperf3 -c 10.0.0.5 -w 4M`], [소켓 버퍼(윈도) 크기 지정],
  [`iperf3 -c 10.0.0.5 -J`], [JSON 형식 결과],
  [`ping -M do -s 1472 10.0.0.5`], [DF 비트로 1500바이트 MTU 검증(Linux)],
)

== Windows: netsh와 PowerShell

=== 고전 명령과 netsh

#cmd(
  [`ipconfig /all`], [어댑터별 주소, DNS, DHCP, MAC 정보],
  [`ipconfig /flushdns` / `/displaydns`], [DNS 클라이언트 캐시 비우기 / 표시],
  [`ipconfig /release` / `/renew`], [DHCP 임대 반환 / 갱신],
  [`route print`], [라우팅 테이블 표시],
  [`arp -a`], [ARP 캐시 표시],
  [`netstat -ano`], [연결과 소유 PID 표시],
  [`tracert -d example.com`], [경로 추적(이름 해석 없음)],
  [`pathping example.com`], [경로 추적과 홉별 손실 통계],
  [`ping -f -l 1472 10.0.0.5`], [DF 비트 설정 MTU 확인],
  [`netsh interface ipv4 show interfaces`], [인터페이스 인덱스, MTU, 메트릭],
  [`netsh interface ipv4 set subinterface "Ethernet" mtu=1400 store=persistent`], [MTU 영구 변경],
  [`netsh interface ip set address "Ethernet" static 10.0.0.5 255.255.255.0 10.0.0.1`], [정적 IP 설정],
  [`netsh interface tcp show global`], [TCP 전역 설정(자동 튜닝, RSS 등)],
  [`netsh int tcp set global autotuninglevel=normal`], [수신 윈도 자동 튜닝 수준 설정],
  [`netsh advfirewall show allprofiles`], [방화벽 프로필 상태],
  [`netsh advfirewall firewall add rule name="web" dir=in action=allow protocol=TCP localport=443`], [인바운드 허용 규칙 추가],
  [`netsh winsock reset`], [Winsock 카탈로그 초기화(재부팅 필요)],
  [`netsh wlan show interfaces`], [무선 연결 상태, 신호 세기, 채널],
  [`netsh trace start capture=yes tracefile=c:\t.etl`], [ETW 기반 패킷 캡처 시작(`netsh trace stop` 으로 종료)],
)

=== PowerShell NetTCPIP·DnsClient

#cmd(
  [`Get-NetIPAddress -AddressFamily IPv4`], [IPv4 주소 목록],
  [`Get-NetIPConfiguration -Detailed`], [ipconfig와 유사한 통합 구성 정보],
  [`New-NetIPAddress -InterfaceAlias Ethernet -IPAddress 10.0.0.5 -PrefixLength 24 -DefaultGateway 10.0.0.1`], [정적 주소와 기본 게이트웨이 설정],
  [`Get-NetAdapter`], [어댑터 상태, 링크 속도, MAC],
  [`Get-NetAdapterStatistics`], [송수신 통계],
  [`Get-NetRoute -DestinationPrefix 0.0.0.0/0`], [기본 경로 확인],
  [`Find-NetRoute -RemoteIPAddress 8.8.8.8`], [특정 목적지에 선택되는 경로와 소스 주소],
  [`New-NetRoute -DestinationPrefix 10.10.0.0/16 -InterfaceAlias Ethernet -NextHop 10.0.0.1`], [정적 경로 추가],
  [`Get-NetNeighbor -State Reachable`], [이웃(ARP/NDP) 테이블],
  [`Test-NetConnection example.com -Port 443`], [TCP 포트 연결성 검사(TcpTestSucceeded)],
  [`Test-NetConnection example.com -TraceRoute`], [경로 추적],
  [`Test-NetConnection -ComputerName 10.0.0.5 -InformationLevel Detailed`], [상세 진단 정보],
  [`Get-NetTCPConnection -State Listen`], [수신 대기 소켓],
  [`Get-NetTCPConnection -RemotePort 443 | Select LocalPort,RemoteAddress,State,OwningProcess`], [원격 포트 기준 연결과 PID],
  [`Get-NetUDPEndpoint`], [UDP 엔드포인트],
  [`Resolve-DnsName example.com -Type AAAA`], [AAAA 레코드 질의],
  [`Resolve-DnsName example.com -Server 1.1.1.1 -DnsOnly`], [특정 서버에 질의, hosts·LLMNR 제외],
  [`Resolve-DnsName example.com -Type MX -NoHostsFile`], [MX 레코드, hosts 파일 무시],
  [`Get-DnsClientCache` / `Clear-DnsClientCache`], [DNS 캐시 표시 / 삭제],
  [`Get-DnsClientServerAddress`], [인터페이스별 DNS 서버],
  [`Get-NetFirewallRule -Enabled True | Where Direction -eq Inbound`], [활성 인바운드 방화벽 규칙],
  [`Get-NetTCPSetting`], [TCP 설정 템플릿(혼잡 제어, RTO 등)],
)

=== pktmon (Windows 10 1809 이상)

#cmd(
  [`pktmon filter add -p 443`], [포트 443 캡처 필터 추가],
  [`pktmon filter add -i 10.0.0.5 -t TCP`], [IP와 프로토콜 필터],
  [`pktmon filter list` / `remove`], [필터 확인 / 전체 제거],
  [`pktmon start --capture --pkt-size 0`], [전체 패킷 캡처 시작(크기 제한 없음)],
  [`pktmon start --capture --comp nics`], [물리 NIC 구성요소에서만 캡처],
  [`pktmon list`], [패킷 경로상의 구성요소(드라이버, vSwitch) 목록],
  [`pktmon counters`], [구성요소별 패킷·드롭 카운터 실시간 확인],
  [`pktmon stop`], [캡처 종료(PktMon.etl 생성)],
  [`pktmon etl2txt PktMon.etl`], [ETL을 텍스트로 변환],
  [`pktmon etl2pcap PktMon.etl -o out.pcapng`], [Wireshark용 pcapng 변환],
)

== Cisco IOS / IOS-XE

=== 인터페이스와 L2

#cmd(
  [`show ip interface brief`], [인터페이스별 주소와 상태 요약],
  [`show interfaces Gi1/0/1`], [상세 상태, 오류 카운터(CRC, input errors, drops), 부하],
  [`show interfaces status`], [스위치 포트 상태, VLAN, 듀플렉스, 속도],
  [`show interfaces counters errors`], [포트별 오류 카운터 표],
  [`show interfaces trunk`], [트렁크 포트, 허용·활성 VLAN],
  [`show interfaces Gi1/0/1 switchport`], [포트 모드와 access·native VLAN],
  [`show interfaces transceiver detail`], [광 모듈 수신·송신 세기],
  [`show etherchannel summary`], [포트 채널 구성 상태와 플래그],
  [`show lacp neighbor`], [LACP 상대 정보],
  [`show vlan brief`], [VLAN 목록과 소속 포트],
  [`show mac address-table dynamic vlan 10`], [VLAN별 동적 MAC 학습 테이블],
  [`show mac address-table address 0011.2233.4455`], [MAC이 학습된 포트 찾기],
  [`show spanning-tree summary`], [STP 모드와 VLAN별 상태 요약],
  [`show spanning-tree vlan 10`], [루트 브리지, 포트 역할·상태, 비용],
  [`show spanning-tree root`], [VLAN별 루트 브리지와 루트 포트],
  [`show spanning-tree detail | include ieee|occurr|from|is exec`], [토폴로지 변경(TCN) 발생 위치와 횟수 추적],
  [`show spanning-tree inconsistentports`], [루프 가드·루트 가드로 차단된 포트],
  [`show cdp neighbors detail` / `show lldp neighbors detail`], [인접 장비 정보],
  [`show arp` / `show ip arp vlan 10`], [ARP 테이블],
  [`clear counters Gi1/0/1`], [인터페이스 카운터 초기화],
)

=== L3 라우팅, OSPF, BGP

#cmd(
  [`show ip route`], [IPv4 라우팅 테이블],
  [`show ip route 10.1.1.0 255.255.255.0 longer-prefixes`], [해당 대역에 포함되는 경로 모두],
  [`show ip route vrf CUST-A`], [VRF별 라우팅 테이블],
  [`show ip route summary`], [프로토콜별 경로 개수],
  [`show ip protocols`], [동작 중인 라우팅 프로토콜과 재분배 설정],
  [`show ip ospf neighbor`], [OSPF 이웃 상태(FULL, 2WAY 등)],
  [`show ip ospf interface brief`], [OSPF 인터페이스, 영역, 비용, 상태(DR/BDR)],
  [`show ip ospf database`], [LSDB 요약(유형별 LSA)],
  [`show ip ospf database router 1.1.1.1`], [특정 라우터 LSA 상세],
  [`show ip ospf statistics`], [SPF 실행 횟수와 시간],
  [`show ip bgp summary`], [BGP 이웃 상태, 수신 접두사 수, Up/Down 시간],
  [`show bgp ipv4 unicast 203.0.113.0/24`], [접두사의 모든 경로와 속성, 최적 경로],
  [`show ip bgp neighbors 192.0.2.1 advertised-routes`], [이웃에 광고한 경로],
  [`show ip bgp neighbors 192.0.2.1 received-routes`], [수신 경로(soft-reconfiguration inbound 필요)],
  [`show ip bgp neighbors 192.0.2.1 routes`], [이웃에게서 받아 정책 통과한 경로],
  [`show bgp ipv4 unicast regexp _65001$`], [AS 경로 정규식 필터],
  [`clear ip bgp 192.0.2.1 soft in`], [세션 리셋 없이 인바운드 정책 재적용],
  [`show ip bgp vpnv4 all summary`], [MPLS L3VPN VPNv4 이웃 요약],
  [`show route-map` / `show ip prefix-list`], [정책 객체 확인],
  [`show bfd neighbors`], [BFD 세션 상태],
  [`show standby brief` / `show vrrp brief`], [HSRP / VRRP 상태],
)

=== CEF, MPLS, 진단

#cmd(
  [`show ip cef 10.1.1.1 detail`], [실제 포워딩 엔트리(FIB)와 출구 인접],
  [`show ip cef exact-route 10.0.0.1 10.1.1.1`], [특정 흐름의 ECMP 선택 경로],
  [`show adjacency detail`], [인접(L2 재작성 정보) 테이블],
  [`show ip cef summary`], [FIB 항목 수 요약],
  [`show mpls interfaces`], [MPLS 활성 인터페이스],
  [`show mpls ldp neighbor`], [LDP 세션 상태],
  [`show mpls ldp bindings 10.1.1.1 32`], [접두사별 로컬·원격 레이블 바인딩],
  [`show mpls forwarding-table`], [LFIB: 입력 레이블, 출력 레이블, 동작(Pop, Swap)],
  [`show mpls traffic-eng tunnels brief`], [RSVP-TE 터널 상태],
  [`ping mpls ipv4 10.1.1.1/32`], [LSP 연결성 검사],
  [`traceroute mpls ipv4 10.1.1.1/32`], [LSP 경로 추적],
  [`show segment-routing mpls connected-prefix-sid-map`], [SR-MPLS 접두사 SID 매핑],
  [`show processes cpu sorted | exclude 0.00`], [CPU 점유 프로세스],
  [`show platform hardware fed switch active qos queue stats interface Gi1/0/1`], [Catalyst 9000(IOS XE) 하드웨어 큐 드롭. 스택이 아니면 `switch active` 생략, 다른 플랫폼은 문법이 다름],
  [`show logging | include LINK|OSPF|BGP`], [로그에서 이벤트 필터],
  [`monitor capture CAP interface Gi1/0/1 both match any start`], [IOS-XE 내장 패킷 캡처(EPC) 시작],
  [`show monitor capture CAP buffer brief`], [EPC 버퍼 요약 표시],
  [`terminal monitor`], [원격 세션에 로그·debug 출력 표시],
  [`debug ip ospf adj`], [OSPF 인접 형성 과정 디버그],
  [`debug ip bgp 192.0.2.1 updates`], [특정 이웃 BGP 업데이트 디버그],
  [`debug ip packet 100 detail`], [ACL 100에 일치하는 패킷 디버그(CPU 처리 패킷만, 주의)],
  [`undebug all`], [모든 debug 중지(반드시 기억할 것)],
  [`show running-config | section router bgp`], [설정 일부 섹션만 표시],
)

== Juniper Junos

#cmd(
  [`show interfaces terse`], [인터페이스 상태와 주소 요약],
  [`show interfaces ge-0/0/0 extensive`], [오류, 큐, 광 정보 등 전체 상세],
  [`show interfaces diagnostics optics ge-0/0/0`], [광 모듈 수신·송신 세기],
  [`show route`], [모든 라우팅 테이블(inet.0, inet6.0 등)],
  [`show route 10.1.1.0/24 detail`], [접두사 상세, 활성 경로와 비활성 이유],
  [`show route protocol bgp table inet.0`], [프로토콜·테이블 지정 조회],
  [`show route forwarding-table destination 10.1.1.1`], [PFE에 설치된 포워딩 엔트리],
  [`show route advertising-protocol bgp 192.0.2.1`], [BGP 이웃에 광고한 경로],
  [`show route receive-protocol bgp 192.0.2.1`], [BGP 이웃에서 받은 경로],
  [`show route table mpls.0`], [MPLS 레이블 테이블],
  [`show bgp summary`], [BGP 이웃 요약],
  [`show bgp neighbor 192.0.2.1`], [이웃 상세(상태, 타이머, 오류)],
  [`show ospf neighbor`], [OSPF 이웃],
  [`show ospf interface`], [OSPF 인터페이스와 DR 상태],
  [`show ospf database`], [OSPF LSDB],
  [`show isis adjacency`], [IS-IS 인접],
  [`show mpls lsp` / `show ldp session`], [MPLS LSP / LDP 세션 상태],
  [`show lldp neighbors`], [LLDP 인접 장비],
  [`show ethernet-switching table`], [MAC 학습 테이블(EX/QFX)],
  [`show log messages | match SNMP_TRAP_LINK`], [로그 필터],
  [`monitor traffic interface ge-0/0/0 no-resolve`], [RE로 향하는 트래픽 캡처(tcpdump 유사)],
  [`... | display set`], [설정을 set 명령 형태로 표시],
  [`... | no-more`], [페이지 나누기 없이 전체 출력],
  [`configure` / `configure private`], [설정 모드 진입 / 개인 후보 설정],
  [`set protocols bgp group EXT neighbor 192.0.2.1 peer-as 65001`], [계층형 set 문법 예],
  [`show | compare`], [후보 설정과 활성 설정의 차이],
  [`commit check`], [적용 없이 문법·의미 검증],
  [`commit confirmed 5`], [5분 내 재확인 commit 없으면 자동 롤백],
  [`commit comment "maint-123"`], [주석과 함께 커밋],
  [`rollback 1`], [직전 커밋 설정을 후보로 불러오기(이후 commit 필요)],
  [`show system commit`], [커밋 이력],
  [`run show route`], [설정 모드에서 운영 명령 실행],
)

== Arista EOS

#cmd(
  [`show interfaces status`], [포트 상태, VLAN, 속도],
  [`show interfaces counters errors`], [포트별 오류 카운터],
  [`show interfaces counters rates`], [포트별 실시간 처리율],
  [`show ip route`], [라우팅 테이블(IOS와 유사한 문법)],
  [`show ip bgp summary`], [BGP 이웃 요약],
  [`show bgp evpn summary`], [EVPN 주소 체계 이웃 요약],
  [`show bgp evpn route-type mac-ip`], [EVPN 타입 2(MAC/IP) 경로],
  [`show vxlan vtep` / `show vxlan address-table`], [원격 VTEP / VXLAN MAC 테이블],
  [`show mlag` / `show mlag interfaces`], [MLAG 피어 상태와 포트],
  [`show lldp neighbors`], [LLDP 인접 장비],
  [`show port-channel dense`], [포트 채널 요약],
  [`show hardware counter drop`], [ASIC 드롭 카운터],
  [`show queue-monitor length`], [LANZ 큐 길이 모니터링(마이크로버스트 탐지)],
  [`show running-config diffs`], [저장된 설정 대비 변경점],
  [`configure session s1` / `commit timer 00:05:00`], [세션 기반 설정과 자동 롤백 타이머],
  [`show ... | json`], [모든 show 출력을 JSON으로(자동화의 기반)],
  [`bash`], [기반 Linux 셸 진입(`ip`, `tcpdump` 사용 가능)],
  [`bash timeout 10 sudo tcpdump -i et1 -nn`], [CPU로 향하는 패킷 캡처],
  [`tcpdump interface Ethernet1`], [EOS CLI 내장 tcpdump],
  [`management api http-commands` / `no shutdown`], [eAPI(JSON-RPC over HTTPS) 활성화],
  [`show management api http-commands`], [eAPI 상태와 수신 URL],
)

eAPI는 `/command-api` 엔드포인트에 JSON-RPC `runCmds` 메서드로 CLI 명령 배열을 보내고 구조화된 JSON 결과를 받는다. 예컨대 요청 본문의 `params` 에 `{"version": 1, "cmds": ["show version"], "format": "json"}` 을 넣는다. 설정 변경도 `enable`, `configure` 명령을 같은 배열에 순서대로 넣어 수행할 수 있으며, `format` 을 `text` 로 주면 사람이 읽는 출력을 받는다.

== DNS와 애플리케이션 계층: dig, curl, openssl, nc

=== `dig` / `drill`

#cmd(
  [`dig example.com`], [기본 A 레코드 질의(시스템 리졸버)],
  [`dig +short example.com AAAA`], [결과 값만 간략히],
  [`dig @1.1.1.1 example.com MX`], [특정 서버에 MX 질의],
  [`dig +trace example.com`], [루트부터 위임 경로를 따라 반복 질의],
  [`dig +norecurse @a.gtld-servers.net example.com NS`], [재귀 없이 권한 서버의 위임 응답 확인],
  [`dig -x 8.8.8.8`], [역방향(PTR) 질의],
  [`dig +dnssec example.com`], [DNSSEC 레코드(RRSIG) 포함, AD 플래그 확인],
  [`dig example.com DS +cd`], [검증 비활성(CD)으로 DS 레코드 질의],
  [`dig +tcp example.com`], [TCP로 질의],
  [`dig +https @1.1.1.1 example.com`], [DNS over HTTPS(BIND 9.18 이상, 기본 경로 `/dns-query`)],
  [`dig +tls @1.1.1.1 example.com`], [DNS over TLS],
  [`dig +nsid +bufsize=1232 @ns1.example.com example.com`], [EDNS 버퍼 크기 지정과 서버 식별(NSID)],
  [`dig +subnet=203.0.113.0/24 @8.8.8.8 example.com`], [EDNS Client Subnet 지정(GeoDNS 검증)],
  [`dig example.com SOA +multiline`], [SOA를 여러 줄로 읽기 쉽게],
  [`dig AXFR example.com @ns1.example.com`], [존 전송 시도(허용 여부 점검)],
  [`dig +noall +answer +ttlunits example.com`], [응답 섹션만, TTL을 단위로 표시],
  [`drill -T example.com`], [ldns의 drill로 위임 추적],
  [`drill -S example.com`], [DNSSEC 신뢰 체인 추적],
  [`kdig +quic @dns.example example.com`], [Knot kdig로 DNS over QUIC 질의(QUIC 지원 빌드 필요)],
)

=== `curl`

#cmd(
  [`curl -v https://example.com`], [요청·응답 헤더와 TLS 핸드셰이크 과정 표시],
  [`curl -I https://example.com`], [HEAD 요청으로 헤더만],
  [`curl -sS -o /dev/null -w '%{http_code}\n' URL`], [상태 코드만 출력],
  [`curl -w '@fmt.txt' -o /dev/null -s URL`], [파일에 정의한 형식으로 타이밍 출력],
  [`-w 'dns:%{time_namelookup} tcp:%{time_connect} tls:%{time_appconnect} ttfb:%{time_starttransfer} total:%{time_total}\n'`], [단계별 누적 소요 시간(초): DNS, TCP, TLS, 첫 바이트, 전체],
  [`-w '%{remote_ip}:%{remote_port} %{http_version}\n'`], [연결된 주소와 HTTP 버전],
  [`curl --resolve example.com:443:10.0.0.5 https://example.com`], [DNS 우회: 특정 IP로 연결하되 SNI·Host는 유지],
  [`curl --connect-to example.com:443:backend:8443 https://example.com`], [호스트·포트 쌍을 다른 대상으로 연결],
  [`curl --http2 URL` / `--http2-prior-knowledge`], [HTTP/2(ALPN) / 평문 h2c 직접 사용],
  [`curl --http3 URL`], [HTTP/3(QUIC) 시도 후 필요 시 폴백(빌드 지원 필요)],
  [`curl --http3-only URL`], [HTTP/3만 사용],
  [`curl -4` / `-6`], [IPv4 / IPv6 강제],
  [`curl -k URL`], [인증서 검증 생략(진단용, 운영 금지)],
  [`curl --cacert ca.pem --cert c.pem --key c.key URL`], [사용자 정의 CA와 클라이언트 인증서(mTLS)],
  [`curl --tlsv1.3 --tls-max 1.3 URL`], [TLS 버전 고정],
  [`curl -x http://proxy:3128 URL`], [프록시 경유],
  [`curl -H 'Host: a.example' http://10.0.0.5/`], [Host 헤더 지정(평문 HTTP 가상 호스트 시험)],
  [`curl -L --max-redirs 5 URL`], [리다이렉트 추적],
  [`curl --trace-ascii - URL`], [송수신 바이트 전체 덤프],
  [`curl -X POST -H 'Content-Type: application/json' -d '{"a":1}' URL`], [JSON POST],
  [`curl --limit-rate 1M -O URL`], [대역 제한 다운로드],
)

=== `openssl` 과 `nc`

#cmd(
  [`openssl s_client -connect example.com:443 -servername example.com`], [TLS 핸드셰이크와 인증서 체인 확인(SNI 지정)],
  [`openssl s_client -connect host:443 -showcerts </dev/null`], [서버가 보낸 모든 인증서 출력 후 종료],
  [`openssl s_client -connect host:443 -alpn h2,http/1.1`], [ALPN 협상 결과 확인],
  [`openssl s_client -connect host:443 -tls1_2` / `-tls1_3`], [특정 TLS 버전으로 시도],
  [`openssl s_client -connect host:443 -status`], [OCSP 스테이플링 응답 확인],
  [`openssl s_client -connect host:25 -starttls smtp`], [STARTTLS 프로토콜 시험],
  [`openssl s_client -connect host:443 -groups X25519MLKEM768`], [키 교환 그룹 지정(포스트 양자 하이브리드, OpenSSL 3.5 이상. 3.5부터는 지정하지 않아도 기본 1순위)],
  [`openssl x509 -in cert.pem -noout -text`], [인증서 전체 내용],
  [`openssl x509 -in cert.pem -noout -subject -issuer -dates`], [주체, 발급자, 유효 기간],
  [`openssl x509 -in cert.pem -noout -ext subjectAltName`], [SAN 확장 확인],
  [`openssl x509 -in cert.pem -noout -fingerprint -sha256`], [SHA-256 지문],
  [`openssl x509 -checkend 2592000 -in cert.pem`], [30일 내 만료 여부(종료 코드)],
  [`openssl verify -CAfile chain.pem cert.pem`], [체인 검증],
  [`openssl req -new -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -keyout k.pem -out r.csr`], [EC 키와 CSR 생성],
  [`openssl s_client -connect host:443 2>/dev/null </dev/null | openssl x509 -noout -dates`], [원격 인증서 만료일 한 줄 확인],
  [`nc -vz host 443`], [TCP 포트 개방 여부 검사],
  [`nc -vzu host 53`], [UDP 포트 검사(응답 없으면 판단 불확실)],
  [`nc -l 9000`], [포트 9000에서 수신 대기(OpenBSD nc 문법)],
  [`nc host 9000 < file`], [파일 전송],
  [`printf 'GET / HTTP/1.1\r\nHost: a\r\n\r\n' | nc host 80`], [원시 HTTP 요청 직접 송신],
  [`nc -w 3 -z host 20-30`], [포트 범위 스캔, 3초 타임아웃],
)

== Kubernetes 네트워킹

=== `kubectl`

#cmd(
  [`kubectl get pods -o wide`], [파드 IP와 배치된 노드],
  [`kubectl get svc -A`], [모든 네임스페이스의 서비스와 ClusterIP, 포트],
  [`kubectl describe svc web`], [셀렉터, 엔드포인트, 세션 어피니티 등 상세],
  [`kubectl get endpoints web`], [서비스의 백엔드 주소(레거시 Endpoints API)],
  [`kubectl get endpointslices -l kubernetes.io/service-name=web -o yaml`], [EndpointSlice와 ready·serving·terminating 조건],
  [`kubectl get ingress -A` / `kubectl get gateway,httproute -A`], [Ingress / Gateway API 리소스],
  [`kubectl get networkpolicy -A`], [네트워크 정책 목록],
  [`kubectl get nodes -o wide`], [노드 내부·외부 IP],
  [`kubectl get pod web-0 -o jsonpath='{.status.podIPs}'`], [파드의 IPv4·IPv6 주소(듀얼 스택)],
  [`kubectl port-forward svc/web 8080:80`], [로컬 8080을 서비스 80으로 포워딩],
  [`kubectl port-forward pod/web-0 --address 0.0.0.0 8080:80`], [모든 로컬 주소에서 수신],
  [`kubectl exec -it web-0 -- cat /etc/resolv.conf`], [파드의 DNS 설정(search, ndots) 확인],
  [`kubectl run tmp --rm -it --image=nicolaka/netshoot -- bash`], [netshoot 진단 파드 임시 실행],
  [`kubectl debug -it web-0 --image=nicolaka/netshoot --target=app`], [실행 중 파드에 임시 컨테이너 붙이기(같은 네트워크·프로세스 네임스페이스)],
  [`kubectl debug node/node1 -it --image=nicolaka/netshoot`], [노드 진단 파드(호스트 네트워크, 루트는 /host)],
  [`kubectl exec -it netshoot -- dig web.default.svc.cluster.local`], [클러스터 DNS 해석 확인],
  [`kubectl exec -it netshoot -- curl -sv http://web.default:80/`], [서비스 연결성 확인],
  [`kubectl exec -it netshoot -- tcpdump -i eth0 -nn port 53`], [파드 안에서 DNS 패킷 캡처],
  [`kubectl -n kube-system logs -l k8s-app=kube-dns`], [CoreDNS 로그],
  [`kubectl get events --sort-by=.lastTimestamp`], [최근 이벤트(CNI 오류 등)],
  [`kubectl get cm -n kube-system kube-proxy -o yaml`], [kube-proxy 모드(iptables, ipvs, nftables)],
)

=== Cilium과 Hubble

#cmd(
  [`cilium status --wait`], [Cilium 에이전트·오퍼레이터 상태 요약],
  [`cilium connectivity test`], [클러스터 연결성 종합 시험],
  [`cilium config view`], [현재 Cilium 설정],
  [`cilium hubble enable --ui`], [Hubble 관측성과 UI 활성화],
  [`cilium hubble port-forward`], [Hubble Relay를 로컬로 포워딩],
  [`kubectl -n kube-system exec ds/cilium -- cilium-dbg endpoint list`], [(Cilium 1.15부터 에이전트 내 CLI 이름이 `cilium` → `cilium-dbg`) 노드의 엔드포인트와 보안 ID, 정책 적용 상태],
  [`kubectl -n kube-system exec ds/cilium -- cilium-dbg service list`], [eBPF 서비스 로드밸런싱 테이블],
  [`kubectl -n kube-system exec ds/cilium -- cilium-dbg bpf lb list`], [BPF 맵의 서비스 백엔드],
  [`kubectl -n kube-system exec ds/cilium -- cilium-dbg monitor --type drop`], [노드에서 드롭되는 패킷과 이유 실시간 표시],
  [`kubectl -n kube-system exec ds/cilium -- cilium-dbg policy get`], [적용된 정책 저장소],
  [`hubble status`], [Hubble 흐름 수집 상태],
  [`hubble observe -n default --follow`], [네임스페이스 흐름 실시간 관찰],
  [`hubble observe --verdict DROPPED`], [드롭된 흐름만(정책 위반 추적)],
  [`hubble observe --pod default/web-0 --protocol tcp --port 80`], [파드·프로토콜·포트 필터],
  [`hubble observe --type l7 --protocol http`], [L7 HTTP 흐름(L7 정책 필요)],
  [`hubble observe --protocol dns`], [DNS 질의·응답 흐름],
  [`hubble observe --from-label app=fe --to-label app=be`], [레이블 기반 송신·수신 필터],
  [`hubble observe -o json`], [JSON 출력(jq로 후처리)],
)

== Wireshark 필터

Wireshark에는 두 종류의 필터가 있다. *캡처 필터*는 캡처 시점에 커널에서 BPF로 적용되며 tcpdump와 같은 문법(`tcp port 443`)을 쓰고, 버려진 패킷은 다시 볼 수 없다. *디스플레이 필터*는 이미 캡처된 패킷에 적용되는 Wireshark 고유의 문법(`tcp.port == 443`)으로, 프로토콜 해석기가 만든 수천 개의 필드를 쓸 수 있다. 같은 문법을 `tshark -Y` 에도 그대로 쓴다.

=== 문법 비교

#cmd(
  [`host 10.0.0.5` → `ip.addr == 10.0.0.5`], [캡처 필터 대 디스플레이 필터: 주소],
  [`tcp port 443` → `tcp.port == 443`], [포트],
  [`net 10.0.0.0/8` → `ip.addr == 10.0.0.0/8`], [대역],
  [`not arp` → `!arp`], [부정],
  [`ip.src == 10.0.0.5 && tcp.dstport == 443`], [논리곱(`and`)],
  [`dns || icmp`], [논리합(`or`)],
  [`tcp.port in {80 443 8080}`], [집합 소속 검사],
  [`http.host contains "example"`], [문자열 포함],
  [`http.request.uri matches "^/api/v[0-9]+"`], [정규식 일치(PCRE)],
  [`ip.addr != 10.0.0.5`], [출발지·목적지 어느 쪽도 해당 주소가 아닌 패킷. Wireshark 3.6 이전에는 의미가 달랐으므로 `!(ip.addr == 10.0.0.5)` 형태가 가장 안전],
  [`frame.time_delta_displayed > 1`], [직전 표시 패킷과 1초 이상 간격],
  [`tcp.stream eq 5`], [특정 TCP 스트림만(Follow TCP Stream과 동일)],
  [`eth.addr == 02:00:00:00:00:01`], [MAC 주소],
  [`vlan.id == 100`], [VLAN 태그],
)

=== TCP 분석 필드

#cmd(
  [`tcp.analysis.flags`], [Wireshark가 표시한 모든 TCP 이상 징후],
  [`tcp.analysis.retransmission`], [재전송],
  [`tcp.analysis.fast_retransmission`], [중복 ACK에 의한 빠른 재전송],
  [`tcp.analysis.spurious_retransmission`], [불필요한(이미 수신 확인된) 재전송],
  [`tcp.analysis.duplicate_ack`], [중복 ACK],
  [`tcp.analysis.lost_segment`], [이전 세그먼트 누락(캡처 누락 가능성 포함)],
  [`tcp.analysis.out_of_order`], [순서 뒤바뀜],
  [`tcp.analysis.zero_window`], [수신 윈도 0(수신 측 처리 지연)],
  [`tcp.analysis.window_full`], [수신 윈도를 가득 채운 송신],
  [`tcp.analysis.window_update`], [윈도 갱신],
  [`tcp.analysis.keep_alive`], [keepalive 세그먼트],
  [`tcp.analysis.ack_rtt > 0.2`], [ACK까지 RTT가 200ms 초과],
  [`tcp.analysis.bytes_in_flight > 1000000`], [전송 중 미확인 데이터가 1MB 초과],
  [`tcp.flags.syn == 1 && tcp.flags.ack == 0`], [연결 시도 SYN],
  [`tcp.flags.reset == 1`], [RST],
  [`tcp.window_size_value == 0`], [윈도 필드 0],
  [`tcp.options.sack_perm`, `tcp.options.wscale.shift`], [SACK 허용, 윈도 스케일 옵션],
  [`tcp.time_delta > 0.5`], [같은 스트림 직전 세그먼트와 0.5초 이상 간격(TCP 설정에서 타임스탬프 계산 활성 필요)],
)

=== TLS, DNS, HTTP/2, QUIC 등

#cmd(
  [`tls.handshake.type == 1`], [ClientHello],
  [`tls.handshake.type == 2`], [ServerHello],
  [`tls.handshake.type == 11`], [Certificate(TLS 1.2; 1.3에서는 암호화되어 보이지 않음)],
  [`tls.handshake.extensions_server_name == "example.com"`], [SNI 값으로 필터],
  [`tls.handshake.extensions_alpn_str == "h2"`], [ALPN 제안 값],
  [`tls.handshake.version` / `tls.handshake.extensions.supported_version`], [레거시 버전 필드 / 실제 지원 버전 확장],
  [`tls.handshake.ja4`], [JA4 클라이언트 지문(Wireshark 4.2 이상)],
  [`tls.alert_message`], [TLS 경고(핸드셰이크 실패 원인)],
  [`tls.record.content_type == 21`], [Alert 레코드],
  [`dns`], [모든 DNS 메시지],
  [`dns.flags.response == 0`], [질의만],
  [`dns.flags.rcode == 3`], [NXDOMAIN 응답],
  [`dns.flags.rcode != 0`], [오류 응답 전체],
  [`dns.qry.name == "example.com"`], [질의 이름],
  [`dns.qry.type == 28`], [AAAA 질의],
  [`dns.time > 0.5`], [응답 시간 500ms 초과],
  [`dns.flags.truncated == 1`], [TC 비트(TCP 재질의 유발)],
  [`http.request.method == "POST"`], [HTTP/1.x POST 요청],
  [`http.response.code >= 500`], [서버 오류 응답],
  [`http.time > 1`], [HTTP 응답 시간 1초 초과],
  [`http2`], [HTTP/2 프레임(복호화 또는 h2c 필요)],
  [`http2.type == 1`], [HEADERS 프레임],
  [`http2.type == 3`], [RST_STREAM 프레임],
  [`http2.type == 7`], [GOAWAY 프레임],
  [`http2.header.name == ":path"`], [의사 헤더 필드],
  [`quic`], [QUIC 패킷],
  [`quic.long.packet_type == 0`], [Initial 패킷],
  [`quic.version`], [QUIC 버전 필드],
  [`quic.frame_type == 0x1c`], [CONNECTION_CLOSE 프레임],
  [`http3`], [HTTP/3 프레임(복호화 필요)],
  [`icmp.type == 3 && icmp.code == 4`], [Fragmentation Needed],
  [`icmpv6.type == 2`], [IPv6 Packet Too Big],
  [`arp.duplicate-address-detected`], [중복 IP 탐지],
  [`dhcp.option.dhcp == 1`], [DHCP Discover],
  [`bgp.type == 2`], [BGP UPDATE 메시지],
  [`ospf.msg == 1`], [OSPF Hello],
  [`vxlan.vni == 42`], [VXLAN VNI],
  [`expert.severity >= warning`], [Expert Info 경고 이상],
)

TLS 트래픽을 복호화하려면 클라이언트를 `SSLKEYLOGFILE` 환경 변수와 함께 실행해 세션 키를 파일로 남기고, Wireshark의 Preferences → Protocols → TLS → (Pre)-Master-Secret log filename에 그 파일을 지정한다. curl, Firefox, Chrome이 이 변수를 지원하며, 같은 방법으로 HTTP/2와 QUIC/HTTP3도 해석된다. 명령행에서는 `tshark -r cap.pcapng -o tls.keylog_file:keys.log -Y http2` 형태로 쓴다.
