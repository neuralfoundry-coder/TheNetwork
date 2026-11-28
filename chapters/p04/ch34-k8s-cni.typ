#import "/style/theme.typ": *

= 쿠버네티스 네트워킹과 CNI

#intro[
  - 쿠버네티스 네트워크 모델의 세 가지 약속과 그것이 데이터센터 설계에 미치는 영향
  - CNI 1.x 명세: 런타임과 플러그인 사이의 계약, ADD/DEL/CHECK/STATUS/GC
  - Service의 실체: ClusterIP, EndpointSlice, kube-proxy의 iptables·IPVS·nftables 모드
  - Ingress에서 Gateway API로: 역할 분리형 L4/L7 진입점
  - NetworkPolicy와 기본 차단(default deny) 설계
  - Flannel·Calico·AWS VPC CNI 등 대표 CNI의 데이터 경로 비교, CoreDNS, 듀얼스택
]

== 왜 쿠버네티스 네트워킹은 다른가

전통적인 서버 네트워크는 "호스트 하나에 IP 하나"를 전제로 했다. 가상화가 등장한 뒤에도 VM은 대개 하이퍼바이저의 브리지나 VLAN을 통해 독립된 IP를 받았고, 운영자는 서버 단위로 방화벽 규칙과 로드밸런서 풀을 관리했다. 컨테이너는 이 전제를 근본적으로 흔들었다. 하나의 노드에 수십에서 수백 개의 컨테이너가 뜨고, 이들은 몇 초 만에 생성되고 사라진다. 초창기 Docker는 각 컨테이너에 노드 내부에서만 의미 있는 사설 IP(`172.17.0.0/16`)를 주고, 외부로 나갈 때는 NAT, 외부에서 들어올 때는 호스트 포트 매핑(`-p 8080:80`)을 썼다. 이 방식은 단일 호스트에서는 간편하지만, 수천 대 규모의 클러스터에서는 포트 충돌 관리, NAT로 인한 출발지 정보 손실, 서비스 디스커버리의 복잡성이라는 대가를 치른다.

쿠버네티스는 Google 내부 시스템 Borg의 경험을 바탕으로 설계됐다. 2015년 Google이 발표한 Borg 논문(EuroSys 2015)은 Borg에서 모든 태스크가 호스트의 IP를 공유하고 포트를 할당받았기 때문에 포트를 스케줄링 자원으로 관리해야 했던 고충을 털어놓았다. 쿠버네티스는 이 교훈을 반영해 "Pod마다 고유한 IP"라는 정반대의 선택을 했다. 그 결과 네트워크 설계의 부담이 애플리케이션에서 인프라로 옮겨졌고, 그 부담을 짊어진 것이 바로 CNI 플러그인 생태계다.

=== 네트워크 모델의 세 가지 약속

쿠버네티스 공식 문서는 클러스터 네트워킹이 다음 조건을 만족해야 한다고 규정한다.

+ 모든 Pod는 클러스터 전체에서 고유한 IP를 가진다. 같은 Pod 안의 컨테이너는 네트워크 네임스페이스를 공유하므로 `localhost`로 서로 통신한다.
+ 모든 Pod는 NAT 없이 다른 모든 노드의 모든 Pod와 통신할 수 있다(NetworkPolicy로 제한하지 않는 한).
+ 노드 위의 에이전트(kubelet, 시스템 데몬)는 그 노드의 모든 Pod와 통신할 수 있다.

이 약속은 짧지만 결과는 크다. 첫째, 애플리케이션은 자신이 보는 IP가 상대가 보는 IP와 같다고 가정할 수 있다. 이는 VM 시대의 마이그레이션 습관과 잘 맞는다. 둘째, 구현 방법은 전혀 규정하지 않는다. 오버레이(VXLAN, Geneve), 순수 L3 라우팅(BGP), 클라우드 VPC 네이티브 IP 할당 중 무엇을 써도 좋다. 셋째, Pod IP는 휘발성이므로 안정적인 접근점이 필요하다. 이것이 *Service* 라는 두 번째 추상화가 존재하는 이유다.

쿠버네티스는 이 외에 세 가지 주소 공간을 구분한다. 노드 IP(물리·VPC 네트워크), Pod CIDR(`--cluster-cidr`, 노드마다 `/24` 등으로 쪼개 할당하는 경우가 많다), Service CIDR(`--service-cluster-ip-range`, 기본 예시 `10.96.0.0/12`)이다. 세 대역이 사내망이나 다른 클러스터와 겹치면 VPN·피어링 순간 라우팅 충돌이 생기므로, 설계 첫날 IPAM 계획에 반드시 포함해야 한다.

#table(
  columns: (auto, auto, 1fr),
  [주소 공간], [예시], [누가 관리하나],
  [노드 IP], [`10.0.0.0/16`], [데이터센터·클라우드 VPC IPAM],
  [Pod CIDR], [`10.244.0.0/16`], [CNI IPAM(host-local, Calico IPAM, VPC ENI 등)],
  [Service CIDR], [`10.96.0.0/12`], [kube-apiserver의 ClusterIP 할당기],
  [LoadBalancer/외부 IP], [공인 또는 사내 VIP], [클라우드 LB, MetalLB, BGP 광고],
)

