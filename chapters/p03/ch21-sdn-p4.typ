#import "/style/theme.typ": *

= SDN·OpenFlow·P4

#intro[
  - 제어 평면과 데이터 평면을 분리한다는 SDN의 핵심 아이디어와 그 역사적 배경
  - OpenFlow의 플로 테이블, 매치 필드, 파이프라인, 컨트롤러 프로토콜
  - 컨트롤러 설계: 집중식 논리·분산 구현, 일관성, 장애 도메인
  - P4 언어와 PISA 아키텍처, P4Runtime, 인밴드 텔레메트리(INT)
  - "SDN은 실패했는가?" — 하이퍼스케일러·통신사에서 살아남은 형태
  - 컨트롤러가 단일 공격 표면이 되는 문제와 방어
]

== 왜 SDN이 등장했는가

2000년대 중반 네트워크 장비는 수직 통합된 블랙박스였다. ASIC, 운영체제, 라우팅 프로토콜, CLI가 한 벤더의 한 상자에 묶여 있었고, 새로운 기능은 벤더의 로드맵에 따라 몇 년 뒤에야 나왔다. 운영자는 수천 대 장비에 상자마다 다른 CLI로 설정을 밀어 넣었다. 경로 계산은 OSPF·BGP 같은 분산 알고리즘이 각 상자 안에서 독립적으로 수행했고, 망 전체의 "의도"는 어디에도 명시적으로 존재하지 않았다.

스탠퍼드의 Martin Casado가 2007년 발표한 *Ethane* 은 기업망의 접근 제어를 중앙 컨트롤러가 플로 단위로 결정하는 구조를 제안했다. 이 연구가 2008년 Nick McKeown 등의 논문 「OpenFlow: Enabling Innovation in Campus Networks」로 이어졌고, 2011년 Google·Facebook·Microsoft·Deutsche Telekom 등이 *ONF(Open Networking Foundation)* 를 설립하면서 SDN(Software-Defined Networking)은 업계의 공용어가 됐다.

SDN의 정의는 세 가지로 요약된다.

+ *제어 평면과 데이터 평면의 분리* — 포워딩 장비는 테이블대로 패킷을 처리만 하고, 무엇을 테이블에 넣을지는 외부 소프트웨어가 결정한다.
+ *논리적 집중 제어* — 컨트롤러는 망 전체의 토폴로지와 상태를 한 곳에서 보며(global view), 경로·정책을 계산한다. 물리적으로는 여러 대의 클러스터로 분산 구현된다.
+ *프로그래머블 인터페이스* — 아래로는 장비를 제어하는 Southbound API, 위로는 애플리케이션이 망을 다루는 Northbound API를 제공한다.

#fig("/figures/p03/ch21-sdn-planes.svg", [SDN의 3계층 구조. 컨트롤러가 Southbound API로 데이터 평면을 프로그래밍하고, 애플리케이션은 Northbound API로 의도를 전달한다], width: 92%)

전통적 라우터에서도 제어 평면(라우팅 엔진, RE)과 데이터 평면(라인카드의 포워딩 엔진)은 이미 분리돼 있었다. 다만 그 사이의 인터페이스가 벤더 내부 사설 프로토콜이었다. SDN이 바꾼 것은 *그 경계를 표준화하고 상자 밖으로 꺼낸 것* 이다.

== OpenFlow

=== 플로 테이블과 엔트리

OpenFlow 스위치는 하나 이상의 *플로 테이블* 과 그룹 테이블, 미터 테이블로 구성된다. 각 플로 엔트리는 다음 필드를 가진다.

#table(
  columns: (auto, 1fr),
  [필드], [의미],
  [Match Fields], [인그레스 포트, L2~L4 헤더(MAC, VLAN, IP, TCP/UDP 포트), 메타데이터 등],
  [Priority], [여러 엔트리가 매치될 때 우선순위. 높은 값이 이긴다],
  [Counters], [매치된 패킷·바이트 수, 지속 시간],
  [Instructions], [Apply-Actions, Write-Actions, Goto-Table, Write-Metadata, Meter],
  [Timeouts], [idle_timeout(유휴 시 만료), hard_timeout(절대 만료)],
  [Cookie], [컨트롤러가 붙이는 불투명 식별자(일괄 삭제·추적용)],
)

액션에는 특정 포트로 출력(`output`), 컨트롤러로 전송(`CONTROLLER`), 헤더 수정(`set_field`), VLAN/MPLS 태그 push·pop, 그룹 실행(`group`), 드롭(액션 없음)이 있다. 그룹 테이블은 ALL(멀티캐스트), SELECT(ECMP 해시), INDIRECT, FAST-FAILOVER(감시 포트가 다운되면 다음 버킷으로) 타입을 지원해, 컨트롤러 개입 없이도 링크 장애에 밀리초 단위로 대응할 수 있게 한다.

=== 버전의 진화

#table(
  columns: (auto, auto, 1fr),
  [버전], [연도], [주요 변화],
  [1.0], [2009], [단일 테이블, 12-tuple 고정 매치],
  [1.1], [2011], [다중 테이블 파이프라인, 그룹 테이블, MPLS],
  [1.2], [2011], [OXM(TLV 방식 확장 매치), IPv6, 다중 컨트롤러 역할],
  [1.3], [2012], [미터 테이블, PBB, 보조 연결 — *사실상 업계 표준 버전*],
  [1.4/1.5], [2013/2015], [번들(원자적 변경), Egress 테이블, 패킷 타입 인지],
)

1.3 이후 버전은 거의 구현되지 않았다. 고정 기능 ASIC이 계속 늘어나는 매치 필드를 감당하지 못했고, 업계의 관심은 "스위치가 무엇을 매치할지 자체를 프로그래밍하자"는 P4로 옮겨갔다.

=== OpenFlow 프로토콜 메시지

컨트롤러와 스위치는 TCP(실무에서는 TLS) 연결 위에서 OpenFlow 메시지를 주고받는다. 모든 메시지는 8바이트 공통 헤더(version, type, length, xid)로 시작하며, `xid` 는 요청과 응답을 짝짓는 트랜잭션 ID다. 메시지는 방향에 따라 세 부류로 나뉜다.

#table(
  columns: (auto, auto, 1fr),
  [부류], [대표 메시지], [용도],
  [대칭(Symmetric)], [`HELLO`, `ECHO_REQUEST/REPLY`, `ERROR`], [버전 협상, 연결 생존 확인, 오류 통지],
  [컨트롤러→스위치], [`FEATURES_REQUEST`, `FLOW_MOD`, `GROUP_MOD`, `METER_MOD`, `PACKET_OUT`, `MULTIPART_REQUEST`, `BARRIER_REQUEST`, `ROLE_REQUEST`], [능력 조회, 테이블 변경, 패킷 주입, 통계 조회, 순서 보장, 역할 지정],
  [비동기(스위치→컨트롤러)], [`PACKET_IN`, `FLOW_REMOVED`, `PORT_STATUS`], [테이블 미스 보고, 엔트리 만료 통지, 포트 상태 변화],
)

연결이 열리면 양측은 `HELLO` 로 지원 버전의 최솟값을 고르고, 컨트롤러는 `FEATURES_REQUEST` 로 스위치의 데이터패스 ID(DPID), 테이블 수, 버퍼 수를 알아낸다. 이후 컨트롤러는 각 스위치 포트로 LLDP 프레임을 `PACKET_OUT` 으로 내보내고, 이웃 스위치가 이를 `PACKET_IN` 으로 올려 보내면 "스위치 A 포트 3 ↔ 스위치 B 포트 7" 이라는 링크를 학습한다. 이것이 OpenFlow 망의 *토폴로지 발견* 메커니즘(OFDP)이다.

중요하지만 자주 간과되는 메시지가 `BARRIER_REQUEST` 다. OpenFlow 스위치는 성능을 위해 수신한 메시지를 재정렬해 처리할 수 있다. 컨트롤러가 "규칙 A를 지운 뒤 규칙 B를 설치"해야 정확한 상황이라면, 두 메시지 사이에 배리어를 넣어 앞선 메시지가 모두 처리됐음을 확인해야 한다. 배리어 없이 짠 컨트롤러 앱은 시험 환경에서는 문제가 없다가 부하가 높은 실장비에서 간헐적인 블랙홀을 만든다.

=== 다중 테이블 파이프라인

OpenFlow 1.1 이후 스위치는 테이블 0부터 시작하는 파이프라인을 가진다. 패킷은 테이블 0에서 매치되고, `Goto-Table` 명령으로 더 큰 번호의 테이블로만 진행할 수 있다(역방향 금지로 루프 방지). 각 테이블을 지나며 *액션 세트* 에 액션이 누적되고, 파이프라인이 끝나면 누적된 액션이 정해진 순서(copy TTL inwards → pop → push → copy TTL outwards → decrement TTL → set → qos → group → output)로 실행된다.

