#import "/style/theme.typ": *

= 로드밸런싱: L4·L7·GSLB

#intro[
  - 로드밸런서가 해결하는 문제: 확장성, 가용성, 유지보수, 보안 경계
  - L4 로드밸런싱의 데이터 경로: NAT, DSR, IPIP/GUE 캡슐화, ECMP 앞단 구성
  - 일관 해싱과 Google Maglev 알고리즘, 연결 추적과 백엔드 변경 시의 흐름 보존
  - L7 프록시: TLS 종단, HTTP/2·gRPC, 라우팅 규칙, 재시도·서킷 브레이커·아웃라이어 감지
  - HAProxy·Envoy·nginx 설정 예와 헬스체크 설계
  - GSLB: DNS 기반 전역 분산, EDNS Client Subnet, 애니캐스트, 장애 조치 시간
  - 로드밸런서를 겨냥한 공격과 방어
]

== 로드밸런서는 무엇을 해결하는가

웹 서비스 하나가 서버 한 대로 감당되던 시절은 오래전에 끝났다. 오늘날 국내 포털이나 커머스 메인 페이지 하나는 초당 수십만 요청을 받고, 그 뒤에는 수백에서 수천 개의 컨테이너가 있다. 사용자는 이 모든 것을 `www.example.co.kr` 이라는 하나의 이름과, 그 이름이 가리키는 몇 개의 IP 주소로만 본다. 하나의 주소를 여러 서버로 나누어 주는 장치가 *로드밸런서(Load Balancer, LB)* 다.

로드밸런서가 제공하는 가치는 네 가지로 정리된다.

+ *수평 확장* — 서버를 더하는 것만으로 처리량이 늘어난다. 클라이언트는 아무것도 바꾸지 않는다.
+ *가용성* — 헬스체크로 죽은 서버를 풀에서 빼고, 남은 서버로 트래픽을 보낸다. 서버 장애가 서비스 장애가 되지 않는다.
+ *무중단 운영* — 배포할 때 서버를 하나씩 드레인(drain)해 신규 연결을 멈추고 기존 연결이 끝나기를 기다린 뒤 교체한다. 블루/그린·카나리 배포도 LB의 가중치 조절로 구현된다.
+ *경계 기능* — TLS 종단, DDoS 흡수, WAF, 인증, 레이트 리밋 등 모든 요청이 반드시 지나가는 지점이라는 특성을 이용한다.

로드밸런서는 보는 계층에 따라 크게 둘로 나뉜다. *L4 로드밸런서* 는 IP 헤더와 TCP/UDP 포트, 즉 5-튜플(출발지 IP, 목적지 IP, 출발지 포트, 목적지 포트, 프로토콜)만 보고 패킷을 백엔드로 보낸다. *L7 로드밸런서* 는 TCP 연결을 직접 받아 TLS를 풀고 HTTP 요청을 해석한 뒤, URL 경로나 헤더에 따라 새 연결로 백엔드에 요청을 다시 보낸다. 둘은 경쟁 관계가 아니라 계층 관계다. 대형 서비스는 거의 예외 없이 "ECMP 라우터 → L4 → L7 → 애플리케이션" 의 다단 구조를 쓴다.

#fig("/figures/p03/ch25-l4-l7.svg", [L4 패킷 전달형과 L7 프록시형 로드밸런서. L4는 헤더만 보고 전달하며 응답이 우회할 수 있고, L7은 연결을 둘로 나눠 내용 기반으로 라우팅한다], width: 95%)

#table(
  columns: (auto, 1fr, 1fr),
  [항목], [L4 로드밸런서], [L7 로드밸런서],
  [판단 근거], [5-튜플, 해시], [Host, 경로, 헤더, 쿠키, gRPC 메서드],
  [연결], [클라이언트↔백엔드 단일 TCP 연결(또는 NAT)], [클라이언트↔프록시, 프록시↔백엔드 두 연결],
  [성능 단위], [Mpps, Gbps — 코어당 수 Mpps 이상], [RPS, 동시 연결 — TLS 핸드셰이크가 병목],
  [상태], [흐름 테이블(선택), 해시로 무상태 가능], [연결·요청 단위 상태 필수],
  [기능], [헬스체크, 가중치, 세션 유지(해시)], [TLS, HTTP/2·3, 재시도, 리다이렉트, 압축, WAF],
  [대표 구현], [Maglev, Katran, IPVS, AWS NLB, F5 FastL4], [HAProxy, Envoy, nginx, AWS ALB, F5 LTM HTTP 프로파일],
)

== L4 로드밸런싱의 데이터 경로

=== VIP와 세 가지 전달 방식

L4 LB는 서비스 주소인 *VIP(Virtual IP)* 를 소유한다. VIP로 들어온 패킷을 백엔드(RIP, Real IP)로 보내는 방식은 세 가지가 있다.

*NAT 방식(Full NAT / DNAT)*. 목적지 주소를 VIP에서 RIP로 바꿔 보낸다. 응답이 반드시 LB를 거쳐 돌아와야 주소를 되돌릴 수 있으므로, 백엔드의 기본 게이트웨이를 LB로 두거나 출발지 주소까지 LB 주소로 바꾸는 Full NAT(SNAT 병행)를 쓴다. 구성이 단순하고 백엔드를 손대지 않아도 되지만, 응답 트래픽까지 LB가 처리해야 한다. 웹 트래픽은 응답이 요청보다 10\~100배 크기 때문에 이것이 큰 부담이다. Full NAT에서는 백엔드가 클라이언트 IP를 볼 수 없으므로 프록시 프로토콜(PROXY protocol)이나 `X-Forwarded-For` 같은 별도 수단이 필요하다.

*DSR(Direct Server Return)*. LB는 L2에서 목적지 MAC만 백엔드 것으로 바꿔 보낸다. 백엔드는 루프백 인터페이스에 VIP를 갖고 있어 패킷을 자기 것으로 받아들이고, 응답은 VIP를 출발지로 해서 LB를 거치지 않고 클라이언트에게 직접 보낸다. LB는 요청 방향만 처리하므로 처리량 부담이 크게 줄어든다. 단점은 LB와 백엔드가 같은 L2 세그먼트에 있어야 하고, 백엔드가 VIP에 대한 ARP에 응답하지 않도록 `arp_ignore=1`, `arp_announce=2` 같은 커널 설정을 해야 한다는 점이다.

*터널 방식(IPIP, GUE, GRE)*. 원래 패킷을 바깥 IP 헤더로 감싸 백엔드로 보낸다. 백엔드는 디캡슐레이션 후 루프백의 VIP로 받아 DSR처럼 직접 응답한다. L2 제약이 없어 L3 Clos 패브릭(19장)과 잘 맞는다. Google Maglev는 GRE를, Meta Katran은 IPIP(또는 GUE)를 사용한다. 캡슐화로 패킷이 20바이트 커지므로, 백엔드 구간 MTU를 키우거나 클라이언트 쪽 MSS를 줄여야 한다. 이 처리를 빠뜨리면 큰 패킷만 사라지는, 진단하기 어려운 장애가 생긴다.

#table(
  columns: (auto, 1fr, 1fr, 1fr),
  [방식], [응답 경로], [토폴로지 제약], [클라이언트 IP 보존],
  [NAT/Full NAT], [LB 경유], [없음(SNAT 시)], [Full NAT은 불가 → PROXY 프로토콜],
  [DSR(L2)], [직접 반환], [같은 L2 필요], [보존],
  [IPIP/GUE 터널], [직접 반환], [L3로 충분, MTU 주의], [보존],
)

=== ECMP로 LB 자체를 확장하기

