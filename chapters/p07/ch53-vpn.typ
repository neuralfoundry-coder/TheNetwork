#import "/style/theme.typ": *

= VPN: IPsec·WireGuard

#intro[
  - VPN의 용도 분류: 사이트 간(site-to-site), 원격 접속(remote access), 클라우드 연결
  - IPsec의 구성 요소: IKEv2, ESP, SA/SPD, 터널·전송 모드, NAT-T
  - strongSwan `swanctl.conf` 로 구성하는 경로 기반 VPN
  - WireGuard의 설계 철학, Noise IK 핸드셰이크, 암호키 라우팅
  - MTU/MSS 문제와 운영 점검 명령
  - SSL VPN 장비 취약점 동향과 포스트양자 VPN(RFC 9370, ML-KEM, Rosenpass)
]

== VPN의 세 가지 얼굴

VPN(Virtual Private Network)은 공용망 위에 사설망을 가상으로 만드는 기술의 총칭이다. 같은 단어로 불리지만 용도에 따라 요구 사항은 크게 다르다.

#table(
  columns: (auto, 1fr, 1fr, auto),
  [유형], [용도], [핵심 요구], [대표 기술],
  [사이트 간], [본사–지사, IDC–클라우드], [안정성, 대역폭, 동적 라우팅], [IPsec(IKEv2), GRE over IPsec],
  [원격 접속], [재택·출장 사용자], [사용자 인증, 단말 상태, 분할 터널], [SSL VPN, IKEv2, WireGuard],
  [클라우드 연결], [VPC 간, 온프렘–VPC], [관리형, BGP, 이중화], [클라우드 VPN 게이트웨이],
  [오버레이], [서버 간 메시, 컨테이너], [자동화, 대규모 피어], [WireGuard 메시, Tailscale 계열],
)

원격 접속 VPN은 2020년 팬데믹 이후 폭발적으로 늘었다가, 2023년 이후에는 *ZTNA(57장)로 대체해야 할 레거시* 로 평가받는 경우가 많아졌다. 이유는 두 가지다. 하나는 VPN이 접속에 성공한 사용자에게 네트워크 전체를 열어주는 "성 안으로 들여보내는" 모델이라는 점, 다른 하나는 VPN 장비 자체가 반복적으로 대형 침해의 진입점이 됐다는 점이다. 반면 사이트 간 IPsec과 WireGuard는 여전히 망 연결의 기본 부품으로 확고하다.

== IPsec 아키텍처

=== 구성 요소

IPsec은 단일 프로토콜이 아니라 프로토콜 묶음이다. 현재 아키텍처의 기준 문서는 RFC 4301이다.

#table(
  columns: (auto, 1fr),
  [구성 요소], [역할],
  [IKEv2(RFC 7296)], [상호 인증, 키 교환, SA 협상. UDP 500/4500],
  [ESP(RFC 4303)], [기밀성+무결성+재전송 방지. IP 프로토콜 50],
  [AH(RFC 4302)], [무결성만, IP 헤더 일부까지 보호. NAT와 충돌해 거의 쓰지 않음],
  [SA(Security Association)], [단방향 보안 연결. SPI·알고리즘·키·수명 포함],
  [SAD], [활성 SA 데이터베이스],
  [SPD(Security Policy Database)], ["어떤 트래픽을 보호·우회·폐기할 것인가" 정책],
)

중요한 개념은 *SA는 단방향* 이라는 점이다. 양방향 통신에는 최소 두 개의 CHILD SA가 필요하고, 각 SA는 수신 측이 고른 SPI(Security Parameter Index)로 식별된다. 패킷을 받으면 커널은 SPI로 SAD에서 SA를 찾아 복호화하고, 복호화된 내부 패킷이 SPD 정책(트래픽 셀렉터)에 맞는지 다시 검사한다.

=== 터널 모드와 전송 모드

- *전송 모드*: 원래 IP 헤더를 유지하고 페이로드만 보호한다. 호스트 간 통신(예: 서버 간 암호화, L2TP/IPsec)에 쓴다.
- *터널 모드*: 원래 IP 패킷 전체를 암호화하고 새 외부 IP 헤더를 붙인다. 게이트웨이 간 VPN의 기본이다.