실무 파이프라인은 보통 기능별로 테이블을 나눈다. 예를 들어 Faucet 컨트롤러는 포트 ACL → VLAN 분류 → 출발지 MAC 학습 확인 → IPv4/IPv6 FIB → 목적지 MAC → 플러딩 순으로 테이블을 배치한다. 기능을 테이블로 분리하면 테이블 간 곱(cross product)이 아니라 합(sum)으로 엔트리 수가 늘어나므로, 단일 테이블에서 "VLAN × MAC × ACL" 조합을 모두 펼치는 것보다 TCAM 소비가 훨씬 적다.

ONF는 이 다중 테이블 구조를 실제 ASIC 파이프라인에 대응시키기 위해 *TTP(Table Type Pattern)* 와 Broadcom의 *OF-DPA* 같은 추상화를 정의했다. 고정 기능 칩은 임의의 테이블 구성을 지원하지 못하므로, "이 스위치는 VLAN 테이블 → 터미네이션 MAC 테이블 → 유니캐스트 라우팅 테이블 구조만 가능하다"는 계약을 미리 맺어야 했던 것이다. 이 어색함이 P4 탄생의 직접적인 동기였다.

=== 리액티브와 프로액티브

*리액티브* 방식에서는 테이블에 없는 첫 패킷이 `PACKET_IN` 메시지로 컨트롤러에 올라가고, 컨트롤러가 `FLOW_MOD` 로 엔트리를 설치한다. 유연하지만 첫 패킷 지연이 크고, 컨트롤러가 플로 셋업 속도의 병목이 되며, 테이블 미스를 유발하는 트래픽만으로 컨트롤러를 마비시킬 수 있다. *프로액티브* 방식은 토폴로지가 알려지면 미리 엔트리를 모두 설치한다. 실무 대부분은 프로액티브이며, 리액티브는 ARP 처리·호스트 발견처럼 제한적으로 쓴다.

=== Open vSwitch로 실습하기

OpenFlow를 가장 쉽게 체험하는 방법은 리눅스의 *Open vSwitch(OVS)* 다. OVS는 OpenStack·KVM 가상화 환경의 사실상 표준 가상 스위치이며 OpenFlow 1.0\~1.5를 지원한다.

```sh
# 브리지 생성과 포트 연결
$ ovs-vsctl add-br br0
$ ovs-vsctl add-port br0 veth1 -- set interface veth1 ofport_request=1
$ ovs-vsctl add-port br0 veth2 -- set interface veth2 ofport_request=2
$ ovs-vsctl set bridge br0 protocols=OpenFlow13

# 기본 NORMAL(L2 학습) 대신 명시적 플로 설치
$ ovs-ofctl -O OpenFlow13 del-flows br0
$ ovs-ofctl -O OpenFlow13 add-flow br0 \
    "table=0,priority=100,in_port=1,actions=output:2"
$ ovs-ofctl -O OpenFlow13 add-flow br0 \
    "table=0,priority=100,in_port=2,actions=output:1"

# TCP 23(텔넷)은 우선순위를 높여 차단
$ ovs-ofctl -O OpenFlow13 add-flow br0 \
    "table=0,priority=200,tcp,tp_dst=23,actions=drop"

$ ovs-ofctl -O OpenFlow13 dump-flows br0
 cookie=0x0, duration=12.3s, table=0, n_packets=0, priority=200,tcp,tp_dst=23 actions=drop
 cookie=0x0, duration=15.1s, table=0, n_packets=42, priority=100,in_port=1 actions=output:2
```

외부 컨트롤러를 연결하려면 `ovs-vsctl set-controller br0 tcp:192.0.2.10:6653` 을 쓴다. 6653은 IANA가 OpenFlow에 할당한 포트다(초기 구현은 6633을 썼다). `fail-mode` 를 `secure` 로 두면 컨트롤러 연결이 끊겨도 기존 엔트리만 유지하고, `standalone` 이면 일반 L2 스위치로 돌아간다. 이 선택은 장애 시 *보안(차단 유지)* 과 *가용성(통신 유지)* 사이의 트레이드오프다.

OVS 내부는 커널 데이터패스(또는 DPDK·AF_XDP 사용자 공간 데이터패스)와 사용자 공간의 `ovs-vswitchd` 로 나뉜다. 커널은 정확 매치 *메가플로 캐시* 만 보유하고, 캐시 미스가 나면 `ovs-vswitchd` 가 OpenFlow 파이프라인 전체를 평가한 결과를 캐시로 내려준다. 수천 개의 OpenFlow 규칙이 있어도 실제 패킷 처리가 빠른 이유다.

=== OVS 심화: 다중 테이블, 그룹, conntrack, 추적

실무 OVS 파이프라인은 단일 테이블로 끝나지 않는다. OpenStack Neutron이나 OVN이 만드는 플로는 수십 개 테이블로 나뉘며, 각 테이블은 "분류 → 보안 정책 → L2/L3 포워딩 → 출력" 같은 단계 하나를 맡는다. 다음은 세 단계짜리 축소판이다.

```sh
# table 0: 분류 — 관리 VLAN 100은 별도 처리, 나머지는 table 10으로
$ ovs-ofctl -O OpenFlow13 add-flow br0 \
    "table=0,priority=100,dl_vlan=100,actions=pop_vlan,goto_table:20"
$ ovs-ofctl -O OpenFlow13 add-flow br0 "table=0,priority=0,actions=goto_table:10"

# table 10: 상태 기반 방화벽 — conntrack에 넘긴 뒤 결과를 다시 table 10에서 매치
$ ovs-ofctl -O OpenFlow13 add-flow br0 \
    "table=10,priority=100,ip,ct_state=-trk,actions=ct(table=10,zone=1)"
$ ovs-ofctl -O OpenFlow13 add-flow br0 \
    "table=10,priority=100,ip,ct_state=+trk+est,actions=goto_table:20"
$ ovs-ofctl -O OpenFlow13 add-flow br0 \
    "table=10,priority=90,tcp,tp_dst=443,ct_state=+trk+new,actions=ct(commit,zone=1),goto_table:20"
$ ovs-ofctl -O OpenFlow13 add-flow br0 "table=10,priority=0,actions=drop"

# table 20: 출력 — SELECT 그룹으로 두 업링크에 해시 분산
$ ovs-ofctl -O OpenFlow13 add-group br0 \
    "group_id=1,type=select,bucket=weight:50,output:3,bucket=weight:50,output:4"
$ ovs-ofctl -O OpenFlow13 add-flow br0 "table=20,priority=10,actions=group:1"

# 장애 대비 FAST-FAILOVER 그룹: 포트 3이 down이면 자동으로 포트 4
$ ovs-ofctl -O OpenFlow13 add-group br0 \
    "group_id=2,type=ff,bucket=watch_port:3,output:3,bucket=watch_port:4,output:4"
```

`ct()` 액션은 리눅스 커널의 netfilter conntrack을 호출해 연결 상태(`new`, `est`, `rel`, `inv`)를 패킷 메타데이터에 붙이고 지정한 테이블로 *재순환(recirculation)* 한다. 무상태 OpenFlow 위에 상태 기반 방화벽을 얹는 방법이며, OpenStack의 보안 그룹이 이 구조로 구현된다.

규칙이 수십 개를 넘어가면 "이 패킷이 왜 드롭됐는가"를 눈으로 따라가기 어렵다. `ofproto/trace` 는 가상의 패킷을 파이프라인에 넣어 테이블별 매치 결과를 보여 준다.

```sh
$ ovs-appctl ofproto/trace br0 \
    "in_port=1,tcp,nw_src=10.0.0.1,nw_dst=10.0.0.2,tp_dst=23"
Flow: tcp,in_port=1,...,nw_src=10.0.0.1,nw_dst=10.0.0.2,tp_dst=23
bridge("br0")
-------------
 0. priority 0
    goto_table:10
10. ip,ct_state=-trk, priority 100
    ct(table=10,zone=1)
    drop
     -> A clone of the packet is forked to recirculate.
...
10. priority 0
    drop
Final flow: unchanged
Datapath actions: drop

$ ovs-dpctl dump-flows        # 커널 메가플로 캐시 확인
$ ovs-appctl dpctl/show -s    # 데이터패스 히트/미스 통계
```

운영에서 가장 많이 보는 지표는 메가플로 캐시의 *히트율* 이다. `ovs-appctl upcall/show` 로 upcall 속도와 플로 수를 보고, 미스가 많다면 매치 필드가 너무 세분화돼(예: 소스 포트까지 매치) 캐시 엔트리가 폭증하는지 의심한다. 와일드카드로 묶을 수 있는 필드를 묶는 것만으로 CPU 사용률이 몇 배 줄어드는 경우가 흔하다.

#table(
  columns: (auto, 1fr),
  [명령], [용도],
  [`ovs-vsctl show`], [브리지·포트·컨트롤러 연결 상태(OVSDB 설정)],
  [`ovs-ofctl dump-flows / dump-groups / dump-meters`], [OpenFlow 테이블 내용과 카운터],
  [`ovs-ofctl snoop br0`], [컨트롤러와 주고받는 OpenFlow 메시지 실시간 디코딩],
  [`ovs-appctl ofproto/trace`], [가상 패킷의 파이프라인 경로 추적],
  [`ovs-appctl bridge/dump-flows`], [숨겨진(in-band, fail-open) 플로까지 포함해 출력],
  [`ovs-appctl coverage/show`], [내부 이벤트 카운터 — 성능 문제 1차 진단],
)

