#import "/style/theme.typ": *

= 관측성: SNMP에서 스트리밍 텔레메트리로

#intro[
  - 모니터링과 관측성(observability)의 차이, 네트워크에서 메트릭·플로·로그·이벤트가 하는 역할
  - SNMP의 구조(MIB, OID, v1/v2c/v3, USM·VACM)와 폴링 모델의 한계
  - 모델 기반 텔레메트리: YANG, OpenConfig, gNMI Subscribe, dial-in/dial-out
  - 플로 텔레메트리: NetFlow v5/v9, IPFIX, sFlow, 샘플링과 정확도
  - BMP, syslog, 인밴드 텔레메트리 등 보완 신호
  - 수집 파이프라인 설계: gnmic, Telegraf, OpenTelemetry Collector, Kafka, 시계열 DB, ClickHouse
  - 국내 운영 현장의 관측 체계와 텔레메트리 자체의 보안
]

"측정할 수 없으면 관리할 수 없다"는 말은 네트워크에서 특히 맞다. 패킷은 눈에 보이지 않고, 장애는 대개 "느리다"는 모호한 증상으로 시작되며, 원인은 수천 개 인터페이스 중 하나의 출력 큐에서 몇 초 동안 일어난 드롭일 수 있다. 30년 동안 이 문제의 표준 해답은 SNMP였다. 5분마다 카운터를 읽어 그래프를 그리고, 장애가 나면 트랩을 받는다. 이 방식은 여전히 거의 모든 망에서 돌아가지만, 400G 링크와 수만 대 장비, 초 단위 SLA 앞에서는 해상도도 규모도 부족하다.

이 장은 네트워크 관측의 세 기둥을 차례로 다룬다. 장비 상태를 수치로 보는 *메트릭*(SNMP에서 gNMI 스트리밍으로), 트래픽이 누구에게서 누구로 흐르는지 보는 *플로*(NetFlow·IPFIX·sFlow), 그리고 상태 변화를 기록하는 *이벤트·로그*(syslog, BMP)다. 마지막으로 이것들을 하나의 파이프라인으로 엮는 설계와, 텔레메트리 자체가 공격 표면이 되는 문제를 살펴본다.

== 모니터링에서 관측성으로

*모니터링* 은 미리 정한 질문("링크 사용률이 80%를 넘었는가?")에 답하는 체계다. *관측성* 은 미리 생각하지 못한 질문("왜 지난 화요일 14시에 특정 지역 고객만 영상이 끊겼는가?")에도 수집된 데이터로 답할 수 있는 시스템의 성질이다. 소프트웨어 분야에서는 메트릭·로그·트레이스를 관측성의 세 기둥으로 부르는데, 네트워크에서는 트레이스 자리에 *플로* 와 *경로 정보* 가 들어간다고 보면 된다.

#table(
  columns: (auto, 1fr, 1fr, auto),
  [신호], [답하는 질문], [대표 기술], [데이터 양],
  [메트릭], [장비·인터페이스가 지금 어떤 상태인가], [SNMP, gNMI, Prometheus exporter], [작음–중간],
  [플로], [누가 누구와 얼마나 통신했는가], [NetFlow, IPFIX, sFlow], [큼],
  [이벤트·로그], [언제 무엇이 바뀌었는가], [syslog, SNMP trap, gNMI ON_CHANGE, BMP], [중간],
  [패킷], [정확히 무슨 일이 있었는가], [미러링(SPAN), 패킷 브로커, pcap], [매우 큼],
  [합성 측정], [사용자 경험은 어떤가], [TWAMP, ping/traceroute 프로브, HTTP 체크], [작음],
)

관측성 설계의 핵심은 *신호 간 연결* 이다. 메트릭에서 인터페이스 드롭이 급증한 시점을 찾고, 같은 시간대 같은 인터페이스의 플로로 어떤 트래픽이 몰렸는지 보고, BGP 이벤트로 경로가 바뀌었는지 확인할 수 있어야 한다. 이를 위해서는 장비명·인터페이스명·사이트 같은 *라벨 체계가 모든 신호에서 일치* 해야 한다. 실무에서 가장 흔한 실패는 도구가 아니라 이 이름 체계의 불일치다.

== SNMP

=== 구조: 관리자, 에이전트, MIB

SNMP(Simple Network Management Protocol)는 1988년 RFC 1067로 시작된 프로토콜이다. *관리자(manager)* 는 UDP 161로 *에이전트(agent)* 에 질의하고, 에이전트는 UDP 162로 관리자에게 *트랩(trap)* 이나 *인폼(inform)* 을 보낸다. 관리 대상 데이터는 *MIB(Management Information Base)* 라는 트리 구조로 정의되며, 각 노드는 *OID(Object Identifier)* 로 식별된다. 예를 들어 `1.3.6.1.2.1.2.2.1.10` 은 `iso.org.dod.internet.mgmt.mib-2.interfaces.ifTable.ifEntry.ifInOctets` 다. MIB는 SMI(Structure of Management Information)라는 ASN.1 부분집합으로 작성된다.

#table(
  columns: (auto, 1fr),
  [PDU], [용도],
  [GetRequest], [특정 OID 값 조회],
  [GetNextRequest], [사전 순 다음 OID 조회(walk의 기본)],
  [GetBulkRequest], [v2c 이상. 여러 다음 OID를 한 번에 조회(max-repetitions)],
  [SetRequest], [값 설정(실무에서는 대개 비활성화)],
  [Trap / SNMPv2-Trap], [에이전트가 비동기로 이벤트 통지(응답 없음)],
  [InformRequest], [응답을 요구하는 통지(재전송으로 신뢰성 확보)],
  [Report], [v3 엔진 탐색·오류 보고],
)

=== 실무에서 자주 보는 MIB

- *IF-MIB(RFC 2863)* — `ifDescr`, `ifName`, `ifAlias`, `ifOperStatus`, `ifHCInOctets`/`ifHCOutOctets`(64비트), `ifInErrors`, `ifOutDiscards`. 트래픽 그래프의 원천이다.
- *ENTITY-MIB, ENTITY-SENSOR-MIB* — 섀시·라인카드·광모듈 인벤토리와 온도·전압·광 파워.
- *IP-MIB, IP-FORWARD-MIB* — IP 통계, 라우팅 테이블.
- *BGP4-MIB, OSPF-MIB* — 피어 상태, 수신 프리픽스 수.
- *HOST-RESOURCES-MIB* — CPU, 메모리, 저장소.
- *벤더 MIB* — 큐 드롭, 하드웨어 자원(TCAM 사용률), 전원 공급 장치 상태 등. 표준 MIB에 없는 정보는 대부분 여기에 있다.

32비트 카운터 `ifInOctets` 는 10Gbps에서 약 3.4초면 한 바퀴 돈다(2³² 바이트 ÷ 1.25 GB/s). 5분 폴링으로는 몇 번 넘쳤는지 알 수 없으므로 고속 인터페이스에서는 반드시 64비트 `ifHC*` 카운터를 써야 한다. 이는 SNMPv1에서는 불가능하고 v2c 이상이 필요하다.

```bash
# v2c: 인터페이스 이름과 64비트 수신 바이트 카운터
snmpwalk -v2c -c 'r3ad0nly!' 10.0.0.1 IF-MIB::ifName
snmpbulkwalk -v2c -c 'r3ad0nly!' -Cr50 10.0.0.1 IF-MIB::ifHCInOctets

# v3 authPriv: SHA-256 인증 + AES-128 암호화
snmpwalk -v3 -l authPriv -u nms-ro \
  -a SHA-256 -A 'Auth#Pass2025' -x AES -X 'Priv#Pass2025' \
  10.0.0.1 IF-MIB::ifOperStatus

# 특정 인터페이스의 출력 드롭
snmpget -v3 -l authPriv -u nms-ro -a SHA-256 -A ... -x AES -X ... \
  10.0.0.1 IF-MIB::ifOutDiscards.537
```

