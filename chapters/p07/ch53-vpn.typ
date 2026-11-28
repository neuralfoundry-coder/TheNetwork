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

=== ESP 처리의 세부

ESP 헤더는 8바이트로 단순하다. 32비트 SPI와 32비트 순서번호(Sequence Number)뿐이다. 그러나 이 두 필드 뒤에 숨은 처리 규칙이 IPsec의 보안 성질을 결정한다.

- *순서번호와 재전송 방지*: 송신자는 SA마다 순서번호를 1부터 단조 증가시킨다. 수신자는 슬라이딩 윈도우(리눅스 기본 32, 고속 회선에서는 수천으로 키움)를 두고, 이미 본 번호나 윈도우 왼쪽 밖의 번호를 가진 패킷을 버린다. 재전송 검사는 ICV 검증 *뒤* 에 윈도우를 갱신해야 위조 패킷으로 윈도우를 밀어내는 공격을 막는다.
- *확장 순서번호(ESN)*: 32비트 카운터는 10Gbps 회선에서 수 시간 만에 고갈된다. ESN은 상위 32비트를 전송하지 않고 양쪽이 암묵적으로 유지해 64비트 카운터를 만든다. 카운터가 고갈되기 전에 반드시 rekey해야 하며, 순서번호의 재사용은 AES-GCM에서 논스 재사용과 같아 치명적이다.
- *패딩과 Next Header*: 블록 정렬용 패딩 뒤에 내부 프로토콜 번호(IPv4 터널이면 4, IPv6이면 41)가 온다. 이 정보도 암호화되므로 관찰자는 내부 프로토콜을 알 수 없다.
- *TFC 패딩*: RFC 4303은 트래픽 흐름 기밀성(Traffic Flow Confidentiality)을 위해 임의 길이 패딩을 허용한다. 패킷 길이로 내부 애플리케이션을 추정하는 트래픽 분석을 어렵게 하지만, 대역폭 비용 때문에 군·외교망 외에는 거의 쓰지 않는다.

수신 처리 순서는 SPI 조회 → 순서번호 사전 검사 → ICV 검증 → 복호화 → 윈도우 갱신 → 내부 패킷의 셀렉터 검사다. 마지막 단계가 빠지면, 정상 키를 가진 피어가 허용되지 않은 내부 주소로 패킷을 주입할 수 있다. WireGuard가 AllowedIPs로 수행하는 검사와 같은 역할이다.

=== IKEv2 키 유도와 rekey

IKE_SA_INIT이 끝나면 양쪽은 같은 DH 공유 비밀 $g^(i r)$ 를 갖는다. 키 유도는 다음 두 단계다.

```
SKEYSEED = prf(Ni | Nr, g^ir)
{SK_d | SK_ai | SK_ar | SK_ei | SK_er | SK_pi | SK_pr}
         = prf+(SKEYSEED, Ni | Nr | SPIi | SPIr)
```

`SK_e*`, `SK_a*` 는 IKE 메시지 자체의 암호화·무결성 키, `SK_p*` 는 IKE_AUTH의 AUTH 계산에 쓰이며, `SK_d` 는 CHILD SA 키를 만드는 씨앗이다. AUTH 페이로드는 *자신이 보낸 첫 메시지 전체* 와 상대 논스, 자기 ID의 MAC을 서명한 값이다. 그래서 공격자가 IKE_SA_INIT의 제안 목록을 조작해 약한 알고리즘으로 낮추면, IKE_AUTH 단계에서 서명이 맞지 않아 실패한다. 평문 교환이 다운그레이드에 안전한 이유가 여기 있다.

rekey는 수명 만료 전에 *새 SA를 먼저 만들고 옛 SA를 나중에 지우는(make-before-break)* 방식이다.

#table(
  columns: (auto, 1fr, 1fr),
  [대상], [방법], [주의점],
  [CHILD SA], [CREATE_CHILD_SA + REKEY_SA 통지, 선택적 KE(PFS)], [ESP 제안에 DH 그룹이 없으면 PFS 없음],
  [IKE SA], [CREATE_CHILD_SA로 새 IKE SA, 기존 CHILD SA를 새 IKE SA로 이전], [반드시 새 KE 포함(RFC 7296)],
  [재인증(reauth)], [IKE SA를 처음부터 다시 수립], [인증서 폐지·사용자 상태 재확인. 짧은 단절 가능],
)