== SDN 컨트롤러

=== 대표 구현

#table(
  columns: (auto, auto, 1fr),
  [컨트롤러], [언어], [특징],
  [NOX/POX], [C++/Python], [최초의 컨트롤러, 교육용],
  [Ryu], [Python], [가볍고 학습에 적합, NTT 주도],
  [OpenDaylight(ODL)], [Java], [Linux Foundation, MD-SAL·YANG 모델 기반, NETCONF/BGP-LS/PCEP 지원],
  [ONOS], [Java], [ONF, 통신사급 분산 클러스터, 인텐트 프레임워크],
  [Faucet], [Python], [OpenFlow 1.3 기반 운영형 L2/L3, YAML 설정],
)

=== 논리적 집중, 물리적 분산

컨트롤러가 한 대라면 그 자체가 단일 장애점(SPOF)이다. 실제 컨트롤러는 3·5·7대 클러스터로 운영되며 Raft 같은 합의 알고리즘으로 상태를 복제한다. 이때 CAP 정리의 제약이 그대로 나타난다. 네트워크 분할(partition)이 일어나면 컨트롤러 클러스터는 일관성과 가용성 중 하나를 포기해야 한다. ONOS는 토폴로지처럼 빠르게 수렴해야 하는 정보는 *최종 일관성(eventual consistency)* 저장소에, 플로 규칙 소유권처럼 충돌이 치명적인 정보는 *강한 일관성* 저장소에 두는 혼합 전략을 쓴다.

OpenFlow 1.2부터는 스위치가 여러 컨트롤러에 동시 연결하고, 각 컨트롤러가 MASTER·SLAVE·EQUAL 역할을 가진다. 마스터 장애 시 다른 인스턴스가 `ROLE_REQUEST` 로 마스터를 가져간다.

=== Ryu로 만드는 학습 스위치

컨트롤러 애플리케이션이 어떻게 생겼는지 보기 위해 Ryu로 작성한 최소 L2 학습 스위치를 살펴보자. 스위치가 연결되면 테이블 미스 엔트리(우선순위 0, 모든 패킷을 컨트롤러로)를 설치하고, `PACKET_IN` 이 오면 출발지 MAC을 학습한 뒤 목적지가 알려져 있으면 정확한 플로를 설치한다.

```python
from ryu.base import app_manager
from ryu.controller import ofp_event
from ryu.controller.handler import CONFIG_DISPATCHER, MAIN_DISPATCHER, set_ev_cls
from ryu.ofproto import ofproto_v1_3
from ryu.lib.packet import packet, ethernet

class L2Learn(app_manager.RyuApp):
    OFP_VERSIONS = [ofproto_v1_3.OFP_VERSION]
    def __init__(self, *a, **kw):
        super().__init__(*a, **kw); self.mac = {}   # dpid -> {mac: port}

    def add_flow(self, dp, prio, match, actions, idle=0):
        p = dp.ofproto_parser
        inst = [p.OFPInstructionActions(dp.ofproto.OFPIT_APPLY_ACTIONS, actions)]
        dp.send_msg(p.OFPFlowMod(datapath=dp, priority=prio, match=match,
                                 instructions=inst, idle_timeout=idle))

    @set_ev_cls(ofp_event.EventOFPSwitchFeatures, CONFIG_DISPATCHER)
    def on_connect(self, ev):
        dp = ev.msg.datapath; p = dp.ofproto_parser
        self.add_flow(dp, 0, p.OFPMatch(),
            [p.OFPActionOutput(dp.ofproto.OFPP_CONTROLLER, dp.ofproto.OFPCML_NO_BUFFER)])

    @set_ev_cls(ofp_event.EventOFPPacketIn, MAIN_DISPATCHER)
    def on_packet_in(self, ev):
        msg = ev.msg; dp = msg.datapath; p = dp.ofproto_parser
        in_port = msg.match['in_port']
        eth = packet.Packet(msg.data).get_protocol(ethernet.ethernet)
        table = self.mac.setdefault(dp.id, {}); table[eth.src] = in_port
        out = table.get(eth.dst, dp.ofproto.OFPP_FLOOD)
        actions = [p.OFPActionOutput(out)]
        if out != dp.ofproto.OFPP_FLOOD:
            self.add_flow(dp, 10, p.OFPMatch(in_port=in_port, eth_dst=eth.dst),
                          actions, idle=60)
        dp.send_msg(p.OFPPacketOut(datapath=dp, buffer_id=msg.buffer_id,
                    in_port=in_port, actions=actions,
                    data=msg.data if msg.buffer_id == dp.ofproto.OFP_NO_BUFFER else None))
```

이 40줄짜리 앱은 SDN의 장점과 약점을 동시에 보여 준다. 장점은 명백하다. 학습 정책(예: 특정 MAC은 학습 금지, 포트당 MAC 수 제한)을 몇 줄로 바꿀 수 있다. 약점도 명백하다. 첫 패킷마다 컨트롤러 왕복이 생기고, 컨트롤러와 스위치 사이의 RTT·컨트롤러 CPU가 망 성능의 상한이 된다. 브로드캐스트 스톰이나 MAC 플러딩 공격을 받으면 그 부하가 고스란히 컨트롤러로 전달된다.

=== ONOS의 인텐트 프레임워크

ONOS는 "호스트 A와 B를 연결하라" 같은 *인텐트* 를 Northbound의 1급 객체로 다룬다. 인텐트는 컴파일러를 거쳐 경로 인텐트로, 다시 장비별 플로 규칙으로 변환되며, 링크 장애가 나면 ONOS가 인텐트를 재컴파일해 새 경로를 설치한다. 애플리케이션은 경로나 장애를 신경 쓰지 않고 의도만 유지하면 된다.

```sh
onos> add-host-intent 00:00:00:00:00:01/None 00:00:00:00:00:02/None
Host to Host intent submitted:
HostToHostIntent{id=0x1, key=0x1, appId=org.onosproject.cli, ...}
onos> intents
id=0x1, state=INSTALLED, key=0x1, type=HostToHostIntent, appId=org.onosproject.cli
onos> flows -s any of:0000000000000001
deviceId=of:0000000000000001, flowRuleCount=4
    ADDED, bytes=0, packets=0, table=0, priority=100, selector=[IN_PORT:1, ETH_DST:00:00:00:00:00:02], treatment=[OUTPUT:2]
```

ONOS는 이후 *SD-Fabric*(구 Trellis) 프로젝트에서 P4 스위치 기반 Leaf-Spine 패브릭과 5G UPF 기능을 결합한 오픈소스 참조 구현을 내놓았다. 이 구조에서는 스위치 ASIC이 GTP-U 터널 종단까지 수행해 모바일 사용자 평면 트래픽을 서버 CPU를 거치지 않고 처리한다.

=== ONOS 내부 구조: 서브시스템, 클러스터, gRPC

ONOS는 OSGi(Apache Karaf) 위에서 동작하는 Java 애플리케이션 플랫폼이다. 핵심 아이디어는 *프로토콜 독립적인 코어* 다. 장비와 말하는 계층(Provider)이 OpenFlow, P4Runtime, NETCONF, gNMI, SNMP 등 프로토콜을 추상화해 `Device`, `Link`, `Host`, `FlowRule` 같은 공통 모델로 바꾸고, 코어 서브시스템(DeviceService, LinkService, FlowRuleService, IntentService, TopologyService)이 이 모델 위에서 동작한다. 애플리케이션은 어떤 프로토콜로 장비를 제어하는지 몰라도 된다.

#table(
  columns: (auto, 1fr),
  [계층], [역할과 예],
  [Northbound], [REST API, gRPC, CLI(Karaf 셸), GUI. 인텐트·플로·토폴로지 조회와 설정],
  [Core], [분산 스토어(Atomix), 마스터십, 토폴로지, 플로 규칙 관리, 인텐트 컴파일러],
  [Driver/Behaviour], [장비 모델별 동작 구현 — 예: `FlowRuleProgrammable`, `PortDiscovery`],
  [Pipeconf], [P4 장비용: p4info + 바이너리 + `Pipeliner`(논리 FlowObjective → 실제 테이블 매핑)],
  [Southbound Provider], [OpenFlow, P4Runtime, gNMI, NETCONF, PCEP, BGP-LS 프로토콜 구현],
)

애플리케이션은 보통 `FlowRule` 을 직접 쓰지 않고 *FlowObjective* 를 쓴다. "이 5-tuple을 포트 3으로 보내라"는 의도를 Forwarding/Filtering/Next 세 종류의 목적으로 표현하면, 장비별 `Pipeliner` 가 이를 그 장비의 실제 테이블 구조(OpenFlow OF-DPA의 VLAN·Termination MAC·Unicast Routing 테이블, 또는 P4 프로그램의 테이블)로 번역한다. 같은 앱이 서로 다른 ASIC 파이프라인 위에서 동작하는 비결이다.