== Pod 네트워크의 물리적 실체

Pod가 생성될 때 실제로 리눅스 커널에서 벌어지는 일을 따라가 보자. kubelet은 CRI(Container Runtime Interface)를 통해 containerd나 CRI-O에 "샌드박스(pause 컨테이너)를 만들어라"고 요청한다. 런타임은 새 네트워크 네임스페이스를 만든 뒤 CNI 플러그인을 호출한다. 플러그인은 대개 다음을 수행한다.

+ `veth` 페어를 생성해 한쪽을 Pod 네임스페이스의 `eth0`으로, 다른 쪽을 호스트에 둔다.
+ IPAM 플러그인에게 IP를 받아 `eth0`에 설정하고 기본 경로를 지정한다.
+ 호스트 측에서 브리지(`cni0`)에 붙이거나, `/32` 호스트 경로를 추가한다(Calico 방식).
+ 노드 간 도달성을 위해 오버레이 터널이나 라우팅 정보를 준비한다.

#fig("/figures/p04/ch34-pod-path.svg", [노드 간 Pod 통신 경로. veth로 노드 네임스페이스에 나온 패킷은 오버레이(VXLAN) 또는 BGP로 광고된 라우트를 따라 상대 노드로 간다.], width: 95%)

```sh
# 노드에서 Pod 네트워크 네임스페이스 들여다보기
$ crictl inspectp <pod-id> | jq -r '.info.runtimeSpec.linux.namespaces[] | select(.type=="network").path'
/var/run/netns/cni-3f1c2a7e-...
$ ip netns exec cni-3f1c2a7e-... ip -br addr
lo      UNKNOWN 127.0.0.1/8
eth0@if23 UP    10.244.1.5/24
$ ip -d link show veth4a1b2c3d   # 호스트 측 페어, master cni0
```

같은 노드 안의 Pod끼리는 브리지나 호스트 라우팅만으로 통신한다. 노드를 넘어갈 때 선택지가 갈린다. *오버레이* 방식은 Pod 패킷을 UDP(VXLAN은 4789번)로 캡슐화해 노드 IP 사이로 보낸다. 언더레이가 Pod CIDR을 몰라도 되므로 어디서나 동작하지만, 50바이트 남짓의 헤더 오버헤드로 MTU를 줄여야 하고(1500 → 1450), 캡슐화 비용이 CPU를 쓴다(최근 NIC의 VXLAN 오프로드로 많이 완화됐다). *네이티브 라우팅* 방식은 각 노드의 Pod CIDR을 BGP로 ToR 스위치나 라우트 리플렉터에 광고한다. 오버헤드가 없고 패킷 캡처 시 Pod IP가 그대로 보여 운영이 직관적이지만, 물리 네트워크 팀과의 협업이 필수다. *클라우드 네이티브* 방식은 Pod에 VPC 서브넷의 실제 IP를 준다. AWS VPC CNI, Azure CNI, GKE의 VPC-native(alias IP)가 여기에 속한다.

#note("MTU는 첫 번째 용의자")[
  "작은 요청은 되는데 큰 응답만 멈춘다"는 증상의 상당수는 오버레이 MTU 불일치다. 언더레이가 1500일 때 VXLAN은 1450, WireGuard 암호화를 겹치면 더 줄어든다. ICMP "Fragmentation Needed"가 보안 그룹에서 차단되면 PMTUD가 실패해 블랙홀이 된다. `ip link`로 Pod `eth0`의 MTU를 확인하고, `ping -M do -s 1422` 처럼 DF 비트를 세운 ping으로 경로 MTU를 측정하자.
]

== CNI 명세 1.x

CNI(Container Network Interface)는 CoreOS가 rkt를 위해 2015년에 시작해 CNCF 프로젝트가 된 명세다. 핵심은 놀랄 만큼 단순하다. 런타임은 플러그인 *실행 파일* 을 환경 변수와 표준 입력(JSON 설정)으로 호출하고, 플러그인은 표준 출력으로 JSON 결과를 돌려준다. 데몬도, gRPC도 아니다. 이 단순함 덕분에 수십 개의 구현이 생겼다.

#table(
  columns: (auto, 1fr),
  [동작(CNI_COMMAND)], [의미],
  [`ADD`], [컨테이너를 네트워크에 붙인다. 인터페이스 생성, IP 할당, 결과 반환],
  [`DEL`], [자원을 해제한다. 이미 사라진 자원에 대해서도 성공해야 한다(멱등성)],
  [`CHECK`], [이전 ADD 결과가 여전히 유효한지 확인(0.4.0부터)],
  [`VERSION`], [지원하는 명세 버전 목록],
  [`STATUS`], [플러그인이 새 ADD를 받을 준비가 됐는지(1.1.0, 2024)],
  [`GC`], [유효한 첨부 목록 외의 잔여 자원 정리(1.1.0)],
)

CNI 1.0.0은 2021년 확정돼 설정 형식을 정리하고 구식 필드를 걷어냈고, 2024년의 1.1.0은 `STATUS`와 `GC` 동작을 추가했다. `STATUS`는 IP 풀이 고갈됐거나 데몬이 아직 준비되지 않은 상황을 런타임에 알려, kubelet이 노드를 NotReady로 판단하는 근거가 될 수 있다. `GC`는 노드가 비정상 종료되고 나서 남은 IP 할당과 iptables 규칙을 청소하는, 현장에서 오래 바라던 기능이다.