=== 버전과 보안

#table(
  columns: (auto, 1fr, 1fr),
  [버전], [인증·보안], [비고],
  [v1], [커뮤니티 문자열(평문)], [32비트 카운터만, 사실상 퇴역 대상],
  [v2c], [커뮤니티 문자열(평문)], [GetBulk, 64비트 카운터, Inform. 가장 널리 쓰이지만 보안 없음],
  [v3], [USM: 사용자별 인증(HMAC-SHA-2)·암호화(AES), VACM: 뷰 기반 접근 제어], [noAuthNoPriv / authNoPriv / authPriv 세 수준],
)

SNMPv3의 USM(RFC 3414)은 사용자별 비밀번호에서 *엔진 ID로 지역화된 키* 를 만들어, 한 장비의 키가 노출돼도 다른 장비에 바로 쓸 수 없게 한다. VACM(RFC 3415)은 사용자·그룹이 볼 수 있는 OID 범위(뷰)를 제한한다. 운영 원칙은 단순하다. *authPriv만 허용, SET 비활성, 읽기 전용 뷰 최소화, ACL로 관리자 IP 제한* 이다.

=== 폴링 모델의 한계

SNMP는 30년을 버텼지만 오늘날의 망에서 근본적인 한계가 드러난다.

- *해상도* — 장비 CPU 부담 때문에 대규모 망에서는 1–5분 폴링이 일반적이다. 5분 평균 30%인 링크도 실제로는 수십 밀리초 단위 마이크로버스트로 100%를 찍으며 패킷을 버리고 있을 수 있다.
- *비효율* — 관리자가 매번 OID를 요청하고 에이전트가 테이블을 순회한다. 수만 개 인터페이스를 가진 장비에서 walk는 수십 초가 걸리고, 장비의 관리 CPU가 SNMP 처리에 묶인다. 게다가 많은 장비에서 SNMP 에이전트는 낮은 우선순위로 돌아 응답 시점이 들쭉날쭉하고, 이 지터가 그대로 속도 계산 오차가 된다.
- *데이터 모델* — MIB는 읽기 위주로 설계되었고, 벤더 MIB는 품질과 일관성이 제각각이다. 설정(쓰기)과 상태(읽기)가 다른 모델이라 자동화와 연결하기 어렵다.
- *전송* — UDP 요청-응답이라 손실 시 재시도에 의존하며, 트랩은 신뢰성이 없다.

#fig("/figures/p03/ch28-poll-vs-stream.svg", [같은 링크를 5분 SNMP 평균과 10초 스트리밍 샘플로 본 모습. 평균만 보면 여유가 있어 보이지만 실제로는 주기적 버스트로 용량 한계에 닿는다], width: 96%)

== 모델 기반 텔레메트리

=== YANG과 OpenConfig

스트리밍 텔레메트리의 기반은 *YANG(RFC 7950)* 데이터 모델이다. YANG은 설정과 운영 상태를 하나의 트리로 기술하며, NETCONF·RESTCONF·gNMI가 같은 모델을 사용한다. 그중 *OpenConfig* 는 Google, Microsoft, AT&T 등 운영자들이 주도해 만든 벤더 중립 YANG 모델 모음이다. 인터페이스, BGP, 네트워크 인스턴스(VRF), 라우팅 정책, 광 전송, 플랫폼 하드웨어를 같은 경로로 표현하므로, 수집기 하나로 여러 벤더 장비를 같은 방식으로 다룰 수 있다.

OpenConfig 모델은 `config` 컨테이너(의도한 설정)와 `state` 컨테이너(실제 운영 상태, 설정값 + 카운터)를 짝지어 두는 패턴을 쓴다. 예를 들어 인터페이스 카운터 경로는 다음과 같다.

```
openconfig-interfaces 모듈 트리(발췌, pyang -f tree)
+--rw interfaces
   +--rw interface* [name]
      +--rw name            -> ../config/name
      +--rw config
      |  +--rw name?          string
      |  +--rw description?   string
      |  +--rw mtu?           uint16
      |  +--rw enabled?       boolean
      +--ro state
      |  +--ro oper-status    enumeration
      |  +--ro counters
      |     +--ro in-octets?        oc-yang:counter64
      |     +--ro out-octets?       oc-yang:counter64
      |     +--ro in-errors?        oc-yang:counter64
      |     +--ro out-discards?     oc-yang:counter64
      +--rw subinterfaces ...
```

gNMI 경로 표기로는 `/interfaces/interface[name=Ethernet1]/state/counters/out-discards` 처럼 쓴다. 벤더 고유 정보(큐별 드롭, ASIC 자원 등)는 벤더 *네이티브 YANG* 모델로 보완한다. 실무에서는 "공통 지표는 OpenConfig, 나머지는 네이티브"라는 혼합이 일반적이다.

=== gNMI

*gNMI(gRPC Network Management Interface)* 는 OpenConfig 커뮤니티가 정의한 gRPC 기반 관리 프로토콜이다. HTTP/2 위의 gRPC를 쓰므로 TLS, 다중화, 흐름 제어, 양방향 스트림을 기본으로 갖는다. 네 가지 RPC가 있다.

#table(
  columns: (auto, 1fr),
  [RPC], [역할],
  [Capabilities], [장비가 지원하는 모델·버전·인코딩 조회],
  [Get], [특정 경로의 현재 값 스냅숏],
  [Set], [설정 변경(update/replace/delete를 하나의 트랜잭션으로)],
  [Subscribe], [텔레메트리 구독. 스트림·폴·원스 모드],
)

Subscribe의 STREAM 모드에서 구독 방식은 세 가지다.

- *SAMPLE* — 지정 주기(예: 10초)마다 값을 보낸다. 카운터처럼 계속 변하는 값에 쓴다. `suppress_redundant` 로 변하지 않은 값은 생략할 수 있다.
- *ON_CHANGE* — 값이 바뀔 때만 보낸다. 인터페이스 상태, BGP 세션 상태, LLDP 이웃처럼 드물게 바뀌지만 즉시 알아야 하는 값에 쓴다. SNMP 트랩을 대체한다.
- *TARGET_DEFINED* — 장비가 경로별로 적절한 방식을 고른다.

=== dial-in과 dial-out

수집기가 장비에 연결해 구독하는 방식이 *dial-in*(gNMI 표준 방식), 장비가 설정된 수집기로 연결해 데이터를 밀어내는 방식이 *dial-out* 이다. dial-in은 수집기 쪽에서 구독을 중앙 관리할 수 있고, dial-out은 장비가 방화벽·NAT 뒤에 있을 때 유리하다. 벤더에 따라 dial-out은 gNMI 대신 자체 gRPC 서비스(MDT)나 gNMI 다이얼아웃 확장을 쓴다. 인코딩은 JSON, JSON_IETF, PROTO(Protobuf), 벤더별 GPB 압축 형식 등이 있으며, 대규모 수집에서는 Protobuf가 CPU와 대역 효율이 좋다.

장비 쪽 설정은 대략 다음과 같은 형태다(벤더마다 문법이 다르므로 개념만 참고한다).

```
! Arista EOS 예시: gNMI 서버 활성화
management api gnmi
   transport grpc default
      ssl profile TELEMETRY
      vrf MGMT
   provider eos-native

! Cisco IOS XR 예시: dial-out 텔레메트리
telemetry model-driven
 destination-group COLLECTORS
  address-family ipv4 10.9.0.20 port 57500
   encoding self-describing-gpb
   protocol grpc tls-hostname collector.noc.example
 sensor-group IFCOUNTERS
  sensor-path openconfig-interfaces:interfaces/interface/state/counters
 subscription S1
  sensor-group-id IFCOUNTERS sample-interval 10000
  destination-id COLLECTORS
```