*클러스터링.* ONOS 1.14(Owl, 2018)부터 클러스터 멤버십과 강한 일관성 저장소가 별도의 *Atomix* 클러스터로 분리됐다. Atomix는 Raft 합의로 분산 맵·락·카운터·리더 선출을 제공하고, ONOS 노드는 그 클라이언트가 된다. 장비마다 *마스터* ONOS 노드가 하나 정해져 그 장비에 대한 쓰기를 전담하며, 마스터 노드가 죽으면 Atomix의 리더 선출로 다른 노드가 마스터십을 넘겨받는다. 토폴로지처럼 자주 바뀌고 최종 일관성으로 충분한 상태는 가십 기반 *EventuallyConsistentMap* 에, 인텐트·마스터십처럼 정확성이 중요한 상태는 Raft 기반 *ConsistentMap* 에 둔다. CAP의 선택을 상태 종류별로 다르게 한 것이다.

```sh
# 3노드 Atomix + 3노드 ONOS 구성 확인
onos> nodes
id=10.0.0.11, address=10.0.0.11:9876, state=READY, version=2.7.0, updated=2h ago *
id=10.0.0.12, address=10.0.0.12:9876, state=READY, version=2.7.0, updated=2h ago
id=10.0.0.13, address=10.0.0.13:9876, state=READY, version=2.7.0, updated=2h ago
onos> masters
10.0.0.11: 4 devices
10.0.0.12: 4 devices
10.0.0.13: 4 devices
onos> balance-masters

# REST로 플로 규칙 추가(Northbound)
$ curl -u onos:rocks -X POST -H 'Content-Type: application/json' \
  http://10.0.0.11:8181/onos/v1/flows/of:0000000000000001 -d '{
    "priority": 40000, "isPermanent": true,
    "selector":  {"criteria": [{"type":"ETH_TYPE","ethType":"0x0800"},
                               {"type":"IPV4_DST","ip":"10.0.2.0/24"}]},
    "treatment": {"instructions": [{"type":"OUTPUT","port":"2"}]} }'
```

마스터십 배치는 장애 도메인 설계와 직결된다. Raft 클러스터는 과반이 살아 있어야 쓰기가 가능하므로 Atomix는 3대 또는 5대로 두고, 서로 다른 랙·전원에 분산한다. 2노드 클러스터는 한 대만 죽어도 과반을 잃어 *1노드보다 가용성이 낮다* 는 점이 자주 간과된다.

ONOS의 마지막 LTS 릴리스는 2022년 1월의 2.7.0(X-Wing)이며, 이후 ONF는 클라우드 네이티브 μONOS 실험과 SD-Fabric·SD-Core 같은 응용 프로젝트에 무게를 옮겼다. 신규 구축이라면 ONOS를 "현재 활발한 범용 플랫폼"보다는 *통신사 SDN 연구·참조 구현* 으로 보는 것이 현실적이다.

=== OpenDaylight: 모델 주도 컨트롤러

OpenDaylight(ODL)는 2013년 Linux Foundation에서 시작된 Java 기반 컨트롤러로, 오늘날에는 OpenFlow 컨트롤러라기보다 *YANG 모델 주도 자동화 플랫폼* 으로 쓰인다. 핵심은 *MD-SAL(Model-Driven Service Abstraction Layer)* 이다.

- 모든 데이터와 RPC는 YANG 모델로 정의되고, 빌드 시 YANG에서 Java 바인딩이 생성된다.
- 상태는 *데이터스토어* 에 트리로 저장된다. `config` 데이터스토어는 운영자가 원하는 상태(intended), `operational` 데이터스토어는 장비에서 관찰된 실제 상태다. 두 트리의 차이가 곧 "해야 할 일"이다.
- 애플리케이션은 데이터스토어의 특정 경로에 *DataTreeChangeListener* 를 걸어 변화에 반응한다. 이벤트 버스 대신 공유 데이터 트리로 모듈을 느슨하게 결합하는 구조다.
- 클러스터링은 Akka(최근 릴리스는 Apache Pekko 계열로 이전) 기반 Raft로 데이터스토어 샤드를 복제한다.

ODL에서 가장 널리 쓰이는 기능은 *NETCONF 남향 플러그인* 과 *RESTCONF 북향 API* 다. 장비를 NETCONF로 "마운트"하면 그 장비의 YANG 모델 전체가 ODL 데이터 트리의 하위로 붙고, 운영자는 RESTCONF로 장비 설정을 읽고 쓴다. 벤더가 다른 수백 대 장비를 하나의 REST 트리로 다루게 되는 셈이다.

```sh
# 1) NETCONF 장비 마운트 (RFC 8040 RESTCONF)
$ curl -u admin:admin -X PUT -H 'Content-Type: application/yang-data+json' \
  http://odl:8181/rests/data/network-topology:network-topology/topology=topology-netconf/node=pe1 \
  -d '{"node":[{"node-id":"pe1",
        "netconf-node-topology:host":"192.0.2.1",
        "netconf-node-topology:port":830,
        "netconf-node-topology:username":"netconf",
        "netconf-node-topology:password":"********",
        "netconf-node-topology:tcp-only":false}]}'

# 2) 연결 상태 확인: connecting → connected
$ curl -u admin:admin "http://odl:8181/rests/data/network-topology:network-topology/topology=topology-netconf/node=pe1?content=nonconfig" \
  | jq '.["network-topology:node"][0]["netconf-node-topology:connection-status"]'
"connected"

# 3) 마운트 지점 아래로 장비의 OpenConfig 인터페이스 설정 쓰기
$ curl -u admin:admin -X PATCH -H 'Content-Type: application/yang-data+json' \
  "http://odl:8181/rests/data/network-topology:network-topology/topology=topology-netconf/node=pe1/yang-ext:mount/openconfig-interfaces:interfaces/interface=Ethernet1/config" \
  -d '{"openconfig-interfaces:config":{"description":"to-P1","mtu":9100}}'
```

ODL은 6개월 주기로 원소 이름의 릴리스를 낸다(Scandium 2024.09, Titanium 2025.03, 그 뒤 Vanadium). 최근 릴리스는 Java 21을 요구하며, NETCONF/RESTCONF에 RFC 8639 구독 알림을 추가하고 gNMI 남향 플러그인을 통합하는 등 *모델 기반 관리 플랫폼* 으로서의 성격을 더 강화했다. 상용으로는 PANTHEON.tech의 lighty.io(ODL 코어를 경량 라이브러리로 재포장), 통신사 오케스트레이터(ONAP SDN-C)가 ODL을 내장한다.

#table(
  columns: (auto, 1fr, 1fr),
  [관점], [ONOS], [OpenDaylight],
  [출신·성격], [ONF, 통신사 SDN·패브릭 제어], [Linux Foundation, 모델 주도 자동화],
  [핵심 추상화], [Device/Flow/Intent, FlowObjective], [YANG 데이터 트리(MD-SAL)],
  [강한 남향], [OpenFlow, P4Runtime, gNMI], [NETCONF, BGP-LS, PCEP, OpenFlow],
  [클러스터], [Atomix(Raft) 외부 클러스터], [Akka/Pekko 기반 Raft 샤드],
  [대표 용도], [SD-Fabric, 연구망, 광 전송 제어], [멀티벤더 설정 자동화, SR-PCE, ONAP],
)

=== 망 업데이트의 일관성

SDN에서 경로를 바꾸려면 여러 스위치의 테이블을 수정해야 한다. 스위치마다 반영 시점이 다르면, 일부 패킷은 옛 규칙과 새 규칙이 섞인 경로를 지나며 루프나 블랙홀을 만난다. 이를 막는 기법이 *2단계 업데이트(two-phase update)* 다. 새 규칙을 버전 태그(예: VLAN ID)와 함께 모든 스위치에 먼저 설치하고, 마지막에 인그레스 스위치에서만 패킷에 새 태그를 붙이도록 바꾼다. 어떤 패킷도 옛 정책과 새 정책을 섞어서 겪지 않는다(per-packet consistency). OpenFlow 1.4의 *번들(bundle)* 은 한 스위치 안의 여러 변경을 원자적으로 커밋한다.

== P4: 데이터 평면 자체를 프로그래밍하다

=== 고정 기능 ASIC의 한계

OpenFlow는 "스위치가 이미 아는 헤더"만 매치할 수 있었다. VXLAN, GENEVE, SRv6, INT처럼 새 캡슐화가 나올 때마다 ASIC을 새로 만들어야 했고, 칩 개발 주기는 2\~3년이었다. 2014년 Pat Bosshart, Nick McKeown 등은 「P4: Programming Protocol-Independent Packet Processors」에서 세 가지 목표를 제시했다.

- *재구성 가능성* — 배포 후에도 패킷 처리 방식을 바꿀 수 있어야 한다.
- *프로토콜 독립성* — 스위치는 특정 헤더 형식에 묶이지 않는다.
- *타깃 독립성* — 같은 프로그램을 ASIC, FPGA, SmartNIC, 소프트웨어 스위치로 컴파일한다.

=== PISA 아키텍처

#fig("/figures/p03/ch21-pisa.svg", [PISA 파이프라인. 프로그래머블 파서 → 다단 매치-액션 → 트래픽 매니저 → Egress → 디파서], width: 95%)