ESP 터널 모드 패킷은 `외부 IP | ESP 헤더(SPI, 순서번호) | IV | [내부 IP | TCP/UDP | 데이터 | 패딩 | Next Header] | ICV` 구조다. AES-GCM 같은 AEAD 알고리즘을 쓰면 암호화와 무결성이 한 번에 처리되며, 현재 권장 기본값이다.

=== IKEv2 교환

#fig("/figures/p07/ch53-ikev2.svg", [IKEv2 교환과 RFC 9370 추가 키 교환(하이브리드 PQ)])

IKEv2는 최소 4개 메시지(2회 왕복)로 IKE SA와 첫 CHILD SA를 만든다.

+ *IKE_SA_INIT*: 암호 제안(SA), Diffie-Hellman 공개값(KE), 논스(N)를 교환한다. 평문이며, 이 결과로 IKE SA 키가 유도된다. NAT 탐지 페이로드도 이때 오간다.
+ *IKE_AUTH*: 암호화된 상태에서 신원(ID)과 인증(AUTH — 인증서 서명, PSK, EAP)을 교환하고, 첫 CHILD SA와 트래픽 셀렉터(TS)를 협상한다.
+ *CREATE_CHILD_SA*: 추가 CHILD SA 생성 또는 키 갱신(rekey). PFS를 위해 새 DH를 포함할 수 있다.
+ *INFORMATIONAL*: 삭제 통지, DPD(Dead Peer Detection), 오류 통지.

응답자는 IKE_SA_INIT 단계에서 상태를 만들기 때문에 DoS 표적이 될 수 있다. IKEv2는 이를 위해 *쿠키* 메커니즘(응답자가 상태 없이 쿠키를 돌려주고 재요청을 요구)과 RFC 8019의 *퍼즐* 을 제공한다.

=== NAT 통과

ESP는 포트 개념이 없어 NAPT 장비를 통과하지 못한다. IKEv2는 IKE_SA_INIT에서 NAT를 감지하면 UDP 4500으로 전환하고 ESP를 UDP로 감싼다(*NAT-T*, RFC 3948). NAT 매핑이 만료되지 않도록 20초 내외 간격의 keepalive를 보낸다. 모바일 환경에서 IP가 자주 바뀌는 클라이언트를 위해서는 *MOBIKE*(RFC 4555)가 IKE SA를 끊지 않고 주소를 갱신한다.

== 정책 기반과 경로 기반 VPN

IPsec 구현은 크게 두 방식으로 나뉜다.

- *정책 기반(policy-based)*: SPD의 트래픽 셀렉터가 "어떤 트래픽을 터널로 보낼지"를 결정한다. 설정이 단순하지만, 서브넷이 늘어날 때마다 SA가 늘고 동적 라우팅을 쓸 수 없다.
- *경로 기반(route-based)*: 가상 터널 인터페이스(Linux의 XFRM interface 또는 VTI)를 만들고, 라우팅 테이블이 그 인터페이스를 가리키면 암호화된다. 셀렉터는 `0.0.0.0/0` 으로 열어두고 BGP·OSPF로 경로를 교환한다. 클라우드 VPN과 대규모 지사망은 거의 모두 이 방식을 쓴다.

=== strongSwan 구성 예

다음은 본사(203.0.113.10)와 클라우드 게이트웨이(198.51.100.20) 사이의 경로 기반 IPsec 설정이다. strongSwan 5.9 이후의 `swanctl` 문법을 사용한다.

```
# /etc/swanctl/conf.d/hq-cloud.conf
connections {
  hq-cloud {
    version = 2
    local_addrs  = 203.0.113.10
    remote_addrs = 198.51.100.20
    proposals = aes256gcm16-prfsha384-x25519-ke1_mlkem768   # 하이브리드(6.0 이상)
    rekey_time = 4h
    dpd_delay = 15s
    if_id_in = 42
    if_id_out = 42
    mobike = no

    local {
      auth = pubkey
      certs = hq-gw.crt
      id = hq-gw.corp.example.kr
    }
    remote {
      auth = pubkey
      id = cloud-gw.corp.example.kr
      cacerts = corp-root-ca.crt
    }
    children {
      hq-cloud-net {
        local_ts  = 0.0.0.0/0
        remote_ts = 0.0.0.0/0
        esp_proposals = aes256gcm16-x25519-ke1_mlkem768
        rekey_time = 1h
        start_action = start
        dpd_action = restart
        close_action = start
      }
    }
  }
}
```

