#import "/style/theme.typ": *

= 서비스 메시: Istio, 앰비언트, 그리고 그 너머

#intro[
  - 서비스 메시가 등장한 배경: 마이크로서비스의 "네트워크 문제"를 라이브러리에서 인프라로 옮기기
  - Envoy의 구조와 xDS API(LDS·RDS·CDS·EDS·SDS·ADS)가 데이터 평면을 프로그래밍하는 방식
  - Istio 사이드카 모드의 트래픽 가로채기(iptables·istio-cni)와 그 비용
  - 앰비언트 모드: ztunnel, HBONE, waypoint 프록시와 2024년 GA 이후의 변화
  - SPIFFE 기반 워크로드 신원과 mTLS, 인가 정책
  - Linkerd, Cilium 서비스 메시, Gateway API GAMMA 등 대안 비교와 성능·운영 판단 기준
]

== 왜 서비스 메시인가

2010년대 초 넷플릭스와 트위터가 모놀리스를 수백 개의 서비스로 쪼개면서 깨달은 사실이 있다. 서비스 경계마다 *네트워크가 새로 생긴다* 는 것이다. 함수 호출이던 것이 원격 호출이 되면 지연, 부분 장애, 재시도 폭풍, 타임아웃 전파, 인증, 관측이라는 문제가 한꺼번에 밀려든다. 첫 번째 해법은 라이브러리였다. 넷플릭스의 Hystrix(서킷 브레이커)·Ribbon(클라이언트 측 부하분산)·Eureka(서비스 디스커버리), 트위터의 Finagle이 대표적이다. 그러나 라이브러리 방식에는 근본적 한계가 있었다. 언어마다 다시 구현해야 하고, 라이브러리 버전 업그레이드가 곧 수백 개 서비스의 재배포를 뜻하며, 보안 정책이 애플리케이션 개발자의 손에 맡겨진다.

2016년 Buoyant가 Finagle 기반 프록시 linkerd(1.x)를 발표하면서 "서비스 메시"라는 용어를 처음 썼고, 같은 해 Lyft는 C++로 작성한 프록시 *Envoy* 를 오픈소스로 공개했다. 2017년 5월에는 Google·IBM·Lyft가 Envoy를 데이터 평면으로 쓰는 *Istio* 를 발표했다. 아이디어는 단순하다. 네트워크 기능을 애플리케이션 옆(사이드카) 프록시로 빼내고, 그 프록시 수천 개를 중앙의 *제어 평면* 이 API로 프로그래밍한다. 이 장에서 다룰 모든 구현은 이 "데이터 평면 + 제어 평면" 구조의 변주다.

서비스 메시가 제공하는 기능은 크게 네 묶음이다.

#table(
  columns: (auto, 1fr, auto),
  [영역], [구체 기능], [대표 리소스(Istio)],
  [트래픽 관리], [L7 라우팅, 가중치 분할(카나리), 재시도·타임아웃, 서킷 브레이킹, 장애 주입, 미러링], [VirtualService, DestinationRule, HTTPRoute],
  [보안], [자동 mTLS, 워크로드 신원(SPIFFE), 인가 정책, JWT 검증], [PeerAuthentication, AuthorizationPolicy, RequestAuthentication],
  [관측], [요청 단위 메트릭(RED), 분산 추적 헤더 전파, 접근 로그], [Telemetry],
  [확장], [Wasm·Lua 필터, 외부 인가(ext_authz), 레이트 리밋], [WasmPlugin, EnvoyFilter],
)

중요한 점은 이 기능들 대부분이 *L7* 에서 동작한다는 것이다. 쿠버네티스 Service와 kube-proxy(34장), Cilium(35장)은 기본적으로 L3/L4에서 연결 단위로 동작한다. 서비스 메시는 HTTP 요청 하나, gRPC 메서드 하나 단위로 결정을 내린다. 이 차이가 곧 비용의 원천이기도 하다. L7 처리는 TLS 종료, HTTP 파싱, 헤더 조작을 동반하므로 CPU와 지연을 소모한다.

#note("CNCF 현황")[
  Envoy는 2018년, Linkerd는 2021년, Istio는 2023년 7월 CNCF 졸업(Graduated) 프로젝트가 됐다. 워크로드 신원 표준 SPIFFE/SPIRE는 2022년 졸업했다. 2026년 현재 서비스 메시 영역의 주류 오픈소스는 Istio(사이드카·앰비언트), Linkerd, Cilium Service Mesh 세 갈래다.
]

== Envoy: 메시의 공용 데이터 평면

Envoy는 이벤트 기반 비동기 I/O를 쓰는 L4/L7 프록시다. 메인 스레드는 설정과 관리 작업을 맡고, 워커 스레드(보통 CPU 코어 수만큼)가 각자 이벤트 루프를 돌며 연결을 처리한다. 하나의 연결은 수명 내내 하나의 워커에 고정되므로 워커 간 락 경합이 거의 없다. 내부 처리 경로는 다음 다섯 개념으로 구성된다.

- *Listener*: 특정 IP:포트에서 연결을 받는 지점. 여러 *filter chain* 을 가지며, SNI·ALPN·목적지 포트 등으로 체인을 고른다.
- *Network filter*: L4 필터. `tcp_proxy`, `http_connection_manager`(HCM), `rbac` 등. HCM이 HTTP 코덱을 붙여 L7 세계로 들어간다.
- *HTTP filter*: HCM 안에서 요청 단위로 동작. `jwt_authn`, `ext_authz`, `fault`, `router` 등. 마지막은 항상 `router` 다.
- *Route*: 호스트·경로·헤더 조건으로 목적지 *cluster* 를 고른다. 가중치 분할, 재시도, 타임아웃이 여기 붙는다.
- *Cluster/Endpoint*: 업스트림 서비스와 그 인스턴스 목록. 부하분산 알고리즘(라운드로빈, least request, ring hash, Maglev), 이상치 탐지(outlier detection), 연결 풀이 여기 정의된다.

=== xDS: 프록시를 API로 프로그래밍하기

Envoy가 메시의 표준이 된 결정적 이유는 *xDS* 다. 설정을 파일로 주는 대신 gRPC 스트림으로 동적으로 내려받는다. 리소스 종류마다 API가 있다.

#table(
  columns: (auto, auto, 1fr),
  [API], [리소스], [설명],
  [LDS], [Listener], [어떤 포트에서 무엇을 받을지],
  [RDS], [RouteConfiguration], [HTTP 라우팅 테이블(HCM이 참조)],
  [CDS], [Cluster], [업스트림 서비스 정의와 LB 정책],
  [EDS], [ClusterLoadAssignment], [클러스터의 엔드포인트 IP·가중치·지역성],
  [SDS], [Secret], [TLS 인증서·키, 신뢰 번들],
  [ADS], [—], [위 모든 타입을 한 스트림으로 순서 보장 전달],
)

#fig("/figures/p04/ch36-xds.svg", [istiod가 쿠버네티스 리소스를 감시해 xDS로 변환하고 Envoy에 ADS 스트림으로 전달한다], width: 94%)