양쪽이 동시에 rekey를 시작하면 *rekey 충돌* 이 생긴다. RFC 7296은 네 논스 중 가장 작은 값을 만든 쪽의 SA를 지우도록 규정하지만, 구현 차이로 SA가 중복 생성되거나 한쪽이 지운 SA로 계속 보내는 문제가 실무에서 자주 보인다. strongSwan의 `rekey_time` 에 `rand_time`(기본: 수명과 rekey 간 차이의 범위)으로 무작위 지터를 두는 이유다. 이기종 장비 사이에서는 한쪽만 rekey를 개시하도록 수명을 비대칭으로 잡는 것도 흔한 처방이다.

=== 쿠키, 퍼즐, 그리고 IKE DoS

IKE_SA_INIT 요청 하나를 처리하려면 응답자는 DH 연산을 하고 상태를 저장해야 한다. 위조 출발지 주소로 요청을 쏟아부으면 CPU와 메모리가 고갈된다. IKEv2의 방어는 단계적이다.

+ *쿠키(RFC 7296)*: 반쯤 열린(half-open) SA 수가 임계값을 넘으면 응답자는 DH 연산 없이 `COOKIE` 통지만 돌려준다. 쿠키는 `Hash(Ni | IPi | SPIi | <secret>)` 형태라 응답자는 상태를 저장하지 않는다. 개시자는 같은 요청에 쿠키를 붙여 다시 보내야 하므로, 출발지 주소를 위조한 공격자는 진행할 수 없다.
+ *퍼즐(RFC 8019)*: 실제 주소를 가진 봇넷에는 쿠키가 효과가 없다. 응답자는 개시자에게 해시 기반 작업 증명을 요구해, 요청 비용을 비대칭적으로 높인다.
+ *속도 제한과 블록리스트*: strongSwan의 `charon.init_limit_half_open`, `charon.block_threshold`, 방화벽의 UDP 500/4500 출발지별 속도 제한을 함께 쓴다.

IKE_AUTH 이후에도 위험은 남는다. EAP를 쓰는 원격 접속 게이트웨이는 인증 서버(RADIUS)로 요청을 넘기므로, 자격증명 대입 공격이 그대로 백엔드 부하가 된다. 실패 계정·출발지별 잠금과 MFA 앞단 배치가 필요하다.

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

=== ML-KEM 하이브리드 구성

RFC 9370의 추가 키 교환은 IKE_SA_INIT에서 고전 DH를 먼저 수행하고, 이어지는 *IKE_INTERMEDIATE*(RFC 9242) 교환에서 ML-KEM을 수행한 뒤, 모든 공유 비밀을 차례로 섞어 키를 갱신한다. IKE_INTERMEDIATE 메시지는 이미 고전 키로 암호화되어 있고 IKE 단편화를 쓸 수 있으므로, 1KB가 넘는 ML-KEM 공개키(ML-KEM-768 기준 1,184바이트)와 암호문(1,088바이트)이 UDP 단편화 없이 전달된다. 각 추가 교환 후 키는 다음처럼 연쇄적으로 갱신된다.

```
SKEYSEED(n) = prf(SK_d(n-1), SK(n) | Ni | Nr)
```

strongSwan 6.x에서 위 설정의 `ke1_mlkem768` 이 이 추가 교환을 뜻한다. 숫자는 추가 교환 순번(1\~7)이며, `ke2_` 를 더하면 두 번째 PQ 알고리즘도 섞을 수 있다. 구현은 strongSwan의 `ml` 플러그인이나 ML-KEM을 지원하는 암호 백엔드(6.0.0 출시 시점 기준 Botan 3.6 이상의 `botan`, wolfSSL 5.7.4 이상의 `wolfssl`, AWS-LC 1.37 이상과 묶인 `openssl` 플러그인)에 의존하므로, 배포판 패키지가 어떤 플러그인으로 빌드되었는지 먼저 확인한다.

```
# 지원 여부와 협상 결과 확인
swanctl --list-algs | grep -i mlkem
swanctl --list-sas         # IKE 행에 KE1_ML_KEM_768 표시
```

상대 장비가 ML-KEM을 지원하지 않을 때 연결을 끊지 않으려면 제안을 두 개 둔다. `proposals = aes256gcm16-prfsha384-x25519-ke1_mlkem768, aes256gcm16-prfsha384-x25519` 처럼 쓰면 앞의 하이브리드가 우선 선택되고, 실패하면 고전 제안으로 내려간다. 이것은 의도된 다운그레이드 경로이므로, PQ 의무가 있는 연결이라면 고전 제안을 지우고 `ke1_` 를 필수로 둬야 한다. 하이브리드 IKE SA를 만들어도 CHILD SA rekey에 `esp_proposals` 의 PQ 교환이 없으면 그 뒤 세션 키는 고전 DH에만 의존한다는 점도 놓치기 쉽다.