PISA(Protocol Independent Switch Architecture)는 프로그래머블 파서, 여러 단계의 매치-액션 유닛(MAU), 트래픽 매니저, 디파서로 구성된다. 각 MAU 단계는 정해진 양의 SRAM(정확 매치), TCAM(삼진·최장 접두사 매치), ALU, 상태 레지스터를 가진다. 컴파일러는 P4 프로그램의 테이블을 이 자원에 배치하며, 단계 수와 메모리를 넘으면 컴파일이 실패한다. 그 대신 *한 번 컴파일되면 모든 패킷이 선 속도(line rate)로 처리* 된다는 보장이 있다. 반복문이 없고 패킷당 연산량이 제한된 이유가 여기에 있다.

Barefoot Networks의 *Tofino* 는 이 구조를 상용화한 첫 칩(6.5 Tbps, 후속 Tofino 2는 12.8 Tbps)이다. Intel이 2019년 Barefoot를 인수했지만 2023년 Tofino 차세대 개발을 중단했고, 이후 P4 생태계는 AMD Pensando DPU, NVIDIA BlueField, Intel IPU(E2000)처럼 *SmartNIC/DPU* 와 소프트웨어 타깃(BMv2, P4-DPDK, eBPF)으로 무게중심이 옮겨갔다. P4 언어와 P4Runtime 명세는 2024년 ONF에서 Linux Foundation 산하 프로젝트로 이관돼 계속 관리된다.

=== P4#sub[16] 프로그램 구조

P4#sub[16]의 v1model 아키텍처에서 프로그램은 파서, 체크섬 검증, Ingress, Egress, 체크섬 계산, 디파서 블록으로 나뉜다. 아래는 IPv4 최장 접두사 매치 포워딩의 핵심 부분이다.

```p4
header ethernet_t { bit<48> dst; bit<48> src; bit<16> etherType; }
header ipv4_t {
    bit<4> version; bit<4> ihl; bit<8> diffserv; bit<16> totalLen;
    bit<16> id; bit<3> flags; bit<13> fragOffset;
    bit<8> ttl; bit<8> protocol; bit<16> hdrChecksum;
    bit<32> srcAddr; bit<32> dstAddr;
}
struct headers_t { ethernet_t eth; ipv4_t ipv4; }

parser MyParser(packet_in pkt, out headers_t hdr,
                inout metadata_t meta, inout standard_metadata_t std) {
    state start {
        pkt.extract(hdr.eth);
        transition select(hdr.eth.etherType) {
            0x0800: parse_ipv4;
            default: accept;
        }
    }
    state parse_ipv4 { pkt.extract(hdr.ipv4); transition accept; }
}

control MyIngress(inout headers_t hdr, inout metadata_t meta,
                  inout standard_metadata_t std) {
    action drop() { mark_to_drop(std); }
    action forward(bit<48> dmac, bit<9> port) {
        hdr.eth.src = hdr.eth.dst;
        hdr.eth.dst = dmac;
        std.egress_spec = port;
        hdr.ipv4.ttl = hdr.ipv4.ttl - 1;
    }
    table ipv4_lpm {
        key = { hdr.ipv4.dstAddr: lpm; }
        actions = { forward; drop; }
        size = 16384;
        default_action = drop();
    }
    apply {
        if (hdr.ipv4.isValid() && hdr.ipv4.ttl > 1) { ipv4_lpm.apply(); }
        else { drop(); }
    }
}
```

주목할 점은 *테이블의 형태(키, 액션, 크기)* 만 프로그램에 있고 엔트리는 없다는 것이다. 엔트리는 런타임에 컨트롤러가 *P4Runtime*(gRPC + Protobuf) API로 쓴다. 컴파일러 `p4c` 는 타깃 바이너리와 함께 `p4info` 파일을 만들어, 컨트롤러가 테이블·액션의 ID와 타입을 알 수 있게 한다.

```sh
$ p4c --target bmv2 --arch v1model --p4runtime-files l3.p4info.txtpb l3.p4
$ simple_switch_grpc --no-p4 -i 1@veth1 -i 2@veth2 -- --grpc-server-addr 0.0.0.0:9559
```

=== P4Runtime으로 엔트리 쓰기

P4Runtime은 gRPC 서비스 하나(`P4Runtime`)로 정의된다. 핵심 RPC는 네 개다. `SetForwardingPipelineConfig` 로 컴파일된 바이너리와 p4info를 장비에 올리고, `Write` 로 테이블 엔트리·카운터·미터를 쓰고, `Read` 로 상태를 읽고, 양방향 스트림 `StreamChannel` 로 마스터십 중재(arbitration)와 패킷 입출력을 처리한다. 다중 컨트롤러 환경에서는 `election_id` 가 가장 큰 클라이언트만 쓰기 권한을 갖는다. OpenFlow의 역할 메시지보다 단순하고 명확한 모델이다.

```sh
# p4runtime-shell 로 BMv2 스위치에 엔트리 기록
$ python3 -m p4runtime_sh --grpc-addr 127.0.0.1:9559 --device-id 0 \
    --election-id 0,1 --config l3.p4info.txtpb,l3.json
P4Runtime sh >>> te = table_entry["MyIngress.ipv4_lpm"](action="MyIngress.forward")
P4Runtime sh >>> te.match["hdr.ipv4.dstAddr"] = "10.0.2.0/24"
P4Runtime sh >>> te.action["dmac"] = "00:00:00:00:02:02"
P4Runtime sh >>> te.action["port"] = "2"
P4Runtime sh >>> te.insert()
P4Runtime sh >>> table_entry["MyIngress.ipv4_lpm"].read(lambda e: print(e))
```

P4Runtime은 *무엇을 프로그래밍하는가* 를 다루고, 장비의 포트 속도·광모듈·카운터 같은 *운영 상태* 는 gNMI(OpenConfig)가, 장비 운영 작업(재부팅, 인증서 교체, OS 설치)은 gNOI가 다룬다. 이 세 가지를 묶어 ONF는 *Stratum* 이라는 얇은 스위치 OS를 만들었고, Google은 자사 데이터센터 일부를 이 조합으로 운영한다고 공개했다.

=== P4 심화: 파서 분기, 삼진 ACL, 카운터·미터·레지스터

앞의 L3 예제를 실제 스위치에 가까운 형태로 확장해 보자. VLAN 태그를 처리하는 파서, 삼진(ternary) 매치를 쓰는 ACL, 엔트리별 카운터, 포트별 미터, 플로 상태를 저장하는 레지스터를 추가한다.

```p4
#include <core.p4>
#include <v1model.p4>

const bit<16> TYPE_VLAN = 0x8100;
const bit<16> TYPE_IPV4 = 0x0800;

header vlan_t { bit<3> pcp; bit<1> dei; bit<12> vid; bit<16> etherType; }
header tcp_t  { bit<16> srcPort; bit<16> dstPort; bit<32> seq; bit<32> ack;
                bit<4> dataOffset; bit<4> res; bit<8> flags;
                bit<16> window; bit<16> csum; bit<16> urg; }
struct headers_t { ethernet_t eth; vlan_t vlan; ipv4_t ipv4; tcp_t tcp; }
struct metadata_t { bit<12> vrf; bit<32> flow_hash; }

parser MyParser(packet_in pkt, out headers_t hdr,
                inout metadata_t meta, inout standard_metadata_t std) {
    state start {
        pkt.extract(hdr.eth);
        transition select(hdr.eth.etherType) {
            TYPE_VLAN: parse_vlan;
            TYPE_IPV4: parse_ipv4;
            default:   accept;
        }
    }
    state parse_vlan {
        pkt.extract(hdr.vlan);
        transition select(hdr.vlan.etherType) {
            TYPE_IPV4: parse_ipv4;
            default:   accept;
        }
    }
    state parse_ipv4 {
        pkt.extract(hdr.ipv4);
        verify(hdr.ipv4.ihl == 5, error.Unsupported);   // 옵션 없는 헤더만
        transition select(hdr.ipv4.protocol) {
            6:       parse_tcp;
            default: accept;
        }
    }
    state parse_tcp { pkt.extract(hdr.tcp); transition accept; }
}

control MyIngress(inout headers_t hdr, inout metadata_t meta,
                  inout standard_metadata_t std) {
    direct_counter(CounterType.packets_and_bytes) acl_ctr;
    meter(512, MeterType.bytes) port_meter;
    register<bit<32>>(65536) syn_count;

    action drop() { mark_to_drop(std); }
    action permit() { acl_ctr.count(); }
    action deny()   { acl_ctr.count(); mark_to_drop(std); }

    table acl {
        key = {
            hdr.ipv4.srcAddr : ternary;
            hdr.ipv4.dstAddr : ternary;
            hdr.ipv4.protocol: ternary;
            hdr.tcp.dstPort  : range;
        }
        actions = { permit; deny; }
        counters = acl_ctr;
        size = 1024;
        default_action = permit();
    }

    action set_vrf(bit<12> vrf) { meta.vrf = vrf; }
    table vlan_to_vrf {
        key = { hdr.vlan.vid: exact; }
        actions = { set_vrf; NoAction; }
        size = 4096;
    }
    // ipv4_lpm 은 앞 예제와 같되 key 에 meta.vrf: exact 를 추가

    apply {
        if (!hdr.ipv4.isValid()) { drop(); return; }
        if (hdr.vlan.isValid()) { vlan_to_vrf.apply(); }
        acl.apply();

        // SYN 폭주 감시: 목적지 해시 버킷별 SYN 수를 레지스터에 누적
        if (hdr.tcp.isValid() && (hdr.tcp.flags & 0x02) != 0) {
            hash(meta.flow_hash, HashAlgorithm.crc32, (bit<32>)0,
                 { hdr.ipv4.dstAddr }, (bit<32>)65536);
            bit<32> c;
            syn_count.read(c, meta.flow_hash);
            syn_count.write(meta.flow_hash, c + 1);
        }

        bit<2> color;
        port_meter.execute_meter((bit<32>)std.ingress_port, color);
        if (color == 2) { drop(); return; }   // RED: 포트 속도 초과
        ipv4_lpm.apply();
    }
}

control MyComputeChecksum(inout headers_t hdr, inout metadata_t meta) {
    apply {
        update_checksum(hdr.ipv4.isValid(),
            { hdr.ipv4.version, hdr.ipv4.ihl, hdr.ipv4.diffserv,
              hdr.ipv4.totalLen, hdr.ipv4.id, hdr.ipv4.flags,
              hdr.ipv4.fragOffset, hdr.ipv4.ttl, hdr.ipv4.protocol,
              hdr.ipv4.srcAddr, hdr.ipv4.dstAddr },
            hdr.ipv4.hdrChecksum, HashAlgorithm.csum16);
    }
}

control MyDeparser(packet_out pkt, in headers_t hdr) {
    apply {   // 유효한 헤더만 이 순서대로 다시 직렬화된다
        pkt.emit(hdr.eth); pkt.emit(hdr.vlan);
        pkt.emit(hdr.ipv4); pkt.emit(hdr.tcp);
    }
}

V1Switch(MyParser(), MyVerifyChecksum(), MyIngress(),
         MyEgress(), MyComputeChecksum(), MyDeparser()) main;
```