LB 한 대가 감당하는 양에는 한계가 있고, LB가 한 대면 그것이 단일 장애점이 된다. 전통적 해법은 액티브/스탠바이 이중화(VRRP)였지만, 스탠바이는 평소 놀고 있다. 하이퍼스케일러가 택한 방법은 *모든 LB 노드가 같은 VIP를 BGP로 광고* 하고, 앞단 라우터가 ECMP 해시로 트래픽을 나누게 하는 것이다. LB 노드를 추가하면 그대로 용량이 늘고, 노드가 죽으면 BGP 세션이 끊겨 라우터가 해당 경로를 뺀다.

여기서 핵심 문제가 생긴다. ECMP 멤버 수가 바뀌면 라우터의 해시 결과가 바뀌어, 진행 중인 TCP 흐름이 *다른 LB 노드로* 옮겨 간다. 새 LB 노드가 그 흐름을 기존 노드와 *같은 백엔드* 로 보내지 못하면 연결은 RST로 끊긴다. 따라서 LB 계층은 다음 두 조건을 만족해야 한다.

- 모든 LB 노드가 같은 입력(5-튜플)에 대해 같은 백엔드를 고른다 — 해시 기반의 *결정적 선택*.
- 백엔드 집합이 바뀌어도 기존 흐름의 대부분이 같은 백엔드에 남는다 — *일관성(consistency)*.

여기에 각 노드의 로컬 *연결 추적 테이블* 을 더한다. 이미 본 흐름은 테이블을 따르고, 처음 보는 흐름만 해시로 결정한다. 백엔드가 바뀌어도 기존 흐름은 테이블 덕분에 유지되고, ECMP 재배치로 다른 노드에 간 흐름은 일관 해시 덕분에 대부분 같은 백엔드로 간다. 두 장치가 서로의 약점을 덮는 구조다.

#note("라우터 쪽 대책: Resilient Hashing")[
  최근 데이터센터 스위치 ASIC은 *resilient(consistent) ECMP hashing* 을 지원한다. 멤버 하나가 빠질 때 그 멤버가 쓰던 버킷만 다른 멤버로 재배정하고 나머지 버킷은 그대로 둔다. Linux 커널도 5.13부터 nexthop 그룹에 `type resilient` 를 지원한다. LB 앞단 라우터에서 이 기능을 켜 두면 LB 노드 증감 시 흐름 재배치가 크게 줄어든다.
]

=== 일관 해싱과 Maglev

가장 단순한 선택은 `hash(5-튜플) mod N` 이다. 그러나 N이 하나만 바뀌어도 거의 모든 흐름의 결과가 바뀐다. N에서 N+1로 갈 때 결과가 유지되는 비율은 대략 1/(N+1)에 불과하다.

1997년 Karger 등이 제안한 *일관 해싱(consistent hashing, 해시 링)* 은 백엔드와 키를 같은 원 위에 해시해, 키를 시계 방향으로 처음 만나는 백엔드에 배정한다. 백엔드 하나가 빠지면 그 구간의 키만 이웃에게 넘어간다. 다만 링 방식은 부하 편차가 크다. 이를 줄이려 백엔드마다 수백 개의 가상 노드를 두면 메모리와 조회 비용이 늘어난다. 이 외에도 Rendezvous(HRW) 해싱, Jump Consistent Hash 등이 있다.

Google은 2016년 NSDI 논문 「Maglev: A Fast and Reliable Software Network Load Balancer」에서 *Maglev 해싱* 을 발표했다. 목표는 두 가지였다. 첫째, 백엔드 간 부하를 거의 완벽하게 균등하게. 둘째, 백엔드 변경 시 재배치를 최소로. 그리고 패킷당 조회는 배열 인덱싱 한 번이어야 했다.

알고리즘은 다음과 같다. 크기 M(백엔드 수보다 훨씬 큰 소수, 논문은 65537을 기본으로 씀)의 룩업 테이블을 만든다. 각 백엔드 i에 대해 두 해시로 `offset = h1(name) mod M`, `skip = h2(name) mod (M-1) + 1` 을 구하면, 순열 `permutation[i][j] = (offset + j × skip) mod M` 이 0부터 M-1까지 모든 슬롯을 한 번씩 방문한다(M이 소수이므로). 그다음 백엔드들이 *돌아가며* 자기 순열에서 아직 비어 있는 첫 슬롯을 차지한다. 모든 슬롯이 찰 때까지 반복한다.

#fig("/figures/p03/ch25-maglev.svg", [Maglev 룩업 테이블 채우기 예(논문의 M=7 예시). 백엔드들이 차례로 자기 선호 순열의 빈 슬롯을 차지하므로 슬롯 수가 거의 균등하다], width: 95%)

돌아가며 하나씩 차지하므로 각 백엔드의 슬롯 수 차이는 최대 1이다(가중치는 차례를 더 자주 주는 방식으로 구현). 백엔드 하나가 빠져 테이블을 다시 만들면, 남은 백엔드는 대부분 같은 슬롯을 다시 차지한다. 재배치는 완벽하게 최소는 아니지만 실측상 매우 작다. 논문은 이 "약간의 비일관성" 을 연결 추적 테이블로 흡수한다고 설명한다.

```python
def maglev_table(backends, M=65537):
    import hashlib
    def h(s, salt):
        return int.from_bytes(hashlib.sha256((salt + s).encode()).digest()[:8], "big")
    perm = []
    for b in backends:
        offset = h(b, "o") % M
        skip = h(b, "s") % (M - 1) + 1
        perm.append((offset, skip))
    table = [-1] * M
    nxt = [0] * len(backends)
    filled = 0
    while True:
        for i, (off, sk) in enumerate(perm):
            c = (off + nxt[i] * sk) % M
            while table[c] >= 0:          # 이미 찬 슬롯은 건너뛴다
                nxt[i] += 1
                c = (off + nxt[i] * sk) % M
            table[c] = i
            nxt[i] += 1
            filled += 1
            if filled == M:
                return table

def pick(table, backends, five_tuple):
    return backends[hash(five_tuple) % len(table)]
```

Envoy는 `MAGLEV` 와 `RING_HASH` 를 로드밸런싱 정책으로 직접 제공하며, Cilium의 kube-proxy 대체 모드도 서비스 백엔드 선택에 Maglev를 쓸 수 있다(`loadBalancer.algorithm=maglev`). Meta의 Katran 역시 Maglev 변형 해시를 XDP 프로그램 안에서 구현한다.

=== 소프트웨어 L4의 구현: 커널 우회와 XDP

Maglev 이전의 L4 LB는 F5·Citrix·A10 같은 전용 하드웨어 어플라이언스가 주류였다. 액티브/스탠바이 한 쌍이 수십 Gbps를 처리했고, 용량이 부족하면 더 큰 상자를 샀다. 하이퍼스케일러는 범용 서버에서 수평 확장되는 소프트웨어 LB로 방향을 틀었다.

- *Linux IPVS* — 커널 안의 L4 LB. NAT, DR(DSR), TUN(IPIP) 모드와 rr, wrr, lc, sh(source hash), mh(Maglev hash, 커널 4.18+) 스케줄러를 지원한다. `keepalived` 와 함께 쓰는 고전적 구성이며 Kubernetes kube-proxy의 IPVS 모드도 이것이다.
- *Google Maglev* — 커널을 우회해 NIC 큐에서 패킷을 직접 읽는 사용자 공간 구현. 논문 기준 머신 한 대가 10 Gbps 라인 레이트(작은 패킷)를 처리했다.
- *Meta Katran* — 2018년 오픈소스로 공개된 XDP/eBPF 기반 L4 LB. 패킷이 커널 네트워크 스택에 올라가기 전 NIC 드라이버 단계에서 처리되므로, 같은 서버에서 다른 워크로드와 함께 돌릴 수 있다.
- *Cilium·Cloudflare Unimog* — eBPF로 L4 LB를 구현하는 흐름은 클라우드 네이티브 환경의 기본이 됐다. Cloudflare는 모든 서버가 LB 역할을 겸하는 Unimog을 2020년 공개했다.

IPVS로 Maglev 해시 기반 DSR 서비스를 만드는 예는 다음과 같다.