=== 원격 접속 IKEv2: EAP와 가상 IP

IKEv2는 SSL VPN 없이도 원격 접속을 지원한다. Windows, macOS, iOS, Android가 IKEv2 클라이언트를 기본 내장한다. 게이트웨이는 서버 인증서로 자신을 증명하고, 사용자는 EAP(EAP-TLS 인증서, 또는 EAP-MSCHAPv2+RADIUS)로 인증한다. 가상 IP 풀과 DNS를 내려주는 것은 IKE의 구성 페이로드(CP)가 담당한다.

```
connections {
  rw {
    version = 2
    local_addrs = 203.0.113.10
    pools = rw-pool
    proposals = aes256gcm16-prfsha384-ecp384, aes256gcm16-prfsha256-x25519
    send_certreq = no
    local  { auth = pubkey  certs = vpn.corp.example.kr.crt  id = vpn.corp.example.kr }
    remote { auth = eap-tls  eap_id = %any }     # 사용자 인증서(스마트카드·TPM 보관)
    children {
      rw-net { local_ts = 10.20.0.0/16, 10.30.5.0/24   esp_proposals = aes256gcm16 }
    }
  }
}
pools {
  rw-pool { addrs = 10.99.0.0/22  dns = 10.20.0.53 }
}
```

`local_ts` 를 업무 대역으로 제한한 것이 *분할 터널(split tunnel)* 이다. 전체 트래픽을 터널로 보내는 *전체 터널* 은 본사 보안 게이트웨이로 인터넷 트래픽까지 검사할 수 있지만 대역폭이 많이 든다. 어느 쪽이든 VPN 사용자 그룹별로 접근 대역을 달리하려면, 연결을 그룹별로 나누거나 RADIUS가 돌려주는 속성으로 방화벽 정책을 바꿔야 한다. 이 작업이 번거롭기 때문에 대부분 조직이 "VPN 사용자 = 내부망 전체"로 운영해 왔고, 그것이 ZTNA가 등장한 배경이다.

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

=== 핸드셰이크 메시지와 타이머

WireGuard 패킷 형식은 네 가지뿐이다.

#table(
  columns: (auto, auto, 1fr),
  [유형], [크기], [내용],
  [1 Handshake Initiation], [148 B], [송신 인덱스, 임시 공개키, 암호화된 정적 공개키, 암호화된 TAI64N 타임스탬프, MAC1, MAC2],
  [2 Handshake Response], [92 B], [송·수신 인덱스, 임시 공개키, 암호화된 빈 값(키 확인), MAC1, MAC2],
  [3 Cookie Reply], [64 B], [수신 인덱스, 논스, 암호화된 쿠키],
  [4 Transport Data], [32 B + 페이로드], [수신 인덱스, 64비트 카운터, ChaCha20-Poly1305 암호문],
)

개시 메시지에서 Noise IK의 DH 연산은 `es`(개시자 임시키 × 응답자 정적키)와 `ss`(정적 × 정적)이고, 응답 메시지에서 `ee`, `se` 와 PSK 혼합(psk2)이 이루어진다. 개시자의 정적 공개키는 `es` 로 유도한 키로 암호화되므로 수동 관찰자는 누가 접속하는지 알 수 없다(개시자 신원 은닉). 반면 응답자의 정적 키를 아는 공격자는 녹화된 핸드셰이크에서 개시자 신원을 알 수 있다 — Noise IK의 알려진 성질이다.

암호화된 *TAI64N 타임스탬프* 는 재전송 방지 장치다. 응답자는 피어별로 마지막으로 본 타임스탬프보다 큰 값만 받아들인다. 녹화한 개시 메시지를 다시 보내 응답자의 세션을 리셋하는 공격을 막지만, 피어의 시계가 크게 뒤로 가면 핸드셰이크가 거부되는 부작용이 있다. 데이터 패킷은 64비트 카운터와 슬라이딩 윈도우(2,048 이상)로 재전송을 막는다.

주요 상수는 프로토콜에 고정되어 있다.

#table(
  columns: (auto, auto, 1fr),
  [상수], [값], [의미],
  [Rekey-After-Time], [120초], [이 시간이 지난 세션으로 보낼 때 새 핸드셰이크 개시],
  [Reject-After-Time], [180초], [이 시간이 지난 세션 키는 송·수신 모두 거부],
  [Rekey-After-Messages], [$2^60$], [메시지 수 기준 rekey],
  [Rekey-Timeout], [5초], [응답 없을 때 개시 재시도 간격],
  [Keepalive-Timeout], [10초], [수신만 있고 송신이 없으면 빈 패킷 송신],
)