설정은 `/etc/cni/net.d/` 아래의 `.conflist` 파일이며, 여러 플러그인을 *체인* 으로 엮는다. 아래는 브리지 + host-local IPAM + portmap + bandwidth 체인의 예다.

```json
{
  "cniVersion": "1.0.0",
  "name": "k8s-pod-network",
  "plugins": [
    { "type": "bridge", "bridge": "cni0", "isGateway": true, "ipMasq": true,
      "ipam": { "type": "host-local",
                "ranges": [[{ "subnet": "10.244.1.0/24" }],
                           [{ "subnet": "fd00:10:244:1::/64" }]],
                "routes": [{ "dst": "0.0.0.0/0" }, { "dst": "::/0" }] } },
    { "type": "portmap", "capabilities": { "portMappings": true } },
    { "type": "bandwidth", "capabilities": { "bandwidth": true } }
  ]
}
```

체인의 앞 플러그인이 돌려준 결과(`prevResult`)는 다음 플러그인의 입력으로 전달된다. 이렇게 해서 "기본 연결은 플러그인 A, 정책은 플러그인 B"라는 조합이 가능해진다. 대표적인 예가 AWS VPC CNI 위에 Cilium을 *체이닝 모드* 로 얹어 정책·가시성만 eBPF로 처리하는 구성이다. 한편 Multus 같은 메타 플러그인은 하나의 Pod에 여러 인터페이스(예: 일반 트래픽용 eth0, SR-IOV 기반 고속 데이터 평면용 net1)를 붙인다. 통신사의 5G 코어(UPF) 컨테이너화에서 Multus와 SR-IOV CNI 조합은 사실상 표준이다.

== Service: 가상 IP의 마법

Pod IP는 바뀐다. Deployment가 롤링 업데이트를 할 때마다, 노드가 교체될 때마다 새 IP가 생긴다. Service는 레이블 셀렉터로 Pod 집합을 정의하고, 그 앞에 안정적인 가상 IP(ClusterIP)와 DNS 이름을 둔다.

#table(
  columns: (auto, 1fr, auto),
  [타입], [동작], [주 용도],
  [ClusterIP], [클러스터 내부 전용 가상 IP], [내부 마이크로서비스],
  [NodePort], [모든 노드의 30000–32767 포트를 개방], [외부 LB의 백엔드, 테스트],
  [LoadBalancer], [클라우드/MetalLB가 외부 VIP를 할당], [외부 공개 서비스],
  [ExternalName], [CNAME만 반환, 프록시 없음], [외부 DB 별칭],
  [Headless(`clusterIP: None`)], [DNS가 Pod IP 목록을 직접 반환], [StatefulSet, 클라이언트 측 LB],
)

ClusterIP는 어떤 인터페이스에도 존재하지 않는다는 점이 중요하다. `ping 10.96.0.20`이 응답하지 않는 것은 정상이다(IPVS 모드에서는 더미 인터페이스에 바인딩돼 응답할 수도 있다). 이 IP는 패킷이 노드 커널을 지날 때 DNAT 규칙이 실제 Pod IP로 바꿔 쓰기 위한 표식일 뿐이다.

=== EndpointSlice

Service 뒤의 실제 Pod 목록은 원래 `Endpoints` 객체 하나에 담겼다. Pod가 5,000개인 Service라면 Pod 하나가 바뀔 때마다 수 MB짜리 객체가 모든 노드의 kube-proxy로 재전송됐다. 1.21에서 GA된 *EndpointSlice* 는 엔드포인트를 기본 100개 단위 조각으로 나눠 변경 전파량을 크게 줄였고, `ready`·`serving`·`terminating` 조건과 토폴로지 힌트(zone)를 담는다. 1.33부터 기존 Endpoints API는 폐기 예정(deprecated) 상태가 됐다.

```yaml
apiVersion: v1
kind: Service
metadata:
  name: orders
  namespace: shop
spec:
  selector: { app: orders }
  ports:
    - name: http
      port: 80
      targetPort: 8080
  ipFamilyPolicy: PreferDualStack
  internalTrafficPolicy: Cluster
  trafficDistribution: PreferClose   # 같은 존 엔드포인트 우선 (1.33 GA 경로)
```

=== kube-proxy의 세 가지 모드

kube-proxy는 각 노드에서 Service와 EndpointSlice를 감시하며 커널 규칙을 프로그래밍한다. 이름과 달리 지금은 사용자 공간에서 패킷을 중계하지 않는다(초기 userspace 모드는 1.26에서 제거됐다).

#fig("/figures/p04/ch34-service.svg", [iptables 모드에서 ClusterIP 트래픽의 처리. KUBE-SVC 체인이 확률적으로 엔드포인트를 고르고, KUBE-SEP 체인이 DNAT한다.], width: 95%)