```bash
# LB 노드: VIP 10.0.0.100:443, Maglev 해시(mh), DR(DSR) 모드
modprobe ip_vs_mh
ipvsadm -A -t 10.0.0.100:443 -s mh -b flag-1,flag-2   # flag-1: fallback, flag-2: port 포함
ipvsadm -a -t 10.0.0.100:443 -r 10.0.1.11 -g -w 100
ipvsadm -a -t 10.0.0.100:443 -r 10.0.1.12 -g -w 100
ipvsadm -Ln --stats

# 백엔드: 루프백에 VIP, ARP 응답 억제
ip addr add 10.0.0.100/32 dev lo
sysctl -w net.ipv4.conf.all.arp_ignore=1
sysctl -w net.ipv4.conf.all.arp_announce=2
```

== 부하 분산 알고리즘

어떤 백엔드를 고를지 결정하는 알고리즘은 L4·L7 공통의 주제다.

#table(
  columns: (auto, 1fr, 1fr),
  [알고리즘], [동작], [적합한 상황],
  [라운드로빈 / 가중 라운드로빈], [순서대로(가중치 비율로) 배정], [요청 비용이 균일, 백엔드 성능 차이가 고정],
  [최소 연결(Least Connections)], [활성 연결이 가장 적은 백엔드], [긴 연결(WebSocket, DB), 처리 시간 편차 큼],
  [최소 요청(Least Request)], [진행 중 요청이 적은 쪽], [HTTP/2 다중화 환경, Envoy 기본 권장],
  [P2C(Power of Two Choices)], [무작위로 2개 뽑아 덜 바쁜 쪽], [분산 LB가 각자 부분 정보만 가질 때],
  [소스 IP 해시 / 일관 해시], [키의 해시로 결정], [세션 고정, 캐시 적중률(키 기반 샤딩)],
  [최소 응답 시간 / EWMA], [지연의 지수 이동평균이 낮은 쪽], [이질적 백엔드, 지연 민감 서비스],
)

*P2C* 는 현대 분산 LB에서 특히 중요하다. LB 노드 수십 대가 각자 "최소 연결" 을 계산하면, 모두가 동시에 같은 "가장 한가한" 백엔드로 몰리는 *군집(herd)* 현상이 생긴다. 무작위 두 개 중 나은 쪽을 고르면 이 군집이 사라지면서도 부하 분산 품질은 거의 최적에 가깝다는 것이 Mitzenmacher의 고전적 결과다. Envoy의 `LEAST_REQUEST` 는 기본적으로 P2C로 동작한다.

또 하나의 실무 이슈는 *슬로 스타트(slow start)* 다. 새로 투입된 백엔드는 JIT 컴파일·캐시가 차가운 상태인데, 최소 연결 알고리즘은 연결이 0인 이 서버에 트래픽을 한꺼번에 몰아준다. HAProxy의 `slowstart 30s`, Envoy의 `slow_start_config` 처럼 가중치를 시간에 따라 서서히 올리는 설정을 켜 두어야 한다.

== L7 로드밸런싱

=== 풀 프록시의 동작

L7 LB는 클라이언트의 TCP 연결을 끝까지 받아들이고(terminate), TLS 핸드셰이크를 수행하고, HTTP 요청을 파싱한 뒤 라우팅 규칙에 따라 백엔드를 고른다. 백엔드로는 *별도의* 연결을 쓰며, 보통 미리 열어 둔 커넥션 풀을 재사용한다. 이 구조에서 생기는 이점은 크다.

- *HTTP 의미 기반 라우팅*: `/api/*` 는 API 클러스터로, `/static/*` 은 캐시로, `Host: m.example.com` 은 모바일 백엔드로 보낸다. 헤더·쿠키에 따른 카나리 배포(예: `x-canary: 1` 이면 신버전)도 가능하다.
- *연결 다중화*: 클라이언트 수만 개의 HTTP/1.1 연결을 백엔드 쪽 수백 개의 HTTP/2 연결로 묶을 수 있다. 백엔드의 연결 수 부담이 크게 준다.
- *프로토콜 변환*: 클라이언트는 HTTP/3(QUIC)로, 백엔드는 HTTP/1.1로. gRPC-Web을 gRPC로 바꾸는 것도 프록시의 일이다.
- *복원력 기능*: 타임아웃, 재시도, 서킷 브레이커, 아웃라이어 감지, 요청 헤징(hedging).
- *관측성*: 요청 단위 지연·상태 코드 메트릭, 분산 트레이싱 헤더 주입, 접근 로그.

대가도 있다. TLS 종단과 HTTP 파싱은 CPU를 많이 쓰고, 프록시가 두 연결의 버퍼를 모두 들고 있어야 하므로 메모리 사용량이 크다. 또한 프록시는 평문을 보게 되므로 *보안 경계* 가 된다.

=== L7에서의 gRPC와 HTTP/2 함정

HTTP/2와 gRPC는 하나의 TCP 연결 위에 수많은 요청(스트림)을 다중화한다. 여기에 L4 LB만 두면 문제가 생긴다. 클라이언트가 처음 연결한 백엔드 하나에 모든 요청이 계속 실린다. Kubernetes에서 gRPC 서비스를 ClusterIP(kube-proxy L4)로만 노출했을 때 "파드를 늘려도 부하가 한 파드에만 걸린다" 는 현상이 바로 이것이다. 해법은 요청 단위로 분산하는 L7 프록시(Envoy, 서비스 메시)를 두거나, gRPC 클라이언트 측 LB(xDS, `round_robin` 정책)를 쓰는 것이다. 또는 서버가 주기적으로 `GOAWAY` 를 보내 연결 수명을 제한(`max_connection_age`)해 재분산을 유도한다.

=== 재시도, 타임아웃, 서킷 브레이커

L7 LB에 무분별한 재시도를 켜면 장애가 증폭된다. 백엔드가 과부하로 느려지면 타임아웃이 늘고, 그 요청을 모두 재시도하면 부하가 두 배, 세 배가 된다. 이것이 *재시도 폭풍(retry storm)* 이다. 실무 원칙은 다음과 같다.

- 재시도는 *멱등(idempotent)* 요청(GET, PUT, 명시적으로 표시된 POST)에만.
- 재시도 *예산(budget)*: 전체 요청 대비 재시도 비율을 예컨대 20% 이하로 제한(Envoy `retry_budget`).
- 지수 백오프 + 지터.
- 타임아웃은 상위로 갈수록 길게, 하위로 갈수록 짧게(데드라인 전파).
- *서킷 브레이커*: 백엔드별 최대 연결·대기 요청·동시 재시도 수를 제한해 넘치면 즉시 503을 돌려 준다.
- *아웃라이어 감지*: 연속 5xx나 지연 이상치를 보인 호스트를 일정 시간 풀에서 축출(ejection).

=== 세션 유지(Persistence)

상태를 서버 메모리에 두는 레거시 애플리케이션은 같은 사용자를 같은 서버로 보내야 한다. 방법은 소스 IP 해시, LB가 삽입하는 쿠키(`SERVERID=web2`), 애플리케이션 세션 쿠키 해시가 있다. 소스 IP 해시는 모바일 사용자가 셀 기지국을 옮기거나 통신사 CGNAT 뒤 다수 사용자가 한 IP를 공유하면 쉽게 깨지거나 편중된다. 국내 모바일 트래픽의 상당 부분이 CGNAT을 거치므로 소스 IP 기반 고정은 피하는 편이 낫다. 근본 해법은 세션을 Redis 같은 공유 저장소로 빼서 애플리케이션을 무상태로 만드는 것이다.

== 주요 구현과 설정 예

=== HAProxy

HAProxy는 2001년 Willy Tarreau가 시작한 C 기반 프록시로, 이벤트 기반 단일 프로세스 다중 스레드 구조를 가진다. 높은 성능과 세밀한 ACL, 런타임 API(stats socket)로 무중단 가중치 조정이 가능하다는 점 때문에 국내 금융·포털에서도 오래 쓰였다.