세션 키는 최대 3분만 쓰이고 메모리에서 지워지므로, 서버가 나중에 장악되더라도 과거 트래픽은 복호화할 수 없다. 다만 *정적 개인키* 가 유출되면 공격자는 그 피어로 위장할 수 있다. 정적 키는 IPsec 인증서처럼 수명이나 폐지 목록이 없으므로, 키 순환은 운영자가 직접 해야 한다.

=== 허브 방화벽: nftables

wg-quick은 인터페이스와 경로만 만든다. 허브에서 지사 간·지사→본사 트래픽을 통제하는 것은 방화벽의 몫이다. AllowedIPs는 "이 피어가 이 출발지를 쓸 자격이 있는가"만 검사할 뿐, "부산 지사가 대전 지사의 POS에 접근해도 되는가"는 결정하지 않는다.

```
# /etc/nftables.d/wg-hub.nft
table inet wg_hub {
  set branch_busan  { type ipv4_addr; flags interval; elements = { 10.8.0.2, 192.168.10.0/24 } }
  set branch_daejeon{ type ipv4_addr; flags interval; elements = { 10.8.0.3, 192.168.20.0/24 } }
  set hq_services   { type ipv4_addr . inet_service; flags interval;
                      elements = { 10.0.10.20 . 443, 10.0.10.21 . 5432, 10.0.20.53 . 53 } }

  chain input {
    type filter hook input priority filter; policy drop;
    ct state established,related accept
    iifname "lo" accept
    udp dport 51820 limit rate over 200/second burst 400 packets drop   # 핸드셰이크 폭주 완화
    udp dport 51820 accept
    iifname "wg0" icmp type { echo-request, destination-unreachable } accept
    tcp dport 22 ip saddr 10.0.99.0/24 accept                            # 관리망에서만 SSH
  }
  chain forward {
    type filter hook forward priority filter; policy drop;
    ct state established,related accept
    iifname "wg0" oifname "wg0" log prefix "wg-spoke2spoke " drop       # 지사 간 직접 통신 금지
    iifname "wg0" ip daddr . tcp dport @hq_services accept
    iifname "wg0" ip daddr . udp dport @hq_services accept
    iifname "wg0" log prefix "wg-deny " counter drop
  }
}
```

`wg-quick` 의 `PostUp`/`PreDown` 에 `nft -f` 를 넣으면 인터페이스와 정책의 생명주기를 맞출 수 있다. 핵심은 *기본 거부* 와 *스포크 간 차단* 이다. 지사 하나가 랜섬웨어에 감염됐을 때 허브를 거쳐 다른 지사로 번지는 경로를 막는다.

=== 키 순환과 대규모 운영

WireGuard에는 키 협상·폐지 프로토콜이 없으므로 수십 개를 넘는 피어는 사람이 관리할 수 없다. 실무 패턴은 다음과 같다.

- *정적 구성 관리*: Ansible·Terraform으로 피어 목록을 코드화하고, `wg syncconf wg0 <(wg-quick strip wg0)` 로 기존 세션을 끊지 않고 반영한다.
- *키 순환*: 새 키 쌍을 만들어 허브에 새 공개키를 추가 → 스포크 키 교체 → 옛 공개키 삭제 순서로 진행한다. 같은 AllowedIPs를 가진 두 피어는 공존할 수 없으므로(나중 것이 경로를 가져간다) 짧은 전환 창이 필요하다.
- *컨트롤 플레인 위임*: Tailscale·Netbird·Headscale 같은 제품은 IdP 로그인으로 기기 키를 등록하고, 정책(ACL)을 중앙에서 배포하며, NAT 통과(STUN·DERP 릴레이)를 자동화한다. 데이터 평면은 WireGuard지만 신뢰의 중심이 컨트롤 서버로 옮겨 가므로, 그 서버와 관리자 계정이 새로운 최고 가치 자산이 된다.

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

== VPN 기술 비교

현장에서 선택지는 IPsec과 WireGuard만이 아니다. TLS 기반 VPN과 ZTNA까지 한 표에 놓으면 선택 기준이 분명해진다.