*iptables 모드* 는 오랫동안 기본값이었다. 서비스마다 `KUBE-SVC-*` 체인이, 엔드포인트마다 `KUBE-SEP-*` 체인이 생기며, 엔드포인트 선택은 `statistic --mode random --probability` 규칙의 연쇄로 구현된다. 엔드포인트가 3개라면 첫 규칙은 1/3, 두 번째는 1/2, 마지막은 무조건 매칭된다.

```sh
$ iptables -t nat -L KUBE-SVC-ORDERS -n
target          prot  source     destination
KUBE-SEP-AAA    all   0.0.0.0/0  0.0.0.0/0  statistic mode random probability 0.33333
KUBE-SEP-BBB    all   0.0.0.0/0  0.0.0.0/0  statistic mode random probability 0.50000
KUBE-SEP-CCC    all   0.0.0.0/0  0.0.0.0/0
$ iptables -t nat -L KUBE-SEP-AAA -n
DNAT  tcp  0.0.0.0/0  0.0.0.0/0  tcp to:10.244.1.5:8080
```

문제는 규모다. iptables 규칙은 선형으로 평가되고, 규칙 변경은 테이블 전체를 다시 쓰는 방식이라 서비스가 수만 개에 이르면 갱신 한 번에 수 초가 걸릴 수 있다. *IPVS 모드* (1.11 GA)는 커널의 L4 로드밸런서(LVS)를 써서 해시 테이블 기반 조회와 rr·lc·sh 등 다양한 스케줄러를 제공했다. 그러나 IPVS도 일부 기능을 여전히 iptables에 의존했고 유지 보수 인력이 부족했다.

*nftables 모드* 는 1.29에서 알파로 시작해 1.31 베타, 1.33에서 GA가 됐다. nftables의 verdict map(`vmap`)을 이용해 서비스 조회를 해시 한 번으로 끝내고, 트랜잭션 단위로 증분 갱신한다. 쿠버네티스 블로그(2025)는 대규모 클러스터에서 iptables 모드 대비 규칙 동기화 지연과 데이터 경로 지연이 모두 크게 개선됐다고 보고했다. 다만 일부 배포판의 오래된 커널(5.13 미만)은 지원하지 않고, iptables 규칙을 직접 넣는 기존 도구와의 상호 작용을 점검해야 한다. IPVS 모드는 장기적으로 nftables로의 이전이 권장된다.

#table(
  columns: (auto, 1fr, 1fr, 1fr),
  [항목], [iptables], [IPVS], [nftables],
  [조회 복잡도], [O(n) 규칙 순회], [O(1) 해시], [O(1) vmap],
  [갱신 방식], [전체 재작성(`iptables-restore`)], [증분], [트랜잭션 증분],
  [상태], [기본값, 안정], [유지 보수 모드], [1.33 GA, 신규 권장],
  [주의점], [대규모에서 지연], [iptables 혼용], [커널 5.13+ 필요],
)

이와 별개로 Cilium·Calico eBPF 데이터 플레인은 kube-proxy 자체를 대체한다. 소켓 연결 시점(`connect()`)에 서비스 주소를 백엔드 주소로 바꿔 패킷 단위 NAT를 아예 없애는 방식이며, 다음 장에서 자세히 다룬다.

=== 외부 트래픽 정책과 출발지 IP

`LoadBalancer`나 `NodePort`로 들어온 트래픽은 기본(`externalTrafficPolicy: Cluster`)으로 아무 노드에 도착해도 다른 노드의 Pod로 전달된다. 이때 응답이 같은 경로로 돌아오도록 SNAT가 걸려 Pod는 클라이언트의 실제 IP 대신 노드 IP를 보게 된다. 접속 로그와 IP 기반 접근 제어가 중요한 서비스(금융권 대외 API 등)는 `externalTrafficPolicy: Local`을 써서 SNAT를 피하는 대신, 해당 노드에 Pod가 없으면 LB 헬스 체크(`healthCheckNodePort`)로 그 노드를 제외하게 만든다. 트레이드오프는 부하 불균형이다. Pod가 노드마다 고르게 퍼져 있지 않으면 일부 Pod에 트래픽이 쏠린다. 대안으로 PROXY protocol이나 `X-Forwarded-For`를 L7 진입점에서 처리한다.

== 클러스터 DNS: CoreDNS

서비스 디스커버리의 실질적인 창구는 DNS다. CoreDNS는 1.13부터 kube-dns를 대체한 기본 DNS 서버로, `kubernetes` 플러그인이 API 서버를 감시해 다음 레코드를 응답한다.

- `orders.shop.svc.cluster.local` → ClusterIP(A/AAAA)
- 헤드리스 서비스 → 각 Pod IP, StatefulSet의 `web-0.web.shop.svc.cluster.local`
- `_http._tcp.orders.shop.svc.cluster.local` → SRV 레코드

Pod의 `/etc/resolv.conf`에는 `search shop.svc.cluster.local svc.cluster.local cluster.local`과 `options ndots:5`가 들어간다. 점이 5개 미만인 이름은 검색 도메인부터 붙여 보므로, `api.example.com` 하나를 조회할 때 실제로는 NXDOMAIN 쿼리 3~4개(A·AAAA 각각)가 먼저 나간다. 외부 API를 많이 호출하는 서비스라면 FQDN 끝에 점을 붙이거나(`api.example.com.`), `dnsConfig`로 `ndots`를 낮추고, 노드마다 캐시를 두는 *NodeLocal DNSCache* 를 배포하는 것이 정석이다. conntrack 경쟁 조건으로 UDP DNS 응답이 5초씩 늦어지던 악명 높은 문제(리눅스 커널의 동일 5-tuple 동시 삽입 경합)도 NodeLocal DNSCache가 TCP 업스트림을 쓰면서 상당 부분 해소됐다.