ADS가 필요한 이유는 *일관성* 이다. 새 클러스터를 추가하면서 라우트를 바꾸는 경우, 라우트가 먼저 도착하면 존재하지 않는 클러스터를 가리키게 되어 503이 난다. 그래서 Envoy 문서는 "CDS → EDS → LDS → RDS" 순서(make-before-break)를 권장하고, 단일 ADS 스트림이 이를 보장한다. 프로토콜은 *State of the World(SotW)* 방식과 *Delta(Incremental)* 방식이 있다. SotW는 변경 시 해당 타입 전체를 다시 보내므로 엔드포인트가 수만 개인 대형 메시에서는 istiod CPU와 네트워크를 크게 잡아먹는다. Istio는 1.22(2024년 5월)부터 Delta xDS를 기본으로 켜서(문제 시 프록시 환경 변수 `ISTIO_DELTA_XDS=false` 로 되돌릴 수 있다) 이 문제를 완화했다. 각 응답에는 `version_info` 와 `nonce` 가 있고, Envoy는 수락(ACK)하거나 검증 실패 시 이전 버전을 유지한 채 NACK를 보낸다. 잘못된 설정이 조용히 적용되지 않는 구조다.

xDS는 이제 Envoy만의 것이 아니다. gRPC 라이브러리 자체가 xDS 클라이언트를 내장해 프록시 없이(proxyless) 메시에 참여할 수 있고, ztunnel도 Istio 전용 xDS 타입(Workload, Authorization)을 받는다. CNCF xDS API 워킹그룹은 이를 범용 데이터 평면 API로 표준화하고 있다.

`istioctl` 로 특정 파드가 받은 설정을 확인하는 법은 운영자가 가장 먼저 익혀야 할 기술이다.

```sh
$ istioctl proxy-status
NAME                          CLUSTER   CDS    LDS    EDS    RDS    ECDS   ISTIOD
cart-7d9c6-xk2p.shop          Kubernetes SYNCED SYNCED SYNCED SYNCED        istiod-5f..
frontend-6b8f4-qq8r.shop      Kubernetes SYNCED SYNCED SYNCED STALE         istiod-5f..

$ istioctl proxy-config routes frontend-6b8f4-qq8r.shop --name 8080 -o json | jq '.[0].virtualHosts[].name'
$ istioctl proxy-config endpoints frontend-6b8f4-qq8r.shop --cluster "outbound|8080||cart.shop.svc.cluster.local"
```

`STALE` 는 istiod가 보낸 설정에 프록시가 아직 ACK하지 않았다는 뜻이다. 대개 NACK(설정 오류)이거나 istiod 과부하다. `istioctl analyze` 는 흔한 구성 실수(존재하지 않는 호스트를 가리키는 VirtualService, 포트 이름 누락 등)를 정적으로 찾아낸다.

== Istio 사이드카 모드

=== 트래픽 가로채기

사이드카 모드에서 각 파드에는 `istio-proxy`(Envoy + pilot-agent) 컨테이너가 주입된다. 네임스페이스에 `istio-injection=enabled` 라벨을 붙이면 뮤테이팅 웹훅이 파드 스펙을 고친다. 애플리케이션은 아무 것도 모른 채 `cart:8080` 으로 접속하지만 패킷은 투명하게 Envoy로 간다. 이를 위해 파드의 네트워크 네임스페이스에 iptables 규칙이 설치된다.

- 나가는 TCP는 `ISTIO_OUTPUT` 체인에서 `REDIRECT` 로 *15001* (outbound 리스너)로 보낸다. Envoy는 `SO_ORIGINAL_DST` 로 원래 목적지를 알아낸다.
- 들어오는 TCP는 `ISTIO_INBOUND` 에서 *15006* (inbound 리스너)으로 보낸다.
- Envoy 자신이 보내는 트래픽(UID 1337)은 제외해 무한 루프를 막는다.
- 15020(메트릭 병합), 15021(헬스), 15090(Envoy Prometheus) 등 관리 포트가 있다.

원래는 `istio-init` 이라는 init 컨테이너가 `NET_ADMIN`·`NET_RAW` 권한으로 이 규칙을 설치했다. 모든 애플리케이션 파드에 강력한 권한을 주는 셈이라 보안 감사에서 자주 지적됐고, 그래서 노드 단위 CNI 플러그인 *istio-cni* 가 파드 생성 시점에 규칙을 대신 설치하는 방식이 권장된다. 또 다른 고질적 문제는 *기동 순서* 였다. 앱이 Envoy보다 먼저 떠서 외부 호출이 실패하거나, Job이 끝나도 사이드카가 남아 파드가 종료되지 않는 문제다. 쿠버네티스 1.28에 도입되고 1.29에서 베타로 기본 활성화된 *네이티브 사이드카*(`restartPolicy: Always` 인 init 컨테이너)가 이를 정식으로 해결했고, Istio는 이를 지원한다.

=== 트래픽 관리 예제

카나리 배포는 메시의 대표 용례다. `DestinationRule` 이 서브셋(버전)을 정의하고 `VirtualService` 가 가중치를 나눈다.

```yaml
apiVersion: networking.istio.io/v1
kind: DestinationRule
metadata: { name: cart, namespace: shop }
spec:
  host: cart.shop.svc.cluster.local
  trafficPolicy:
    connectionPool:
      tcp: { maxConnections: 200 }
      http: { http2MaxRequests: 1000, maxRequestsPerConnection: 100 }
    outlierDetection:            # 서킷 브레이커: 5xx 연속 5회면 30초 퇴출
      consecutive5xxErrors: 5
      interval: 10s
      baseEjectionTime: 30s
      maxEjectionPercent: 50
  subsets:
  - { name: v1, labels: { version: v1 } }
  - { name: v2, labels: { version: v2 } }
---
apiVersion: networking.istio.io/v1
kind: VirtualService
metadata: { name: cart, namespace: shop }
spec:
  hosts: [cart.shop.svc.cluster.local]
  http:
  - match: [{ headers: { x-canary: { exact: "true" } } }]
    route: [{ destination: { host: cart.shop.svc.cluster.local, subset: v2 } }]
  - route:
    - { destination: { host: cart.shop.svc.cluster.local, subset: v1 }, weight: 95 }
    - { destination: { host: cart.shop.svc.cluster.local, subset: v2 }, weight: 5 }
    timeout: 2s
    retries: { attempts: 2, perTryTimeout: 800ms, retryOn: "5xx,reset,connect-failure" }
```

여기서 반드시 이해해야 할 함정이 *재시도 증폭* 이다. 프런트엔드→카트→재고 세 단계가 각각 2회 재시도(총 3회 시도)라면 최하위 서비스는 최악의 경우 3#super[3] = 27배의 요청을 받는다. 장애를 키우는 재시도 폭풍이다. 재시도는 경계(가장 바깥 또는 가장 안쪽)에 한 번만 두고, `perTryTimeout` 의 합이 전체 `timeout` 을 넘지 않게 설계하며, 비멱등 요청(POST 결제)에는 `retryOn` 을 신중히 제한한다.

`outlierDetection` 은 엄밀히 말해 고전적 서킷 브레이커가 아니라 *수동적 헬스체크* 다. 응답 오류가 연속된 특정 엔드포인트만 로드밸런싱 풀에서 일정 시간 퇴출한다. `maxEjectionPercent` 를 100으로 두면 모든 인스턴스가 퇴출되어 오히려 전면 장애가 날 수 있다. Envoy는 이런 경우 *panic threshold*(기본 50%)를 넘으면 건강 여부와 무관하게 전체에 분산하는 안전장치를 갖고 있다.

=== 사이드카의 비용

사이드카 모델은 강력하지만 비용이 선형으로 늘어난다.