#table(
  columns: (auto, 1fr, 1fr, 1fr, 1fr, 1fr),
  [항목], [IPsec/IKEv2], [WireGuard], [OpenVPN], [SSL VPN 장비], [ZTNA],
  [계층], [L3(커널)], [L3(커널)], [L3/L2(사용자 공간 TUN/TAP)], [L3 터널 또는 웹 포털 L7], [L7 애플리케이션 단위],
  [전송], [UDP 500/4500, ESP], [UDP 단일 포트], [UDP/TCP, 보통 443 가능], [TCP 443(+DTLS)], [아웃바운드 TLS(커넥터)],
  [인증], [인증서·PSK·EAP], [공개키만], [인증서+사용자명/MFA], [ID·MFA·단말 점검], [IdP·기기 신뢰·연속 평가],
  [접근 범위], [서브넷], [AllowedIPs], [push 경로], [그룹별 ACL(실무상 광범위)], [애플리케이션 단위 최소 권한],
  [공격 표면], [IKE 데몬], [최소(스캔 무응답)], [OpenSSL+데몬], [웹 서버·포털·관리 UI 전체], [브로커(SaaS) 측으로 이동],
  [주 용도], [사이트 간, 클라우드, 원격], [메시, 서버 간, 원격], [레거시 원격·방화벽 우회], [원격 접속(기존 다수)], [원격·협력사 접속],
)

표의 "공격 표면" 행이 이 장 후반의 핵심이다. SSL VPN 장비는 인증 이전 단계에서 복잡한 HTTP 파서, 웹 포털, 스크립트 엔진, 관리 기능을 인터넷에 노출한다. WireGuard는 MAC1이 맞지 않는 패킷에 아무 응답도 하지 않으며, IKEv2도 인증 전 처리 범위가 제한적이다. 같은 "VPN"이라도 인증 전에 노출되는 코드의 양이 수십 배 차이 난다.

== 아키텍처 패턴

#fig("/figures/p07/ch53-topology.svg", [VPN 아키텍처 패턴: 허브–스포크, 풀 메시, 클라우드 이중 터널])

=== 허브–스포크

지사는 본사(또는 지역 허브)와만 터널을 맺는다. 터널 수가 지사 수에 비례하고 정책을 허브 한곳에서 통제할 수 있어 가장 흔하다. 단점은 지사 간 트래픽이 허브를 왕복한다는 점과 허브가 단일 장애점이라는 점이다. 허브를 두 대(서로 다른 IDC 또는 리전)로 이중화하고, 각 지사가 두 허브와 터널을 맺어 BGP로 우선순위(AS-path prepend, local-pref)를 주는 *듀얼 허브* 가 실무 표준이다.

=== 동적 메시

지사 간 VoIP나 영상회의처럼 지연에 민감한 트래픽은 직접 경로가 필요하다. 모든 쌍에 정적 터널을 만들면 $N(N-1)/2$ 개가 필요해 100개 지사면 4,950개다. 그래서 평소에는 허브–스포크로 운영하다가 트래픽이 생길 때만 지사 간 터널을 동적으로 만드는 방식을 쓴다. Cisco DMVPN(mGRE+NHRP+IPsec), 각 업체의 SD-WAN 오버레이, WireGuard 기반 메시 제품이 이 범주다. 동적 메시에서는 *누가 터널 생성을 허가하는가* 가 보안의 중심이며, 컨트롤러가 장악되면 임의 노드를 메시에 끼워 넣을 수 있다.

=== 클라우드 VPN

AWS Site-to-Site VPN, Azure VPN Gateway, Google Cloud HA VPN 같은 관리형 서비스는 보통 *연결 하나에 터널 두 개* 를 서로 다른 엔드포인트로 제공한다. 사업자 측 유지보수 때 한 터널이 내려가는 것은 정상 동작이므로, 온프렘 측이 두 터널을 모두 올리고 BGP로 절체하도록 구성하지 않으면 정기 점검 때마다 장애가 난다. 점검 항목은 다음과 같다.

- 두 터널 모두 UP이고 BGP 세션이 둘 다 수립되었는가
- 비대칭 라우팅: 나가는 경로와 돌아오는 경로가 다른 터널을 쓰면 상태 기반 방화벽이 응답을 버린다
- 클라우드 측 IKE 제안 기본값이 조직 표준(예: AES-GCM, DH 그룹 19 이상)과 맞는가. 관리형 서비스는 하위 호환을 위해 약한 알고리즘을 허용 목록에 남겨 두는 경우가 많으므로 명시적으로 좁힌다
- 대역폭 상한: 관리형 터널 하나의 처리량은 수 Gbps 이하로 제한되는 경우가 많아, 대용량은 전용선(Direct Connect, ExpressRoute)과 그 위의 MACsec·IPsec으로 옮긴다