```
.:53 {
    errors
    health { lameduck 5s }
    ready
    kubernetes cluster.local in-addr.arpa ip6.arpa {
        pods insecure
        fallthrough in-addr.arpa ip6.arpa
    }
    forward . /etc/resolv.conf { max_concurrent 1000 }
    cache 30
    loop
    reload
}
```

== Ingress에서 Gateway API로

Ingress(2015년 베타, 1.19 GA)는 HTTP 호스트·경로 기반 라우팅을 표준화했지만 표현력이 부족했다. 헤더 기반 라우팅, 가중치 분배, TCP/UDP, gRPC 같은 기능은 모두 컨트롤러별 어노테이션(`nginx.ingress.kubernetes.io/...`)으로 흩어졌고, 같은 YAML이 컨트롤러를 바꾸면 동작하지 않았다. 게다가 가장 널리 쓰인 ingress-nginx 프로젝트는 2025년 CVE-2025-1974(IngressNightmare, 인증 없이 어드미션 웹훅을 통해 원격 코드 실행) 등 심각한 취약점을 겪은 뒤, 쿠버네티스 SIG Network가 2026년 3월 유지 보수 종료를 발표했다. 신규 구축이라면 Gateway API를 기본으로 고려해야 하는 이유다.

Gateway API는 2023년 10월 v1.0 GA를 맞았고 이후 v1.2–v1.4로 이어지며 GRPCRoute, BackendTLSPolicy 등을 표준 채널로 승격시켰다. 핵심 설계는 *역할 분리* 다.

#fig("/figures/p04/ch34-gateway.svg", [Gateway API의 역할 분리. 인프라 제공자, 클러스터 운영자, 애플리케이션 개발자가 각자의 리소스를 소유한다.], width: 90%)

```yaml
apiVersion: gateway.networking.k8s.io/v1
kind: Gateway
metadata: { name: public-gw, namespace: infra }
spec:
  gatewayClassName: envoy
  listeners:
    - name: https
      protocol: HTTPS
      port: 443
      hostname: "*.shop.example.com"
      tls:
        mode: Terminate
        certificateRefs: [{ name: wildcard-shop-tls }]
      allowedRoutes:
        namespaces:
          from: Selector
          selector: { matchLabels: { gateway-access: public } }
---
apiVersion: gateway.networking.k8s.io/v1
kind: HTTPRoute
metadata: { name: orders, namespace: shop }
spec:
  parentRefs: [{ name: public-gw, namespace: infra }]
  hostnames: ["orders.shop.example.com"]
  rules:
    - matches: [{ path: { type: PathPrefix, value: /v2 } }]
      backendRefs:
        - { name: orders-v2, port: 80, weight: 90 }
        - { name: orders-v3, port: 80, weight: 10 }   # 카나리 10%
```

`allowedRoutes`로 어떤 네임스페이스가 이 Gateway에 라우트를 붙일 수 있는지 운영자가 통제하고, 다른 네임스페이스의 Service나 Secret을 참조하려면 대상 쪽에서 `ReferenceGrant`로 허락해야 한다. 이 구조 덕분에 멀티 테넌트 클러스터에서 "개발팀이 실수로 남의 도메인을 가로채는" 사고를 API 수준에서 막는다. 구현체로는 Envoy Gateway, Istio, Cilium, NGINX Gateway Fabric, kgateway, 각 클라우드의 관리형 컨트롤러(GKE Gateway, AWS Gateway API Controller 등)가 있다. GAMMA 이니셔티브는 같은 HTTPRoute를 서비스 메시의 동서(east-west) 트래픽에도 쓰도록 확장하며, 36장에서 다시 만난다.

== NetworkPolicy: 기본은 열려 있다

쿠버네티스의 기본 상태는 "모든 Pod가 모든 Pod와 통신 가능"이다. 공격자가 하나의 취약한 Pod를 장악하면 데이터베이스, 메트릭 서버, 클라우드 메타데이터까지 측면 이동할 수 있다는 뜻이다. NetworkPolicy는 레이블 셀렉터 기반의 L3/L4 허용 목록이다. 핵심 규칙 몇 가지를 정확히 기억해야 한다.

- 어떤 Pod를 선택하는 정책이 하나라도 있으면, 그 방향(Ingress/Egress)에서는 명시적으로 허용된 트래픽만 통과한다.
- 정책은 *합집합* 이다. 거부 규칙은 없다. 
- NetworkPolicy는 API일 뿐이다. 구현하지 않는 CNI(순수 Flannel 등)에서는 YAML을 적용해도 아무 일도 일어나지 않는다.
- Egress를 막으면 DNS(UDP/TCP 53)도 막힌다. 거의 모든 장애 보고의 원인이다.