=== gnmic로 구독하기

*gnmic* 은 OpenConfig 프로젝트에 편입된 gNMI CLI·수집기다. 단발 명령으로 장비를 확인하고, 설정 파일로 상시 수집기를 돌려 Prometheus·Kafka·InfluxDB·NATS 등으로 내보낼 수 있다.

```bash
# 지원 모델 확인
gnmic -a 10.0.0.1:6030 -u telemetry -p '***' --tls-ca ca.pem capabilities

# 현재 값 조회
gnmic -a 10.0.0.1:6030 -u telemetry -p '***' --tls-ca ca.pem \
  get --path "/interfaces/interface[name=Ethernet1]/state/oper-status"

# 10초 샘플 구독
gnmic -a 10.0.0.1:6030 -u telemetry -p '***' --tls-ca ca.pem \
  subscribe --path "/interfaces/interface/state/counters" \
  --stream-mode sample --sample-interval 10s --encoding proto
```

```yaml
# gnmic.yaml — 상시 수집기
username: telemetry
password: ${GNMIC_PASSWORD}
tls-ca: /etc/gnmic/ca.pem
encoding: proto

targets:
  spine1.dc1:6030: {}
  spine2.dc1:6030: {}
  leaf[01-48].dc1:6030: {}       # 패턴 확장은 로더/스크립트로 처리

subscriptions:
  if-counters:
    paths: [ "/interfaces/interface/state/counters" ]
    stream-mode: sample
    sample-interval: 10s
  if-state:
    paths: [ "/interfaces/interface/state/oper-status" ]
    stream-mode: on-change
  bgp:
    paths: [ "/network-instances/network-instance/protocols/protocol/bgp/neighbors/neighbor/state" ]
    stream-mode: on-change

outputs:
  prom:
    type: prometheus
    listen: :9804
    event-processors: [ trim-prefix, add-site ]
  kafka:
    type: kafka
    address: kafka1:9092,kafka2:9092
    topic: net-telemetry
    format: event

processors:
  trim-prefix:
    event-strings:
      value-names: [ "^/interfaces/interface/state/counters/.*" ]
      transforms:
        - trim-prefix: { apply-on: name, prefix: "/interfaces/interface/state/counters/" }
  add-site:
    event-add-tag:
      add: { site: dc1 }
```

gnmic은 클러스터 모드(여러 인스턴스가 Consul이나 쿠버네티스 리스로 대상 장비를 나눠 맡음)를 지원해 수천 대 규모로 확장할 수 있다. 같은 역할을 Telegraf의 `gnmi` 입력 플러그인이나 OpenTelemetry Collector로도 할 수 있다.

=== 꼭 수집해야 할 경로

처음 스트리밍 텔레메트리를 도입하는 팀이 흔히 겪는 문제는 "무엇을 구독할지"다. 다음은 대부분의 라우터·스위치에 공통으로 적용할 수 있는 최소 집합이다(OpenConfig 경로 기준, 일부는 벤더 네이티브로 대체).

#table(
  columns: (1fr, auto, auto),
  [경로], [모드], [주기],
  [`/interfaces/interface/state/counters`], [SAMPLE], [10–30초],
  [`/interfaces/interface/state/oper-status`], [ON_CHANGE], [—],
  [`/interfaces/interface/ethernet/state/counters`(FCS·크기별 오류)], [SAMPLE], [30초],
  [`/components/component/transceiver/.../state`(광 송수신 파워, 바이어스)], [SAMPLE], [60초],
  [`/components/component/state/temperature`], [SAMPLE], [60초],
  [`/components/component/cpu/utilization/state`, `.../memory`], [SAMPLE], [30–60초],
  [`/network-instances/.../bgp/neighbors/neighbor/state`(세션 상태·프리픽스 수)], [ON_CHANGE], [—],
  [`/network-instances/.../isis` 또는 `.../ospfv2` 인접 상태], [ON_CHANGE], [—],
  [`/qos/interfaces/interface/output/queues/queue/state`(큐별 전송·드롭)], [SAMPLE], [10초],
  [`/lldp/interfaces/interface/neighbors`], [ON_CHANGE], [—],
)

LLDP 이웃 정보를 ON_CHANGE로 받으면 실제 케이블링을 SoT의 의도 토폴로지와 실시간으로 비교할 수 있다. 오배선(잘못 꽂힌 케이블)을 링크가 올라오는 순간 잡아내는, 자동화와 관측이 만나는 대표적 사례다. 큐별 드롭은 표준 모델 지원이 장비마다 달라 벤더 네이티브 경로를 쓰는 경우가 많지만, 혼잡 분석에서 가장 가치 있는 신호이므로 반드시 확보한다.

=== 스트리밍 텔레메트리 운영 팁

- *주기는 신호마다 다르게* — 인터페이스 카운터 10–30초, 광 파워·온도 60초, 상태 값은 ON_CHANGE. 모든 것을 1초로 받으면 수집·저장 비용이 폭증한다.
- *카운터는 원시값으로 저장하고 속도는 쿼리에서 계산* — Prometheus의 `rate()` 처럼 리셋을 처리하는 함수를 쓴다. 장비에서 계산된 속도만 받으면 재처리가 불가능하다.
- *장비 부담 확인* — 텔레메트리도 장비의 관리 CPU를 쓴다. 벤더별 권장 최대 경로 수·최소 주기를 확인하고, 경로를 와일드카드로 너무 넓게 구독하지 않는다.
- *타임스탬프는 장비 시각* — gNMI 알림에는 장비가 붙인 나노초 타임스탬프가 들어간다. 장비 NTP/PTP가 틀리면 신호 간 상관 분석이 무너진다.
- *SNMP와 병행* — 모든 장비가 gNMI를 지원하지는 않는다(특히 구형 장비, 일부 방화벽, UPS·환경 장치). 같은 이름 체계로 SNMP 수집 결과를 합친다.

== 플로 텔레메트리

=== NetFlow, IPFIX, sFlow

메트릭은 "얼마나"를 알려 주지만 "누가"는 알려 주지 않는다. 링크가 꽉 찼을 때 어떤 고객, 어떤 애플리케이션, 어떤 목적지 AS 때문인지 알려면 플로 데이터가 필요하다. *플로* 는 보통 5-tuple(소스·목적지 IP, 소스·목적지 포트, 프로토콜)과 인그레스 인터페이스, ToS 등으로 정의되는 패킷 묶음이다.

#table(
  columns: (auto, 1fr, 1fr),
  [기술], [방식], [특징],
  [NetFlow v5], [고정 레코드 형식, 장비 내 플로 캐시], [IPv4만, 필드 고정. 여전히 구형 장비에서 쓰임],
  [NetFlow v9 (RFC 3954)], [템플릿 기반 가변 형식], [IPv6, MPLS, 임의 필드. Flexible NetFlow의 기반],
  [IPFIX (RFC 7011)], [v9을 IETF 표준화. 정보 요소(IE) 레지스트리], [가변 길이 필드, 엔터프라이즈 IE, SCTP/TCP/UDP 전송. 포트 4739],
  [sFlow v5], [패킷 샘플링 + 카운터 샘플링, 캐시 없음], [패킷 헤더 앞부분(예: 128바이트)을 그대로 전송. 스위치 ASIC에서 구현 쉬움. 포트 6343],
)

NetFlow/IPFIX는 장비가 *플로 캐시* 에 플로를 집계하다가 타임아웃(활성 플로 기본 30–60초, 비활성 15초 등)이나 TCP FIN에서 레코드를 내보낸다. 대량 트래픽에서는 모든 패킷을 캐시에 넣을 수 없어 *샘플링*(예: 1:1000)을 함께 쓴다. sFlow는 처음부터 샘플링된 패킷 헤더를 그대로 보내고 집계는 수집기가 한다. 그래서 L2 정보, 터널 내부 헤더, 임의 프로토콜을 볼 수 있지만, 정확한 플로 시작·종료 시각은 없다.