- *자원*: 파드마다 Envoy가 있으므로 파드 1,000개면 프록시 1,000개다. 각 프록시는 메시 전체의 엔드포인트 정보를 들고 있기 쉬워 메모리가 클러스터 규모에 비례해 커진다. `Sidecar` 리소스로 가시 범위(egress hosts)를 네임스페이스 단위로 줄이는 것이 대형 메시의 필수 튜닝이다.
- *지연*: 요청 하나가 송신측 Envoy와 수신측 Envoy를 거치므로 홉이 두 번 추가된다. Istio 공식 성능 문서는 1.2x 세대 기준 1,000 RPS·1KB 페이로드에서 사이드카 두 개를 거칠 때 p90 지연이 대략 수 ms 증가한다고 보고한다(측정 환경에 크게 좌우되므로 반드시 자기 환경에서 재측정해야 한다).
- *운영*: 메시 업그레이드가 곧 모든 파드 재시작이다. 프록시 버전과 앱 배포 주기가 결합된다.
- *호환성*: 서버가 먼저 말하는 프로토콜(MySQL, SMTP), 포트 이름 규칙, UDP 미지원 등에서 문제가 생긴다.

이 비용에 대한 업계의 답이 두 갈래로 나왔다. 하나는 프록시를 노드로 옮기는 *사이드카리스(sidecarless)* 방향(Istio 앰비언트, Cilium), 다른 하나는 프록시 자체를 극도로 가볍게 만드는 방향(Linkerd의 Rust 마이크로 프록시)이다.

== 앰비언트 메시

=== 설계: L4와 L7의 분리

2022년 9월 Google과 Solo.io는 Istio *앰비언트 모드* 를 발표했다. 핵심 통찰은 "모든 워크로드가 L7 기능을 필요로 하지는 않는다"였다. 실제 메시 도입의 1순위 동기는 대개 *mTLS와 L4 인가* 이고, L7 라우팅은 일부 서비스에만 필요하다. 그래서 앰비언트는 데이터 평면을 두 층으로 나눈다.

#fig("/figures/p04/ch36-sidecar-vs-ambient.svg", [사이드카 모드(왼쪽)와 앰비언트 모드(오른쪽). 앰비언트는 L4 보안을 노드 공유 ztunnel에, L7 처리를 선택적 waypoint에 맡긴다], width: 100%)

- *ztunnel(zero-trust tunnel)*: 노드마다 DaemonSet으로 하나씩 뜨는 L4 프록시. mTLS 암복호화, SPIFFE 신원 확인, L4 인가 정책, TCP 메트릭만 담당한다. HTTP를 파싱하지 않는다. 초기에는 Envoy 기반이었으나 Istio 팀은 이를 *Rust로 새로 작성* 했다(2023). 용도가 좁고 노드의 모든 파드 트래픽을 처리하는 공유 컴포넌트이므로 메모리 안전성과 작은 공격 표면이 중요했기 때문이다.
- *waypoint 프록시*: L7 기능이 필요한 네임스페이스나 서비스에만 배포하는 Envoy. 일반 Deployment로 뜨므로 독립적으로 스케일하고 업그레이드할 수 있다. Gateway API의 `Gateway` 리소스(`gatewayClassName: istio-waypoint`)로 선언한다.

앰비언트는 Istio *1.22(2024년 5월)에 베타*, *1.24(2024년 11월)에 GA* 가 됐다. GA 범위는 ztunnel·waypoint·istio-cni를 이용한 단일 클러스터 구성과 핵심 API였고, 멀티클러스터 지원은 1.27(2025년 8월) 알파, 1.29(2026년 2월) 베타로 확장됐다(뒤의 멀티클러스터 절). 2025년 이후 신규 도입 사례에서는 앰비언트를 기본으로 검토하는 흐름이 뚜렷하다.

=== 트래픽 리다이렉션: 파드 네임스페이스 안의 ztunnel

초기 앰비언트는 노드 루트 네임스페이스에서 iptables·Geneve 터널로 트래픽을 ztunnel로 끌어오는 방식이었는데, 이것이 Calico·Cilium 등 다른 CNI와 충돌하는 일이 많았다. 2024년 Istio는 이를 갈아엎어 *in-pod redirection* 방식을 채택했다. istio-cni 노드 에이전트가 파드 생성을 감지하면 파드 네트워크 네임스페이스 *안에* iptables 규칙을 만들고, ztunnel에게 그 네임스페이스의 파일 디스크립터를 UNIX 소켓으로 넘긴다. ztunnel은 해당 네임스페이스 안에서 리스닝 소켓을 열어(15001 outbound, 15006 inbound 평문, 15008 HBONE) 마치 사이드카처럼 트래픽을 받는다. 프로세스는 노드에 하나지만 소켓은 파드 네임스페이스마다 있는 셈이다. 결과적으로 어떤 CNI와도 공존할 수 있게 됐다.

메시 편입은 라벨 하나로 끝난다. 파드 재시작이 필요 없다.

```sh
$ istioctl install --set profile=ambient --skip-confirmation
$ kubectl label namespace shop istio.io/dataplane-mode=ambient
$ istioctl ztunnel-config workloads | grep shop
NAMESPACE POD NAME              ADDRESS     NODE    WAYPOINT PROTOCOL
shop      cart-7d9c6-xk2p       10.8.3.17   node-b  None     HBONE
shop      frontend-6b8f4-qq8r   10.8.1.22   node-a  None     HBONE
```

=== HBONE

ztunnel 간 통신 프로토콜이 *HBONE(HTTP-Based Overlay Network Environment)* 이다. 원래 TCP 스트림을 HTTP/2 `CONNECT` 메서드로 터널링하고, 그 HTTP/2 연결을 mTLS로 감싸 목적지 노드의 *15008* 포트로 보낸다. 하나의 mTLS 연결 위에 여러 스트림을 다중화할 수 있고, `CONNECT` 의 `:authority` 에 원래 목적지 IP:포트가 담긴다.

#fig("/figures/p04/ch36-hbone.svg", [HBONE의 계층. 애플리케이션 TCP 스트림이 HTTP/2 CONNECT와 mTLS로 감싸져 15008 포트로 전달된다], width: 90%)

표준 프로토콜(HTTP/2 CONNECT, TLS 1.3)만 쓴다는 점이 중요하다. 사이드카 Envoy도 HBONE을 말할 수 있으므로 사이드카와 앰비언트 워크로드가 같은 메시에 공존할 수 있고, 향후 HTTP/3 기반 `CONNECT-UDP`/`CONNECT-IP`(MASQUE, RFC 9298·9484)로 확장할 여지도 있다. waypoint가 있는 경우 경로는 `출발 ztunnel → (HBONE) → waypoint → (HBONE) → 도착 ztunnel` 이 되며, waypoint가 L7 정책을 적용한다.

=== waypoint 구성

```yaml
apiVersion: gateway.networking.k8s.io/v1
kind: Gateway
metadata:
  name: waypoint
  namespace: shop
  labels: { istio.io/waypoint-for: service }
spec:
  gatewayClassName: istio-waypoint
  listeners:
  - { name: mesh, port: 15008, protocol: HBONE }
---
# 네임스페이스 전체 서비스가 이 waypoint를 쓰도록 지정
# kubectl label ns shop istio.io/use-waypoint=waypoint
apiVersion: gateway.networking.k8s.io/v1
kind: HTTPRoute
metadata: { name: cart-canary, namespace: shop }
spec:
  parentRefs: [{ group: "", kind: Service, name: cart, port: 8080 }]
  rules:
  - backendRefs:
    - { name: cart-v1, port: 8080, weight: 90 }
    - { name: cart-v2, port: 8080, weight: 10 }
```

`istioctl waypoint apply -n shop --enroll-namespace` 한 줄로도 같은 일을 할 수 있다. `parentRefs` 가 `Gateway` 가 아니라 `Service` 를 가리킨다는 점이 GAMMA 스타일(뒤에서 설명)의 핵심이다.

=== 사이드카 대 앰비언트 비교