```yaml
# 1) 네임스페이스 기본 차단
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata: { name: default-deny, namespace: shop }
spec:
  podSelector: {}
  policyTypes: [Ingress, Egress]
---
# 2) DNS 허용
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata: { name: allow-dns, namespace: shop }
spec:
  podSelector: {}
  policyTypes: [Egress]
  egress:
    - to:
        - namespaceSelector: { matchLabels: { kubernetes.io/metadata.name: kube-system } }
          podSelector: { matchLabels: { k8s-app: kube-dns } }
      ports: [{ protocol: UDP, port: 53 }, { protocol: TCP, port: 53 }]
---
# 3) frontend → orders:8080 만 허용
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata: { name: orders-ingress, namespace: shop }
spec:
  podSelector: { matchLabels: { app: orders } }
  policyTypes: [Ingress]
  ingress:
    - from:
        - podSelector: { matchLabels: { app: frontend } }
      ports: [{ protocol: TCP, port: 8080 }]
```

YAML 들여쓰기 하나로 의미가 바뀌는 함정도 유명하다. `from` 아래에 `namespaceSelector`와 `podSelector`를 *같은 항목* 에 두면 "그 네임스페이스의 그 Pod"(AND)지만, 대시(`-`)를 각각 붙여 *별도 항목* 으로 두면 "그 네임스페이스 전체 또는 이 네임스페이스의 그 Pod"(OR)가 된다.

표준 NetworkPolicy의 한계(거부 규칙 없음, 우선순위 없음, 클러스터 관리자용 전역 정책 없음, FQDN 미지원)를 보완하기 위해 SIG Network의 network-policy-api 작업 그룹은 `AdminNetworkPolicy`와 `BaselineAdminNetworkPolicy`를 개발해 왔고, 최근에는 이를 `ClusterNetworkPolicy` 하나로 통합하는 방향(v1alpha2)으로 진행 중이다. 실무에서는 Calico의 `GlobalNetworkPolicy`, Cilium의 `CiliumClusterwideNetworkPolicy`(L7·FQDN 지원) 같은 CNI 고유 CRD를 함께 쓴다.

== 대표 CNI 비교

#table(
  columns: (auto, 1fr, 1fr, auto),
  [CNI], [데이터 경로], [특징], [NetworkPolicy],
  [Flannel], [VXLAN(기본), host-gw, WireGuard], [가장 단순, k3s 기본], [미지원(별도 필요)],
  [Calico], [BGP 네이티브 라우팅, IPIP/VXLAN, iptables·nftables·eBPF·VPP], [BGP로 ToR과 피어링, 온프레미스 강자], [지원 + 확장 CRD],
  [Cilium], [eBPF, VXLAN/Geneve 또는 네이티브], [kube-proxy 대체, L7 정책, Hubble], [지원 + L7/FQDN],
  [AWS VPC CNI], [ENI 보조 IP/프리픽스 위임], [Pod = VPC IP, 보안 그룹 연동], [지원(1.14+ eBPF 에이전트)],
  [Azure CNI], [VNet IP 또는 Overlay, Cilium 기반 옵션], [Azure CNI Powered by Cilium], [지원],
  [OVN-Kubernetes], [OVS/OVN, Geneve], [OpenShift 기본], [지원 + EgressIP 등],
)

=== Flannel

CoreOS가 만든 Flannel은 노드마다 `/24` 서브넷을 할당하고 `flannel.1` VXLAN 장치로 노드 간 트래픽을 캡슐화한다. 노드들이 같은 L2에 있다면 `host-gw` 백엔드로 캡슐화 없이 직접 경로를 설정할 수 있다. 정책 기능이 없어 운영 환경에서는 Calico의 정책 엔진과 결합한 Canal 구성으로 쓰이곤 했다. 교육용, 엣지(k3s), 소규모 클러스터에서 여전히 많이 보인다.

=== Calico

Tigera의 Calico는 "Pod를 라우터 뒤의 호스트처럼 다룬다"는 철학을 갖는다. 각 Pod는 `/32` 경로로 노드에 연결되고(브리지가 없다), 노드의 BIRD 데몬이 IP 블록(기본 `/26`)을 BGP로 광고한다. 소규모에서는 노드 풀 메시(full mesh) iBGP로, 대규모에서는 라우트 리플렉터나 ToR 스위치와 eBGP 피어링으로 확장한다. 물리 네트워크가 Pod 경로를 그대로 알기 때문에 방화벽·모니터링 장비가 Pod IP를 직접 볼 수 있고, 오버헤드가 없다.

```yaml
apiVersion: projectcalico.org/v3
kind: BGPPeer
metadata: { name: rack1-tor }
spec:
  peerIP: 10.0.1.1
  asNumber: 65001
  nodeSelector: rack == 'rack1'
---
apiVersion: projectcalico.org/v3
kind: BGPConfiguration
metadata: { name: default }
spec:
  nodeToNodeMeshEnabled: false   # 대규모에서는 메시 대신 ToR 피어링
  asNumber: 64512
  serviceClusterIPs: [{ cidr: 10.96.0.0/12 }]   # Service IP도 광고 가능
```

=== AWS VPC CNI