몇 가지를 짚어 두자.

- *파서는 유한 상태 기계* 다. `transition select` 가 분기이고, 루프는 헤더 스택(예: MPLS 라벨 스택, `hdr.mpls.next`)으로만 제한적으로 허용된다. 하드웨어는 파서 상태 수와 추출 가능한 최대 바이트 수에 한계가 있다.
- *매치 종류* 는 `exact`(SRAM 해시), `lpm`, `ternary`·`range`(TCAM), `optional` 이 있다. TCAM은 SRAM보다 면적·전력이 수 배 비싸므로, ACL처럼 꼭 필요한 곳에만 쓰고 L2/호스트 경로는 `exact` 로 설계한다. `range` 매치는 하드웨어에서 여러 TCAM 엔트리로 확장되므로 엔트리 수 계산에 주의한다.
- *상태 객체* 세 가지 — `counter`(제어 평면이 읽는 통계), `meter`(RFC 2697/2698 컬러링), `register`(데이터 평면이 읽고 쓰는 배열) — 가 P4 응용의 핵심이다. 레지스터 덕분에 스위치 안에서 하트비트 감지, 해시 기반 heavy-hitter 탐지, 부하 분산 연결 테이블 같은 상태 기반 처리가 가능하다. 단, 한 패킷이 같은 레지스터에 접근할 수 있는 횟수와 위치(한 단계)가 제한된다.
- *디파서* 는 `emit` 순서대로 유효한 헤더만 다시 쓴다. VLAN 태그를 벗기려면 `hdr.vlan.setInvalid()` 한 줄이면 되고, 새 헤더(예: VXLAN·INT)를 붙이려면 `setValid()` 후 필드를 채운다. 캡슐화가 "헤더 유효 비트 조작"으로 단순화되는 것이 P4의 우아한 점이다.

=== v1model, PSA, TNA: 아키텍처 모델

P4#sub[16] 언어 자체는 타깃 중립이고, 파이프라인 블록의 구성과 외부 객체(extern)는 *아키텍처 모델* 이 정한다.

#table(
  columns: (auto, auto, 1fr),
  [모델], [타깃], [특징],
  [v1model], [BMv2, 교육·연구], [Ingress/Egress 각 1개, `standard_metadata`, 사실상의 학습용 표준],
  [PSA], [표준 명세], [P4.org Portable Switch Architecture. 인그레스·이그레스에 각자 파서·디파서, 명확한 패킷 경로(clone, resubmit, recirculate)],
  [PNA], [SmartNIC/DPU], [Portable NIC Architecture. 호스트↔망 양방향, 연결 추적·테이블 자동 추가(add-on-miss)],
  [TNA/T2NA], [Intel Tofino], [인그레스·이그레스가 각각 파서-제어-디파서를 가진 6개 블록. 내장 메타데이터, `Hash`, `Register`+`RegisterAction`, `Mirror`, `Digest`],
)

TNA에서 레지스터는 `RegisterAction` 이라는 작은 원자적 프로그램으로 읽기-수정-쓰기를 한 단계 안에 수행한다. v1model처럼 `read` 와 `write` 를 따로 호출하는 코드는 Tofino 컴파일러가 거부한다. 같은 알고리즘이라도 아키텍처 모델에 맞춰 다시 써야 한다는 뜻이며, "P4는 이식성이 있다"는 말은 *언어 수준* 에서만 참이다.

```p4
// TNA 스타일: SYN 카운트를 한 번의 원자적 연산으로 증가
Register<bit<32>, bit<16>>(65536) syn_count;
RegisterAction<bit<32>, bit<16>, bit<32>>(syn_count) inc_syn = {
    void apply(inout bit<32> v, out bit<32> rv) { v = v + 1; rv = v; }
};
// apply 블록에서
meta.syn = inc_syn.execute(meta.bucket);
if (meta.syn > THRESHOLD) { ig_dprsr_md.digest_type = 1; }  // 제어 평면에 알림
```

`Digest` 는 데이터 평면이 제어 평면에 작은 구조체(예: 새 MAC·포트, 공격 의심 목적지)를 비동기로 올려 보내는 메커니즘이다. 패킷 전체를 올리는 PACKET_IN보다 훨씬 가볍기 때문에, 학습 스위치나 이상 탐지를 "데이터 평면 감지 + 제어 평면 결정"으로 나누는 설계의 핵심 도구다.

=== P4Runtime 쓰기 흐름 자세히 보기

#fig("/figures/p03/ch21-p4runtime-flow.svg", [P4Runtime 세션 수립과 엔트리 쓰기 흐름. 중재 → 파이프라인 설치 → Write → 스트림을 통한 패킷·다이제스트 수신], width: 95%)

컨트롤러가 P4Runtime 장비를 처음 제어할 때의 순서는 다음과 같다.

+ *StreamChannel 열기와 중재* — 컨트롤러가 양방향 스트림을 열고 `MasterArbitrationUpdate{device_id, election_id}` 를 보낸다. 장비는 가장 높은 `election_id` 를 가진 클라이언트를 primary로 정하고, 모든 클라이언트에게 결과를 알린다. backup 클라이언트는 `Read` 만 할 수 있다. P4Runtime 1.4부터는 `role` 을 두어 테이블 범위별로 다른 primary를 둘 수 있다.
+ *파이프라인 설치* — `SetForwardingPipelineConfig(action=VERIFY_AND_COMMIT)` 로 p4info와 타깃 바이너리를 내려보낸다. 이미 같은 파이프라인이 돌고 있으면 `GetForwardingPipelineConfig` 로 쿠키를 비교해 생략한다. `RECONCILE_AND_COMMIT` 은 기존 엔트리를 보존한 채 프로그램을 교체하려는 시도로, 타깃 지원이 제한적이다.
+ *엔트리 쓰기* — `WriteRequest` 에 여러 `Update{type: INSERT|MODIFY|DELETE, entity}` 를 담는다. `atomicity` 필드로 `CONTINUE_ON_ERROR`(기본), `ROLLBACK_ON_ERROR`, `DATAPLANE_ATOMIC` 을 고른다. 마지막은 모든 변경이 한 순간에 반영됨을 보장하지만 지원하는 타깃이 드물다.
+ *오류 처리* — 실패는 gRPC 상태 `UNKNOWN` 과 함께 업데이트별 `p4.v1.Error` 목록으로 돌아온다. 예컨대 이미 있는 키를 INSERT하면 `ALREADY_EXISTS`, 테이블이 차면 `RESOURCE_EXHAUSTED` 다. 컨트롤러는 원하는 상태와 장비 상태를 `Read` 로 주기적으로 대조(reconcile)해야 한다.
+ *비동기 이벤트* — 같은 스트림으로 `PacketIn`(controller 포트로 보낸 패킷), `DigestList`, `IdleTimeoutNotification` 이 올라오고, 컨트롤러는 `PacketOut` 으로 패킷을 주입한다.

Protobuf 텍스트로 보면 한 번의 쓰기는 다음과 같다. 테이블과 액션은 이름이 아니라 *p4info가 부여한 32비트 ID* 로, 필드 값은 *정규화된 바이트 문자열* 로 전달된다.