#table(
  columns: (auto, 1fr, 1fr),
  [항목], [사이드카], [앰비언트],
  [L4 mTLS 프록시], [파드마다 Envoy], [노드당 ztunnel(Rust)],
  [L7 처리], [모든 파드에서 항상], [waypoint가 있는 곳만],
  [편입·업그레이드], [파드 재시작 필요], [라벨만, 앱 재시작 없음],
  [자원 사용], [파드 수에 비례], [노드 수 + waypoint 수에 비례],
  [장애 반경], [파드 단위], [ztunnel 장애 시 노드 전체 파드 영향],
  [신원 경계], [프록시가 파드 하나의 키만 보유], [ztunnel이 노드 내 여러 SA 키 보유],
  [성숙도], [2017년부터, 기능 가장 풍부], [2024년 GA, 기능 격차 빠르게 축소 중],
)

마지막 두 행이 앰비언트의 트레이드오프다. ztunnel은 노드 내 모든 워크로드의 인증서를 들고 있으므로 ztunnel이 침해되면 그 노드 위 모든 신원이 노출된다. 물론 사이드카 모델에서도 노드 루트를 탈취하면 모든 파드의 키에 접근할 수 있으므로 실제 차이는 "노드 침해"와 "ztunnel 프로세스 침해" 사이의 거리다. Istio 팀이 ztunnel을 Rust로, 최소 기능으로 만든 이유가 여기 있다. ztunnel은 자신이 인증서를 요청하는 SA가 실제로 그 노드에 스케줄된 파드인지 istiod가 검증하도록(노드 바인딩) 설계되어 있다.

== 신원과 mTLS: SPIFFE

메시 보안의 출발점은 *IP는 신원이 아니다* 라는 명제다. 쿠버네티스에서 파드 IP는 수시로 재사용되므로 IP 기반 방화벽은 마이크로서비스 수준 인가에 쓸 수 없다. 대신 메시는 각 워크로드에 암호학적 신원을 부여한다. 그 형식 표준이 *SPIFFE(Secure Production Identity Framework For Everyone)* 다.

- *SPIFFE ID*: `spiffe://<trust-domain>/<path>` 형식의 URI. Istio는 `spiffe://cluster.local/ns/<네임스페이스>/sa/<서비스어카운트>` 를 쓴다. 신원의 단위가 파드가 아니라 *ServiceAccount* 라는 점에 주의하라.
- *X.509-SVID*: SPIFFE ID를 인증서의 SAN(URI)에 담은 X.509 인증서. 수명이 짧다(Istio 기본 24시간, 만료 전 자동 갱신).
- *Trust bundle*: 신뢰할 CA 인증서 묶음. 트러스트 도메인 간 페더레이션의 기초.

발급 과정은 이렇다. pilot-agent(사이드카) 또는 ztunnel이 키 쌍을 만들고 CSR을 istiod에 보낸다. 이때 파드의 *projected ServiceAccount 토큰*(audience가 `istio-ca` 로 제한된 단기 JWT)을 함께 제출하고, istiod는 쿠버네티스 TokenReview API로 이를 검증한 뒤 서명한다. 키는 SDS를 통해 Envoy 메모리로 전달되며 디스크에 쓰이지 않는다. 운영 환경에서는 istiod 자체 서명 루트 대신 조직 PKI의 중간 CA를 `cacerts` 시크릿으로 넣거나, cert-manager의 istio-csr, 또는 SPIRE와 연동한다.

mTLS 모드는 `PeerAuthentication` 으로 정한다. 도입 초기에는 평문과 mTLS를 모두 받는 `PERMISSIVE` 로 시작하고, 모든 클라이언트가 메시에 편입됐음을 텔레메트리로 확인한 뒤 `STRICT` 로 올린다.

```yaml
apiVersion: security.istio.io/v1
kind: PeerAuthentication
metadata: { name: default, namespace: istio-system }   # 루트 네임스페이스 = 메시 전역
spec:
  mtls: { mode: STRICT }
---
apiVersion: security.istio.io/v1
kind: AuthorizationPolicy
metadata: { name: cart-allow, namespace: shop }
spec:
  selector: { matchLabels: { app: cart } }
  action: ALLOW
  rules:
  - from:
    - source: { principals: ["cluster.local/ns/shop/sa/frontend"] }
    to:
    - operation: { methods: ["GET", "POST"], paths: ["/api/cart/*"] }
```

`AuthorizationPolicy` 는 평가 순서가 정해져 있다. `CUSTOM`(외부 인가) → `DENY` → `ALLOW` 순이며, 워크로드에 `ALLOW` 정책이 하나라도 있으면 일치하지 않는 요청은 거부된다. 따라서 빈 `spec: {}` ALLOW 정책은 "모두 거부"가 아니라 "아무것도 허용하지 않음 → 사실상 전면 거부"로 동작한다. 앰비언트에서는 `principals` 와 포트 같은 L4 조건은 ztunnel이 집행하고, `methods`·`paths` 같은 L7 조건이 들어간 정책은 waypoint에 `targetRefs` 로 붙여야 한다. ztunnel에 L7 조건 정책을 걸면 ztunnel은 이를 안전한 쪽(거부)으로 처리한다.

#table(
  columns: (auto, 1fr),
  [정책 계층], [집행 지점(앰비언트)],
  [L3/L4 NetworkPolicy], [CNI(Calico·Cilium 등) — 34·35장],
  [mTLS, SPIFFE principal, 포트], [ztunnel],
  [HTTP 메서드·경로·헤더, JWT 클레임], [waypoint (Envoy)],
  [외부 인가(OPA, 자체 서비스)], [waypoint/게이트웨이의 ext_authz],
)

=== 인증서의 일생과 회전

워크로드 인증서는 수명이 짧아 자주 바뀐다. 짧은 수명은 키가 유출됐을 때 피해 기간을 줄이지만, 그만큼 발급 경로가 늘 살아 있어야 한다. 그림은 사이드카 모드 기준의 발급·회전 흐름이다. 앰비언트에서는 pilot-agent 자리에 ztunnel이 들어가며, ztunnel은 자기 노드에 뜬 *모든 파드의 신원을 대신* 요청한다. 그래서 istiod는 ztunnel이 요청한 신원이 실제로 그 노드에 스케줄된 파드의 ServiceAccount인지 확인한다(노드 바인딩 검증). 다른 노드의 신원을 사칭하지 못하게 막는 장치다.

#fig("/figures/p04/ch36-cert-flow.svg", [워크로드 인증서 발급과 회전. 에이전트가 키를 만들고 SA 토큰과 함께 CSR을 보내면, istiod가 TokenReview로 검증한 뒤 서명하고 SDS로 Envoy에 전달한다], width: 96%)

#table(
  columns: (auto, auto, 1fr),
  [항목], [기본값], [운영 메모],
  [워크로드 인증서 수명], [24시간], [`SECRET_TTL`(프록시), CA 측 `DEFAULT_WORKLOAD_CERT_TTL`·`MAX_WORKLOAD_CERT_TTL`로 조정],
  [갱신 시점], [수명의 약 50%], [`SECRET_GRACE_PERIOD_RATIO`. istiod가 12시간 넘게 죽으면 새 파드부터 실패한다],
  [자체 서명 루트 수명], [10년], [교체 시 신·구 루트를 trust bundle에 함께 넣는 *루트 이중화* 기간을 둔다],
  [중간 CA(`cacerts`)], [조직 PKI 정책], [만료 30일 전 알림. 만료되면 메시 전체 mTLS가 깨진다],
)