```sh
# XFRM 인터페이스 생성 후 라우팅(또는 BGP)으로 트래픽 유도
ip link add xfrm-cloud type xfrm dev eth0 if_id 42
ip addr add 169.254.10.1/30 dev xfrm-cloud
ip link set xfrm-cloud up mtu 1400
ip route add 10.100.0.0/16 dev xfrm-cloud

swanctl --load-all
swanctl --list-sas
ip -s xfrm state     # SA별 바이트·패킷 카운터, 재전송 윈도우
ip xfrm policy       # 셀렉터 확인
```

`if_id` 가 SA와 XFRM 인터페이스를 묶는 열쇠다. 셀렉터를 넓게 열어도 실제로 어떤 트래픽이 터널로 가는지는 라우팅이 결정하므로, 방화벽 정책은 XFRM 인터페이스를 별도 존으로 두고 관리한다. 인증은 PSK보다 인증서를 쓰고, 상대방 ID를 정확히 고정하는 것이 원칙이다. 와일드카드 PSK는 한 지사의 키가 유출되면 전체 망이 위장 위험에 놓인다.

#table(
  columns: (auto, 1fr, 1fr),
  [항목], [권장(2026)], [피해야 할 것],
  [IKE 암호], [AES-GCM-256, ChaCha20-Poly1305], [3DES, AES-CBC+SHA1],
  [PRF], [SHA-384/512], [MD5, SHA-1],
  [키 교환], [X25519, ECP-384, +ML-KEM-768 하이브리드], [MODP 1024(그룹 2), 그룹 5],
  [인증], [ECDSA/RSA-3072 인증서, EAP+MFA], [그룹 PSK, IKEv1 Aggressive Mode],
  [버전], [IKEv2], [IKEv1(RFC 상 폐기 권고)],
)

== WireGuard

=== 설계 철학

WireGuard는 Jason Donenfeld가 2015년 공개하고 2020년 Linux 5.6 커널에 병합된 VPN이다. 설계 원칙은 *단순성과 고정된 암호 선택* 이다. 협상 가능한 알고리즘이 없다. Curve25519(키 교환), ChaCha20-Poly1305(AEAD), BLAKE2s(해시), SipHash(해시테이블), HKDF(키 유도)로 고정되어 있다. 알고리즘 협상이 없으니 다운그레이드 공격도, 협상 코드의 버그도 없다. 커널 코드는 약 4천 줄로, 수십만 줄의 IPsec·OpenVPN 구현과 비교해 감사가 쉽다. 대신 알고리즘을 바꾸려면 프로토콜 버전 자체를 바꿔야 한다. 이것이 후술할 포스트양자 전환에서의 숙제다.

=== Noise IK 핸드셰이크

WireGuard 핸드셰이크는 Noise Protocol Framework의 `Noise_IKpsk2` 패턴을 따른다. "IK"는 개시자가 응답자의 정적 공개키를 미리 알고(K), 자신의 정적 키를 전송한다(I)는 뜻이다. 1-RTT 동안 두 메시지가 오가며, 그 결과 양쪽은 송·수신용 대칭 세션 키를 얻는다. 핸드셰이크는 2분마다(또는 일정 메시지 수마다) 새로 수행되어 전방 비밀성을 유지한다.

DoS 방어를 위해 모든 핸드셰이크 메시지에는 응답자 공개키로 계산한 MAC1이 붙는다. 응답자의 공개키를 모르는 스캐너는 유효한 메시지를 만들 수 없으므로, WireGuard 포트는 *스캔에 응답하지 않는다*(stealth). 부하가 높을 때는 응답자가 쿠키를 돌려주고, 개시자는 그 쿠키로 MAC2를 계산해 출발지 IP 소유를 증명해야 한다.

=== 암호키 라우팅

WireGuard의 가장 독창적인 개념은 *암호키 라우팅(cryptokey routing)* 이다. 각 피어는 공개키와 `AllowedIPs` 목록으로 정의된다.

#fig("/figures/p07/ch53-wg.svg", [WireGuard 암호키 라우팅: 송신 시 경로 선택, 수신 시 출발지 검증])

- 송신 시: 패킷의 목적지 IP를 AllowedIPs와 최장 일치로 비교해 어느 피어에게 보낼지 결정한다(라우팅 테이블 역할).
- 수신 시: 특정 피어의 키로 복호화된 패킷의 내부 출발지 IP가 그 피어의 AllowedIPs에 없으면 버린다(접근 제어 역할).