#practice("클라우드 이전 중 발견된 와일드카드 셀렉터")[
  한 제조사는 IDC의 정책 기반 VPN을 클라우드로 옮기면서 경로 기반으로 전환했다. 셀렉터를 `0.0.0.0/0` 으로 열고 BGP를 붙였는데, 온프렘 라우터가 기본 경로까지 광고하는 바람에 클라우드 VPC의 인터넷 트래픽이 본사로 역류했다. 기능상 문제는 없어 보였지만 본사 방화벽 로그에 클라우드 서버의 외부 업데이트 트래픽이 쏟아졌다. BGP에 prefix-list를 적용해 주고받는 경로를 명시적으로 제한하고, 터널 인터페이스를 방화벽의 별도 존으로 분리해 해결했다. 경로 기반 VPN에서는 *라우팅 정책이 곧 보안 정책* 이다.
]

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

2019년 이후 주요 SSL VPN·방화벽 업체의 장비에서 인증 우회, 원격 코드 실행 취약점이 매년 반복적으로 발견되고 실제 악용됐다. 2024년 초 Ivanti Connect Secure의 연쇄 취약점(CVE-2023-46805, CVE-2024-21887)은 CISA의 긴급 지침 ED 24-01과, 연방 기관에 해당 장비를 네트워크에서 분리하도록 요구한 후속 보충 지침(2024년 2월)으로 이어졌고, 같은 해 Palo Alto Networks GlobalProtect(CVE-2024-3400), Fortinet FortiOS SSL VPN(CVE-2024-21762) 취약점도 KEV에 등재됐다. 2025년에도 Ivanti(CVE-2025-0282), Fortinet, SonicWall, Citrix NetScaler(CitrixBleed 2, CVE-2025-5777) 등 엣지 장비 취약점이 국가 배후 그룹과 랜섬웨어 조직에 의해 빠르게 악용됐다.

이 패턴의 교훈은 기술보다 구조에 있다.

- 엣지 장비는 인터넷에 노출되어 있고, 고권한으로 동작하며, EDR을 설치할 수 없고, 로그가 부족하다. 공격자에게 이상적인 표적이다.
- 공격자는 패치 공개 수일 내, 때로는 공개 이전(제로데이)에 악용한다. 정기 패치 주기로는 늦다.
- 장비를 패치해도 이미 심어진 지속성(설정 변경, 웹셸, 펌웨어 변조)은 남을 수 있다. 업체가 제공하는 무결성 검사 도구와 공장 초기화가 필요한 경우가 있다.

=== 2025년 이후의 흐름

2025년에는 같은 패턴이 더 짧은 주기로 반복됐다. Ivanti Connect Secure는 1월(CVE-2025-0282)에 이어 4월에도 스택 버퍼 오버플로(CVE-2025-22457)가 중국 연계 그룹에 악용됐다. Fortinet은 패치 이후에도 SSL VPN 언어 파일 디렉터리에 심은 심볼릭 링크로 읽기 전용 접근이 유지되는 지속성 기법을 공지했다. 이는 "패치했으니 안전하다"는 가정이 틀릴 수 있음을 보여준 사례다. 9월에는 Cisco ASA·Firepower의 WebVPN 관련 취약점(CVE-2025-20333, CVE-2025-20362)이 제로데이로 악용되어 CISA가 긴급 지침 ED 25-03을 발령했다. 지침은 기관에 노출 장비 식별, 포렌식용 코어 덤프 수집, 지원 종료 장비 분리, 패치를 요구했고, 11월에는 "패치 완료"로 보고된 장비 상당수가 실제로는 취약 버전이라는 점을 지적하는 후속 지침이 나왔다.

반복되는 교훈은 두 가지다. 첫째, 엣지 장비 사고 대응은 *패치 → 침해 여부 판정 → 필요시 재구축* 의 세 단계이며, 두 번째 단계를 건너뛰는 조직이 많다. 둘째, 자산 목록과 실제 구동 버전이 일치하는지 검증하는 절차가 없으면 패치 보고 자체를 믿을 수 없다.

=== 침해 시나리오: 공격 → 탐지 → 대응

공개된 여러 사고 보고서를 일반화한 가상의 사례로, 엣지 VPN 장비 침해가 어떻게 전개되고 어디서 잡을 수 있는지 따라가 보자. 공격 기법은 단계 수준으로만 기술한다.