=== 템플릿과 정보 요소

IPFIX 메시지는 *템플릿 세트* 와 *데이터 세트* 로 이루어진다. 익스포터가 먼저 "템플릿 256번은 sourceIPv4Address(IE 8), destinationIPv4Address(IE 12), octetDeltaCount(IE 1), packetDeltaCount(IE 2), ingressInterface(IE 10), bgpSourceAsNumber(IE 16) 순서다"라고 알려 주면, 이후 데이터 레코드는 필드 이름 없이 값만 담아 보낸다. UDP 전송에서는 수집기가 재시작하면 템플릿을 다시 받을 때까지 데이터를 해석할 수 없으므로, 익스포터는 템플릿을 주기적으로 재전송한다. 수집기 쪽에서 "템플릿 없음" 경고가 계속 보이면 이 주기와 방화벽 경로를 먼저 의심한다.

=== 샘플링과 정확도

1:N 샘플링에서 관측된 바이트에 N을 곱하면 전체 추정치가 된다. 오차는 대략 관측 샘플 수의 제곱근에 반비례한다. 즉, 큰 플로(코끼리 플로)와 상위 N 분석은 샘플링으로도 충분히 정확하지만, 작은 플로나 단발 패킷(예: 스캔, 짧은 DNS 질의)은 놓치기 쉽다. 용량 계획·트래픽 엔지니어링·DDoS 탐지에는 1:1000–1:10000 샘플링이 일반적이고, 보안 포렌식이 목적이면 경계 구간에 비샘플링 IPFIX 또는 패킷 브로커를 따로 둔다.

=== 수집과 분석: nfdump, pmacct

```bash
# nfcapd: UDP 2055에서 NetFlow/IPFIX 수신, 5분 단위 파일 회전
nfcapd -D -w /var/flows/edge1 -p 2055 -S 1 -t 300 -z=lz4

# 지난 1시간 동안 목적지 포트별 상위 10(바이트 기준)
nfdump -R /var/flows/edge1 -t '2026/11/28.13:00-2026/11/28.14:00' \
  -s dstport/bytes -n 10

# 특정 서버로 향하는 UDP 플로(증폭 공격 확인)
nfdump -R /var/flows/edge1 -o long 'proto udp and dst ip 203.0.113.10 and src port 123'

# 출발지 AS별 집계(라우터가 BGP AS를 IE로 채워 보낼 때)
nfdump -R /var/flows/edge1 -s srcas/bytes -n 20
```

pmacct는 NetFlow/IPFIX/sFlow 수집(`nfacctd`, `sfacctd`), 패킷 캡처(`pmacctd`), 그리고 BGP·BMP 피어링을 통한 경로 정보 결합을 지원하는 도구다. 라우터가 보내는 플로에 수집기가 직접 받은 BGP 테이블을 합쳐 *목적지 AS 경로, 커뮤니티, 넥스트홉* 을 붙일 수 있어 피어링·트랜짓 분석에 널리 쓰인다.

```
! /etc/pmacct/nfacctd.conf (발췌)
nfacctd_port: 2055
nfacctd_time_new: true
plugins: kafka[flows]
aggregate[flows]: peer_src_ip, in_iface, src_host, dst_host, src_port, dst_port, proto, src_as, dst_as, as_path, std_comm
kafka_topic[flows]: net-flows
kafka_broker_host[flows]: kafka1
kafka_output[flows]: json
kafka_refresh_time[flows]: 60
! 라우터와 iBGP 피어링으로 경로 속성 결합
bgp_daemon: true
bgp_daemon_ip: 10.9.0.30
bgp_daemon_max_peers: 100
bgp_agent_map: /etc/pmacct/agent_to_peer.map
nfacctd_as: bgp
sampling_map: /etc/pmacct/sampling.map
```

대규모 저장·분석에는 컬럼형 DB인 ClickHouse가 사실상 표준이 되었다. 오픈소스 Akvorado처럼 수집·보강(인터페이스 이름, GeoIP, AS 이름)·ClickHouse 저장·웹 UI를 묶은 프로젝트도 있다. 플로 저장 기간은 상세 데이터 수일–수주, 집계 데이터 수개월–수년으로 계층화하는 것이 일반적이다.

=== 장비 측 플로 설정

```
! Cisco IOS XE Flexible NetFlow (IPFIX 익스포트) 예시
flow record FR-V4
 match ipv4 source address
 match ipv4 destination address
 match transport source-port
 match transport destination-port
 match ipv4 protocol
 match interface input
 collect counter bytes long
 collect counter packets long
 collect timestamp absolute first
 collect timestamp absolute last
 collect routing source as
 collect routing destination as
flow exporter FE-COLLECTOR
 destination 10.9.0.30
 source Loopback0
 transport udp 2055
 export-protocol ipfix
 template data timeout 60
sampler SAMPLE-1K
 mode random 1 out-of 1000
flow monitor FM-V4
 record FR-V4
 exporter FE-COLLECTOR
 cache timeout active 60
interface HundredGigE0/0/0
 ip flow monitor FM-V4 sampler SAMPLE-1K input
```


sFlow는 스위치에서 훨씬 단순하게 설정된다. 다음은 데이터센터 스위치에서 흔한 형태다.

```
! Arista EOS sFlow 예시
sflow sample 16384
sflow polling-interval 30
sflow destination 10.9.0.31 6343
sflow source-interface Loopback0
sflow run
```

샘플링 비율은 링크 속도에 맞춰 정한다. sFlow.org는 링크 속도가 높을수록 비율을 낮추는(1:N의 N을 키우는) 지침을 제시하며, 100G 이상에서는 1:16384 이상이 흔하다. 카운터 샘플(`polling-interval`)을 함께 보내므로 sFlow만으로 인터페이스 사용률과 플로를 같이 얻을 수 있다는 점이 장점이다.

== 보완 신호: 로그, BMP, 인밴드 텔레메트리

=== syslog와 이벤트

syslog(RFC 5424)는 여전히 장비 이벤트의 주 통로다. 인터페이스 플랩, BGP 세션 변화, 하드웨어 오류, 로그인 기록이 여기로 온다. 운영 원칙은 *UDP 514 대신 TCP 또는 TLS(RFC 5425) 전송*, *심각도별 필터링*, *장비 시각 동기화*, 그리고 메시지를 정규식으로 구조화해 인터페이스·피어 같은 라벨을 추출하는 것이다. gNMI ON_CHANGE가 도입되면서 상태 이벤트는 구조화된 텔레메트리로 옮겨 가는 추세지만, 보안 감사 로그는 계속 syslog 계열로 남는다.

=== BMP

*BMP(BGP Monitoring Protocol, RFC 7854)* 는 라우터가 BGP 피어에게서 받은 경로(정책 적용 전·후, Adj-RIB-In)와 피어 상태 변화를 수집기로 그대로 스트리밍하는 프로토콜이다. 수집기가 별도 BGP 세션을 맺는 것보다 정확하게 "라우터가 실제로 본 경로"를 알 수 있다. RFC 8671은 Adj-RIB-Out, RFC 9069는 Loc-RIB 모니터링을 추가했다. 경로 누출·하이재킹 탐지(RPKI 검증과 연계), 피어별 경로 변화 추적, 장애 시 수렴 과정 재현에 쓰인다. pmacct, OpenBMP, GoBGP 기반 도구들이 BMP를 수집한다.

=== 인밴드 네트워크 텔레메트리와 능동 측정