```sh
# 이 파드가 실제로 들고 있는 인증서: SPIFFE ID, 만료 시각, 신뢰 루트
$ istioctl proxy-config secret deploy/cart -n shop
RESOURCE NAME  TYPE        STATUS  VALID CERT  SERIAL NUMBER   NOT AFTER             NOT BEFORE
default        Cert Chain  ACTIVE  true        6c1f...e2       2026-11-29T03:12:40Z  2026-11-28T03:10:40Z
ROOTCA         CA          ACTIVE  true        1a9b...07       2036-03-02T11:20:11Z  2026-03-04T11:20:11Z

# 앰비언트: ztunnel이 대리 보유 중인 신원 목록
$ istioctl ztunnel-config certificates --node node-a
CERTIFICATE NAME                               TYPE  STATUS  VALID CERT  NOT AFTER
spiffe://cluster.local/ns/shop/sa/frontend     Leaf  Available true      2026-11-29T02:58:01Z
spiffe://cluster.local/ns/shop/sa/cart         Leaf  Available true      2026-11-29T03:01:17Z
```

=== 최종 사용자 인증: JWT

mTLS가 증명하는 것은 *호출한 워크로드* 의 신원이다. 그 요청이 *어떤 사용자* 를 대신하는지는 별개 문제다. Istio는 `RequestAuthentication` 으로 JWT를 검증하고, 검증된 클레임을 `AuthorizationPolicy` 의 조건으로 쓴다. 주의할 점은 `RequestAuthentication` 만으로는 토큰이 *없는* 요청을 막지 않는다는 것이다. 잘못된 토큰은 거부하지만, 토큰 없는 요청은 통과시킨다. 반드시 `requestPrincipals` 를 요구하는 인가 정책과 짝을 지어야 한다.

```yaml
apiVersion: security.istio.io/v1
kind: RequestAuthentication
metadata: { name: jwt, namespace: shop }
spec:
  targetRefs: [{ kind: Gateway, group: gateway.networking.k8s.io, name: shop-gw }]
  jwtRules:
  - issuer: "https://auth.example.com"
    jwksUri: "https://auth.example.com/.well-known/jwks.json"
    forwardOriginalToken: false
---
apiVersion: security.istio.io/v1
kind: AuthorizationPolicy
metadata: { name: require-jwt, namespace: shop }
spec:
  targetRefs: [{ kind: Gateway, group: gateway.networking.k8s.io, name: shop-gw }]
  action: ALLOW
  rules:
  - from: [{ source: { requestPrincipals: ["https://auth.example.com/*"] } }]
    when:
    - key: request.auth.claims[scope]
      values: ["cart:write"]
```

남북 트래픽(게이트웨이)에서 사용자 토큰을 검증하고, 내부 호출에는 토큰을 전파하지 않거나 짧은 수명의 내부 토큰으로 교환(token exchange)하는 방식이 일반적이다. 외부에서 받은 액세스 토큰을 내부 수십 개 서비스로 그대로 전파하면, 그중 한 서비스의 로그 유출이 곧 사용자 세션 탈취가 된다.

== Linkerd와 다른 구현들

=== Linkerd 2.x

Linkerd는 2018년 2.0에서 Go 기반 제어 평면과 *Rust로 작성한 전용 마이크로 프록시* `linkerd2-proxy` 로 완전히 재작성됐다. 범용 프록시인 Envoy와 달리 메시 사이드카 용도에만 집중해 기능을 줄이고 기본값을 강하게 잡았다. 설치 즉시 mTLS가 켜지고, HTTP/2·gRPC를 자동 감지하며, 부하분산은 지연 기반 EWMA로 동작한다. 설정 표면이 작아 "운영하기 쉬운 메시"를 지향한다. Linkerd는 트래픽 분할·라우팅에 자체 CRD 대신 *Gateway API HTTPRoute* 를 일찍 채택했다.

2024년 2월 Buoyant는 오픈소스 *stable* 릴리스 배포를 중단하고, 오픈소스로는 *edge* 릴리스만 제공하며 안정 버전 바이너리는 상용 배포판(Buoyant Enterprise for Linkerd, 소규모 기업은 무료)으로 제공한다고 발표했다. 소스코드는 여전히 Apache 2.0이지만, 운영 조직은 안정 릴리스를 어떻게 확보할지 판단해야 한다는 점에서 라이선스·지원 모델이 메시 선택의 변수가 됐다.

=== Cilium Service Mesh

35장에서 본 Cilium은 eBPF 데이터 평면 위에 메시 기능을 얹는다. L4 부하분산과 네트워크 정책은 eBPF로 커널에서 처리하고, L7 기능이 필요하면 노드마다 하나씩 있는 *공유 Envoy*(cilium-envoy DaemonSet)로 보낸다. 노드 단위 프록시라는 점은 앰비언트와 닮았다. mTLS는 Cilium 신원과 SPIRE를 결합한 "mutual authentication" 기능과 WireGuard/IPsec 투명 암호화로 제공하는데, 연결 단위 TLS 핸드셰이크를 데이터 경로 밖에서 수행하는 구조라 Istio의 연결 단위 mTLS와 보안 속성이 다르다. 규제 감사에서 "구간 암호화 + 워크로드 인증" 요구를 어떻게 충족하는지 문서로 설명할 수 있어야 한다.

=== 비교

#table(
  columns: (auto, 1fr, 1fr, 1fr),
  [항목], [Istio 앰비언트], [Linkerd], [Cilium Service Mesh],
  [데이터 평면], [ztunnel(Rust) + waypoint(Envoy)], [파드별 linkerd2-proxy(Rust)], [eBPF + 노드 공유 Envoy],
  [mTLS], [HBONE, TLS 1.3, SPIFFE], [자동 mTLS, 자체 CA], [WireGuard/IPsec + 상호 인증],
  [L7 API], [Gateway API, VirtualService], [Gateway API HTTPRoute], [CiliumEnvoyConfig, Gateway API],
  [강점], [기능 범위, 생태계, 점진 도입], [단순성, 낮은 자원, 기본 보안], [CNI 통합, 커널 수준 성능],
  [주의점], [구성 요소 다수, 학습 곡선], [안정 릴리스 배포 모델], [L7은 공유 Envoy, CNI 종속],
)

== Gateway API와 GAMMA

쿠버네티스 Ingress API는 기능이 빈약해 구현체마다 어노테이션으로 확장했고, 이식성이 없었다. *Gateway API* 는 이를 대체하는 SIG-Network 표준으로, 2023년 10월 v1.0이 GA됐다. 역할을 분리한 것이 특징이다. 인프라 제공자는 `GatewayClass`, 클러스터 운영자는 `Gateway`, 애플리케이션 개발자는 `HTTPRoute`/`GRPCRoute` 를 관리한다(34장).

*GAMMA(Gateway API for Mesh Management and Administration)* 이니셔티브는 이 같은 API로 *동서(east-west) 메시 트래픽* 도 표현하자는 작업이다. 핵심 아이디어는 앞의 waypoint 예제에서 봤듯이 `HTTPRoute` 의 `parentRefs` 를 `Gateway` 대신 `Service` 로 지정하는 것이다. "이 서비스로 가는 요청에는 이 라우팅 규칙을 적용하라"는 뜻이 된다. 메시 지원은 Gateway API *v1.1(2024년 5월)에서 Standard 채널* 로 승격됐고, Istio·Linkerd·Cilium 등이 적합성(conformance) 테스트를 통과한 구현을 제공한다.

Istio 프로젝트는 신규 사용자에게 VirtualService보다 Gateway API를 권장하며, 앰비언트 waypoint의 L7 정책은 Gateway API를 1급 시민으로 다룬다. 장기적으로 메시 간 이식성의 기반이 될 가능성이 크다. 다만 서킷 브레이커, 장애 주입 같은 고급 기능은 아직 구현별 정책 리소스(예: DestinationRule, BackendTrafficPolicy)에 의존한다.