즉, *공개키가 곧 신원이고 AllowedIPs가 곧 ACL* 이다. 위조된 출발지 주소는 구조적으로 들어올 수 없다.

=== 구성 예

```ini
# /etc/wireguard/wg0.conf — 허브(지사 집선 게이트웨이)
[Interface]
Address    = 10.8.0.1/24
ListenPort = 51820
PrivateKey = <hub-private-key>
# 부팅 시 키 파일 권한 0600, 키는 HSM/비밀 저장소에서 주입 권장

[Peer]   # 부산 지사
PublicKey    = xTIBA5rboUvnH4htodjb6e697QjLERt1NAB4mZqp8Dg=
PresharedKey = <psk-busan>          # 대칭 PSK 계층: 양자 내성 보강
AllowedIPs   = 10.8.0.2/32, 192.168.10.0/24

[Peer]   # 대전 지사
PublicKey  = TrMvSoP4jYQlY6RIzBgbssQqY3vxI2Pi+y71lOWWXX0=
AllowedIPs = 10.8.0.3/32, 192.168.20.0/24
```

```ini
# 지사 측
[Interface]
Address    = 10.8.0.2/24
PrivateKey = <busan-private-key>
MTU        = 1380

[Peer]
PublicKey           = gN65BkIKy1eCE9pP1wdc8ROUtkHLF2PfAqYdyYBz6EA=
PresharedKey        = <psk-busan>
Endpoint            = vpn.corp.example.kr:51820
AllowedIPs          = 10.8.0.0/24, 10.0.0.0/8
PersistentKeepalive = 25
```

```sh
wg-quick up wg0
wg show wg0            # 피어별 latest handshake, transfer 확인
wg show wg0 latest-handshakes   # 3분 이상 갱신 없으면 연결 이상
```

=== IPsec과 WireGuard 비교

#table(
  columns: (auto, 1fr, 1fr),
  [항목], [IPsec(IKEv2)], [WireGuard],
  [표준화], [IETF RFC 다수], [IETF 표준 아님(사실상 표준)],
  [알고리즘], [협상(유연, 복잡)], [고정(단순, 전환 어려움)],
  [인증], [인증서, PSK, EAP(MFA 연동)], [공개키만(사용자 인증은 외부)],
  [상호운용], [모든 방화벽·클라우드], [Linux·모바일·일부 장비],
  [성능], [하드웨어 가속(AES-NI, 칩셋)], [소프트웨어로도 매우 빠름],
  [동적 IP], [MOBIKE], [엔드포인트 자동 갱신(로밍 내장)],
  [규제 인증], [국내 CC·KCMVP 제품 다수], [KCMVP 승인 알고리즘 아님(공공 도입 제약)],
)

국내 공공기관은 국가정보원 검증필 암호모듈(KCMVP)을 써야 하므로, ChaCha20 기반 WireGuard를 그대로 쓰기 어렵고 ARIA·LEA 등 국산 알고리즘을 지원하는 IPsec 제품을 도입하는 경우가 일반적이다.

== MTU와 MSS

VPN 장애의 상당수는 암호 문제가 아니라 MTU 문제다. 캡슐화 오버헤드만큼 내부 패킷이 커질 수 있는 여유가 줄어든다.

#table(
  columns: (auto, auto, 1fr),
  [캡슐화], [대략적 오버헤드], [내부 MTU(외부 1500 기준)],
  [ESP 터널(AES-GCM, IPv4)], [약 54–73 B], [약 1420–1438],
  [ESP + NAT-T], [+8 B(UDP)], [약 1400–1420],
  [WireGuard(IPv4)], [60 B], [1440],
  [WireGuard(IPv6 외부)], [80 B], [1420(기본값)],
  [GRE over IPsec], [+24 B], [약 1380–1400],
)

PMTUD가 동작하려면 ICMP "Fragmentation Needed"/"Packet Too Big"이 막히지 않아야 한다. 경로 중간의 방화벽이 ICMP를 전부 막는다면 *PMTU 블랙홀* 이 생겨, 작은 패킷(핸드셰이크, ping)은 되는데 큰 전송은 멈춘다. 근본 해결은 ICMP 필요 타입 허용이고, 실무 보완책은 터널 인터페이스에서 TCP MSS를 클램핑하는 것이다.