21장에서 본 *INT(In-band Network Telemetry)* 는 패킷 자체에 홉별 큐 깊이·지연을 기록해 경로상 혼잡 지점을 패킷 단위로 찾는다. IETF는 이를 *IOAM(In-situ OAM, RFC 9197)* 으로 표준화했다. 데이터센터 스위치 ASIC의 큐 길이·드롭 이벤트를 패킷 정보와 함께 내보내는 기능(벤더별 명칭은 다양함)도 같은 계열이다. 한편 *TWAMP(RFC 5357)* 와 *STAMP(RFC 8762)* 는 두 지점 사이 지연·지터·손실을 능동적으로 측정하는 표준으로, 사업자 SLA 측정과 SR 정책의 지연 기반 경로 선택(18장)에 쓰인다.

=== 패킷 수준 가시성: 미러링과 패킷 브로커

플로와 메트릭으로 답할 수 없는 질문, 예를 들어 "TCP 재전송이 왜 생기는가", "이 애플리케이션의 TLS 핸드셰이크가 어디서 실패하는가"에는 패킷 자체가 필요하다. 패킷 수집 방식은 세 가지다.

- *SPAN/포트 미러링* — 스위치가 지정 포트·VLAN의 패킷을 복사해 분석 포트로 보낸다. 간단하지만 미러 포트가 원본 합계보다 작으면 드롭되고, 스위치 혼잡 시 미러 트래픽이 먼저 버려진다.
- *원격 미러링(RSPAN, ERSPAN)* — 미러 패킷을 GRE 등으로 캡슐화해 원격 분석기로 보낸다. 데이터센터에서는 ERSPAN이 일반적이며, 캡슐화로 MTU가 늘어나는 점에 주의한다.
- *광 TAP과 패킷 브로커* — 광 분배기(TAP)로 링크 신호를 수동 복제하고, 패킷 브로커(NPB)가 필터링·중복 제거·슬라이싱(헤더만 남김)·타임스탬프 부여 후 IDS·APM·녹화 장치로 분배한다. 가장 정확하지만 비용이 크므로 인터넷 경계, 데이터센터 상호연결, 핵심 서비스 구간에 한정해 배치한다.

패킷 데이터는 양이 막대하므로 상시 전량 저장보다는 *트리거 기반 캡처* 가 현실적이다. 텔레메트리 알림(드롭률 급증, 특정 플로 이상)이 발생하면 해당 구간의 패킷 브로커 필터를 자동으로 열어 수 분간 녹화하는 방식이다. 패킷에는 이용자 통신 내용이 포함되므로 접근 권한, 보존 기한, 열람 기록을 엄격히 관리해야 하며, 이는 법적 요구 사항과도 직결된다.

RFC 9232(Network Telemetry Framework)는 이 모든 것을 관리 평면·제어 평면·전달 평면 텔레메트리로 분류하는 참조 틀을 제공한다.

== 수집 파이프라인 설계

=== 아키텍처

#fig("/figures/p03/ch28-pipeline.svg", [네트워크 관측성 파이프라인. 이질적인 소스를 수집기에서 정규화해 메시지 버스로 모은 뒤, 용도별 저장소와 분석·알림 계층이 소비한다], width: 100%)

대규모 망의 파이프라인은 대개 네 계층이다.

+ *수집* — 프로토콜별 수집기(gnmic, snmp_exporter, nfacctd 등). 장비 가까이(지역 PoP별) 배치해 장거리 UDP 손실을 줄인다.
+ *정규화·보강* — 장비명·인터페이스명 표준화, 인벤토리(NetBox 같은 SoT)에서 사이트·역할·고객 정보 결합, 단위 통일.
+ *버스* — Kafka 같은 메시지 버스로 생산자와 소비자를 분리한다. 저장소 장애나 새 분석기 추가가 수집에 영향을 주지 않고, 재처리도 가능하다.
+ *저장·소비* — 메트릭은 Prometheus·VictoriaMetrics·Mimir 같은 시계열 DB, 플로는 ClickHouse, 로그는 OpenSearch·Loki 등. 그 위에 Grafana 대시보드, 알림, 이상 탐지, 용량 계획 리포트가 올라간다.

=== OpenTelemetry와 네트워크

*OpenTelemetry(OTel)* 는 CNCF의 관측성 표준으로, 원래 애플리케이션의 트레이스·메트릭·로그를 위해 만들어졌지만 2024년 이후 네트워크 영역으로 빠르게 확장되고 있다. OTel Collector contrib 배포판에는 SNMP 수신기(`snmpreceiver`), syslog 수신기, NetFlow/IPFIX/sFlow 수신기(`netflowreceiver`) 등이 포함되어 있고, 네트워크 신호를 OTLP라는 공통 형식으로 변환해 애플리케이션 신호와 같은 백엔드로 보낼 수 있다. 장점은 *서비스 관점과 네트워크 관점의 결합* 이다. 애플리케이션 트레이스의 지연 급증과 같은 시각 같은 경로의 인터페이스 드롭을 한 화면에서 연결할 수 있다.

```yaml
# otel-collector.yaml (발췌, contrib 배포판)
receivers:
  snmp:
    collection_interval: 60s
    endpoint: udp://10.0.0.1:161
    version: v3
    security_level: auth_priv
    user: nms-ro
    auth_type: SHA
    auth_password: ${env:SNMP_AUTH}
    privacy_type: AES
    privacy_password: ${env:SNMP_PRIV}
    metrics:
      if.out.discards:
        unit: "{packets}"
        sum: { monotonic: true, aggregation: cumulative, value_type: int }
        column_oids:
          - oid: "1.3.6.1.2.1.2.2.1.19"
            attributes: [ { name: ifname } ]
    attributes:
      ifname:
        oid: "1.3.6.1.2.1.31.1.1.1.1"
  netflow:
    scheme: netflow          # netflow(v5/v9/IPFIX) 또는 sflow
    port: 2055
    sockets: 2
    workers: 4
  syslog:
    tcp: { listen_address: "0.0.0.0:6514" }
    protocol: rfc5424

processors:
  batch: {}
  resource:
    attributes:
      - { key: site, value: dc1, action: upsert }

exporters:
  otlphttp:
    endpoint: https://otel-gw.noc.example:4318
  kafka:
    brokers: [ kafka1:9092 ]
    topic: otel-network   # 최근 버전은 logs: { topic: ... } 신호별 블록 권장

service:
  pipelines:
    metrics: { receivers: [snmp], processors: [resource, batch], exporters: [otlphttp] }
    logs:    { receivers: [netflow, syslog], processors: [resource, batch], exporters: [kafka] }
```

OTel 의미 규약(semantic conventions)에서 네트워크 장비 관련 속성 표준화는 아직 진행 중이므로, 사내 라벨 규칙(예: `device`, `interface`, `site`, `role`)을 먼저 정하고 수집기 설정에서 강제하는 것이 현실적이다.

=== 저장 비용과 카디널리티

시계열 DB의 비용은 *카디널리티*(고유 시계열 수)가 결정한다. 장비 1만 대 × 인터페이스 평균 50개 × 지표 20개면 1천만 시계열이다. 여기에 큐 번호나 VLAN, 고객 ID 같은 라벨을 무심코 붙이면 수십 배로 늘어난다. 원칙은 다음과 같다.

- 플로처럼 고유값이 무한한 차원(IP 주소, 포트)은 시계열 라벨이 아니라 플로 저장소(ClickHouse)에 둔다.
- 다운샘플링 계층을 둔다(원본 10초 14일, 5분 집계 1년 등).
- 운영 중단된 인터페이스(admin down)는 수집에서 제외하거나 별도 저빈도 구독으로 돌린다.

=== 쿼리와 대시보드

수집된 원시 카운터는 쿼리 단계에서 의미 있는 지표로 바뀐다. gnmic의 Prometheus 출력이나 snmp_exporter를 쓴다고 가정하면, 자주 쓰는 PromQL은 다음과 같다(메트릭 이름은 수집기 설정에 따라 다르다).