== 복원력: 타임아웃, 재시도, 이상 감지

메시를 도입하는 두 번째 이유는 *장애가 번지는 방식* 을 플랫폼 차원에서 통제하는 것이다. 여기서 다룰 기능은 모두 Envoy가 구현하며, Istio는 이를 `VirtualService`(또는 HTTPRoute)와 `DestinationRule` 로 노출한다.

=== 타임아웃과 재시도의 산수

호출 체인이 A → B → C 로 세 단계이고 각 단계가 재시도를 3번(최초 포함 최대 4회 시도) 한다면, C가 완전히 죽었을 때 C가 받는 요청은 사용자 요청 하나당 최대 4 × 4 = 16배가 된다. 단계가 하나 늘 때마다 곱해진다. 이것이 *재시도 폭풍* 이다. 그래서 원칙은 다음과 같다.

- 재시도는 체인의 *한 지점* (보통 가장 바깥이나 가장 안쪽)에서만 한다.
- 재시도 조건을 좁힌다. `connect-failure`, `refused-stream`, `unavailable`(gRPC 14), `reset` 처럼 *요청이 상대에게 처리되지 않았음이 확실한* 경우에 한정하고, 멱등이 아닌 POST의 5xx 재시도는 피한다.
- 상위 타임아웃은 하위 타임아웃 × 시도 횟수보다 커야 한다. 그렇지 않으면 하위의 재시도가 끝나기 전에 상위가 포기해, 하위는 아무도 기다리지 않는 일을 계속한다.
- Envoy의 *재시도 예산* 은 동시 진행 중인 요청 대비 재시도 비율(예: 20%)로 상한을 둔다. 장애 시 재시도 트래픽이 정상 트래픽을 넘어서지 못한다.

```yaml
apiVersion: networking.istio.io/v1
kind: VirtualService
metadata: { name: cart, namespace: shop }
spec:
  hosts: [cart]
  http:
  - timeout: 2s                     # 전체 요청 예산
    retries:
      attempts: 2
      perTryTimeout: 600ms          # 2s > 600ms × 3
      retryOn: connect-failure,refused-stream,unavailable,reset
    route: [{ destination: { host: cart, subset: v1 } }]
---
apiVersion: networking.istio.io/v1
kind: DestinationRule
metadata: { name: cart, namespace: shop }
spec:
  host: cart
  trafficPolicy:
    connectionPool:
      tcp:  { maxConnections: 200, connectTimeout: 300ms }
      http: { http2MaxRequests: 1000, maxRequestsPerConnection: 0 }
    outlierDetection:               # 수동적 헬스 체크 = 서킷 브레이커
      consecutive5xxErrors: 5
      interval: 10s
      baseEjectionTime: 30s
      maxEjectionPercent: 50
    loadBalancer:
      simple: LEAST_REQUEST
      localityLbSetting: { enabled: true }
  subsets:
  - { name: v1, labels: { version: v1 } }
```

`outlierDetection` 은 능동 헬스 체크가 아니라 *실제 트래픽의 결과* 로 판단한다. 특정 엔드포인트가 연속으로 5xx를 5번 내면 30초 동안 부하분산 풀에서 빼고, 다시 걸리면 제외 시간이 배수로 늘어난다. `maxEjectionPercent` 는 풀이 통째로 비는 사태를 막는 안전장치다. 장애가 엔드포인트 하나가 아니라 공통 의존성(DB) 때문이라면 모든 엔드포인트가 5xx를 낼 것이고, 이때 모두 빼 버리면 남은 엔드포인트에 부하가 몰려 상황이 더 나빠진다. `localityLbSetting` 은 같은 존의 엔드포인트를 우선해 존 간 전송 요금(29장)과 지연을 줄이고, 존 전체가 비정상일 때만 다른 존으로 넘어간다.

=== 응답 플래그로 원인 읽기

메시 안에서 503이 났을 때 가장 먼저 볼 것은 Envoy 접근 로그의 *응답 플래그(response flags)* 다. 같은 503이라도 원인이 전혀 다르다.

#table(
  columns: (auto, 1fr, 1fr),
  [플래그], [의미], [흔한 원인],
  [`UH`], [정상 업스트림 호스트 없음], [모든 엔드포인트가 이상 감지로 빠졌거나 readiness 실패],
  [`UF`], [업스트림 연결 실패], [대상 포트에 리스너 없음, mTLS 모드 불일치],
  [`UO`], [업스트림 오버플로(서킷 브레이커)], [`connectionPool` 한도 초과],
  [`URX`], [재시도·연결 시도 한도 초과], [재시도해도 계속 실패],
  [`NR`], [라우트 없음], [VirtualService 호스트 오타, xDS 미수렴],
  [`UC`], [업스트림 연결 종료], [keepalive 타임아웃 불일치(앱이 먼저 끊음)],
  [`DC`], [다운스트림 연결 종료], [클라이언트가 먼저 포기(상위 타임아웃)],
  [`UT`], [업스트림 요청 타임아웃], [`timeout`/`perTryTimeout` 초과],
)

특히 `UC` 로 끝나는 간헐적 503은 메시 도입 직후 가장 흔히 보고되는 문제다. 애플리케이션 서버의 유휴 keepalive 타임아웃(예: Node.js 기본 5초)이 Envoy 커넥션 풀의 유휴 타임아웃(기본 1시간)보다 짧으면, Envoy가 재사용하려던 연결을 앱이 막 닫은 순간 요청이 실패한다. 해법은 `DestinationRule` 의 `idleTimeout` 을 앱보다 짧게 잡거나 앱 쪽 keepalive를 늘리는 것이다.

== 멀티클러스터 메시

리전 장애 대비나 조직 분리를 위해 클러스터를 여럿 두면, 메시도 클러스터 경계를 넘어야 한다. Istio의 멀티클러스터 모델은 두 축으로 나뉜다.

#table(
  columns: (auto, 1fr, 1fr),
  [축], [선택지], [의미],
  [제어 평면], [primary-primary / primary-remote], [클러스터마다 istiod를 두는가, 한 istiod가 원격 클러스터 프록시까지 관리하는가],
  [네트워크], [단일 네트워크 / 다중 네트워크], [파드 IP가 클러스터 간 직접 라우팅되는가, east-west 게이트웨이를 거쳐야 하는가],
)

공통 조건은 *같은 루트 CA(또는 같은 trust bundle)* 와 *같은 trust domain 정책* 이다. 서로 다른 CA로 서명된 클러스터끼리는 mTLS가 성립하지 않는다. 각 istiod는 원격 클러스터의 API 서버를 감시할 자격 증명(remote secret)을 받아 엔드포인트를 합친다.

```sh
# 클러스터 2의 API 접근 정보를 클러스터 1의 istiod에 등록
$ istioctl create-remote-secret --context=cl2 --name=cl2 \
    | kubectl apply -f - --context=cl1
# 다중 네트워크라면 east-west 게이트웨이(15443 또는 HBONE 15008)를 노출
$ kubectl --context=cl1 label namespace istio-system topology.istio.io/network=net1
```