```
global
    maxconn 200000
    nbthread 8
    ssl-default-bind-ciphersuites TLS_AES_128_GCM_SHA256:TLS_AES_256_GCM_SHA384
    ssl-default-bind-options ssl-min-ver TLSv1.2 no-tls-tickets
    stats socket /run/haproxy/admin.sock mode 600 level admin

defaults
    mode http
    timeout connect 3s
    timeout client  30s
    timeout server  30s
    timeout http-request 10s     # Slowloris 방어
    option  http-server-close
    option  forwardfor

frontend fe_https
    bind :443 ssl crt /etc/haproxy/certs/ alpn h2,http/1.1
    http-request set-header X-Forwarded-Proto https
    # 클라이언트 IP별 요청률 제한
    stick-table type ip size 1m expire 10s store http_req_rate(10s)
    http-request track-sc0 src
    http-request deny deny_status 429 if { sc_http_req_rate(0) gt 200 }
    acl is_api path_beg /api/
    use_backend be_api if is_api
    default_backend be_web

backend be_api
    balance leastconn
    option httpchk
    http-check send meth GET uri /healthz hdr Host api.internal
    http-check expect status 200
    retries 2
    retry-on conn-failure empty-response 503
    server api1 10.0.1.21:8080 check inter 2s fall 3 rise 2 slowstart 30s
    server api2 10.0.1.22:8080 check inter 2s fall 3 rise 2 slowstart 30s

backend be_web
    balance roundrobin
    cookie SERVERID insert indirect nocache httponly secure
    server web1 10.0.1.31:8080 check cookie w1
    server web2 10.0.1.32:8080 check cookie w2
```

배포 시에는 런타임 API로 서버를 드레인한다.

```bash
echo "set server be_api/api1 state drain" | socat stdio /run/haproxy/admin.sock
# 활성 세션이 0이 되면 교체 후
echo "set server be_api/api1 state ready" | socat stdio /run/haproxy/admin.sock
```

=== Envoy

Envoy는 2016년 Lyft가 공개한 C++ 프록시로, CNCF 졸업 프로젝트다. 설정을 xDS(LDS, RDS, CDS, EDS, SDS) API로 동적으로 받는 *컨트롤 플레인 친화적* 구조가 핵심이며, Istio, AWS App Mesh, Envoy Gateway, 여러 클라우드의 L7 LB가 Envoy를 데이터 평면으로 쓴다. 아래는 Maglev 해시와 아웃라이어 감지, 서킷 브레이커를 갖춘 정적 클러스터 정의다.

```yaml
clusters:
- name: cart
  type: STRICT_DNS
  connect_timeout: 1s
  lb_policy: MAGLEV
  maglev_lb_config:
    table_size: 65537
  typed_extension_protocol_options:
    envoy.extensions.upstreams.http.v3.HttpProtocolOptions:
      "@type": type.googleapis.com/envoy.extensions.upstreams.http.v3.HttpProtocolOptions
      explicit_http_config: { http2_protocol_options: {} }
  circuit_breakers:
    thresholds:
    - max_connections: 2000
      max_pending_requests: 500
      max_retries: 50
  outlier_detection:
    consecutive_5xx: 5
    interval: 5s
    base_ejection_time: 30s
    max_ejection_percent: 30
  health_checks:
  - timeout: 1s
    interval: 3s
    unhealthy_threshold: 3
    healthy_threshold: 2
    grpc_health_check: {}
  load_assignment:
    cluster_name: cart
    endpoints:
    - lb_endpoints:
      - endpoint: { address: { socket_address: { address: cart.svc, port_value: 9090 } } }
```

MAGLEV 정책은 라우트에서 해시 키를 지정해야 의미가 있다. 예컨대 `hash_policy: [{header: {header_name: x-user-id}}]` 로 사용자 단위 고정을 걸면, 백엔드가 늘거나 줄어도 대부분의 사용자는 같은 인스턴스에 남아 로컬 캐시 적중률이 유지된다. `max_ejection_percent` 는 아웃라이어 감지가 풀 전체를 비워 버리는 사고를 막는 안전장치다.

=== nginx

nginx는 웹 서버이자 리버스 프록시로 국내에서 가장 널리 쓰이는 L7 LB다. 오픈소스 버전은 기본적으로 *수동(passive) 헬스체크* 만 지원한다. 즉 실제 요청이 실패해야 서버를 일시 제외한다(`max_fails`, `fail_timeout`). 능동 헬스체크는 상용 NGINX Plus의 `health_check` 지시자나 별도 모듈이 필요하다는 점을 기억해야 한다.

```nginx
upstream api_backend {
    zone api 64k;
    least_conn;
    server 10.0.1.21:8080 max_fails=3 fail_timeout=10s;
    server 10.0.1.22:8080 max_fails=3 fail_timeout=10s;
    server 10.0.1.29:8080 backup;
    keepalive 128;                 # 백엔드 커넥션 풀
}

limit_req_zone $binary_remote_addr zone=perip:20m rate=50r/s;

server {
    listen 443 ssl;
    http2 on;
    ssl_protocols TLSv1.2 TLSv1.3;
    ssl_certificate     /etc/nginx/tls/fullchain.pem;
    ssl_certificate_key /etc/nginx/tls/privkey.pem;
    client_header_timeout 10s;
    client_body_timeout   10s;

    location /api/ {
        limit_req zone=perip burst=100 nodelay;
        proxy_pass http://api_backend;
        proxy_http_version 1.1;
        proxy_set_header Connection "";
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_next_upstream error timeout http_502 http_503;
        proxy_next_upstream_tries 2;
        proxy_connect_timeout 2s;
        proxy_read_timeout 15s;
    }
}
```

`keepalive` 를 쓰려면 `proxy_http_version 1.1` 과 빈 `Connection` 헤더를 함께 설정해야 한다. 이를 빠뜨리면 요청마다 백엔드와 새 TCP 연결을 맺어, 고부하 시 LB 쪽에 TIME_WAIT 소켓이 쌓이고 임시 포트가 고갈된다. 이는 국내 운영 현장에서 자주 보고되는 장애 패턴이다.

=== 헬스체크 설계

헬스체크는 단순해 보이지만 장애 시 시스템 전체의 동작을 결정한다.

#table(
  columns: (auto, 1fr),
  [원칙], [설명],
  [얕은 체크와 깊은 체크 분리], [LB 헬스체크는 "이 프로세스가 요청을 받을 수 있는가" 만 확인(liveness 성격). DB까지 확인하는 깊은 체크를 LB에 걸면 DB 순단 시 모든 서버가 동시에 빠져 전면 장애가 된다],
  [히스테리시스], [`fall 3 rise 2` 처럼 실패·복구 판정에 연속 횟수를 둬 깜빡임(flapping) 방지],
  [패닉 임계값], [건강한 호스트 비율이 너무 낮으면 차라리 전체에 분산(Envoy `healthy_panic_threshold` 기본 50%)],
  [드레인 신호], [배포 전 헬스체크를 일부러 실패시키거나(예: `/healthz` 503) LB API로 drain 후 연결 종료 대기],
  [체크 부하], [LB 노드 100대 × 백엔드 1000대 × 1초 간격이면 초당 10만 요청. 간격과 대상 분할을 계산할 것],
)

== GSLB: 전역 서버 부하 분산

=== DNS 기반 GSLB

데이터센터나 리전이 여러 개라면 사용자를 *어느 사이트로* 보낼지 정해야 한다. 이것이 GSLB(Global Server Load Balancing)다. 가장 흔한 구현은 권한 DNS 서버가 질의마다 다른 답을 주는 방식이다. GSLB DNS는 각 사이트의 VIP 상태를 헬스체크로 확인하고, 정책에 따라 A/AAAA 레코드를 고른다.