```
# 인터페이스 출력 비트레이트(bps), 5분 창
rate(interfaces_interface_state_counters_out_octets[5m]) * 8

# 링크 사용률(%) — 인벤토리에서 가져온 속도 메트릭과 결합
100 * rate(interfaces_interface_state_counters_out_octets[5m]) * 8
  / on(device, interface) group_left interface_speed_bps

# 출력 드롭률: 드롭 패킷 / 전체 송신 패킷
rate(interfaces_interface_state_counters_out_discards[5m])
  / rate(interfaces_interface_state_counters_out_pkts[5m])

# 사이트별 상위 10개 혼잡 링크(주간 95퍼센타일)
topk(10, quantile_over_time(0.95,
  (rate(interfaces_interface_state_counters_out_octets[5m]) * 8)[7d:5m]))
```

대시보드는 계층으로 만든다. 최상위는 서비스·사이트별 요약(가용성, SLA 위반, 상위 혼잡 링크), 다음은 장비별 상세(인터페이스 표, CPU·메모리, 광 파워), 마지막은 문제 분석용 탐색 화면(인터페이스 하나를 고르면 카운터·플로 상위 대화·BGP 이벤트·syslog를 같은 시간축에 표시)이다. Grafana의 변수와 데이터 링크를 쓰면 메트릭 패널에서 클릭 한 번으로 같은 장비·인터페이스·시간 범위의 플로 화면(ClickHouse)으로 넘어가게 만들 수 있다. 앞에서 강조한 *라벨 일치* 가 바로 이 연결을 가능하게 한다.

#note("카운터 리셋과 장비 재부팅")[
  카운터는 장비 재부팅, 라인카드 교체, 일부 장비의 `clear counters` 명령으로 0이 된다. `rate()` 는 감소를 리셋으로 간주해 보정하지만, 장비에서 직접 계산한 속도를 받거나 단순 차분을 쓰면 음수나 거대한 스파이크가 생긴다. 용량 보고서에 비정상적인 최대값이 보이면 리셋부터 의심한다. gNMI는 `last-clear` 같은 상태 리프로 리셋 시각을 제공하는 경우가 있다.
]

=== 무엇을 알림할 것인가

관측 데이터가 늘수록 알림 피로(alert fatigue)가 커진다. 좋은 알림은 *사용자 영향* 과 연결된다.

#table(
  columns: (auto, 1fr, auto),
  [분류], [예시 조건], [신호],
  [가용성], [BGP 피어 다운, LAG 멤버 감소로 용량 50% 미만], [ON_CHANGE, syslog],
  [품질], [출력 드롭률 0.01% 초과 5분 지속, TWAMP 지연 SLA 초과], [스트리밍 카운터, 능동 측정],
  [용량], [95퍼센타일 사용률 70% 초과(주간 추세)], [메트릭 집계],
  [하드웨어 예후], [광 수신 파워 임계 접근, FEC 정정 오류 증가 추세], [스트리밍(60초)],
  [보안], [특정 목적지로 UDP 증폭 플로 급증, 비인가 SNMP·gNMI 접근 시도], [플로, 로그],
)

FEC 정정 오류(corrected codewords) 증가는 링크 다운 전의 대표적 선행 지표다. 400G·800G PAM4 링크에서는 FEC가 정상 동작의 일부라 오류가 0이 아니므로, 절대값이 아니라 *추세와 비정정 오류* 를 본다.

#practice("국내 운영 환경의 관측 체계 전환")[
  공개 발표와 업계 자료를 종합하면 국내 통신사·포털·클라우드 사업자의 네트워크 관측은 대체로 다음 경로로 진화해 왔다.
  - *1단계: SNMP 중심 NMS* — 상용 NMS 또는 MRTG/Cacti/Zabbix 계열로 5분 폴링, 트랩 기반 장애 감시. 공공·금융 망에서는 여전히 주력이며, 관제 화면도 이 데이터에 맞춰져 있다.
  - *2단계: 플로 분석 도입* — DDoS 대응과 상호접속(피어링) 정산·트래픽 분석을 위해 NetFlow/IPFIX·sFlow를 수집. 국내 대형 ISP는 DDoS 탐지·우회(스크러빙) 연계에 플로 데이터를 쓰고, 이 데이터가 KISA 등과의 침해 대응 협력에도 활용된다.
  - *3단계: 스트리밍 텔레메트리와 오픈소스 스택* — 데이터센터 Clos 패브릭(19장)을 운영하는 클라우드·포털 사업자들이 gNMI·Prometheus·Grafana·Kafka 조합으로 10초 이하 해상도를 확보하고, 인벤토리 SoT와 결합해 자동화의 피드백 루프로 쓴다.
  - *4단계: 통합 관측* — 애플리케이션 APM과 네트워크 신호를 OpenTelemetry로 합치고, 이상 탐지와 AIOps를 시도하는 단계.

  전환 과정에서 공통적으로 언급되는 과제는 세 가지다. 첫째, 공공·금융 규정과 감사 체계가 SNMP 기반 NMS를 전제로 하는 경우가 많아 병행 운영 기간이 길다. 둘째, 국내 망에 많이 쓰이는 일부 국산·구형 장비는 gNMI·OpenConfig 지원이 제한적이라 SNMP와 CLI 스크래핑을 함께 써야 한다. 셋째, 수집 데이터가 폭증하면서 저장 비용과 데이터 보존 기간 정책(개인정보가 포함된 플로 데이터의 보관 기간 포함)을 새로 정해야 한다. 플로 데이터에는 이용자 IP가 포함되므로, 개인정보 보호 관점의 접근 통제와 보존 기한 설정이 필수다.
]

#security("텔레메트리 자체를 지켜라")[
  관측 시스템은 망 전체의 구성과 트래픽을 한곳에 모으므로, 공격자에게는 가장 값진 정찰 자원이고 때로는 침투 경로가 된다.

  - *SNMP 기본 커뮤니티 제거* — `public`/`private` 같은 기본값이나 추측 쉬운 v2c 커뮤니티는 여전히 대표적인 취약점 점검 항목이다. 인터넷에 노출된 SNMP는 장비 정보 유출뿐 아니라 GetBulk 응답을 이용한 *반사·증폭 DDoS* 에 악용된다. v3 authPriv로 전환하고, 인터넷 측 인터페이스에서 UDP 161을 차단하며, 관리망 ACL로 수집기 IP만 허용한다. SET 권한(`private` 쓰기 커뮤니티)은 장비 설정 탈취로 직결되므로 제거한다.
  - *gNMI는 mTLS와 인가* — gNMI는 Set RPC로 설정까지 바꿀 수 있다. 텔레메트리 전용 계정은 읽기 전용 권한만 갖게 하고, 클라이언트 인증서 기반 mTLS를 쓰며, 장비의 관리 VRF에서만 리슨하게 한다. 평문 gRPC(`insecure`)는 실습 환경에서만 쓴다.
  - *수집기·버스 강화* — Kafka·시계열 DB·Grafana는 인증·암호화를 켜고, 관리 콘솔을 인터넷에 노출하지 않는다. 수집기는 장비의 자격 증명을 대량으로 보관하므로 비밀 관리 시스템과 연동한다.
  - *플로는 탐지 자원* — 플로 데이터는 C2 비콘(주기적 소량 연결), 비정상 포트 사용, 데이터 유출(대량 아웃바운드), 내부 측면 이동을 찾는 데 유용하다. 27장에서 본 장기 잠복형 백도어 사고처럼 *서버 간 통신의 기준선(baseline)* 을 갖고 있어야 이상을 알아챌 수 있다. 데이터센터 내부(동서) 트래픽에도 플로 수집을 고려한다.
  - *관측 데이터의 무결성과 보존* — 공격자는 흔적을 지우려 로그를 삭제하거나 수집을 끊는다. 장비 로그를 원격 저장소로 즉시 전송하고, "수집이 끊긴 장비"를 별도 알림으로 감시하며, 보안 로그는 변경 불가(WORM) 저장소에 보존한다.
]