```
# nftables: 터널로 나가는 SYN의 MSS를 경로 MTU에 맞춤
table inet mangle {
  chain forward {
    type filter hook forward priority mangle;
    oifname { "xfrm-cloud", "wg0" } tcp flags syn tcp option maxseg size set rt mtu
  }
}
```

#practice("지사 VPN의 '가끔 느린' 문제")[
  한 유통사는 지사 POS 서버의 정산 업로드가 간헐적으로 실패했다. ping과 SSH는 정상이라 회선 문제로 오인했지만, 원인은 지사 측 LTE 백업 회선의 MTU가 1428인데 그 경로의 ICMP가 통신사 장비에서 걸러져 PMTUD가 실패한 것이었다. 백업 회선으로 절체될 때만 큰 패킷이 사라졌다. 터널 인터페이스 MTU를 1360으로 낮추고 MSS 클램핑을 적용해 해결했고, 이후 회선별 `ping -M do -s <size>` 점검을 절체 시험 항목에 넣었다.
]

== SSL VPN 장비와 엣지 위협

2019년 이후 주요 SSL VPN·방화벽 업체의 장비에서 인증 우회, 원격 코드 실행 취약점이 매년 반복적으로 발견되고 실제 악용됐다. 2024년 초 Ivanti Connect Secure의 연쇄 취약점(CVE-2023-46805, CVE-2024-21887)은 CISA가 연방 기관에 장비 연결 해제를 명령하는 긴급 지침(ED 24-01)으로 이어졌고, 같은 해 Palo Alto Networks GlobalProtect(CVE-2024-3400), Fortinet FortiOS SSL VPN(CVE-2024-21762) 취약점도 KEV에 등재됐다. 2025년에도 Ivanti(CVE-2025-0282), Fortinet, SonicWall, Citrix NetScaler(CitrixBleed 2, CVE-2025-5777) 등 엣지 장비 취약점이 국가 배후 그룹과 랜섬웨어 조직에 의해 빠르게 악용됐다.

이 패턴의 교훈은 기술보다 구조에 있다.

- 엣지 장비는 인터넷에 노출되어 있고, 고권한으로 동작하며, EDR을 설치할 수 없고, 로그가 부족하다. 공격자에게 이상적인 표적이다.
- 공격자는 패치 공개 수일 내, 때로는 공개 이전(제로데이)에 악용한다. 정기 패치 주기로는 늦다.
- 장비를 패치해도 이미 심어진 지속성(설정 변경, 웹셸, 펌웨어 변조)은 남을 수 있다. 업체가 제공하는 무결성 검사 도구와 공장 초기화가 필요한 경우가 있다.

#security("엣지 VPN 운영 체크리스트")[
  ① 관리 인터페이스는 인터넷에서 접근 불가 ② KEV 등재 시 48시간 내 조치하는 비상 패치 절차 ③ 장비 로그·설정을 외부로 실시간 전송하고 설정 diff 감시 ④ VPN 인증은 반드시 피싱 내성 MFA(FIDO2, 인증서) ⑤ VPN 접속 후 접근 범위를 최소화(사용자 그룹별 ACL, 가능하면 ZTNA로 전환) ⑥ 업체 무결성 검사 도구 정기 실행 ⑦ 장비 교체 주기와 EoL 일정 관리 — EoL 장비는 패치가 나오지 않는다.
]

== 포스트양자 VPN

양자 컴퓨터가 충분히 커지면 Shor 알고리즘으로 현재의 DH·ECDH 키 교환이 깨진다. VPN 트래픽은 지금 녹화해두었다가 나중에 복호화하는 *Harvest Now, Decrypt Later(HNDL)* 공격의 대표 표적이다. 정부·국방·통신 백본 트래픽은 10년 이상 기밀이 유지되어야 하므로 전환이 시급하다(54장에서 PQC를 자세히 다룬다).