#fig("/figures/p03/ch25-gslb.svg", [DNS 기반 GSLB. 권한 DNS가 헬스·지연·가중치로 사이트를 골라 응답하고, 사용자는 그 IP로 직접 접속한다. 애니캐스트는 BGP 라우팅으로 같은 목적을 달성한다], width: 95%)

대표 정책은 다음과 같다.

- *페일오버(액티브/스탠바이)*: 평소 주 사이트만 응답, 장애 시 보조 사이트.
- *가중치*: 서울 70%, 부산 30%처럼 비율 분산. 사이트 이전·카나리에 쓴다.
- *지리(GeoIP) 기반*: 질의자의 위치로 가까운 리전 선택.
- *지연(latency) 기반*: 측정된 RTT가 가장 짧은 리전(AWS Route 53 지연 기반 라우팅 등).

DNS GSLB의 근본적 한계는 *캐시* 다. 첫째, 권한 DNS가 보는 질의자는 사용자가 아니라 통신사·공용 *재귀 리졸버* 다. 사용자가 8.8.8.8 같은 공용 리졸버를 쓰면 위치 판단이 어긋난다. 이를 보완하는 것이 *EDNS Client Subnet(ECS, RFC 7871)* 으로, 리졸버가 사용자 주소의 앞부분(예: /24)을 질의에 실어 보낸다. 다만 ECS는 프라이버시 문제로 지원하지 않는 공용 리졸버도 있다. 둘째, TTL이 만료되기 전까지 리졸버와 단말은 옛 답을 쓴다. TTL을 30\~60초로 낮춰도 일부 클라이언트와 앱 런타임은 TTL을 무시하고 오래 캐시하므로, *DNS 페일오버는 수 분에 걸친 꼬리* 를 남긴다고 가정하고 설계해야 한다.

=== 애니캐스트

애니캐스트는 같은 IP 프리픽스를 여러 PoP에서 BGP로 광고해, 인터넷 라우팅이 각 사용자를 "BGP 기준으로 가까운" PoP로 보내게 하는 방식이다(BGP 경로 선택은 13장 참조). DNS 캐시 문제가 없고, PoP가 광고를 거두면 BGP 수렴 시간(수 초~수십 초) 안에 트래픽이 이동한다. Cloudflare, Google 공용 DNS, 루트 DNS 서버가 대표 사례다. 대신 어느 사용자가 어디로 갈지는 상대 망의 라우팅 정책이 결정하므로 세밀한 제어가 어렵고, 경로가 바뀌면 진행 중 TCP 연결이 다른 PoP로 넘어가 끊길 수 있다. 짧은 UDP(DNS)나 짧은 HTTP 요청에 특히 잘 맞는다. AWS Global Accelerator, Google Cloud의 글로벌 외부 LB도 애니캐스트 IP를 전면에 두고 내부 백본으로 리전까지 운반하는 구조다.

#table(
  columns: (auto, 1fr, 1fr),
  [항목], [DNS GSLB], [애니캐스트],
  [제어 단위], [질의(리졸버) 단위, 정책 세밀], [라우팅 단위, 거친 제어],
  [장애 전환], [TTL+캐시 — 수십 초~수 분 꼬리], [BGP 수렴 — 수 초~수십 초],
  [연결 안정성], [접속 후 IP 고정, 안정적], [경로 변경 시 TCP 끊김 가능],
  [필요 자원], [권한 DNS, 헬스체크], [자체 AS·프리픽스, 다수 PoP의 BGP 피어링],
  [대표 사례], [Route 53, NS1, F5 DNS(GTM)], [Cloudflare, Google 공용 DNS, 루트 DNS],
)

실무에서는 둘을 섞는다. 애니캐스트 DNS로 GSLB 권한 서버 자체를 보호하고, 그 DNS가 사이트별 유니캐스트 VIP를 돌려 주는 식이다. 또 HTTP 계층에서 `Alt-Svc` 나 HTTPS RR(SVCB)로 HTTP/3 엔드포인트를 알리는 방법도 쓰인다.

== TLS 종단과 QUIC 로드밸런싱

=== TLS를 어디서 끝낼 것인가

L7 LB 설계에서 가장 먼저 정할 것은 TLS 종단 위치다. 선택지는 세 가지다.

#table(
  columns: (auto, 1fr, 1fr),
  [방식], [동작], [고려 사항],
  [엣지 종단(offload)], [LB에서 TLS를 풀고 백엔드로 평문 HTTP], [가장 빠르고 단순. 내부망 평문 구간이 생기므로 규제 환경에서는 부적합할 수 있음],
  [재암호화(re-encrypt)], [LB에서 풀고 내용을 본 뒤 백엔드로 새 TLS], [L7 기능과 종단 간 암호화를 모두 얻음. CPU 비용 두 배, 내부 인증서 관리 필요],
  [패스스루(passthrough)], [LB는 TLS를 풀지 않고 SNI만 보고 L4로 전달], [키를 LB에 두지 않음. 경로 기반 라우팅·WAF 불가],
)

패스스루 모드에서도 LB는 TLS ClientHello의 *SNI(Server Name Indication)* 필드를 읽어 호스트별로 백엔드를 고를 수 있다. HAProxy의 `mode tcp` + `req.ssl_sni`, nginx의 `ssl_preread` 모듈이 이 기능이다. 다만 TLS 1.3의 *ECH(Encrypted Client Hello)* 가 보급되면 바깥 SNI는 공용 프런트 이름만 담게 되므로, SNI 기반 라우팅을 쓰는 사업자는 ECH 키를 직접 운영하는 구조로 바뀌어야 한다.

TLS 핸드셰이크 비용은 L7 LB 용량 계획의 핵심 변수다. 새 연결마다 비대칭 키 연산(ECDHE 키 교환, RSA/ECDSA 서명)이 필요하므로, 같은 서버라도 "초당 신규 TLS 연결 수" 가 "초당 요청 수" 보다 훨씬 먼저 한계에 닿는다. 대책은 다음과 같다.

- *ECDSA 인증서 우선*: 같은 보안 강도에서 RSA 2048보다 서명 연산이 훨씬 싸다. RSA를 병행해 구형 클라이언트를 지원하는 이중 인증서 구성이 흔하다.
- *세션 재개*: TLS 1.3 PSK(세션 티켓) 재개는 비대칭 연산을 줄인다. 여러 LB 노드에서 재개하려면 티켓 키를 공유해야 하며, 이 키는 주기적으로 교체해야 순방향 비밀성(forward secrecy)이 유지된다.
- *연결 재사용*: HTTP/2·HTTP/3는 연결 하나로 많은 요청을 보내므로 핸드셰이크 횟수 자체를 줄인다.
- *하드웨어 가속*: AES-NI는 대칭 암호를 사실상 공짜로 만들고, Intel QAT 같은 가속기나 SmartNIC에 비대칭 연산을 맡기는 구성도 있다.

=== QUIC과 연결 ID 기반 라우팅

HTTP/3는 UDP 위의 QUIC(RFC 9000)을 쓴다. QUIC은 L4 LB에 새로운 문제를 던진다. 클라이언트가 Wi-Fi에서 LTE로 옮기면 출발지 IP와 포트가 바뀌지만 QUIC 연결은 *연결 ID(Connection ID)* 로 유지된다(연결 이주, connection migration). 5-튜플 해시를 쓰는 LB는 이주한 패킷을 다른 백엔드로 보내 연결을 깨뜨린다.

해법은 서버가 발급하는 연결 ID 안에 *백엔드 식별 정보* 를 인코딩하고, LB가 5-튜플 대신 연결 ID로 라우팅하는 것이다. IETF QUIC 작업 그룹의 *QUIC-LB* 초안(draft-ietf-quic-load-balancers)이 이 형식을 표준화하고 있으며, 서버 ID를 평문으로 넣는 방식과 블록 암호로 감추는 방식을 정의한다. 백엔드 정보가 연결 ID에 그대로 보이면 외부 관찰자가 서버 수나 배치를 추정할 수 있으므로, 공개 서비스에서는 암호화 모드를 쓰는 편이 바람직하다. Katran, Envoy, Cloudflare 등 주요 구현이 연결 ID 기반 라우팅을 지원하거나 실험하고 있다.