== SNMP에서 스트리밍으로: 전환 전략

현업에서 SNMP를 하루아침에 끄는 일은 없다. 성공적인 전환은 대개 다음 순서를 따른다.

+ *인벤토리와 이름 체계 정리* — 장비·인터페이스·사이트의 표준 이름과 역할을 SoT(NetBox 등)에 정리한다. 이것 없이 수집 도구만 바꾸면 기존 혼란이 새 시스템으로 옮겨질 뿐이다.
+ *능력 조사* — 장비별 gNMI 지원 여부, OpenConfig 모델 커버리지, 최소 샘플 주기, 동시 구독 제한을 조사한다. `gnmic capabilities` 출력과 벤더 문서를 기준으로 모델 매트릭스를 만든다.
+ *병행 수집과 교차 검증* — 같은 인터페이스를 SNMP와 gNMI로 동시에 수집해, 5분 집계 값이 1–2% 이내로 일치하는지 검증한다. 차이가 크면 카운터 정의(예: 바이트에 FCS 포함 여부)나 서브인터페이스 집계 방식이 다른 것이다.
+ *신호별 이전* — 트래픽 카운터와 인터페이스 상태부터 옮기고, 하드웨어 센서, 프로토콜 상태, 벤더 고유 지표 순으로 확대한다. 트랩은 ON_CHANGE 구독과 syslog로 대체한다.
+ *SNMP 축소* — 스트리밍으로 대체된 OID의 폴링을 끄고, 남은 SNMP는 v3 authPriv·읽기 전용으로 최소화한다. 레거시 장비만 SNMP로 남긴다.

#table(
  columns: (auto, 1fr, 1fr),
  [항목], [SNMP 폴링], [gNMI 스트리밍],
  [전송], [UDP 요청-응답], [gRPC(HTTP/2, TLS) 장기 스트림],
  [해상도], [통상 1–5분], [통상 1–30초, 상태는 즉시],
  [데이터 모델], [MIB(SMI), 벤더별 품질 편차], [YANG(OpenConfig + 네이티브)],
  [설정과의 관계], [별개 모델(CLI·NETCONF와 분리)], [같은 모델로 Get/Set/Subscribe],
  [장비 부담], [폴링마다 테이블 순회], [변경분·주기 전송, 상대적으로 효율적],
  [보안], [v3에서 USM·VACM], [mTLS, 사용자 인가, 경로별 권한],
  [지원 범위], [거의 모든 장비], [최신 라우터·스위치 위주],
)

== 엔드 투 엔드 텔레메트리 파이프라인 구축 예

이 절에서는 앞에서 따로 다룬 구성 요소를 하나의 파이프라인으로 엮는다. 목표는 "스파인·리프 수백 대의 인터페이스 카운터와 BGP 상태를 10초 주기로 받아, 장비 이름·사이트·역할 라벨을 붙여 시계열 DB와 장기 저장소에 넣고, 애플리케이션 트레이스와 같은 백엔드에서 조회한다" 는 것이다.

#fig("/figures/p03/ch28-e2e.svg", [gNMI 구독에서 OTel Collector, Kafka, 시계열 DB까지의 텔레메트리 파이프라인 예. 수집 계층과 처리 계층을 큐로 분리해 백엔드 장애가 장비 쪽으로 전파되지 않게 한다], width: 96%)

=== 1단계: 장비 쪽 구독 정의

gNMI `Subscribe` 요청은 `SubscriptionList` 안에 모드(STREAM, ONCE, POLL)와 경로별 구독 방식을 담는다. STREAM 모드의 경로별 방식은 세 가지다.

#table(
  columns: (auto, 1fr, auto),
  [방식], [동작], [적합한 데이터],
  [`SAMPLE`], [`sample_interval` 마다 현재 값을 보냄. `suppress_redundant` 로 변하지 않은 값 생략 가능], [카운터, 광 레벨, CPU],
  [`ON_CHANGE`], [값이 바뀔 때만 보냄. 처음에 전체 스냅숏 후 `sync_response` 표시], [인터페이스 상태, BGP 세션 상태, LLDP 이웃],
  [`TARGET_DEFINED`], [장비가 경로별로 적절한 방식을 선택], [혼합 경로를 한 번에 구독할 때],
)

`heartbeat_interval` 은 ON\_CHANGE 경로에서 값이 오래 바뀌지 않아도 주기적으로 현재 값을 다시 보내게 해, 수집기 재시작 뒤 상태가 비는 문제를 막는다. 수집기가 처음 받는 `sync_response: true` 는 "초기 스냅숏이 끝났다" 는 표시이므로, 이 전후로 알림 로직을 달리 적용해야 재연결 때마다 경보가 쏟아지지 않는다.

장비 쪽에서 미리 설정해 두는 dial-out 방식은 다음과 같다.

```text
! Cisco IOS XR — dial-out 텔레메트리
telemetry model-driven
 destination-group COLLECTORS
  address-family ipv4 10.9.0.21 port 57500
   encoding self-describing-gpb
   protocol grpc tls-hostname collector.noc.example
 sensor-group IF
  sensor-path openconfig-interfaces:interfaces/interface/state/counters
 sensor-group BGP
  sensor-path openconfig-network-instance:network-instances/network-instance/protocols/protocol/bgp/neighbors/neighbor/state
 subscription S1
  sensor-group-id IF sample-interval 10000
  sensor-group-id BGP sample-interval 0        ! 0 = on-change
  destination-id COLLECTORS
```

```text
# Arista EOS — gNMI 서버(dial-in) 활성화
management api gnmi
   transport grpc default
      ssl profile GNMI
      vrf MGMT
   provider eos-native
```

```text
# Junos — gRPC/gNMI 서버(dial-in)
set system services extension-service request-response grpc ssl port 32767
set system services extension-service request-response grpc ssl local-certificate gnmi-cert
set system services extension-service request-response grpc ssl mutual-authentication certificate-authority noc-ca
```

=== 2단계: 수집 계층 — gnmic에서 Kafka로

수집기는 상태를 최소화하고, 받은 값을 바로 큐로 넘기는 것이 좋다. gnmic은 출력(outputs)으로 Kafka, NATS, Prometheus, InfluxDB를 지원한다. 여러 수집기 인스턴스가 대상 장비를 나눠 갖도록 *클러스터링* 을 켜면, 한 인스턴스가 죽었을 때 Consul 등 잠금 저장소를 통해 다른 인스턴스가 구독을 넘겨받는다.

```yaml
# gnmic-collector.yaml (발췌)
encoding: proto
clustering:
  cluster-name: noc-dc1
  targets-watch-timer: 30s
  locker:
    type: consul
    address: consul.noc.example:8500
loader:
  type: file
  path: /etc/gnmic/targets.yaml      # 인벤토리에서 생성
subscriptions:
  if-counters:
    paths: [ "/interfaces/interface/state/counters" ]
    mode: stream
    stream-mode: sample
    sample-interval: 10s
  bgp-state:
    paths: [ "/network-instances/network-instance/protocols/protocol/bgp/neighbors/neighbor/state/session-state" ]
    mode: stream
    stream-mode: on-change
    heartbeat-interval: 5m
outputs:
  kafka-raw:
    type: kafka
    address: kafka1:9092,kafka2:9092
    topic: telemetry.gnmi.raw
    format: event
    event-processors: [ add-meta ]
processors:
  add-meta:
    event-add-tag:
      add:
        site: dc1
```

=== 3단계: 처리 계층 — OTel Collector

Kafka 뒤에는 OTel Collector를 둬서 정규화와 라벨링, 샘플링, 다중 백엔드 송출을 맡긴다. Collector의 파이프라인은 `receivers → processors → exporters` 순서이며, 운영 환경에서는 `memory_limiter` 를 맨 앞에, `batch` 를 맨 뒤에 두는 것이 공식 권장 순서다.