- *IKEv2*: RFC 9242(IKE_INTERMEDIATE 교환)와 RFC 9370(Multiple Key Exchanges in IKEv2, 2023)이 기존 DH 외에 최대 7개의 추가 키 교환을 허용한다. 여기에 NIST FIPS 203의 ML-KEM을 넣는 *하이브리드* 방식이 표준화 진행 중이며(draft-ietf-ipsecme-ikev2-mlkem), strongSwan 6.0(2024년 말)은 `ke1_mlkem768` 같은 제안 문법으로 이를 지원한다. ML-KEM 공개키·암호문이 1KB를 넘어 IKE 메시지가 커지므로, IKE 단편화(RFC 7383) 지원이 함께 필요하다.
- *RFC 8784*: 양자 내성 사전 공유키(PPK)를 IKEv2 키 유도에 섞는 방식. 키 배포 부담이 있지만 즉시 적용 가능하다.
- *WireGuard*: 프로토콜 자체는 Curve25519로 고정되어 있다. 대신 `PresharedKey` 필드에 대칭 키를 섞으면 양자 내성을 보강할 수 있다. *Rosenpass* 프로젝트는 Classic McEliece와 ML-KEM으로 PQ 키 교환을 별도로 수행하고, 그 결과를 주기적으로 WireGuard PSK로 주입하는 방식을 구현했다. 상용 VPN 서비스 일부도 유사한 방식으로 PQ 지원을 발표했다.

#note("하이브리드가 기본값인 이유")[
  ML-KEM은 표준이 되었지만 고전 암호에 비해 실전 검증 기간이 짧다. 하이브리드(고전 + PQ)는 둘 중 하나만 안전해도 세션 키가 안전하므로, 전환기에는 PQ 단독보다 하이브리드를 쓰는 것이 IETF와 대부분 정부 기관의 권고다.
]

== 운영과 점검

#table(
  columns: (auto, 1fr),
  [증상], [점검 순서],
  [IKE 협상 실패], [`swanctl --log` 로 NO_PROPOSAL_CHOSEN/AUTH_FAILED 확인 → 제안·ID·인증서 체인·시간 동기화],
  [SA는 있으나 트래픽 없음], [`ip xfrm policy`/라우팅 → 방화벽의 ESP(50)·UDP 4500 허용 → 셀렉터 불일치],
  [단방향 통신], [반대편 SA의 바이트 카운터, 비대칭 라우팅, NAT 장비의 UDP 타임아웃],
  [대용량만 실패], [MTU/MSS, PMTUD 블랙홀],
  [WireGuard 핸드셰이크 없음], [키 쌍 불일치, Endpoint 도달성, UDP 차단, 시계 차이(타임스탬프 재전송 방지)],
  [주기적 끊김], [rekey 충돌(양쪽 동시 rekey), DPD 타이머, NAT keepalive],
)

== 요약

- VPN은 사이트 간·원격 접속·클라우드 연결로 나뉘며, 원격 접속은 ZTNA로 대체되는 추세다.
- IPsec은 IKEv2(협상·인증), ESP(데이터 보호), SA/SPD(상태·정책)로 구성되며, 대규모 환경은 XFRM/VTI 기반 경로 기반 VPN이 표준이다.
- WireGuard는 고정 암호, Noise IK 핸드셰이크, 암호키 라우팅으로 단순성과 보안을 동시에 얻었다.
- VPN 장애의 상당수는 MTU 문제이며, ICMP 허용과 MSS 클램핑이 기본 대책이다.
- 엣지 VPN 장비는 반복적으로 대형 침해의 진입점이 됐다. 비상 패치, 노출 최소화, 로그 외부 전송이 필수다.
- 포스트양자 전환은 IKEv2의 RFC 9370 + ML-KEM 하이브리드, WireGuard의 PSK 주입(Rosenpass)으로 진행 중이다.

#exercises(
  [IKEv2 IKE_SA_INIT이 평문인데도 안전한 이유와, 이 단계에서 노출되는 정보를 설명하라.],
  [정책 기반 VPN에서 서브넷이 10개씩인 두 사이트를 연결할 때 필요한 CHILD SA 수를 계산하고, 경로 기반으로 바꿨을 때와 비교하라.],
  [WireGuard에서 두 피어의 AllowedIPs가 겹치면 어떤 일이 일어나는가? 설정 실수의 보안 영향을 논하라.],
  [외부 MTU 1500, IPv4, ESP 터널(AES-GCM-128, NAT-T 사용)에서 TCP MSS의 안전한 값을 계산하라.],
  [ML-KEM을 IKEv2에 추가할 때 IKE 단편화가 필요한 이유를 메시지 크기 관점에서 설명하라.],
)