또 하나의 차이는 UDP라는 점이다. 많은 기업 방화벽과 일부 통신망이 UDP 443을 제한하므로, 브라우저는 HTTP/3 실패 시 TCP 기반 HTTP/2로 되돌아간다. LB는 두 경로를 모두 제공하고, `Alt-Svc` 헤더나 DNS의 HTTPS 레코드로 HTTP/3 가능 여부를 알린다. UDP 플러드 방어에는 QUIC의 Retry 패킷(주소 검증 토큰)을 활용한다. TCP SYN 쿠키와 비슷하게, 출발지 주소가 실제로 존재하는지 확인한 뒤에야 서버가 상태를 만든다.

== 용량 계획과 관측

=== 무엇을 측정할 것인가

LB는 병목이 여러 군데에서 생긴다. 한 지표만 보면 엉뚱한 곳을 증설하게 된다.

#table(
  columns: (auto, 1fr),
  [지표], [의미와 한계 징후],
  [pps / Gbps], [L4 데이터 경로 한계. NIC 큐별 CPU 사용률이 한쪽으로 쏠리면 RSS 해시 불균형 의심],
  [신규 연결/초(CPS)], [TLS 핸드셰이크·연결 추적 테이블 생성 비용. L7 용량의 1차 제약],
  [동시 연결 수], [메모리(소켓 버퍼, 흐름 테이블) 한계. WebSocket·롱폴링 서비스에서 지배적],
  [요청/초(RPS)와 지연 분위수], [p50이 아닌 p99·p999로 판단. LB 자체 지연과 백엔드 지연을 분리 계측],
  [임시 포트 사용량], [LB→백엔드 방향 SNAT·프록시 연결의 (출발지 IP, 포트) 조합 고갈. 백엔드 주소당 약 2.8만~6.4만 연결 한계],
  [헬스 상태 변화율], [플래핑 감지. 다수 백엔드 동시 실패는 공통 의존성 장애 신호],
)

임시 포트 고갈은 특히 흔하다. 프록시가 백엔드 하나(IP, 포트)에 연결할 때 출발지 IP가 하나라면 Linux 기본 `ip_local_port_range`(32768–60999) 기준 약 2만 8천 개가 한계다. 커넥션 풀 재사용, 출발지 IP 여러 개 바인딩, 백엔드 포트 다중화, 범위 확장으로 대응한다.

=== 드레인과 무중단 배포의 세부

연결 드레인은 "새 연결은 받지 않고, 기존 연결은 끝날 때까지 기다린다" 는 단순한 개념이지만 프로토콜마다 끝내는 방법이 다르다.

- *HTTP/1.1*: 응답에 `Connection: close` 를 붙여 클라이언트가 다음 요청을 새 연결로 하도록 유도한다.
- *HTTP/2·gRPC*: `GOAWAY` 프레임을 보내 "이 스트림 ID 이후로는 받지 않는다" 고 알린다. 처리 중인 스트림은 완료한다.
- *WebSocket·장기 연결*: 애플리케이션 수준의 재연결 신호가 필요하다. 드레인 타임아웃(예: 5분) 이후에는 강제로 끊고, 클라이언트가 지수 백오프로 재접속하게 설계한다. 수만 연결이 동시에 재접속하는 *재연결 폭풍* 을 막으려면 노드별 드레인을 시차를 두고 진행한다.
- *L4 LB 백엔드 제거*: 연결 추적 테이블에 남은 흐름은 계속 같은 백엔드로 보내고, 신규 흐름만 해시 테이블에서 제외한다. Maglev 계열은 이를 위해 테이블 재생성과 연결 테이블 유지를 함께 쓴다.

Kubernetes에서는 파드 종료 시 엔드포인트 제거와 컨테이너의 SIGTERM이 *동시에* 일어나므로, 외부 LB가 엔드포인트 제거를 반영하기 전에 프로세스가 종료돼 502가 나는 경우가 많다. `preStop` 훅에서 몇 초 대기하고, 애플리케이션이 SIGTERM을 받으면 새 요청 수락을 멈추되 진행 중 요청은 마치도록 구현하는 것이 정석이다.

=== 하드웨어 어플라이언스와 소프트웨어 LB의 선택

#table(
  columns: (auto, 1fr, 1fr),
  [관점], [하드웨어 ADC(F5, Citrix, A10 등)], [소프트웨어 LB(HAProxy, Envoy, IPVS, XDP)],
  [확장 방식], [수직 확장(더 큰 모델), 액티브/스탠바이], [수평 확장(노드 추가, ECMP)],
  [비용 구조], [장비·라이선스·유지보수 계약], [범용 서버 + 운영 인력],
  [기능], [통합 GUI, iRules 같은 스크립트, 인증 획득 제품], [오픈소스 생태계, 코드형 설정, API 우선],
  [변경 속도], [벤더 펌웨어 주기], [CI/CD로 일 단위 배포 가능],
  [적합 환경], [규제 산업의 레거시, 소규모 운영팀], [대규모·클라우드 네이티브, 자동화 역량 보유 조직],
)

국내 금융·공공 분야는 보안 인증(CC 인증 등)과 감사 대응 때문에 상용 ADC를 여전히 많이 쓰고, 인터넷 기업은 소프트웨어 LB 비중이 높다. 같은 조직 안에서도 외부 진입점은 상용 장비, 내부 서비스 간 통신은 Envoy 기반 메시처럼 혼합 구성이 일반적이다.

== 클라우드와 Kubernetes에서의 로드밸런싱

퍼블릭 클라우드에서는 위 개념들이 관리형 서비스로 포장된다. AWS를 예로 들면 *NLB* 는 L4(TCP/UDP/TLS) LB로 고정 IP와 클라이언트 IP 보존을 제공하고, *ALB* 는 HTTP/HTTPS/gRPC L7 LB로 경로·호스트 기반 라우팅과 WAF 연동을 제공한다. *GWLB* 는 GENEVE 캡슐화로 방화벽 같은 가상 어플라이언스 앞에 투명하게 끼어드는 LB다. Google Cloud와 Azure, 국내의 네이버 클라우드·KT 클라우드·NHN 클라우드도 비슷한 L4/L7 구분의 LB 상품을 제공한다.

Kubernetes에서는 계층이 하나 더 있다.

- *Service(ClusterIP)* — kube-proxy(iptables/IPVS) 또는 Cilium eBPF가 구현하는 클러스터 내부 L4 LB.
- *Service(LoadBalancer)* — 클라우드 컨트롤러가 외부 L4 LB를 만든다. 온프레미스에서는 MetalLB가 BGP나 L2(ARP)로 VIP를 광고한다.
- *Ingress / Gateway API* — L7 라우팅. Gateway API는 Ingress의 한계(벤더별 어노테이션 난립)를 대체하는 표준으로, 2023년 v1.0 GA 이후 Envoy Gateway, Istio, Cilium, NGINX 등이 구현한다.
- *서비스 메시* — 파드마다 붙는 사이드카(또는 Istio ambient 모드의 노드 단위 ztunnel과 웨이포인트 프록시)가 서비스 간 L7 LB와 mTLS를 담당한다.

`externalTrafficPolicy: Local` 은 꼭 이해해야 할 설정이다. 기본값 `Cluster` 는 어느 노드로 들어온 트래픽이든 다른 노드의 파드로 다시 보내며 SNAT을 하므로 클라이언트 IP가 사라진다. `Local` 은 해당 노드에 파드가 있을 때만 받고 클라이언트 IP를 보존하지만, 파드가 없는 노드는 외부 LB 헬스체크에서 빠져야 하고 노드별 파드 수 불균형이 부하 불균형으로 이어진다.