앰비언트 멀티클러스터는 *Istio 1.27(2025년 8월)에 알파* 로 처음 들어왔고, *1.29(2026년 2월)에 다중 네트워크 구성이 베타* 가 됐다. 사이드카 모드의 멀티클러스터가 Envoy 간 TLS 패스스루(SNI 기반 15443)를 쓰는 것과 달리, 앰비언트는 HBONE을 *이중으로* 감싼다. 안쪽 HBONE은 출발 워크로드와 목적 워크로드 사이의 종단 mTLS이고, 바깥쪽 HBONE은 출발 ztunnel과 상대 클러스터 east-west 게이트웨이 사이의 터널이다. 게이트웨이는 바깥 터널만 풀고 안쪽은 열어 보지 못하므로 종단 간 신원이 유지된다. 1.28부터는 waypoint가 원격 네트워크로도 라우팅할 수 있다. 베타 공지조차 "아직 프로덕션 용도는 아니다"라고 밝히고 있으므로, 2026년 시점 프로덕션 멀티클러스터는 사이드카 모드가 여전히 안전한 선택이다.

== 디버깅 도구 상자

메시 장애의 대부분은 "설정이 내가 생각한 대로 프록시에 내려갔는가"라는 질문으로 귀결된다. 다음 순서로 좁혀 간다.

```sh
# 1) 모든 프록시가 최신 설정을 받았는가 (SYNCED / STALE / NOT SENT)
$ istioctl proxy-status
NAME                      CLUSTER  CDS     LDS     EDS     RDS     ISTIOD          VERSION
cart-7d9c5-x2k.shop       cl1      SYNCED  SYNCED  SYNCED  SYNCED  istiod-6f4-9b   1.28.1
frontend-6b8f4-qq8r.shop  cl1      SYNCED  SYNCED  STALE   SYNCED  istiod-6f4-9b   1.28.1

# 2) 설정 자체의 정적 오류 (호스트 오타, 충돌하는 정책)
$ istioctl analyze -n shop
Warning [IST0101] (VirtualService shop/cart) Referenced host not found: "carts"

# 3) 특정 프록시가 아는 라우트·클러스터·엔드포인트
$ istioctl proxy-config routes deploy/frontend -n shop --name 8080 -o json | jq '.[0].virtualHosts[].name'
$ istioctl proxy-config endpoints deploy/frontend -n shop --cluster "outbound|8080|v1|cart.shop.svc.cluster.local"

# 4) 앰비언트: ztunnel이 아는 워크로드와 서비스, 그리고 로그
$ istioctl ztunnel-config workloads --node node-a | grep shop
$ kubectl logs -n istio-system ds/ztunnel --since=5m | grep -E 'error|denied'

# 5) 이 요청에는 어떤 정책이 적용되는가
$ istioctl x describe pod cart-7d9c5-x2k -n shop
```

`STALE` 은 istiod가 보낸 설정을 프록시가 아직 ACK하지 않았거나 NACK했다는 뜻이다. 이때 istiod 로그에서 해당 프록시의 NACK 사유를 찾으면, 대개 잘못된 EnvoyFilter나 지원되지 않는 필드가 원인이다. 접근 로그는 `Telemetry` 리소스로 네임스페이스별로 켜고, 응답 플래그(`%RESPONSE_FLAGS%`)와 업스트림 호스트(`%UPSTREAM_HOST%`)가 반드시 포함되도록 형식을 지정한다.

=== Istio 버전 연대표

#table(
  columns: (auto, auto, 1fr),
  [버전], [시기], [네트워크 관점의 주요 변화],
  [1.0], [2018년 7월], [첫 프로덕션 릴리스],
  [1.5], [2020년 3월], [Mixer·Citadel·Galley를 단일 바이너리 istiod로 통합],
  [1.22], [2024년 5월], [앰비언트 베타, Delta xDS 기본 활성화, v1 API 승격],
  [1.24], [2024년 11월], [앰비언트 GA(단일 클러스터)],
  [1.27], [2025년 8월], [앰비언트 멀티클러스터 알파],
  [1.29], [2026년 2월], [앰비언트 다중 네트워크 멀티클러스터 베타],
)

== 성능과 규모

메시 성능을 논할 때 측정해야 할 지표는 세 가지다. *추가 지연(p50/p99)*, *프록시 CPU·메모리*, *제어 평면 수렴 시간*(설정 변경이 모든 프록시에 반영되기까지)이다.

#table(
  columns: (auto, 1fr),
  [요인], [영향과 튜닝],
  [mTLS 핸드셰이크], [연결 재사용(HTTP/2 커넥션 풀)으로 상쇄. 단기 연결이 많은 워크로드는 비용이 크다],
  [L7 파싱], [waypoint를 꼭 필요한 서비스에만. L4만 필요한 DB·캐시는 ztunnel만 경유],
  [엔드포인트 수], [Sidecar 리소스·discoverySelectors로 가시 범위 축소, Delta xDS],
  [텔레메트리], [접근 로그 샘플링, 메트릭 라벨 카디널리티 제한],
  [Envoy 워커 수], [`concurrency` 를 파드 CPU limit에 맞춤(기본은 2)],
)

Istio 프로젝트가 공개한 벤치마크와 다수의 독립 측정은 대체로 같은 결론을 낸다. L4만 쓰는 앰비언트(ztunnel only)는 사이드카 대비 지연과 자원 사용이 크게 낮고, waypoint를 거치는 L7 경로는 사이드카와 비슷하거나 홉 구성에 따라 다르다. 2024년 이후 발표된 학술 연구(예: 사이드카·사이드카리스 메시의 성능 비교 논문들)도 mTLS만 필요한 경우 노드 단위 L4 프록시가 유리하다는 결과를 보였다. 그러나 이 숫자들은 페이로드 크기, RPS, 연결 재사용률, CPU 모델, 커널 버전에 따라 크게 달라진다. *자신의 트래픽 패턴으로 fortio·nighthawk 등을 이용해 재측정하라* 는 것이 유일하게 일반화 가능한 조언이다.

```sh
# 메시 전후 비교: 64 동시연결, 1000 QPS, 60초
$ kubectl exec deploy/fortio -n shop -- fortio load -c 64 -qps 1000 -t 60s \
    -payload-size 1024 http://cart.shop:8080/api/cart/health
# p50 / p90 / p99 / p99.9 를 기록하고, 프록시 CPU는 kubectl top pod --containers 로
```

제어 평면 측면에서는 istiod의 *푸시 디바운스*(`PILOT_DEBOUNCE_AFTER`, `PILOT_DEBOUNCE_MAX`)와 `pilot_proxy_convergence_time` 메트릭을 관찰한다. 대규모 배포(롤링 업데이트로 엔드포인트가 폭증)는 xDS 푸시 폭풍을 일으키므로 istiod를 수평 확장하고 `discoverySelectors` 로 감시 대상 네임스페이스를 제한한다. 멀티클러스터에서는 각 istiod가 원격 클러스터 API 서버를 감시하므로 규모 계획에 원격 엔드포인트 수까지 포함해야 한다.

== 도입 전략

서비스 메시는 "설치"보다 "편입"이 어렵다. 권장 순서는 다음과 같다.

+ *목표를 하나로 정한다.* 대부분은 "서비스 간 mTLS와 신원 기반 인가"다. 라우팅·관측은 다음 단계다.
+ *관측부터.* 앰비언트 L4 모드로 네임스페이스를 편입해 서비스 의존성 그래프(Kiali)와 TCP 메트릭을 먼저 확보한다. 이 단계에서 예상치 못한 호출 경로(레거시 배치, 외부 DB 직결)가 드러난다.
+ *PERMISSIVE → STRICT.* `istio_requests_total{connection_security_policy="none"}` 혹은 ztunnel TCP 메트릭으로 평문 연결이 0이 되었음을 확인하고 STRICT로 올린다.
+ *인가 정책은 감사 모드로.* `action: AUDIT` 이나 DENY 대신 로그 기반 분석으로 정책을 먼저 검증한다.
+ *L7은 필요한 서비스만.* 카나리·재시도가 필요한 서비스에 waypoint를 붙인다.
+ *이그레스 통제.* `outboundTrafficPolicy: REGISTRY_ONLY` 와 egress gateway로 외부 호출을 화이트리스트화한다.