#table(
  columns: (auto, 1fr, 1fr),
  [단계], [공격자 행동], [탐지 단서],
  [0. 정찰], [인터넷 스캔으로 장비 종류·버전 지문 수집], [특정 경로(포털 버전 파일, 정적 리소스)에 대한 대량 요청, 알려진 스캐너 ASN],
  [1. 초기 침투], [인증 전 취약점으로 장비에서 명령 실행], [웹 서버 로그의 비정상 URI·긴 요청 본문, 프로세스 크래시·재시작, 코어 덤프 생성],
  [2. 지속성], [웹셸·변조된 스크립트·설정 변경 심기], [업체 무결성 검사 불일치, 설정 diff, 관리자 계정 추가, 펌웨어 해시 변화],
  [3. 자격증명 탈취], [로그인 페이지 변조로 사용자 비밀번호·세션 쿠키 수집, LDAP 바인드 계정 추출], [같은 세션 쿠키가 여러 IP에서 사용, 비정상 시간대 LDAP 조회],
  [4. 내부 확산], [VPN 풀 주소로 위장해 내부 RDP·SMB·AD 접근], [VPN 대역 → 도메인 컨트롤러 신규 접속, 장비 자신의 내부 IP에서 출발하는 스캔],
  [5. 목적 달성], [메일·파일 서버 데이터 반출, 랜섬웨어 배포], [VPN 장비 경유 대량 아웃바운드, EDR 경보],
)

이 표에서 주목할 것은 1\~3단계의 단서가 *장비 내부* 에 있다는 점이다. EDR이 없는 장비에서 이를 보려면 미리 준비해 둬야 한다.

- *로그 외부화*: 웹·인증·시스템 로그를 SIEM으로 실시간 전송한다. 공격자는 장비 로그를 지우는 경우가 많으므로 장비 안의 로그만으로는 부족하다.
- *네트워크 관점*: 장비 자체를 블랙박스로 보고, 장비 내부 인터페이스에서 출발하는 트래픽을 별도로 감시한다. VPN 장비가 사용자 대신 접속하는 것이 아니라 *장비 자신* 이 DC에 LDAP·SMB로 접속하거나 외부로 HTTPS를 여는 것은 강한 이상 신호다.
- *세션 이상*: 같은 사용자의 세션이 짧은 시간에 지리적으로 먼 두 곳에서 쓰이는 경우, MFA 없이 갱신된 세션 쿠키의 재사용을 탐지 규칙으로 만든다.

대응 단계는 다음 순서를 권장한다.

+ *보존*: 재부팅 전에 업체 안내에 따라 메모리·코어 덤프·로그를 수집한다. 재부팅이나 초기화는 증거를 지운다.
+ *격리*: 장비를 인터넷에서 분리하거나 관리 인터페이스를 차단하고, 대체 접속 경로(임시 VPN, ZTNA)를 연다.
+ *판정*: 업체 무결성 검사 도구와 침해 지표(IoC)로 장비를 검사한다. 결과가 깨끗해도 침해를 배제하지는 못한다.
+ *재구축*: 침해가 의심되면 공장 초기화 후 최신 버전으로 재설치하고, 설정은 백업이 아니라 *검증된 문서* 에서 다시 만든다. 백업 설정에 공격자의 변경이 들어 있을 수 있다.
+ *자격증명 전면 교체*: 장비에 저장되었거나 장비를 거친 모든 비밀 — 로컬 관리자, LDAP/RADIUS 바인드 계정, 장비 인증서 개인키, VPN 사용자 비밀번호와 세션 — 을 교체·폐지한다.
+ *내부 수색*: 침해 기간 동안 VPN 풀과 장비 내부 IP가 접근한 서버를 역추적해 2차 거점을 찾는다.

#security("패치했는데 왜 또 당하는가")[
  엣지 장비 재침해의 흔한 원인은 ① 패치 전에 탈취된 세션·자격증명이 그대로 유효함 ② 업그레이드를 견디는 지속성(설정 영역, 사용자 데이터 파티션)이 남음 ③ 자산 목록 밖의 장비(테스트·DR 사이트)가 패치되지 않음이다. 패치 완료 보고에 "자격증명 교체 완료", "무결성 검사 통과", "외부 스캔으로 버전 재확인" 세 가지 증빙을 함께 요구하라.
]

== 국내 환경: 규제와 실무

국내 VPN 도입은 기술 선택보다 규제 요건이 먼저 결정하는 경우가 많다.