#practice("국내 대규모 서비스의 다단 로드밸런싱")[
  국내 포털·메신저·커머스 기업들이 기술 블로그와 컨퍼런스(예: NAVER DEVIEW, if(kakao), 우아한테크코스 발표 등)에서 공개해 온 구조는 큰 틀에서 비슷하다. 아래는 그 공통점을 일반화한 것이며 특정 회사의 내부 설정이 아니다.

  - *2개 이상 데이터센터 + GSLB*: 수도권과 비수도권(또는 수도권 내 복수 센터)에 서비스를 분산하고, 권한 DNS 기반 GSLB로 비율과 장애 전환을 관리한다. 2022년 10월 판교 데이터센터 화재로 인한 대규모 서비스 장애 이후, 여러 기업이 *센터 단위 장애를 가정한 이중화 훈련* 과 "한 센터가 통째로 사라져도 나머지 센터가 전체 트래픽을 받을 수 있는 용량" 확보를 공개적으로 강조했다.
  - *하드웨어 L4에서 소프트웨어 L4로*: 과거 전용 L4 스위치 이중화 구성에서, 범용 서버 기반 IPVS·DPDK·XDP L4와 BGP ECMP 앵커 구조로 옮겨 가는 사례가 발표돼 왔다.
  - *L7은 nginx/Envoy, 내부는 메시*: 외부 진입점은 nginx·HAProxy·Envoy 기반 게이트웨이, 서비스 간 호출은 gRPC + 클라이언트 측 LB나 서비스 메시로 처리하는 구성이 흔하다.

  현장에서 얻는 교훈은 장비보다 *운영 절차* 쪽에 있다. GSLB TTL과 장애 전환 시간을 실제로 측정하고, 헬스체크가 DB 의존성 때문에 연쇄적으로 실패하지 않는지 검증하며, 센터 전환 훈련을 정기적으로 실시해야 한다. 공공·금융 분야는 전자금융감독규정과 행정·공공기관 정보시스템 관련 지침이 요구하는 재해복구(DR) 목표 시간도 함께 고려해 설계한다.
]

== 로드밸런서의 보안

로드밸런서는 모든 트래픽의 첫 관문이다. 공격자에게는 우회해야 할 장벽이자, 무너뜨리면 서비스 전체가 멈추는 표적이다.

=== 대표 위협

- *SYN 플러드와 연결 테이블 고갈*: 상태를 유지하는 L4 LB나 방화벽은 반쯤 열린 연결로 테이블이 찬다. SYN 쿠키, XDP 단계의 조기 폐기, 무상태 해시 기반 설계로 대응한다.
- *Slowloris / Slow POST*: 헤더나 바디를 아주 천천히 보내 프록시의 연결 슬롯을 점유한다. `timeout http-request`, `client_header_timeout` 같은 헤더·바디 수신 타임아웃과 IP별 동시 연결 제한으로 막는다.
- *HTTP/2 Rapid Reset(CVE-2023-44487)*: 2023년 10월 공개된 공격으로, 스트림을 열자마자 RST_STREAM으로 취소하는 과정을 반복해 서버 측 작업만 유발한다. Google·Cloudflare·AWS가 초당 수억 건 규모의 공격을 보고했고, nginx·Envoy·HAProxy·Go·Netty 등 거의 모든 구현이 패치를 냈다. 연결당 스트림 생성·취소율 제한이 핵심 대책이다. 2024년에는 CONTINUATION 프레임 플러드 계열 취약점도 다수 구현에서 공개됐다.
- *HTTP 요청 스머글링*: 프론트 프록시와 백엔드가 `Content-Length` 와 `Transfer-Encoding` 을 다르게 해석하는 틈을 이용해 요청을 끼워 넣는다. 프록시와 백엔드 사이를 HTTP/2로 통일하고, 애매한 요청은 프록시에서 거부하도록 설정한다.
- *헤더 위조*: 클라이언트가 직접 `X-Forwarded-For` 를 넣어 IP 기반 접근 제어를 우회한다. 신뢰 경계의 첫 프록시는 들어온 값을 덮어써야 한다.
- *원본 직접 공격*: CDN·클라우드 LB 뒤에 숨은 원본 서버 IP가 노출되면 공격자는 LB를 건너뛴다.

#security("로드밸런서 계층 방어 체크리스트")[
  - *원본 차단*: 백엔드와 원본은 LB·CDN의 주소 대역에서 오는 트래픽만 허용한다. 가능하면 LB↔백엔드 구간에 mTLS를 써서 주소 위조까지 막는다.
  - *신뢰 헤더 정규화*: 엣지에서 `X-Forwarded-For`, `X-Real-IP`, 내부용 헤더(`x-internal-user` 등)를 제거·재작성한다. PROXY 프로토콜은 신뢰하는 앞단 주소에서만 받도록 제한한다.
  - *타임아웃·한도*: 헤더 수신 시간, 최대 헤더 크기, 연결당 HTTP/2 동시 스트림 수, 요청률(IP·토큰 단위)을 명시한다. 기본값을 그대로 두지 않는다.
  - *패치 주기*: 프록시는 인터넷에 직접 노출되는 C/C++ 파서다. HTTP/2 Rapid Reset처럼 업계 공동 공시가 나오면 수일 내 적용할 수 있는 배포 체계를 갖춘다.
  - *TLS 관리*: TLS 1.2 이상, 강한 암호군, OCSP 스테이플링, 인증서 자동 갱신(ACME). 개인키는 HSM·KMS나 최소 권한 파일로 보호하고, 여러 LB에 복제되는 키의 수를 관리한다.
  - *관리 평면 격리*: HAProxy stats socket, Envoy admin 포트(기본 9901), 상용 LB 웹 콘솔은 관리망에서만 접근 가능하게 한다. 이 인터페이스가 열려 있으면 공격자가 백엔드를 바꾸거나 트래픽을 빼돌릴 수 있다.
  - *DDoS 분담*: 대용량 볼륨 공격은 통신사·클라우드 스크러빙과 애니캐스트로 흡수하고, LB는 L7 정밀 방어에 집중한다.
]

== 구성 예 심화: keepalived·IPVS와 Envoy 고급 기능

=== keepalived와 IPVS로 만드는 L4 이중화

하드웨어 LB 없이 리눅스로 L4 계층을 만드는 가장 고전적인 조합은 *IPVS*(커널 L4 분산기)와 *keepalived*(VRRP로 VIP 이중화 + 실서버 헬스체크)다. 두 대의 LB 노드가 VRRP로 VIP를 주고받고, 활성 노드의 IPVS가 실서버로 분산한다.

```text
# /etc/keepalived/keepalived.conf (LB1, 발췌)
vrrp_instance VI_WEB {
    state MASTER
    interface eth0
    virtual_router_id 51
    priority 150                 # LB2는 100
    advert_int 1
    authentication { auth_type PASS  auth_pass 7aB3xQ }
    virtual_ipaddress { 203.0.113.80/24 dev eth0 }
    track_script { chk_ipvs }
}
virtual_server 203.0.113.80 443 {
    delay_loop 3
    lb_algo wlc                  # 가중 최소 연결
    lb_kind DR                   # Direct Server Return
    persistence_timeout 0
    protocol TCP
    real_server 10.0.10.11 443 {
        weight 100
        TCP_CHECK { connect_timeout 2  retry 2  delay_before_retry 1 }
    }
    real_server 10.0.10.12 443 {
        weight 100
        HTTP_GET { url { path /healthz  status_code 200 }  connect_timeout 2 }
    }
}
```

DR 모드에서는 실서버가 VIP를 루프백에 갖되 ARP에 응답하지 않아야 한다. 이것을 놓치면 실서버가 VIP의 ARP에 응답해 LB를 우회하는 사고가 난다.