#practice("국내 기업의 서비스 메시 운영 공개 사례")[
  토스는 개발자 컨퍼런스 SLASH에서 Istio 운영 경험을 해마다 공개해 왔다. SLASH 21의 인프라 세션은 쿠버네티스(Calico CNI) 위의 Istio 서비스 메시를 액티브-액티브 데이터센터, API 게이트웨이와 함께 토스 인프라의 한 축으로 소개했다. SLASH 22의 토스뱅크 세션 「은행 앱에도 Service Mesh 도입이 가능한가요?」는 규제가 강한 은행 환경에서 메시를 도입하며 정리한 쟁점을 다뤘다. SLASH 23의 「Istio Zero Trust」 세션은 Istio와 mTLS로 클러스터 내부와 외부 연계 구간에 제로 트러스트를 구현한 과정을 설명했다. 세부 수치와 구성은 각 세션 영상(toss.im/slash-21, slash-22, slash-23)을 직접 확인하자. 세 발표를 이어 보면 이 장의 도입 순서, 즉 신원과 mTLS를 먼저 확보하고 인가와 외부 연계 통제를 뒤에 붙이는 흐름이 실제 금융 조직에서 어떻게 진행되는지 볼 수 있다. 국내 대형 인터넷·커머스 기업들도 기술 블로그와 컨퍼런스(if(kakao), DEVIEW, NHN FORWARD 등)에서 Istio·Envoy 도입 경험을 발표해 왔다. 공개 발표에서 반복되는 교훈은 비슷하다. ① 재시도·타임아웃 기본값을 서비스 팀에 맡기지 말고 플랫폼 팀이 표준 정책으로 제공할 것, ② 사이드카 메모리는 메시 전체 규모에 비례하므로 가시 범위를 반드시 제한할 것, ③ 메시 업그레이드를 카나리 리비전(`istio.io/rev`)으로 단계 진행할 것.

  국내 금융권에서는 전자금융감독규정과 망분리 환경 때문에 "내부망 구간 암호화"와 "서비스 단위 접근통제 증적"이 메시 도입의 주요 동기가 된다. 이때 감사인에게 제시할 자료는 STRICT mTLS 정책, SPIFFE 신원과 ServiceAccount 매핑표, AuthorizationPolicy 변경 이력(GitOps 커밋), 그리고 거부된 요청의 접근 로그다. 내부 CA 루트를 메시가 아닌 조직 PKI(HSM 보관)에 두는 구성이 일반적이다.
]

#security("메시를 보안 경계로 쓸 때의 함정")[
  - *mTLS ≠ 인가.* STRICT mTLS는 "누구인지"를 증명할 뿐이다. AuthorizationPolicy가 없으면 메시 안의 모든 신원이 서로 호출할 수 있다. 네임스페이스 기본 거부 정책부터 깔고 허용을 추가하라.
  - *우회 경로.* 메시에 편입되지 않은 파드, `hostNetwork` 파드, 노드 포트, 사이드카 제외 어노테이션(`traffic.sidecar.istio.io/excludeOutboundPorts`)은 메시 정책을 우회한다. L3/L4 NetworkPolicy(CNI)로 이중 방어하라.
  - *ServiceAccount 공유.* 신원 단위가 SA이므로 여러 앱이 `default` SA를 쓰면 구분이 불가능하다. 워크로드마다 전용 SA를 강제하라(정책 엔진으로 검증).
  - *제어 평면 보호.* istiod는 CA이자 모든 프록시의 설정 원천이다. istiod 네임스페이스 접근 권한, `cacerts` 시크릿, EnvoyFilter·WasmPlugin 생성 권한(임의 코드를 데이터 평면에 주입 가능)을 RBAC으로 엄격히 제한하라.
  - *Envoy·ztunnel 패치.* HTTP/2 Rapid Reset(CVE-2023-44487)처럼 프로토콜 계층 취약점은 메시 프록시 전체에 영향을 준다. 보안 공지(istio.io/news/security)를 구독하고 리비전 기반 업그레이드 경로를 상시 준비하라.
  - *인증서 수명.* 짧은 수명(24시간 이하)은 유출 피해를 줄이지만 CA 장애 시 메시 전체가 멈출 수 있다. istiod 가용성과 루트·중간 CA 만료일을 모니터링하라.
]

== 요약

- 서비스 메시는 재시도·mTLS·관측 같은 네트워크 기능을 애플리케이션 라이브러리에서 프록시 인프라로 옮긴 것이다. 데이터 평면은 주로 Envoy, 제어 평면은 xDS로 이를 프로그래밍한다.
- xDS는 LDS·RDS·CDS·EDS·SDS를 ADS 스트림으로 일관되게 전달하며, ACK/NACK와 Delta 방식으로 안전성과 규모를 확보한다.
- 사이드카 모드는 기능이 풍부하지만 파드 수에 비례한 자원·지연·운영 비용을 낸다.
- 앰비언트 모드(Istio 1.24 GA)는 L4 보안을 노드의 Rust ztunnel에, L7을 선택적 waypoint에 맡기며, HBONE(HTTP/2 CONNECT over mTLS, 포트 15008)으로 통신한다.
- 메시 신원은 SPIFFE ID(ServiceAccount 단위)와 단기 X.509-SVID이고, PeerAuthentication으로 mTLS를, AuthorizationPolicy로 인가를 정의한다.
- Linkerd는 Rust 마이크로 프록시로 단순함을, Cilium은 eBPF와 노드 공유 Envoy로 CNI 통합을 강점으로 한다.
- Gateway API와 GAMMA는 남북·동서 트래픽 라우팅을 하나의 표준 API로 수렴시키고 있다.
- 성능 수치는 환경 의존적이다. 반드시 자기 트래픽으로 재측정하고, mTLS는 인가 정책·NetworkPolicy와 함께 써야 보안 경계가 된다.

#exercises(
  [3계층 호출 체인(A→B→C)에서 각 홉에 `attempts: 3` 재시도를 설정했다. C가 완전히 다운됐을 때 A의 요청 1건이 C에 유발하는 최대 시도 횟수를 구하고, 이를 줄이는 설계 두 가지를 제시하라.],
  [Envoy가 RDS 업데이트를 CDS보다 먼저 받으면 어떤 장애가 발생하는가? ADS가 이를 어떻게 막는지 설명하라.],
  [사이드카 모드에서 `istio-init` 컨테이너가 필요로 하는 리눅스 권한은 무엇이며, istio-cni와 네이티브 사이드카는 각각 어떤 문제를 해결하는가?],
  [HBONE 패킷을 캡처했을 때 보이는 계층을 바깥부터 순서대로 쓰고, 원래 목적지 주소가 어디에 담기는지 지적하라.],
  [앰비언트 메시에서 `paths: ["/admin/*"]` 조건을 가진 AuthorizationPolicy를 waypoint 없이 워크로드 셀렉터로 적용하면 어떻게 동작하는가? 올바른 적용 방법은?],
  [ztunnel 프로세스 침해와 사이드카 Envoy 침해의 피해 범위를 비교하고, 각 모델에서 피해를 줄이는 통제를 하나씩 제시하라.],
  [금융권 감사에서 "내부 서비스 간 통신 암호화 및 접근통제" 증적을 메시로 제출하려 한다. 필요한 정책 리소스와 로그·메트릭 목록을 작성하라.],
  [동일한 카나리(90:10) 분할을 Istio VirtualService와 Gateway API HTTPRoute(GAMMA)로 각각 작성하고 차이를 논하라.],
)