EKS의 기본 CNI는 Pod에 VPC 서브넷의 실제 IP를 준다. `ipamd` 데몬이 노드(EC2)에 추가 ENI를 붙이고 보조 IP를 미리 확보(warm pool)해 두었다가 Pod에 나눠 준다. 오버레이가 없으므로 Pod는 VPC 안의 RDS, 다른 VPC(피어링·TGW 경유), 온프레미스(Direct Connect)와 NAT 없이 통신하며, VPC Flow Logs에 Pod IP가 그대로 찍힌다. 대신 인스턴스 유형별 ENI·IP 한도가 노드당 최대 Pod 수를 제약한다. 예를 들어 m5.large는 ENI 3개 × IP 10개로 `3 × (10 − 1) + 2 = 29`개 Pod가 한도다. 이를 완화하는 *프리픽스 위임(prefix delegation)* 은 ENI 슬롯마다 `/28`(IP 16개) 프리픽스를 할당해 밀도를 크게 높인다. VPC IPv4 고갈이 심하면 `100.64.0.0/10` 대역의 보조 CIDR을 Pod 전용으로 쓰는 *커스텀 네트워킹*, 또는 IPv6 전용 클러스터를 택한다. Pod 단위 보안 그룹(`SecurityGroupPolicy`)은 브랜치 ENI(trunk ENI)를 이용해 Pod에 별도 보안 그룹을 부착한다. 29장의 Nitro·VPC 구조와 이어서 보면 이해가 쉽다.

```sh
# 프리픽스 위임 켜기와 warm 설정
$ kubectl set env daemonset aws-node -n kube-system \
    ENABLE_PREFIX_DELEGATION=true WARM_PREFIX_TARGET=1
$ kubectl get node -o custom-columns=NAME:.metadata.name,PODS:.status.allocatable.pods
```

== 듀얼스택과 IPv6

IPv4/IPv6 듀얼스택은 1.23에서 GA가 됐다. 클러스터에 두 개의 Pod CIDR과 Service CIDR을 주면 Pod는 두 주소를 갖고, Service는 `ipFamilyPolicy`(`SingleStack`, `PreferDualStack`, `RequireDualStack`)와 `ipFamilies` 순서로 어떤 패밀리의 ClusterIP를 받을지 정한다. 대규모 사업자에게 IPv6의 진짜 가치는 주소 고갈 해소다. 노드당 수백 Pod, 수만 노드 규모에서 IPv4 사설 대역만으로는 VPC·사내망과 겹치지 않는 공간을 찾기 어렵다. EKS의 IPv6 클러스터는 노드마다 `/80` 프리픽스를 할당해 IP 한도 문제를 근본적으로 없앤다. 다만 이미지 레지스트리, 외부 SaaS, 레거시 사내 시스템이 IPv6를 지원하지 않는 경우가 많아, 실제로는 IPv6 Pod + 노드의 IPv4 egress SNAT나 NAT64/DNS64 조합으로 단계적으로 이전한다.

```yaml
# kubeadm 듀얼스택 설정 일부
networking:
  podSubnet: 10.244.0.0/16,fd00:10:244::/56
  serviceSubnet: 10.96.0.0/16,fd00:10:96::/112
```

== 장애 대응 순서

쿠버네티스 네트워크 장애는 계층이 많아 막막해 보이지만, 아래 순서를 지키면 대부분 빠르게 범위가 좁혀진다.

+ *DNS* : `kubectl exec -it dbg -- nslookup orders.shop` → 실패하면 CoreDNS Pod·NetworkPolicy·ndots부터.
+ *Service → Endpoint* : `kubectl get endpointslice -l kubernetes.io/service-name=orders` 에 Ready 엔드포인트가 있는가? 셀렉터 오타, readinessProbe 실패가 흔하다.
+ *Pod IP 직접 접속* : Service를 우회해 Pod IP:포트로 붙으면 kube-proxy와 CNI 문제를 가른다.
+ *노드 간 경로* : 다른 노드의 Pod로 ping. 오버레이 UDP 4789/8472, BGP 179, WireGuard 51820 포트가 보안 그룹에서 열렸는가? MTU는?
+ *정책* : `kubectl get netpol -A`, Cilium이면 `hubble observe --verdict DROPPED`, Calico면 `calicoctl` 로 거부 지점을 본다.
+ *conntrack* : `conntrack -S`의 `insert_failed`, `drop` 카운터, 테이블 한도(`nf_conntrack_max`).

#practice("국내 기업의 공개 사례")[
  - *토스* 는 SLASH 컨퍼런스와 기술 블로그에서 다수의 쿠버네티스 클러스터를 운영하며 Istio 기반 서비스 메시와 함께 대규모 트래픽을 처리하는 경험을 공유해 왔다. 금융 규제상 망분리 요건 때문에 클러스터·네트워크 경계를 엄격하게 나누고, 내부 트래픽에 mTLS와 정책을 적용하는 방식이 핵심 메시지였다.
  - *당근* 은 기술 블로그에서 EKS 기반 인프라와 Cilium 도입, kube-proxy 대체 경험을 소개했다. AWS VPC CNI의 IP 한도와 서비스 수 증가에 따른 iptables 확장성 문제가 eBPF 데이터 플레인 검토의 계기가 된 것은 업계의 전형적인 경로다.
  - *카카오* 는 if(kakao) 발표 등을 통해 온프레미스 데이터센터에서 대규모 쿠버네티스를 운영하며, 물리 네트워크와 BGP로 연동해 Pod·Service IP를 광고하는 구조를 소개한 바 있다. 2022년 판교 데이터센터 화재 이후에는 멀티 데이터센터 이중화가 클러스터 설계의 전제가 됐다.
  공통 교훈은 "CNI 선택은 클러스터 생성 후 바꾸기 가장 어려운 결정"이라는 점이다. IPAM 대역, 오버레이 여부, 정책 엔진을 처음부터 물리 네트워크 팀과 함께 설계해야 한다.
]