- *KCMVP와 국가용 보안요구사항*: 공공기관이 도입하는 VPN은 국가정보원 검증필 암호모듈(KCMVP)을 탑재하고, 국가·공공기관용 보안기능 확인(보안요구사항 기반 검증) 또는 CC 인증을 받은 제품이어야 하는 경우가 일반적이다. KCMVP 목록의 블록 암호는 ARIA·SEED·LEA 등 국산 알고리즘과 AES 등으로 구성되며, ChaCha20은 포함되지 않는 것으로 알려져 있다. 그래서 WireGuard를 그대로 공공망에 쓰기 어렵다. 포스트양자 전환도 국내 기준은 국가 PQC 표준화(KpqC)와 국정원 로드맵에 따라 진행되므로, 해외 ML-KEM 일정과 다를 수 있다.
- *금융권*: 전자금융감독규정은 오랫동안 내부 업무망과 인터넷망의 물리적 분리(망분리)를 요구했고, 원격 접속은 예외 승인과 추가 통제를 전제로 했다. 금융당국이 2024년 망분리 규제 개선 로드맵을 발표하며 SaaS 이용, 연구·개발망 분리 완화 등을 단계적으로 허용하는 방향으로 바뀌고 있지만, 구체 허용 범위는 규정 개정과 금융보안원 가이드에 따라 달라지므로 도입 시점의 최신 규정을 확인해야 한다. 금융보안원은 금융회사 대상 취약점 정보와 보안 가이드를 배포한다.
- *KISA 보호나라*: 국내에서 많이 쓰이는 VPN·방화벽 제품의 긴급 보안 업데이트 공지를 내고, 침해사고 신고를 받는다. 해외 장비 CVE가 발표되면 대개 수일 안에 보안공지가 게시되므로 운영팀의 감시 대상에 넣는다.
- *국산 VPN 장비*: 공공·금융 시장은 국산 IPsec/SSL VPN 제품 비중이 높다. 외산 장비 CVE에 비해 공개 분석이 적다는 것이 안전하다는 뜻은 아니므로, 같은 엣지 운영 원칙(관리면 비노출, 로그 외부화, 신속 패치)을 똑같이 적용한다.

#note("규제 준수와 실제 보안의 간극")[
  "인증 제품을 도입했다"는 사실은 암호 모듈과 기능 요건을 충족한다는 뜻이지, 그 장비가 인증 전 원격 코드 실행 취약점이 없다는 뜻은 아니다. 감사 대응용 체크리스트와 별도로, 이 장의 엣지 운영 체크리스트를 자체 통제 항목으로 관리하는 것이 바람직하다.
]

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
- ESP의 재전송 윈도우·ESN, IKEv2의 AUTH 서명과 make-before-break rekey, 쿠키·퍼즐이 프로토콜 수준 방어의 핵심이다.
- WireGuard는 2\~3분 주기 세션 키로 전방 비밀성을 얻지만, 정적 키 순환과 허브 방화벽 정책은 운영자의 몫이다.
- 아키텍처는 듀얼 허브–스포크가 기본이고, 클라우드 VPN은 두 터널과 BGP 절체를 전제로 설계한다. 경로 기반 VPN에서는 라우팅 정책이 곧 보안 정책이다.
- 엣지 장비 사고 대응은 패치·침해 판정·재구축·자격증명 교체까지 포함해야 끝난다.
- 국내 공공·금융 환경은 KCMVP·인증 제품·망분리 규정이 기술 선택을 제약한다.

#exercises(
  [IKEv2 IKE_SA_INIT이 평문인데도 안전한 이유와, 이 단계에서 노출되는 정보를 설명하라.],
  [정책 기반 VPN에서 서브넷이 10개씩인 두 사이트를 연결할 때 필요한 CHILD SA 수를 계산하고, 경로 기반으로 바꿨을 때와 비교하라.],
  [WireGuard에서 두 피어의 AllowedIPs가 겹치면 어떤 일이 일어나는가? 설정 실수의 보안 영향을 논하라.],
  [외부 MTU 1500, IPv4, ESP 터널(AES-GCM-128, NAT-T 사용)에서 TCP MSS의 안전한 값을 계산하라.],
  [ML-KEM을 IKEv2에 추가할 때 IKE 단편화가 필요한 이유를 메시지 크기 관점에서 설명하라.],
  [IKEv2 IKE_SA_INIT의 제안 목록을 중간자가 약한 알고리즘만 남기도록 바꿨다. 어느 단계에서, 어떤 값 때문에 연결이 실패하는지 설명하라.],
  [strongSwan 제안에 하이브리드와 고전 제안을 모두 넣었을 때 생기는 다운그레이드 경로와, PQ가 의무인 연결에서 설정을 어떻게 바꿔야 하는지 서술하라.],
  [WireGuard 피어의 시스템 시계가 하루 뒤로 돌아갔다. 핸드셰이크에 어떤 일이 생기는지 TAI64N 타임스탬프 관점에서 설명하라.],
  [지사 30개를 듀얼 허브–스포크로 구성할 때 필요한 터널 수와, 같은 지사를 풀 메시로 구성할 때의 터널 수를 비교하라.],
  [SSL VPN 장비 침해가 의심될 때 재부팅보다 증거 보존이 먼저인 이유와, 재구축 시 설정 백업을 그대로 복원하면 안 되는 이유를 설명하라.],
)