```bash
# 각 실서버
ip addr add 203.0.113.80/32 dev lo
sysctl -w net.ipv4.conf.all.arp_ignore=1
sysctl -w net.ipv4.conf.all.arp_announce=2
# LB에서 상태 확인
ipvsadm -Ln --stats
ipvsadm -Lnc | head          # 연결 테이블
```

VRRP 이중화는 단순하지만 활성·대기 구조라 용량이 한 대로 제한되고, 전환 시 연결 테이블이 없는 대기 노드가 기존 연결을 끊는다. `ipvsadm --start-daemon master/backup` 으로 연결 동기화를 켜면 전환 시 연결을 상당 부분 보존할 수 있다. 규모가 커지면 앞에서 본 것처럼 ECMP + 일관 해싱 구조로 옮겨 가는 것이 일반적이다.

=== Envoy: 아웃라이어 감지와 재시도 예산

Envoy의 강점은 *능동 헬스체크와 수동 감지(outlier detection)* 를 함께 쓰는 데 있다. 능동 헬스체크는 주기적으로 엔드포인트를 찌르고, 아웃라이어 감지는 실제 트래픽의 5xx·게이트웨이 오류 비율을 보고 문제 엔드포인트를 일시 제외(ejection)한다.

```yaml
# Envoy 클러스터(발췌)
clusters:
- name: api
  type: STRICT_DNS
  lb_policy: LEAST_REQUEST
  least_request_lb_config: { choice_count: 2 }     # power of two choices
  load_assignment:
    cluster_name: api
    endpoints:
    - lb_endpoints:
      - endpoint: { address: { socket_address: { address: api.svc, port_value: 8080 } } }
  health_checks:
  - timeout: 1s
    interval: 5s
    unhealthy_threshold: 3
    healthy_threshold: 2
    http_health_check: { path: /healthz }
  outlier_detection:
    consecutive_5xx: 5
    consecutive_gateway_failure: 3
    interval: 10s
    base_ejection_time: 30s
    max_ejection_percent: 30          # 전체의 30% 이상은 제외하지 않음
  circuit_breakers:
    thresholds:
    - priority: DEFAULT
      max_connections: 2000
      max_pending_requests: 500
      max_requests: 4000
      retry_budget:
        budget_percent: { value: 20.0 }   # 활성 요청의 20%까지만 재시도
        min_retry_concurrency: 10
```

`max_ejection_percent` 와 `retry_budget` 은 장애를 키우지 않기 위한 장치다. 백엔드 전체가 느려지는 상황에서 아웃라이어 감지가 엔드포인트를 차례로 제외하면 남은 서버에 부하가 몰려 연쇄 붕괴가 일어난다. 재시도 역시 마찬가지로, 모든 계층이 3회씩 재시도하면 3계층 구조에서 최악의 경우 부하가 27배로 증폭된다. 재시도 예산은 "재시도는 정상 트래픽의 일정 비율까지만" 이라는 규칙으로 이 증폭을 막는다.

=== HAProxy 런타임 API로 무중단 운영

HAProxy는 설정 리로드 없이 서버 상태를 바꿀 수 있는 런타임 API를 제공한다. 배포 자동화에서 드레인과 가중치 조정에 쓴다.

```bash
# stats socket /run/haproxy/admin.sock mode 600 level admin 설정 필요
echo "show servers state be_api"            | socat stdio /run/haproxy/admin.sock
echo "set server be_api/api1 state drain"   | socat stdio /run/haproxy/admin.sock
echo "set server be_api/api1 weight 10%"    | socat stdio /run/haproxy/admin.sock
echo "show stat" | socat stdio /run/haproxy/admin.sock | cut -d, -f1,2,18,5 | column -s, -t
```

드레인 상태(`drain`)는 새 연결은 받지 않고 기존 세션은 유지하며, 유지보수(`maint`)는 즉시 제외한다. 배포 파이프라인은 drain → 활성 연결 0 확인(또는 타임아웃) → 배포 → 헬스체크 통과 → ready 순서로 서버를 돌리고, 카나리 서버는 가중치를 낮게 시작해 오류율을 보며 올린다.

#practice("LB 변경의 체크리스트")[
  - 변경 전후의 *활성 연결 수, 새 연결률, 5xx 비율, p99 지연* 을 같은 대시보드에서 비교한다.
  - 헬스체크 경로가 의존 서비스(DB 등)까지 확인하는지, 반대로 의존 서비스 장애 때 *모든* 백엔드가 동시에 실패로 판정되지 않는지(fail-open 정책) 확인한다.
  - VIP·인증서·DNS TTL을 바꾸는 작업은 롤백 시간이 TTL만큼 걸린다는 점을 계획에 반영한다.
]

== 요약

- 로드밸런서는 하나의 서비스 주소를 여러 백엔드로 나눠 확장성·가용성·무중단 배포·보안 경계를 제공한다.
- L4 LB는 5-튜플만 보고 NAT·DSR·터널(IPIP/GUE)로 전달하며, 대형 환경에서는 ECMP로 LB 노드를 수평 확장한다.
- ECMP 재배치와 백엔드 변경에도 흐름을 유지하려면 결정적 일관 해시와 연결 추적이 함께 필요하다. Maglev 해싱은 거의 완벽한 균등성과 작은 재배치, O(1) 조회를 동시에 얻는다.
- L7 LB는 TLS 종단과 HTTP 해석으로 내용 기반 라우팅, 연결 다중화, 재시도·서킷 브레이커·아웃라이어 감지를 제공하지만, 재시도 폭풍과 평문 노출이라는 위험이 있다.
- 헬스체크는 얕게, 히스테리시스와 패닉 임계값을 두고, 드레인 절차와 함께 설계한다.
- GSLB는 DNS 기반(세밀한 정책, 캐시 꼬리)과 애니캐스트(빠른 전환, 거친 제어)를 조합한다. ECS와 TTL의 한계를 이해해야 한다.
- LB는 공격의 첫 표적이다. 원본 차단, 헤더 정규화, 타임아웃·한도 설정, 신속한 패치, 관리 평면 격리가 핵심 방어다.

#exercises(
  [`hash mod N` 에서 백엔드가 10대에서 11대로 늘면 기존 흐름의 약 몇 %가 다른 백엔드로 옮겨 가는가? 같은 상황에서 일관 해싱(이상적)의 이동 비율과 비교하라.],
  [본문의 Maglev 예(M=7, B0~B2)에서 B1이 제거됐을 때 테이블을 다시 채워 보고, 기존에 B0·B2에 배정돼 있던 슬롯 중 바뀐 슬롯이 있는지 확인하라.],
  [DSR 구성에서 백엔드의 `arp_ignore`, `arp_announce` 를 설정하지 않으면 어떤 현상이 생기는지 설명하라.],
  [IPIP 캡슐화 L4 LB 뒤에서 "작은 요청은 되는데 큰 파일 업로드만 멈춘다" 는 장애가 났다. 원인 가설과 확인 명령, 두 가지 해결책을 제시하라.],
  [gRPC 서비스를 Kubernetes ClusterIP로 노출했더니 파드 10개 중 1개에만 부하가 몰린다. 원인과 세 가지 대책을 비교하라.],
  [LB 헬스체크가 DB 연결까지 확인하도록 설계된 서비스에서 DB가 10초간 응답하지 않을 때 일어나는 일을 시간 순서로 서술하고, 개선된 헬스체크 설계를 제안하라.],
  [GSLB TTL을 60초로 설정했는데 센터 장애 후 10분이 지나도 트래픽의 5%가 장애 센터로 향했다. 가능한 원인을 셋 이상 들고 완화책을 제시하라.],
  [HTTP/2 Rapid Reset 공격이 기존 HTTP/2 요청 플러드보다 서버에 더 큰 부담을 주는 이유를 프로토콜 동작으로 설명하고, 프록시에서 적용할 수 있는 방어 설정을 제시하라.],
)