(위 사례는 각 회사가 공개 발표·블로그에서 밝힌 일반적 구조를 요약한 것이며, 구체적 설정값은 공개되지 않았다.)

#security("클러스터 네트워크 방어의 기본기")[
  - *기본 차단* : 모든 애플리케이션 네임스페이스에 default-deny(Ingress·Egress)와 DNS 허용 정책을 기본 템플릿으로 배포한다. 정책을 구현하는 CNI인지 먼저 확인한다.
  - *메타데이터 서비스 보호* : 클라우드의 인스턴스 메타데이터(`169.254.169.254`)에 Pod가 접근하면 노드 IAM 자격 증명이 탈취될 수 있다. AWS는 IMDSv2 + 홉 제한 1, Pod 단위 자격 증명(IRSA, EKS Pod Identity)을 쓰고, Egress 정책으로 해당 IP를 차단한다.
  - *진입점 패치* : IngressNightmare(CVE-2025-1974)처럼 어드미션 웹훅이 Pod 네트워크에 노출되면 클러스터 전체가 위험해진다. 컨트롤러를 최신으로 유지하고, 웹훅 포트는 API 서버에서만 접근하도록 정책을 건다. 유지 보수가 끝난 ingress-nginx는 Gateway API 구현체로 이전한다.
  - *노드 포트와 외부 IP* : 불필요한 NodePort를 막고, `Service.spec.externalIPs`로 트래픽을 가로채는 CVE-2020-8554 유형 공격을 어드미션 정책(ValidatingAdmissionPolicy, Kyverno 등)으로 차단한다.
  - *노드 간 암호화* : 망분리가 보장되지 않는 환경에서는 WireGuard/IPsec 기반 노드 간 암호화(Calico, Cilium 지원) 또는 메시 mTLS를 적용한다.
  - *가시성* : 거부된 흐름 로그(Flow Logs, Hubble)를 SIEM으로 보내 측면 이동 시도를 탐지한다.
]

== 요약

- 쿠버네티스 네트워크 모델은 "Pod마다 고유 IP, NAT 없는 Pod 간 통신"만 약속하고 구현은 CNI에 맡긴다. 오버레이, BGP 네이티브 라우팅, 클라우드 VPC IP 할당이 세 갈래다.
- CNI는 실행 파일 + JSON이라는 단순한 계약이며, 1.1.0에서 STATUS·GC가 더해졌다. 체이닝과 Multus로 기능을 조합한다.
- Service는 존재하지 않는 가상 IP를 DNAT로 실현한다. kube-proxy는 iptables에서 nftables(1.33 GA)로 이동 중이고, eBPF 데이터 플레인은 kube-proxy를 대체한다.
- CoreDNS의 `ndots:5`와 conntrack 경합은 지연의 단골 원인이며 NodeLocal DNSCache로 완화한다.
- Gateway API는 역할 분리와 표준화된 고급 라우팅으로 Ingress를 대체하고 있다.
- NetworkPolicy는 허용 목록의 합집합이다. default-deny + DNS 허용이 출발점이다.
- CNI와 IPAM 설계는 되돌리기 어렵다. 물리 네트워크, 보안, IPv6 전략과 함께 처음부터 결정하자.

#exercises(
  [노드 300대, 노드당 최대 110 Pod인 클러스터에 필요한 Pod CIDR 크기를 노드당 `/24` 할당과 Calico의 `/26` 블록 할당 각각에 대해 계산하고 장단점을 비교하라.],
  [엔드포인트가 4개인 Service에 대해 kube-proxy iptables 모드가 생성할 `statistic` 규칙의 확률 값을 순서대로 구하고, 각 엔드포인트가 선택될 확률이 균등함을 증명하라.],
  [`externalTrafficPolicy: Cluster`와 `Local`의 패킷 경로를 그림으로 그리고, 클라이언트 IP 보존과 부하 균형 측면에서 비교하라.],
  [default-deny 정책을 적용한 뒤 애플리케이션이 외부 API 호출에 실패했다. 원인 후보 세 가지와 각각의 확인 명령을 제시하라.],
  [m5.xlarge(ENI 4개, ENI당 IPv4 15개)에서 AWS VPC CNI의 기본 모드와 프리픽스 위임 모드의 최대 Pod 수를 계산하라(프리픽스 모드의 권장 상한 110은 별도로 고려).],
  [Ingress의 어노테이션 방식과 Gateway API의 역할 분리 모델을 멀티 테넌트 보안 관점에서 비교하라. ReferenceGrant가 없다면 어떤 공격이 가능한가?],
)