```
device_id: 1
election_id { high: 0 low: 1 }
updates {
  type: INSERT
  entity { table_entry {
    table_id: 37375156            # MyIngress.ipv4_lpm
    match { field_id: 1  lpm { value: "\n\000\002\000" prefix_len: 24 } }
    action { action { action_id: 28792405     # MyIngress.forward
      params { param_id: 1 value: "\000\000\000\000\002\002" }
      params { param_id: 2 value: "\002" } } }
  } }
}
```

이 ID 체계 덕분에 컨트롤러는 프로그램이 바뀌어도 p4info만 다시 읽으면 되고, 문자열 파싱 없이 빠르게 대량의 엔트리를 쓸 수 있다. 반대로 p4info와 바이너리의 버전이 어긋나면 엉뚱한 테이블에 엔트리가 들어가므로, 파이프라인 쿠키를 배포 버전과 묶어 관리하는 것이 운영의 기본이다.

=== 인밴드 네트워크 텔레메트리(INT) 예제

INT는 P4가 가능하게 한 대표 응용이다. 출발 스위치(INT source)가 패킷에 INT 헤더를 붙이고, 경로상 스위치(transit)가 자기 ID·큐 깊이·홉 지연을 메타데이터로 추가하며, 마지막 스위치(sink)가 이를 떼어 수집기로 보낸다. 이렇게 하면 "이 패킷이 어느 스위치 큐에서 몇 µs 기다렸는가"를 패킷 단위로 알 수 있다. 다음은 transit 홉의 이그레스 코드 핵심이다.

```p4
header int_hop_t { bit<32> switch_id; bit<32> hop_latency; bit<24> q_depth; bit<8> q_id; }

control MyEgress(inout headers_t hdr, inout metadata_t meta,
                 inout standard_metadata_t std) {
    action add_int_hop(bit<32> sw_id) {
        hdr.int_hop.setValid();
        hdr.int_hop.switch_id   = sw_id;
        hdr.int_hop.hop_latency = (bit<32>)(std.egress_global_timestamp
                                          - std.ingress_global_timestamp);
        hdr.int_hop.q_depth     = (bit<24>)std.deq_qdepth;
        hdr.int_hop.q_id        = 0;
        hdr.int_shim.len        = hdr.int_shim.len + 4;   // 32비트 워드 단위
        hdr.ipv4.totalLen       = hdr.ipv4.totalLen + 16;
    }
    table int_transit { key = {} actions = { add_int_hop; } }
    apply { if (hdr.int_shim.isValid()) { int_transit.apply(); } }
}
```

모든 패킷에 INT를 붙이면 대역폭과 수집기 부하가 감당이 안 된다. 실무에서는 큐 깊이가 임계치를 넘거나 경로가 바뀐 플로만 보고하는 *INT-MX/Postcard 모드* 나, 이상 상황에만 패킷 사본을 미러링하는 방식을 쓴다. INT 명세(INT 2.1)는 P4.org Applications WG가 관리하며, IETF의 IOAM(RFC 9197)이 같은 목적의 표준 트랙이다.

=== 또 하나의 프로그래머블 데이터 평면: eBPF/XDP

ASIC이 아닌 서버에서도 데이터 평면 프로그래밍은 일상이 됐다. 리눅스 커널의 *eBPF* 는 검증기(verifier)가 안전성을 증명한 바이트코드를 커널 안 훅에 붙여 실행한다. *XDP* 는 NIC 드라이버가 패킷을 받자마자, 소켓 버퍼(sk_buff)를 만들기도 전에 eBPF 프로그램을 실행해 드롭·리다이렉트·전송을 결정한다. 코어당 수천만 pps 처리가 가능해 DDoS 필터(Cloudflare), L4 로드밸런서(Meta의 Katran), 쿠버네티스 CNI(Cilium)의 기반이 됐다.

#table(
  columns: (auto, 1fr, 1fr, 1fr),
  [비교], [OpenFlow], [P4 (ASIC)], [eBPF/XDP],
  [프로그래밍 대상], [테이블 엔트리], [파서·테이블 구조·액션], [임의 프로그램(검증된 범위)],
  [실행 위치], [스위치 ASIC/vSwitch], [스위치 ASIC, DPU, FPGA], [서버 커널, SmartNIC 오프로드],
  [성능 특성], [고정 기능 선 속도], [Tbps 선 속도 보장], [코어당 수 Mpps~수십 Mpps],
  [상태 유지], [카운터 정도], [레지스터(제한적)], [맵(해시·LRU·링버퍼)],
  [대표 사례], [OVS, Faucet], [Tofino 기반 LB, INT], [Katran, Cilium, DDoS 필터],
)

P4 커뮤니티는 eBPF 타깃(p4c-ebpf, P4-TC)도 제공하므로, 같은 P4 프로그램을 리눅스 TC 계층에 올리는 것도 가능하다. "데이터 평면을 코드로 정의한다"는 SDN의 두 번째 물결은 칩 종류를 가리지 않고 퍼지고 있다.

=== P4로 가능해진 것들

- *인밴드 네트워크 텔레메트리(INT)* — 각 스위치가 패킷 안에 자신의 ID, 큐 깊이, 체류 시간을 기록한다. 종단에서 이를 수집하면 "어느 홉의 큐가 몇 마이크로초 동안 막혔는지"를 패킷 단위로 볼 수 있다. 28장의 스트리밍 텔레메트리와 상호 보완적이다.
- *L4 로드밸런서* — 스위치 ASIC에서 VIP→DIP 매핑과 연결 일관성을 처리한다(SilkRoad, SIGCOMM 2017).
- *인네트워크 컴퓨팅* — NetCache(키-값 캐시), 분산 합의 가속, ML 집계(SwitchML) 같은 연구.
- *새 캡슐화의 빠른 도입* — SRv6 μSID, GTP-U 처리(5G UPF 가속) 등을 칩 교체 없이 추가.

== OpenFlow·P4 이후: SDN은 어디에 살아남았나

2010년대 중반 "모든 망이 OpenFlow 컨트롤러로 바뀔 것"이라는 기대는 실현되지 않았다. 범용 스위치의 테이블 크기 한계, 컨트롤러의 확장성 문제, 기존 운영 체계와의 단절이 걸림돌이었다. 그러나 SDN의 *원칙* 은 다른 형태로 업계 전반에 스며들었다.

#table(
  columns: (auto, 1fr),
  [영역], [살아남은 형태],
  [하이퍼스케일 WAN], [Google B4(2013), Microsoft SWAN — 중앙 TE 컨트롤러가 데이터센터 간 WAN 사용률을 70% 이상으로 끌어올림],
  [데이터센터 오버레이], [VMware NSX, OVN, 클라우드 VPC — 하이퍼바이저의 가상 스위치를 컨트롤러가 프로그래밍],
  [통신사 WAN], [PCE(PCEP) + Segment Routing(18장) — 분산 IGP는 유지하되 경로 선택만 중앙화],
  [캠퍼스·지점], [SD-Access, SD-WAN(22장) — 인텐트 기반 정책 컨트롤러],
  [장비 관리], [NETCONF/YANG, gNMI(28장) — CLI 대신 모델 기반 API],
  [오픈 NOS], [SONiC(SAI 기반), FBOSS — 화이트박스 스위치 위의 오픈소스 OS],
)

=== 사례 연구: Google B4

B4는 Google이 전 세계 데이터센터를 연결하기 위해 만든 사설 WAN으로, SIGCOMM 2013 논문으로 공개됐다. 당시 WAN 회선은 피크를 견디기 위해 평균 30\~40% 사용률로 운영하는 것이 상식이었다. Google은 트래픽의 상당 부분이 대용량 복제·백업처럼 지연에 둔감하고 우선순위를 매길 수 있다는 점에 주목했다.

B4의 구조는 세 층이다. 각 사이트에는 상용 칩 기반 자체 스위치와 OpenFlow 컨트롤러(Onix 기반) 클러스터가 있고, 사이트 내부 라우팅은 Quagga 기반 BGP/IS-IS가 그대로 돈다. 그 위에서 *중앙 TE 서버* 가 애플리케이션별 대역폭 요구와 우선순위를 받아 전역 최적화(max-min fairness)를 수행하고, 사이트 간 터널과 가중치를 각 사이트 컨트롤러에 내려 준다. 결과적으로 B4는 링크 사용률을 거의 100%에 가깝게 끌어올렸다. 우선순위가 낮은 트래픽이 남는 용량을 채우고, 장애나 혼잡 시에는 먼저 밀려나는 구조이기에 가능했다.

이후 논문(B4 and After, SIGCOMM 2018)은 사이트 수와 트래픽이 늘면서 겪은 문제를 솔직하게 기록했다. 단일 TE 계산의 규모 한계, 대형 사이트 하나가 장애 도메인이 되는 문제, 터널 수 폭증 등이다. Google은 사이트를 *슈퍼노드* 로 나누는 계층형 토폴로지와 계층형 TE로 이를 풀었다. 교훈은 명확하다. 중앙 집중 최적화는 큰 효율을 주지만, *장애 도메인 분할과 점진적 확장 설계* 가 처음부터 들어가 있어야 한다.