```yaml
# otel-processing.yaml (contrib, 발췌)
receivers:
  kafka:
    brokers: [ kafka1:9092, kafka2:9092 ]
    topic: telemetry.otlp.metrics   # 정규화 서비스가 OTLP로 다시 올린 토픽
    encoding: otlp_proto
  prometheus:
    config:
      scrape_configs:
        - job_name: gnmic
          scrape_interval: 15s
          static_configs: [ { targets: [ "gnmic-1:9804", "gnmic-2:9804" ] } ]

processors:
  memory_limiter:
    check_interval: 1s
    limit_percentage: 80
    spike_limit_percentage: 20
  transform:
    metric_statements:
      - context: datapoint
        statements:
          - set(attributes["role"], "spine") where IsMatch(attributes["source"], "^sp")
          - set(attributes["role"], "leaf")  where IsMatch(attributes["source"], "^lf")
  filter/drop-mgmt:
    metrics:
      datapoint:
        - 'attributes["interface_name"] == "Management1"'
  batch:
    send_batch_size: 8192
    timeout: 5s

exporters:
  prometheusremotewrite:
    endpoint: https://mimir.noc.example/api/v1/push
  otlphttp/longterm:
    endpoint: https://otel-archive.noc.example:4318

extensions:
  health_check: {}

service:
  extensions: [ health_check ]
  pipelines:
    metrics:
      receivers: [ kafka, prometheus ]
      processors: [ memory_limiter, transform, filter/drop-mgmt, batch ]
      exporters: [ prometheusremotewrite, otlphttp/longterm ]
```

`transform` 프로세서는 OTTL(OpenTelemetry Transformation Language)로 속성을 바꾸며, 장비 이름 규칙에서 역할 라벨을 뽑아내는 것처럼 인벤토리 조인이 어려운 경우에 유용하다. 정확한 키 이름과 기본값은 Collector 버전에 따라 바뀌므로(예: Kafka 수출기·수신기의 최상위 `topic` 키는 최근 버전에서 폐지 예정(deprecated)으로 바뀌고 `logs`·`metrics`·`traces` 신호별 블록 안의 `topic` 으로 옮겨졌다), 배포하는 contrib 버전의 README를 기준으로 검증하고 `otelcol validate --config` 로 문법을 먼저 확인한다.

=== 4단계: 파이프라인 자체를 관측하기

텔레메트리 파이프라인은 그 자체가 중요한 서비스다. 다음 지표를 별도 대시보드로 본다.

- *수집 지연*: 장비 타임스탬프와 수신 시각의 차이. NTP/PTP가 어긋난 장비를 찾는 데도 쓰인다.
- *구독 상태*: gnmic의 대상별 연결 상태와 재연결 횟수. 장비 업그레이드 후 경로가 바뀌어 구독이 조용히 실패하는 경우가 흔하다.
- *Kafka 컨슈머 랙*: 처리 계층이 따라오지 못하면 랙이 증가한다. 랙이 계속 쌓이면 Collector 인스턴스를 늘리거나 파티션을 늘린다.
- *Collector 자체 지표*: `otelcol_receiver_refused_metric_points`, `otelcol_exporter_send_failed_metric_points`, `otelcol_processor_dropped_metric_points` 계열(버전에 따라 이름이 조금 다름)과 큐 크기.
- *카디널리티*: 시계열 DB의 활성 시계열 수. 새 라벨 하나가 시계열 수를 수십 배로 늘릴 수 있으므로 변경 전후를 비교한다.

#practice("단계적 도입 순서")[
  처음부터 모든 경로를 구독하지 않는다. (1) 인터페이스 카운터와 상태, (2) BGP·LLDP 상태, (3) 광 모듈 DOM, (4) 큐 드롭과 버퍼 사용률, (5) 플랫폼 하드웨어 오류 순으로 넓혀 가며, 각 단계마다 수집 지연·카디널리티·저장 비용을 측정한다. SNMP 폴링과 병행 운영하면서 같은 카운터의 값이 일치하는지 비교하는 기간을 반드시 둔다.
]

== 요약

- 관측성은 미리 정하지 않은 질문에도 답할 수 있는 능력이며, 네트워크에서는 메트릭·플로·이벤트·패킷·능동 측정을 공통 라벨로 연결하는 것이 핵심이다.
- SNMP는 MIB/OID 트리와 Get/GetBulk/Trap으로 구성된 폴링 프로토콜이다. 고속 링크에서는 64비트 카운터가 필수이며, 보안은 v3 authPriv(USM·VACM)로 확보한다. 해상도·효율·데이터 모델의 한계로 마이크로버스트를 놓친다.
- 모델 기반 텔레메트리는 YANG·OpenConfig 모델과 gNMI Subscribe(SAMPLE·ON_CHANGE)로 장비가 데이터를 밀어내는 방식이다. gnmic, Telegraf, OTel Collector가 수집기 역할을 한다.
- NetFlow v9·IPFIX는 템플릿 기반 플로 레코드를, sFlow는 샘플링된 패킷 헤더를 내보낸다. 샘플링은 큰 플로 분석에는 충분하지만 작은 플로를 놓친다. nfdump·pmacct·ClickHouse가 대표적 분석 도구다.
- syslog, BMP, IOAM/INT, TWAMP/STAMP가 이벤트·경로·홉별 지연·SLA를 보완한다.
- 파이프라인은 수집–정규화–버스–저장·소비 계층으로 설계하고, 카디널리티와 보존 정책으로 비용을 통제한다. OpenTelemetry가 네트워크와 애플리케이션 신호를 통합하는 방향으로 확장 중이다.
- 텔레메트리 시스템은 공격 표면이자 탐지 자원이다. SNMP 기본값 제거, gNMI mTLS·읽기 전용, 수집 계층 강화, 플로 기반 이상 탐지가 필요하다.

#exercises(
  [100Gbps 인터페이스에서 32비트 `ifInOctets` 카운터가 넘치는 데 걸리는 시간을 계산하고, 5분 폴링에서 이것이 왜 문제인지 설명하라.],
  [5분 평균 사용률 35%인 링크에서 출력 드롭이 발생하는 이유를 마이크로버스트 관점에서 설명하고, 이를 확인하기 위한 텔레메트리 구독 설계를 제시하라.],
  [SNMPv3 USM의 키 지역화(localization)가 어떤 공격을 완화하는지 설명하라.],
  [OpenConfig 모델에서 `config` 와 `state` 컨테이너를 분리하는 설계가 자동화 시스템의 의도–실제 비교(drift 탐지)에 어떻게 도움이 되는지 논하라.],
  [gNMI Subscribe의 SAMPLE과 ON_CHANGE를 각각 어떤 경로에 쓸지 다섯 가지 예를 들고 이유를 설명하라.],
  [IPFIX 수집기에서 "템플릿 없음" 경고가 반복될 때 가능한 원인 세 가지와 확인 방법을 제시하라.],
  [1:1000 샘플링된 플로 데이터로 DDoS 공격의 목적지를 찾는 것과 단일 패킷 스캔을 찾는 것의 정확도 차이를 설명하라.],
  [장비 5,000대, 인터페이스 평균 64개, 인터페이스당 지표 12개를 10초 주기로 수집할 때 초당 샘플 수와 시계열 수를 계산하고, 비용을 줄이는 방법 세 가지를 제시하라.],
  [OpenTelemetry Collector로 SNMP·NetFlow·syslog를 수집할 때의 장점과, 전용 도구(snmp_exporter, nfacctd 등) 대비 고려해야 할 한계를 논하라.],
  [인터넷에 노출된 SNMP v2c 에이전트가 DDoS 반사 공격에 악용되는 원리를 설명하고, 장비·경계·운영 측면의 방어책을 제시하라.],
)