Microsoft의 SWAN, Meta의 Express Backbone(EBB)도 같은 방향이다. EBB는 각 노드에서 Open/R(자체 IGP)이 기본 연결을 유지하고, 중앙 컨트롤러가 MPLS 세그먼트 라우팅 기반 LSP를 계산해 내려 보내는 하이브리드 구조를 택했다.

즉 오늘날의 SDN은 "모든 패킷 결정을 컨트롤러가 내린다"가 아니라 *"분산 프로토콜이 기본 연결성과 빠른 장애 복구를 맡고, 중앙 소프트웨어가 최적화·정책·자동화를 맡는다"* 는 하이브리드 모델이다. Google B4조차 각 사이트 안에서는 BGP·IS-IS를 유지하고, 컨트롤러는 사이트 간 TE만 결정한다.

=== 인텐트 기반 네트워킹

인텐트 기반 네트워킹(IBN)은 운영자가 "무엇을" 원하는지(예: "재무 부서 단말은 ERP 서버에만 접근")를 선언하면, 시스템이 이를 장비별 설정으로 번역·배포하고, 실제 상태가 의도와 일치하는지 지속적으로 *검증* 한다. 검증 부분이 핵심이다. 설정 파일을 파싱해 모든 가능한 패킷 경로를 수학적으로 모델링하는 *네트워크 검증* 도구(Batfish, Forward Networks, AWS의 Zelkova·Tiros)는 변경 전에 "이 ACL 수정으로 인터넷에서 DB 서브넷에 도달 가능해지는가?"를 증명한다.

```python
# Batfish(pybatfish)로 변경 전 도달성 검증 예
from pybatfish.client.session import Session
bf = Session(host="localhost")
bf.init_snapshot("snapshots/after_change", name="after")
ans = bf.q.reachability(
    pathConstraints={"startLocation": "@enter(edge-fw[outside])"},
    headers={"dstIps": "10.50.0.0/16", "applications": ["ssh"]},
    actions="SUCCESS").answer().frame()
assert ans.empty, "외부에서 DB 서브넷 SSH 도달 가능 — 배포 중단"
```

#note("SDN과 AI 운영")[
  2024년 이후 각 벤더는 LLM 기반 "네트워크 코파일럿"을 내놓고 있다. 자연어 의도를 설정으로 번역하는 작업은 LLM이 잘하지만, 결과의 정확성은 보장하지 않는다. 실무에서는 *LLM이 초안을 만들고, Batfish 같은 형식 검증기와 스테이징 랩이 통과시킨 것만 배포* 하는 파이프라인이 권장된다. 컨트롤러 API에 AI 에이전트를 직접 연결할 때는 쓰기 권한 범위를 최소화해야 한다.
]

#practice("통신사·연구망의 SDN 도입 흐름")[
  국내에서는 KT·SK텔레콤·LG유플러스가 2010년대 중반부터 ONOS·OpenDaylight 기반 실증과 자체 SDN 오케스트레이터를 발표해 왔고, 국가 연구망 KREONET은 KREONET-S라는 이름으로 SD-WAN·SDN 기반 연구 인프라를 운영해 왔다(KISTI 공개 자료). 공개 발표에서 반복되는 교훈은 비슷하다.

  - 첫째, *그린필드부터* 시작한다. 기존 MPLS 코어를 한 번에 OpenFlow로 교체한 사례는 드물고, 데이터센터 오버레이·연구망·신규 서비스 영역에서 먼저 성공했다.
  - 둘째, *컨트롤러가 죽어도 망은 살아야* 한다. 성공한 구조는 대부분 분산 프로토콜을 남겨 두고 컨트롤러는 최적화 계층으로 썼다.
  - 셋째, 운영 조직이 CLI에서 API·Git·CI로 일하는 방식을 바꾸지 않으면 SDN은 "GUI가 달린 장비 관리 도구"에 머문다.
]

== SDN의 보안

#security("컨트롤러는 망의 심장이자 최대 공격 표면")[
  SDN은 수천 대 장비의 제어권을 한 소프트웨어에 모은다. 컨트롤러가 탈취되면 공격자는 모든 트래픽을 미러링·우회·차단할 수 있다. 방어 원칙은 다음과 같다.

  - *Southbound 채널 암호화와 상호 인증*: OpenFlow·P4Runtime·gNMI 모두 TLS(mTLS)를 지원하지만 기본값이 평문인 구현이 많다. 장비 인증서는 사설 PKI로 발급하고 자동 갱신한다.
  - *관리망 분리*: 컨트롤러와 스위치의 제어 채널은 별도 OOB 망 또는 전용 VRF로 격리한다.
  - *PACKET_IN 폭주 방어*: 테이블 미스 트래픽을 컨트롤러로 올리는 리액티브 구조는 DoS에 취약하다. 스위치 측 미터로 PACKET_IN 속도를 제한하고, 가능한 한 프로액티브로 설치한다.
  - *Northbound API 권한 분리*: 애플리케이션별 RBAC, 감사 로그, 변경 승인 워크플로를 둔다. 하나의 앱 버그가 전체 플로 테이블을 지우지 못하도록 쓰기 범위를 제한한다.
  - *토폴로지 오염 방지*: LLDP 위조로 가짜 링크를 주입하는 공격(TopoGuard 연구)에 대비해 LLDP 메시지에 서명·HMAC을 붙이고 포트 역할을 고정한다.
  - *변경 전 검증*: 모든 정책 변경을 형식 검증기로 확인하고, 롤백 가능한 2단계 업데이트로 배포한다.
]

== 요약

- SDN은 제어 평면과 데이터 평면 사이의 경계를 표준 API로 끌어내, 논리적으로 집중된 소프트웨어가 망을 프로그래밍하게 한 패러다임이다.
- OpenFlow는 매치-액션 플로 테이블을 표준화했고, 1.3이 사실상의 표준 버전이다. OVS는 오늘날에도 가상화 환경의 핵심이다.
- 컨트롤러는 클러스터로 분산 구현되며, 일관성 있는 망 업데이트(2단계 업데이트, 번들)가 중요하다.
- P4는 데이터 평면이 어떤 헤더를 어떻게 처리할지까지 프로그래밍하게 했다. PISA 구조는 선 속도를 보장하는 대신 연산을 제한한다.
- 순수 OpenFlow 망은 소수지만, SDN의 원칙은 하이퍼스케일 WAN TE, 클라우드 VPC, SR-PCE, SD-WAN, 모델 기반 관리, 인텐트 검증으로 업계 전반에 정착했다.
- 컨트롤러와 그 API는 최고 가치의 공격 대상이므로 mTLS, 관리망 분리, RBAC, 변경 검증이 필수다.

#exercises(
  [OVS에서 `fail-mode=secure` 와 `standalone` 의 동작 차이를 설명하고, 금융망 내부 구간과 게스트 Wi-Fi 구간에 각각 어떤 값을 선택하겠는지 근거와 함께 제시하라.],
  [두 스위치 경로를 A→B→C에서 A→D→C로 바꿀 때, 스위치별 업데이트 순서가 잘못되면 어떤 루프나 블랙홀이 생길 수 있는지 그림으로 설명하고, 2단계 업데이트가 이를 어떻게 막는지 서술하라.],
  [위 P4 프로그램에 IPv4 헤더 체크섬 재계산과 ACL 테이블(출발지 /24 차단)을 추가하라. ACL 테이블은 Ingress의 어느 위치에 두는 것이 적절한가?],
  [PISA 구조에서 반복문과 가변 길이 연산이 허용되지 않는 이유를 선 속도 보장 관점에서 설명하라.],
  [Google B4가 사이트 내부에서는 분산 라우팅 프로토콜을 유지한 이유를 장애 도메인과 수렴 시간 관점에서 논하라.],
  [SDN 컨트롤러가 탈취됐다고 가정하고, 탐지 지표 세 가지와 피해 범위를 줄이기 위한 설계 원칙 세 가지를 제시하라.],
  [OVS에서 `ct()` 액션을 써서 "내부(포트 1)에서 시작한 TCP 연결의 응답만 외부(포트 2)에서 허용"하는 플로 4개를 작성하고, `ofproto/trace` 로 SYN과 SYN-ACK의 경로를 각각 확인하는 절차를 서술하라.],
  [ONOS에서 Atomix 클러스터를 2노드와 3노드로 구성했을 때 한 노드 장애 시 각각 어떤 동작을 하는지 Raft 과반 규칙으로 설명하라.],
  [OpenDaylight의 config 데이터스토어와 operational 데이터스토어가 어긋나는 상황 세 가지를 들고, 각 경우 컨트롤러가 취해야 할 동작을 제시하라.],
  [본문의 v1model SYN 카운터 코드를 TNA의 `RegisterAction` 으로 옮길 때 바뀌어야 하는 점을 정리하고, 임계치 초과 시 `Digest` 로 무엇을 올려 보낼지 구조체를 설계하라.],
  [P4Runtime `WriteRequest` 의 세 가지 atomicity 모드를 비교하고, 경로 1만 개를 교체하는 작업에서 각각 어떤 위험이 있는지 논하라.],
)
