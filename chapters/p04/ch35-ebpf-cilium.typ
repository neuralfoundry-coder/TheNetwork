#import "/style/theme.typ": *

= eBPF와 Cilium

#intro[
  - 커널을 다시 컴파일하지 않고 안전하게 프로그래밍하는 eBPF의 구조: 바이트코드, 검증기(verifier), JIT, 맵, 헬퍼와 kfunc
  - 네트워크 훅의 계층: XDP, tc/tcx, netkit, cgroup 소켓 훅, sockops — 각각 언제 무엇을 할 수 있는가
  - Cilium 데이터 경로: kube-proxy 대체, 아이덴티티 기반 정책, 투명 암호화, BGP, Cluster Mesh
  - 관측과 보안: Hubble 흐름 가시성, Tetragon 런타임 강제
  - 하이퍼스케일 사례: Meta Katran, Cloudflare의 XDP DDoS 방어, Google GKE Dataplane V2
  - eBPF 자체가 공격면이 될 때의 방어 수칙
]

== 커널 안의 작은 가상 머신

1992년 Steven McCanne과 Van Jacobson은 USENIX 논문 「The BSD Packet Filter: A New Architecture for User-level Packet Capture」에서 `tcpdump`가 패킷을 모두 사용자 공간으로 복사하지 않고 커널 안에서 걸러내는 방법을 제시했다. 필터 식을 누산기 두 개짜리 작은 가상 머신의 명령어로 컴파일해 커널에 넘기면, 커널은 패킷마다 그 프로그램을 돌려 통과 여부만 판단한다. 이것이 오늘날 *classic BPF(cBPF)* 다. `tcpdump -d 'tcp port 443'`을 실행하면 지금도 그 명령어 목록을 볼 수 있다.

2014년 Alexei Starovoitov가 Linux 3.18에 넣은 *extended BPF(eBPF)* 는 이름만 이어받았을 뿐 사실상 새로운 설계다. 64비트 레지스터 11개(R0–R10), 512바이트 스택, x86-64·arm64 등에 거의 1:1로 대응하는 명령어 집합을 갖춰 JIT 컴파일러가 네이티브 코드로 쉽게 바꿀 수 있다. 무엇보다 패킷 필터를 넘어 커널의 거의 모든 지점 — 네트워크 드라이버, 트래픽 제어, 소켓, 시스템 콜, 함수 진입점(kprobe/fentry), 트레이스포인트, LSM 훅 — 에 프로그램을 붙일 수 있게 됐다. Brendan Gregg가 "eBPF는 리눅스 커널에 자바스크립트 같은 것을 준다"고 표현한 이유다. 브라우저가 HTML을 정적으로 그리는 데서 벗어나 스크립트로 동작을 바꾸듯, 커널도 고정된 정책 대신 적재된 프로그램으로 동작을 바꾼다.

2021년에는 Linux Foundation 산하에 *eBPF Foundation* 이 출범했고(창립 회원 Meta, Google, Isovalent, Microsoft, Netflix), Microsoft는 Windows용 구현(eBPF for Windows)을 공개했다. 2024년 IETF는 BPF 명령어 집합을 *RFC 9669* 로 표준화했다. 커널 한 구현의 내부 사정이던 것이 이제 공개 명세를 가진 실행 환경이 된 셈이다.

=== 프로그램의 일생

eBPF 프로그램이 실행되기까지의 경로는 다음과 같다.

+ *작성과 컴파일*: 보통 제한된 C(또는 Rust의 Aya, Go의 cilium/ebpf 생성기)로 작성하고 `clang -target bpf`로 ELF 오브젝트를 만든다.
+ *적재*: 로더(libbpf, cilium/ebpf, Aya)가 `bpf(BPF_PROG_LOAD, …)` 시스템 콜로 바이트코드를 커널에 넘긴다. 이때 *BTF(BPF Type Format)* 정보와 *CO-RE(Compile Once – Run Everywhere)* 재배치 기록이 함께 넘어가, 커널 버전마다 다른 구조체 필드 오프셋을 적재 시점에 맞춰 고친다.
+ *검증*: 검증기가 프로그램을 정적으로 분석해 안전성을 증명하지 못하면 적재를 거부한다.
+ *JIT*: 검증을 통과하면 네이티브 기계어로 컴파일된다(`net.core.bpf_jit_enable=1`, 대부분 배포판의 기본값이며 `CONFIG_BPF_JIT_ALWAYS_ON`이면 인터프리터 자체가 없다).
+ *부착(attach)*: 프로그램 타입에 맞는 훅에 연결한다. 최신 커널은 *BPF link* 라는 파일 디스크립터 객체로 부착 관계를 표현해, 로더 프로세스가 죽어도 핀(pin)된 링크가 남아 있는 한 프로그램이 계속 돈다.
+ *통신*: 프로그램과 사용자 공간은 *맵(map)* 을 통해 상태를 주고받는다.

=== 검증기: 안전성의 근거

커널 모듈은 무엇이든 할 수 있으므로 버그 하나가 커널 패닉으로 이어진다. eBPF가 운영 환경에서 받아들여진 결정적 이유는 *검증기* 가 적재 전에 다음을 보장하기 때문이다.

#table(
  columns: (auto, 1fr),
  [검사 항목], [내용],
  [종료성], [모든 경로가 유한한 단계 안에 끝난다. 5.3 이전에는 역방향 점프(루프)를 금지했고, 이후 경계가 증명되는 루프, `bpf_loop()` 헬퍼(5.17), 오픈코드 반복자(6.4)를 허용한다.],
  [메모리 안전], [모든 포인터 역참조 전에 범위 검사가 있어야 한다. 패킷 포인터는 `data + off < data_end` 비교를 먼저 해야 접근을 허용한다.],
  [초기화], [초기화되지 않은 레지스터·스택을 읽지 못한다.],
  [타입 추적], [레지스터마다 "스칼라", "맵 값 포인터", "패킷 포인터", "NULL일 수 있는 포인터" 등 타입과 값 범위를 추적한다.],
  [호출 제한], [허용된 헬퍼·kfunc만 호출할 수 있고, 프로그램 타입마다 허용 목록이 다르다.],
  [복잡도 한도], [검증 시 탐색하는 명령어 수가 100만 개(특권 프로그램 기준)를 넘으면 거부한다.],
)

검증기는 프로그램의 모든 경로를 기호적으로 실행(symbolic execution)하며, 같은 상태에 다시 도달하면 탐색을 가지치기(state pruning)한다. 개발자가 가장 자주 만나는 오류는 "invalid access to packet"과 "R1 invalid mem access 'map_value_or_null'"이다. 앞의 것은 경계 검사가 빠졌다는 뜻이고, 뒤의 것은 `bpf_map_lookup_elem()`의 반환값이 NULL일 수 있는데 검사 없이 역참조했다는 뜻이다. 다음 XDP 프로그램은 이 두 규칙을 지킨 최소 예다.

```c
// xdp_drop_udp_port.c — 특정 UDP 목적지 포트를 XDP에서 차단하고 개수를 센다
#include <linux/bpf.h>
#include <linux/if_ether.h>
#include <linux/ip.h>
#include <linux/udp.h>
#include <bpf/bpf_helpers.h>
#include <bpf/bpf_endian.h>

struct {
    __uint(type, BPF_MAP_TYPE_PERCPU_ARRAY);
    __uint(max_entries, 1);
    __type(key, __u32);
    __type(value, __u64);
} drops SEC(".maps");

SEC("xdp")
int drop_udp_11211(struct xdp_md *ctx)
{
    void *data = (void *)(long)ctx->data;
    void *end  = (void *)(long)ctx->data_end;

    struct ethhdr *eth = data;
    if ((void *)(eth + 1) > end) return XDP_PASS;          // 경계 검사 1
    if (eth->h_proto != bpf_htons(ETH_P_IP)) return XDP_PASS;

    struct iphdr *ip = (void *)(eth + 1);
    if ((void *)(ip + 1) > end) return XDP_PASS;           // 경계 검사 2
    if (ip->protocol != IPPROTO_UDP) return XDP_PASS;

    struct udphdr *udp = (void *)ip + ip->ihl * 4;
    if ((void *)(udp + 1) > end) return XDP_PASS;          // 경계 검사 3

    if (udp->dest == bpf_htons(11211)) {                   // memcached 반사 공격
        __u32 k = 0;
        __u64 *cnt = bpf_map_lookup_elem(&drops, &k);
        if (cnt) (*cnt)++;                                  // NULL 검사 필수
        return XDP_DROP;
    }
    return XDP_PASS;
}
char LICENSE[] SEC("license") = "GPL";
```

```sh
$ clang -O2 -g -target bpf -c xdp_drop_udp_port.c -o xdp.o
$ sudo ip link set dev eth0 xdpgeneric obj xdp.o sec xdp   # 시험은 generic, 운영은 xdpdrv
$ sudo bpftool prog show name drop_udp_11211
$ sudo bpftool map dump name drops                         # CPU별 카운터
```

`ip->ihl * 4`처럼 가변 길이를 더한 포인터도 검증기는 범위를 추적한다. `ihl`은 4비트 필드이므로 최대 60바이트임을 알고, 그 뒤에 다시 `end`와 비교했기 때문에 통과한다.

검증기가 만능은 아니다. 검증기 자체의 버그는 곧 커널 권한 상승 취약점이다. CVE-2021-3490(ALU32 경계 추적 오류), CVE-2021-31440, CVE-2022-23222(포인터 산술 타입 혼동) 등은 모두 비특권 사용자가 BPF 프로그램을 적재해 커널 메모리를 읽고 쓸 수 있게 했다. 그래서 주요 배포판은 `kernel.unprivileged_bpf_disabled`의 기본값을 2(비특권 적재 금지, 관리자가 해제 가능)로 바꿨고, 운영 환경의 eBPF는 사실상 `CAP_BPF`(5.8에서 분리) 이상의 권한을 가진 에이전트만 다룬다. 이 내용은 장 끝의 보안 상자에서 다시 정리한다.

=== 맵: 상태와 통신

eBPF 프로그램은 호출마다 스택이 사라지므로 상태를 유지하려면 맵을 써야 한다. 맵은 커널이 관리하는 키–값 저장소로, 여러 프로그램과 사용자 공간 프로세스가 파일 디스크립터나 bpffs(`/sys/fs/bpf`)의 핀 경로로 공유한다.

#table(
  columns: (auto, 1fr, auto),
  [맵 타입], [특징], [네트워킹 용례],
  [HASH / LRU_HASH], [일반 해시. LRU는 가득 차면 오래된 항목을 밀어낸다.], [연결 추적(conntrack), NAT 테이블],
  [ARRAY / PERCPU_ARRAY], [정수 인덱스, 사전 할당. PERCPU는 CPU마다 사본을 둬 락이 없다.], [통계 카운터, 설정 값],
  [LPM_TRIE], [최장 접두사 일치 검색.], [CIDR 정책, IP→아이덴티티 캐시],
  [PROG_ARRAY], [다른 BPF 프로그램을 담아 tail call로 점프한다.], [파이프라인 분할(검증 한도 회피)],
  [DEVMAP / CPUMAP / XSKMAP], [XDP 리다이렉트 대상(장치·CPU·AF_XDP 소켓).], [XDP 포워딩, 사용자 공간 고속 수신],
  [SOCKMAP / SOCKHASH], [소켓 참조를 담는다.], [같은 노드 소켓 간 단락(short-circuit)],
  [RINGBUF], [다중 생산자–단일 소비자 링 버퍼(5.8).], [이벤트·흐름 로그 전달],
)

맵의 크기는 생성 시 고정되고 메모리는 커널 측(memcg 회계 대상)에 잡힌다. Cilium이 노드마다 수십만 항목의 conntrack 맵을 미리 할당하는 이유이며, 맵이 가득 차면 새 연결이 실패하므로 `bpf-ct-global-tcp-max` 같은 설정을 노드 규모에 맞게 키워야 한다. 운영 중 "간헐적으로 새 연결만 실패한다"는 증상의 상당수가 이 맵 포화다.

=== 헬퍼, kfunc, tail call

프로그램은 임의의 커널 함수를 부를 수 없고, 커널이 공개한 *헬퍼 함수* (`bpf_map_lookup_elem`, `bpf_redirect`, `bpf_fib_lookup`, `bpf_skb_store_bytes`, `bpf_ktime_get_ns` 등)만 호출할 수 있다. 헬퍼는 UAPI로 고정돼 하위 호환이 보장되지만 추가가 느리다. 그래서 6.x 커널부터는 BTF로 서명이 기술된 일반 커널 함수를 노출하는 *kfunc* 방식이 주류가 됐다. kfunc는 안정 ABI가 아니라는 점이 다르다. 커널 버전이 바뀌면 사라지거나 바뀔 수 있으므로 CO-RE와 기능 탐지(feature probe)로 대응한다.

한 프로그램의 크기와 복잡도에는 한도가 있으므로, 큰 데이터 경로는 여러 프로그램으로 쪼개 `bpf_tail_call()`로 이어 붙인다. tail call은 현재 스택을 버리고 다른 프로그램으로 점프하며 최대 33단계까지 연결된다. Cilium의 데이터 경로가 바로 이런 tail call 파이프라인이다.

== 네트워크 훅의 지도

eBPF 네트워킹의 핵심은 "어디에 붙이느냐"다. 패킷이 NIC에서 애플리케이션 소켓까지 올라가는 동안 여러 지점에 프로그램을 걸 수 있고, 지점마다 볼 수 있는 정보, 할 수 있는 동작, 비용이 다르다.

#fig("/figures/p04/ch35-hooks.svg", [리눅스 네트워크 스택의 주요 eBPF 훅. 아래로 갈수록 이르고 빠르지만 볼 수 있는 맥락이 적다], width: 92%)

=== XDP: 드라이버 안의 첫 관문

*XDP(eXpress Data Path)* 는 NIC 드라이버가 수신 링에서 패킷을 꺼낸 직후, 커널이 `sk_buff` 구조체를 할당하기도 전에 실행된다. 2018년 CoNEXT 논문 「The eXpress Data Path: Fast Programmable Packet Processing in the Operating System Kernel」(Høiland-Jørgensen 외)은 단일 코어에서 패킷 드롭 약 2,400만 pps, 코어 수에 따라 선형에 가깝게 확장되는 결과를 보고했다. DPDK처럼 NIC를 커널에서 떼어내지 않고도 그에 근접한 성능을 내며, 처리하지 않은 패킷은 그대로 일반 스택으로 넘긴다는 점이 장점이다.

XDP 프로그램의 반환값은 다섯 가지다.

#table(
  columns: (auto, 1fr),
  [반환값], [의미],
  [`XDP_DROP`], [즉시 폐기. DDoS 방어의 핵심.],
  [`XDP_PASS`], [일반 네트워크 스택으로 넘긴다.],
  [`XDP_TX`], [받은 NIC로 바로 되돌려 보낸다(헤더를 고친 뒤). L4 로드밸런서가 사용.],
  [`XDP_REDIRECT`], [다른 NIC, 다른 CPU, AF_XDP 소켓으로 보낸다.],
  [`XDP_ABORTED`], [오류. 폐기하고 트레이스포인트에 기록.],
)

부착 모드는 세 가지다. *네이티브(driver)* 모드는 드라이버가 XDP를 지원해야 하며(mlx5, ice, i40e, ena, virtio_net 등) 성능이 가장 좋다. *generic* 모드는 `sk_buff` 할당 후에 돌기 때문에 기능 시험용이다. *offload* 모드는 Netronome 같은 SmartNIC 위에서 실행되지만 지원 장비가 드물다. XDP는 기본적으로 수신 경로 전용이며, 송신 쪽 처리는 tc 훅에서 한다.

#fig("/figures/p04/ch35-xdp-actions.svg", [XDP 프로그램의 다섯 가지 판정. sk_buff를 만들기 전에 결정하므로 DROP·TX·REDIRECT는 일반 스택 비용을 전혀 치르지 않는다], width: 94%)

=== 직접 써 보는 XDP 필터

개념을 손에 익히는 가장 빠른 방법은 작은 프로그램을 직접 적재해 보는 것이다. 아래는 차단 목록 맵에 들어 있는 출발지 IPv4 주소의 패킷을 버리고, 버린 개수를 CPU별 카운터에 세는 최소 예제다. 실제 운영 필터(Cloudflare L4Drop, Katran의 앞단)도 뼈대는 같다.

```c
// xdp_block.c — clang -O2 -g -target bpf -c xdp_block.c -o xdp_block.o
#include <linux/bpf.h>
#include <linux/if_ether.h>
#include <linux/ip.h>
#include <bpf/bpf_helpers.h>
#include <bpf/bpf_endian.h>

struct {
    __uint(type, BPF_MAP_TYPE_LPM_TRIE);      // CIDR 단위 차단
    __uint(max_entries, 65536);
    __uint(map_flags, BPF_F_NO_PREALLOC);
    __type(key, struct { __u32 prefixlen; __u32 addr; });
    __type(value, __u8);
} blocklist SEC(".maps");

struct {
    __uint(type, BPF_MAP_TYPE_PERCPU_ARRAY);  // 잠금 없는 CPU별 카운터
    __uint(max_entries, 1);
    __type(key, __u32);
    __type(value, __u64);
} drops SEC(".maps");

SEC("xdp")
int xdp_block(struct xdp_md *ctx)
{
    void *data = (void *)(long)ctx->data;
    void *end  = (void *)(long)ctx->data_end;
    struct ethhdr *eth = data;
    if ((void *)(eth + 1) > end) return XDP_PASS;          // 검증기가 요구하는 경계 검사
    if (eth->h_proto != bpf_htons(ETH_P_IP)) return XDP_PASS;
    struct iphdr *ip = (void *)(eth + 1);
    if ((void *)(ip + 1) > end) return XDP_PASS;

    struct { __u32 prefixlen; __u32 addr; } key = { 32, ip->saddr };
    if (bpf_map_lookup_elem(&blocklist, &key)) {
        __u32 z = 0; __u64 *c = bpf_map_lookup_elem(&drops, &z);
        if (c) (*c)++;
        return XDP_DROP;
    }
    return XDP_PASS;
}
char LICENSE[] SEC("license") = "GPL";
```

경계 검사(`(void *)(eth + 1) > end`)를 하나라도 빼면 검증기가 "invalid access to packet" 오류와 함께 적재를 거부한다. 앞 절에서 본 검증기가 실제로 어떻게 안전성을 강제하는지 체감할 수 있는 지점이다. 적재와 맵 조작은 `ip`와 `bpftool`로 충분하다.

```sh
# 네이티브 모드로 부착 (드라이버 미지원이면 실패 — xdpgeneric 으로 시험)
$ sudo ip link set dev eth0 xdpdrv obj xdp_block.o sec xdp
$ sudo bpftool map show | grep -E 'blocklist|drops'
41: lpm_trie  name blocklist  flags 0x1  key 8B  value 1B  max_entries 65536
42: percpu_array  name drops  flags 0x0  key 4B  value 8B  max_entries 1

# 203.0.113.0/24 차단: key = prefixlen(32bit LE) + 주소(네트워크 바이트 순서)
$ sudo bpftool map update id 41 key 24 0 0 0 203 0 113 0 value 1
$ sudo bpftool map dump id 42          # CPU별 드롭 수
[{ "key": 0, "values": [{ "cpu": 0, "value": 18211 }, { "cpu": 1, "value": 17940 }, ...] }]

# 해제
$ sudo ip link set dev eth0 xdpdrv off
```

이 예제는 운영에 쓰기엔 몇 가지가 빠져 있다. VLAN 태그와 IPv6, IP 옵션을 처리하지 않고, 차단 목록을 갱신하는 제어 프로그램도 없다. 실제 시스템은 libbpf의 *CO-RE(Compile Once – Run Everywhere)* 와 BTF로 커널 버전 간 이식성을 확보하고, 사용자 공간 데몬이 탐지 결과에 따라 맵을 갱신한다. 프로그램 교체는 맵을 고정(pin, `/sys/fs/bpf/…`)해 둔 채 새 프로그램만 원자적으로 바꿔 끼워 상태를 잃지 않게 한다.


=== tc와 tcx: sk_buff 위의 범용 훅

tc(traffic control) 계층의 `clsact` qdisc에 붙는 BPF 프로그램은 수신(ingress)과 송신(egress) 양쪽에서 `sk_buff`를 보고 수정할 수 있다. 캡슐화·역캡슐화, NAT, 표시(mark), 리다이렉트 등 거의 모든 데이터 경로 기능이 가능해 Cilium, Calico eBPF 모드 등이 이 훅을 주력으로 써 왔다.

문제는 관리 방식이었다. 기존 tc BPF는 netlink 기반 필터 목록에 우선순위로 매달려, 여러 도구가 같은 인터페이스에 프로그램을 붙이면 서로 덮어쓰거나 순서가 꼬였다. Linux 6.6에 들어간 *tcx* 는 이를 BPF link 기반으로 다시 만든 것이다. 프로그램 체인의 순서를 명시적으로(앞에/뒤에) 지정할 수 있고, 소유 프로세스가 링크를 가지므로 다른 도구가 실수로 떼어 낼 수 없다. Cilium 1.15부터는 커널이 지원하면 tcx를 자동으로 사용한다.

=== netkit: veth를 대체하는 파드 장치

컨테이너 네트워킹은 전통적으로 *veth 쌍* 을 썼다. 파드 네임스페이스 쪽 `eth0`과 호스트 쪽 `lxcXXXX`가 쌍을 이루고, 호스트 쪽에서 BPF가 패킷을 처리한다. 그런데 veth는 패킷이 한쪽에서 다른 쪽으로 넘어갈 때 백로그 큐를 거쳐 *소프트IRQ를 한 번 더 타야* 하고, 이 비용 때문에 파드의 네트워크 성능이 호스트 네임스페이스에서 직접 실행할 때보다 눈에 띄게 낮았다.

Linux 6.7의 *netkit* (Isovalent의 Daniel Borkmann 등이 개발)은 BPF 프로그램을 장치 자체의 송신 경로에 내장한다. 파드가 보낸 패킷은 netkit의 BPF 프로그램이 즉시 판단해 물리 NIC로 바로 리다이렉트할 수 있어 백로그 큐를 건너뛴다. 2023년 LPC와 Isovalent의 공개 벤치마크에서는 파드 간 처리량과 지연이 호스트 네임스페이스와 거의 같은 수준으로 나왔다. Cilium 1.16부터 `bpf.datapathMode=netkit`으로 쓸 수 있다.

=== 소켓 계층 훅

패킷이 아니라 *소켓 연산* 에 붙는 훅도 있다.

- *cgroup/connect4·connect6, sendmsg, recvmsg*: 애플리케이션이 `connect()`를 호출하는 순간 목적지 주소를 바꿀 수 있다. 서비스 VIP를 백엔드 파드 IP로 *소켓 시점에 한 번* 바꾸면, 이후 모든 패킷에 대해 NAT를 할 필요가 없다. Cilium의 "socket-level load balancing"이 이 방식이다.
- *sockops·sk_msg와 SOCKMAP*: 같은 노드의 두 소켓 사이 데이터를 TCP/IP 스택을 거치지 않고 직접 넘긴다. 사이드카 프록시와 애플리케이션 사이의 루프백 비용을 줄이는 데 쓰였다.
- *cgroup_skb*: cgroup 단위로 송수신 패킷을 허용·차단한다. systemd의 `IPAddressDeny=`가 이 훅을 쓴다.

#table(
  columns: (auto, auto, auto, 1fr),
  [훅], [커널], [데이터 구조], [주요 용도],
  [XDP], [4.8], [`xdp_md`(원시 프레임)], [DDoS 드롭, L4LB, AF_XDP],
  [tc clsact], [4.1], [`__sk_buff`], [NAT, 캡슐화, 정책, 송신 처리],
  [tcx], [6.6], [`__sk_buff`], [tc의 link 기반 대체, 다중 프로그램 순서],
  [netkit], [6.7], [`__sk_buff`], [파드 장치 내장 BPF, veth 대체],
  [cgroup/sock_addr], [4.17], [`bpf_sock_addr`], [connect 시점 서비스 변환],
  [sockops / sk_msg], [4.13 / 4.17], [소켓], [소켓 단락, TCP 파라미터 조정],
  [LSM BPF], [5.7], [보안 훅 인자], [런타임 보안 강제],
)

== Cilium: eBPF로 만든 쿠버네티스 데이터 경로

Cilium은 2015년 Thomas Graf 등이 시작해 2017년 공개했고, 이를 만든 Isovalent는 2024년 Cisco에 인수됐다. CNCF에서는 2023년 10월 졸업(Graduated) 프로젝트가 됐다. Google GKE의 *Dataplane V2*, AWS EKS Anywhere, Azure의 *Azure CNI Powered by Cilium* 이 모두 Cilium을 쓰므로, 3대 클라우드가 관리형 쿠버네티스 데이터 경로로 채택한 셈이다. CNCF 연례 조사에서도 Calico와 함께 가장 많이 쓰는 CNI로 꼽힌다.

=== 구성 요소

#table(
  columns: (auto, 1fr),
  [구성 요소], [역할],
  [cilium-agent (DaemonSet)], [노드마다 실행. 쿠버네티스 API를 감시해 엔드포인트·서비스·정책을 BPF 맵으로 변환하고, BPF 프로그램을 컴파일·적재한다.],
  [cilium-operator], [클러스터 단위 작업: IPAM 풀 관리, 아이덴티티 가비지 컬렉션, CRD 관리.],
  [cilium-envoy], [L7 정책과 Ingress/Gateway API 처리를 위한 노드 로컬 Envoy(1.16부터 별도 DaemonSet이 기본).],
  [Hubble (relay, UI)], [흐름 관측. 에이전트가 링 버퍼로 수집한 흐름을 relay가 모은다.],
  [clustermesh-apiserver], [여러 클러스터 간 서비스·아이덴티티 공유.],
)

=== 패킷이 지나가는 길

#fig("/figures/p04/ch35-cilium.svg", [Cilium에서 노드 간 파드 통신. 정책 판정과 서비스 변환이 커널 BPF 안에서 끝나고, L7 정책이 필요한 흐름만 Envoy를 거친다], width: 95%)

파드 `frontend`가 서비스 `backend`로 요청을 보내는 과정을 따라가 보자.

+ 애플리케이션이 `connect(10.96.12.34:80)`을 호출하면 cgroup 훅이 *소켓 시점에* VIP를 백엔드 파드 IP(예: 10.0.2.17:8080)로 바꾼다. 이후 패킷에는 NAT가 필요 없다.
+ 패킷이 파드의 netkit(또는 veth) 장치를 떠나면 호스트 측 BPF 프로그램이 실행된다. 출발지 엔드포인트의 *보안 아이덴티티* 와 목적지 IP를 `cilium_ipcache` 맵에서 찾은 목적지 아이덴티티로 송신(egress) 정책을 판정하고, `cilium_ct4` 맵에 연결을 기록한다.
+ 목적지가 다른 노드라면 터널 모드에서는 VXLAN(8472/udp) 또는 Geneve(6081/udp)로 캡슐화하면서 *출발지 아이덴티티를 터널 헤더에 실어 보낸다*. 네이티브 라우팅 모드라면 캡슐화 없이 바로 라우팅하며, 수신 측은 ipcache로 출발지 IP에서 아이덴티티를 역산한다.
+ 목적지 노드의 NIC에 붙은 BPF가 역캡슐화하고, 목적지 파드의 수신(ingress) 정책을 판정한 뒤 `bpf_redirect_peer()`로 파드 장치에 직접 넣는다.
+ L7 정책(HTTP 경로, gRPC 메서드, Kafka 토픽 등)이 걸린 흐름이면 BPF가 이를 노드 로컬 Envoy로 투명하게 리다이렉트한다.

iptables는 이 경로 어디에도 등장하지 않는다. 이것이 Cilium의 기본 철학이다. 규칙 수천 개를 순차 비교하는 대신 해시 맵 조회 몇 번으로 끝낸다.

=== kube-proxy 대체

kube-proxy의 iptables 모드는 서비스와 엔드포인트마다 규칙을 만들고, 패킷은 `KUBE-SERVICES` 체인을 위에서부터 훑는다. 서비스가 수천 개면 규칙이 수만 줄이 되고, 엔드포인트 하나가 바뀔 때마다 `iptables-restore`로 테이블 전체를 다시 쓴다. 2019년 KubeCon에서 발표된 측정들은 서비스 수에 비례해 첫 패킷 지연과 규칙 갱신 시간이 늘어나는 것을 보여 줬다. IPVS 모드와 1.31에서 GA가 된 nftables 모드가 이를 개선했지만, Cilium은 아예 kube-proxy를 없앤다.

#table(
  columns: (auto, auto, auto, auto),
  [항목], [kube-proxy iptables], [kube-proxy IPVS/nftables], [Cilium eBPF],
  [서비스 조회], [선형 체인 순회 O(n)], [해시 O(1)], [BPF 해시 맵 O(1)],
  [갱신 비용], [테이블 전체 재작성], [증분], [맵 항목 단위 증분],
  [변환 시점], [패킷마다 DNAT], [패킷마다], [소켓 시점(가능하면) 또는 tc],
  [외부 트래픽], [NodePort SNAT], [동일], [DSR, Maglev 일관 해시 선택 가능],
  [XDP 가속], [없음], [없음], [NodePort/LoadBalancer를 XDP에서 처리 가능],
)

```yaml
# Helm values 일부 — kube-proxy 없이 Cilium 설치 (Cilium 1.16+ 기준)
kubeProxyReplacement: true
k8sServiceHost: api.internal.example   # kube-proxy가 없으므로 API 서버 주소를 직접 지정
k8sServicePort: 6443
routingMode: native
ipv4NativeRoutingCIDR: 10.0.0.0/8
autoDirectNodeRoutes: true
bpf:
  masquerade: true
  datapathMode: netkit            # 커널 6.8+ 권장
loadBalancer:
  algorithm: maglev               # 백엔드 변경 시 기존 연결 재분배 최소화
  mode: dsr                       # 응답이 진입 노드를 거치지 않음
  acceleration: native            # NodePort를 XDP에서 처리
hubble:
  enabled: true
  relay: { enabled: true }
```

```sh
$ cilium status --verbose | grep -E 'KubeProxyReplacement|Routing|Masquerading'
KubeProxyReplacement:    True   [eth0 10.10.1.5 (Direct Routing)]
Routing:                 Network: Native   Host: BPF
Masquerading:            BPF   [eth0]   10.0.0.0/8 [IPv4: Enabled]
$ kubectl -n kube-system exec ds/cilium -- cilium-dbg service list | head -4
ID   Frontend            Service Type   Backend
1    10.96.0.1:443       ClusterIP      1 => 10.10.1.2:6443 (active)
2    10.96.0.10:53       ClusterIP      1 => 10.0.1.33:53 (active)
                                         2 => 10.0.2.41:53 (active)
```

*Maglev* 는 30장에서 본 Google의 소프트웨어 로드밸런서 논문(NSDI 2016)의 일관 해시 알고리즘이다. 백엔드 하나가 빠져도 다른 백엔드에 매핑된 흐름은 거의 그대로 유지되므로, 여러 노드가 각자 독립적으로 같은 결정을 내릴 수 있다. *DSR(Direct Server Return)* 은 진입 노드가 백엔드 노드로 패킷을 넘길 때 원래 클라이언트 주소를 보존해(IP 옵션, IPIP 또는 Geneve 옵션으로 서비스 주소 전달) 응답이 진입 노드를 거치지 않고 바로 나가게 한다.

=== 아이덴티티 기반 정책

전통적인 방화벽은 IP 주소로 규칙을 쓴다. 그러나 쿠버네티스의 파드 IP는 수 초 만에 생기고 사라진다. 노드 수백 대에 파드 수만 개가 있으면, IP 기반 규칙은 갱신이 따라가지 못한다.

Cilium은 파드의 *레이블 집합* (네임스페이스, `app=frontend`, 서비스 어카운트 등 보안 관련 레이블)마다 클러스터 전역에서 유일한 *숫자 아이덴티티* 를 발급한다. 같은 레이블을 가진 파드 1,000개는 모두 같은 아이덴티티 하나를 공유한다. 정책 맵은 "(출발지 아이덴티티, 목적지 포트, 프로토콜) → 허용/거부"로 구성되므로, 파드가 늘어나도 정책 맵은 거의 커지지 않는다. 새 파드가 생기면 바뀌는 것은 IP→아이덴티티를 담은 ipcache 항목 하나뿐이다. 클러스터 밖의 주소는 CIDR 아이덴티티나 FQDN 정책(DNS 응답을 프록시가 관찰해 IP를 학습)으로 표현한다.

```yaml
apiVersion: cilium.io/v2
kind: CiliumNetworkPolicy
metadata:
  name: payment-api
  namespace: shop
spec:
  endpointSelector:
    matchLabels: { app: payment }
  ingress:
  - fromEndpoints:
    - matchLabels: { app: checkout }
    toPorts:
    - ports: [{ port: "8080", protocol: TCP }]
      rules:
        http:                               # L7: Envoy 경유
        - method: "POST"
          path: "/v1/charges"
  egress:
  - toFQDNs:
    - matchName: "api.pg-gateway.example"   # 외부 결제 대행사만 허용
    toPorts: [{ ports: [{ port: "443", protocol: TCP }] }]
  - toEndpoints:                            # DNS 조회 허용(FQDN 정책 학습에 필요)
    - matchLabels:
        k8s:io.kubernetes.pod.namespace: kube-system
        k8s-app: kube-dns
    toPorts:
    - ports: [{ port: "53", protocol: ANY }]
      rules: { dns: [{ matchPattern: "*" }] }
```

표준 쿠버네티스 `NetworkPolicy`(34장)도 그대로 지원되며, Cilium은 이를 내부적으로 같은 아이덴티티 정책으로 바꾼다. `CiliumClusterwideNetworkPolicy`는 네임스페이스를 넘는 기본 거부(default deny)와 노드 자신에 대한 *호스트 방화벽* 정책에 쓴다.

#note("아이덴티티는 인증이 아니다")[
  Cilium 아이덴티티는 "이 IP는 이 레이블의 파드"라는 *클러스터 내부의 분류* 다. 패킷의 출발지 IP를 위조할 수 있는 공격자가 있다면 아이덴티티도 함께 위조된다. 그래서 노드 간 구간은 투명 암호화로, 워크로드 간 상호 인증이 필요하면 SPIFFE 기반 mTLS(Cilium mutual authentication 또는 36장의 서비스 메시)로 보완한다.
]

=== 투명 암호화

Cilium은 노드 간 파드 트래픽을 애플리케이션 수정 없이 암호화하는 두 방식을 제공한다.

- *IPsec*: 커널 XFRM을 사용하며 키는 쿠버네티스 Secret으로 배포한다. FIPS 요건이 있는 환경에서 선택한다.
- *WireGuard*: 노드마다 키 쌍을 만들어 공개 키를 CiliumNode 리소스로 교환한다. 설정이 단순하고 키 교체가 자동이다. 1.14부터는 노드 자체(host network) 트래픽까지 암호화하는 옵션이 있다. 1.19는 IPsec·WireGuard 모두에 *strict 모드* 를 넣어, 키 교환이 끝나지 않은 노드로 가는 파드 트래픽이 평문으로 새어 나가지 않고 차단되게 했다.

== 관측: Hubble

eBPF 데이터 경로는 iptables 카운터나 `conntrack -L` 같은 익숙한 도구가 보여 주지 않는다는 비판을 받았다. Cilium은 이를 *Hubble* 로 해결했다. 데이터 경로의 BPF 프로그램이 정책 판정 결과, 드롭 사유, DNS 질의, HTTP 요청 같은 이벤트를 perf/링 버퍼로 에이전트에 넘기고, 에이전트는 이를 레이블이 붙은 흐름 레코드로 바꾼다.

```sh
$ hubble observe --namespace shop --verdict DROPPED --last 3
Nov 28 10:42:01.113: shop/checkout-7d9c:51234 (ID:23817) -> shop/payment-5f6b:8080 (ID:40211)
    http-request DROPPED (HTTP/1.1 DELETE http://payment:8080/v1/charges/42)
Nov 28 10:42:03.551: shop/batch-job-x2:40110 (ID:51002) -> shop/payment-5f6b:8080 (ID:40211)
    policy-verdict:none INGRESS DENIED (TCP Flags: SYN)
Nov 28 10:42:07.020: shop/payment-5f6b:39922 (ID:40211) -> 203.0.113.9:443 (world)
    to-stack DROPPED (Policy denied) — FQDN 미허용 목적지
$ hubble observe --pod shop/payment-5f6b --protocol dns -f
```

드롭마다 *사유 코드* (정책 거부, 잘못된 소스, CT 맵 포화, MTU 초과 등)가 붙는다는 점이 중요하다. "패킷이 사라졌다"를 "어떤 규칙 때문에 어디서 버려졌다"로 바꿔 준다. Hubble 지표는 Prometheus로 내보낼 수 있어 `hubble_drop_total{reason="POLICY_DENIED"}` 같은 경보를 만들 수 있고, 정책 도입 전 *감사(audit) 모드* 로 위반을 관찰하는 데도 쓴다.

== 런타임 보안: Tetragon

*Tetragon* (2022년 공개, Cilium 하위 프로젝트)은 kprobe, 트레이스포인트, LSM BPF 훅으로 프로세스 실행, 파일 접근, 네트워크 연결, 권한 변경을 커널에서 관측하고, 정책에 따라 *커널 안에서 즉시* 차단한다. 사용자 공간 에이전트가 이벤트를 받아 판단한 뒤 프로세스를 죽이는 방식보다 경쟁 조건(TOCTOU)이 작다. 차단은 시스템 콜에 오류를 돌려주는 `Override`(kprobe 오류 주입 지원 함수 한정)나 `bpf_send_signal()`로 SIGKILL을 보내는 방식으로 이뤄진다.

```yaml
apiVersion: cilium.io/v1alpha1
kind: TracingPolicy
metadata:
  name: block-outbound-from-shell
spec:
  kprobes:
  - call: "tcp_connect"
    syscall: false
    args:
    - index: 0
      type: "sock"
    selectors:
    - matchBinaries:
      - operator: "In"
        values: ["/bin/sh", "/bin/bash", "/usr/bin/curl"]
      matchNamespaces:
      - namespace: Pid
        operator: NotIn
        values: ["host_ns"]
      matchActions:
      - action: Sigkill          # 컨테이너 안의 셸·curl이 외부 연결을 시도하면 즉시 종료
```

같은 계열의 도구로 Falco(CNCF 졸업, eBPF 드라이버 사용)와 Aqua Tracee가 있다. Falco는 주로 탐지·경보에, Tetragon은 탐지와 커널 내 강제에 무게를 둔다.

== BGP, 멀티클러스터, 서비스 메시

=== BGP 컨트롤 플레인

온프레미스 쿠버네티스는 클라우드 로드밸런서가 없으므로 LoadBalancer 서비스 IP와 파드 CIDR을 물리 라우터에 알려야 한다. Cilium은 GoBGP 기반 BGP 스피커를 내장해 노드가 ToR 스위치와 직접 피어링한다(1.16부터 `CiliumBGPClusterConfig`·`CiliumBGPPeerConfig`·`CiliumBGPAdvertisement`의 v2 API). 서비스 IP는 `CiliumLoadBalancerIPPool`에서 할당한다. MetalLB의 역할을 CNI가 직접 맡는 셈이다.

```yaml
apiVersion: cilium.io/v2alpha1
kind: CiliumBGPClusterConfig
metadata: { name: rack-a }
spec:
  nodeSelector: { matchLabels: { rack: a } }
  bgpInstances:
  - name: "as65010"
    localASN: 65010
    peers:
    - name: "tor-a1"
      peerASN: 65000
      peerAddress: 10.10.0.1
      peerConfigRef: { name: tor-default }
---
apiVersion: cilium.io/v2alpha1
kind: CiliumBGPAdvertisement
metadata: { name: lb-and-pods, labels: { advertise: default } }
spec:
  advertisements:
  - advertisementType: "PodCIDR"
  - advertisementType: "Service"
    service: { addresses: [ LoadBalancerIP ] }
    selector: { matchLabels: { expose: bgp } }
```

```sh
$ cilium bgp peers
Node      Local AS   Peer AS   Peer Address   Session     Uptime   Family        Received   Advertised
worker1   65010      65000     10.10.0.1      established 3h12m    ipv4/unicast  2          5
```

9장에서 다룬 BGP 보안 원칙은 여기서도 그대로다. ToR 쪽에서 노드가 광고할 수 있는 접두사를 prefix-list로 제한하고 최대 접두사 수를 걸어야, 노드 하나가 잘못 설정돼 데이터센터 라우팅 전체를 오염시키는 일을 막을 수 있다.

=== Cluster Mesh와 Egress Gateway

*Cluster Mesh* 는 여러 클러스터의 아이덴티티와 서비스를 공유해, 같은 이름의 서비스를 여러 클러스터에 걸친 *전역 서비스* 로 묶는다(`service.cilium.io/global: "true"`). 리전 장애 시 다른 클러스터의 백엔드로 자동 전환하고, 클러스터를 넘는 정책도 같은 레이블로 쓴다. 최대 255개 클러스터(설정에 따라 511개)까지 연결할 수 있다.

*Egress Gateway* 는 특정 파드의 외부 트래픽을 지정된 게이트웨이 노드의 고정 IP로 SNAT해 내보낸다. 외부 기관이 접속 IP를 화이트리스트로 관리하는 금융·공공 연계에서 특히 쓸모가 크다. 파드가 어느 노드에 뜨든 상대방에게는 늘 같은 출발지 IP로 보인다.

=== 사이드카 없는 메시

Cilium Service Mesh는 L4 처리(로드밸런싱, mTLS 대체 암호화, 관측)를 eBPF로 하고, L7이 필요한 경우에만 노드당 Envoy 하나를 쓴다. 파드마다 사이드카를 두는 Istio의 전통 모델과 대비되며, Istio Ambient(36장)의 ztunnel/waypoint 구조와 문제의식이 같다. Gateway API(34장)의 GatewayClass `cilium`을 통해 Ingress와 메시 라우팅을 같은 리소스로 쓴다.

== 하이퍼스케일 사례

=== Meta Katran: XDP 위의 L4 로드밸런서

Meta(당시 Facebook)는 2018년 L4 로드밸런서 *Katran* 을 오픈소스로 공개했다. 이전 세대는 IPVS 기반이었는데, 커널 스택 전체를 타고 전용 서버가 필요했다. Katran은 XDP 네이티브 모드에서 동작하며 구조는 다음과 같다.

#fig("/figures/p04/ch35-katran.svg", [Katran 구조: ToR의 ECMP로 L4LB 노드에 분산, XDP에서 Maglev 변형 해시로 백엔드를 고르고 IPIP로 캡슐화, 응답은 DSR], width: 92%)

- 모든 L4LB 노드가 같은 VIP를 BGP로 광고하고, ToR 스위치가 ECMP로 패킷을 나눈다.
- XDP 프로그램이 VIP 맵을 조회하고 Maglev 변형 해시로 백엔드를 골라 *IPIP(또는 GUE)로 캡슐화* 한 뒤 `XDP_TX`로 내보낸다. 연결 추적 테이블은 LRU 맵으로 두되, 해시가 일관적이므로 LB 노드가 바뀌어도 대부분의 흐름이 같은 백엔드로 간다.
- 백엔드는 IPIP를 풀고 VIP를 루프백에 가진 채 *클라이언트에게 직접 응답* (DSR)한다. 응답 트래픽은 요청보다 훨씬 크므로 LB의 부하가 크게 준다.
- 처리 대상이 아닌 패킷은 `XDP_PASS`로 일반 스택에 넘기므로, LB 서버에서 다른 서비스도 함께 돌릴 수 있다.

Meta는 Netdev 2.1(2017) 발표에서 IPVS 대비 약 10배의 성능 향상을 보고했고, Katran은 Meta의 모든 PoP와 데이터센터에서 L7 프록시(Proxygen) 앞단을 맡는다.

=== Cloudflare: XDP로 막는 DDoS

Cloudflare는 2018년 블로그 「L4Drop: XDP DDoS Mitigations」에서 기존 iptables·사용자 공간 BPF 기반 필터를 XDP로 옮긴 경험을 공개했다. DDoS 탐지 시스템(gatebot, 이후 dosd)이 공격 패킷의 특징을 찾아 cBPF 식으로 표현하면, 이를 eBPF로 변환해 엣지 서버마다 XDP에 적재한다. 공격 패킷은 sk_buff가 만들어지기도 전에 버려지므로 같은 서버가 정상 트래픽을 계속 처리할 수 있다. 이후 L4 로드밸런서 *Unimog*(2020), 소켓 단위 디스패치 등에도 eBPF를 넓게 쓴다. Cloudflare가 2024–2025년에 보고한 수 Tbps급, 수십억 pps급 공격 방어의 1차 관문도 이 구조다.

=== Google GKE Dataplane V2와 Netflix

Google은 2020년 GKE에 Cilium 기반 *Dataplane V2* 를 도입했고, Autopilot 클러스터에서는 이것이 기본이다. NetworkPolicy 로깅과 FQDN 정책 같은 기능을 Cilium 위에 얹었다. Netflix는 eBPF를 주로 관측에 쓴다. 2022년 기술 블로그에서 eBPF로 TCP 흐름을 수집해 서비스 간 의존 관계와 네트워크 성능을 전사 규모로 시각화하는 FlowExporter를 소개했다.

#practice("국내 기업의 eBPF·Cilium 도입")[
  국내에서도 대규모 쿠버네티스를 운영하는 기업들이 공개 발표로 eBPF 도입 경험을 공유해 왔다. 주로 다음 세 가지가 동기로 언급된다. 첫째, *서비스 수 증가에 따른 iptables 확장성 한계*. 서비스·엔드포인트가 수천 개를 넘으면 kube-proxy 규칙 갱신이 느려지고 CPU를 많이 쓴다. 둘째, *정책 가시성*. 보안 감사에서 "누가 누구와 통신하는가"를 증명해야 하는데, Hubble 흐름 로그가 이를 레이블 단위로 보여 준다. 셋째, *온프레미스 BGP 연동*. 자체 데이터센터에서 LoadBalancer IP를 ToR로 광고하는 일을 MetalLB 없이 CNI 하나로 처리한다.

  공개 자료로 확인되는 출발점도 있다. 2021년 토스의 인프라 소개(SLASH 21, 바이라인네트워크 보도)는 쿠버네티스 CNI로 Calico를, 서비스 메시로 Istio를 쓴다고 밝혔다. 즉 국내 대형 금융 플랫폼조차 2020년대 초에는 iptables 계열 CNI와 사이드카 메시의 조합이 표준이었고, eBPF 데이터 경로는 그 위에서 확장성·관측 문제를 겪은 뒤 검토하는 다음 단계였다. GKE를 쓰는 국내 서비스라면 Autopilot을 선택하는 순간 Cilium 기반 Dataplane V2를 이미 쓰고 있는 셈이다.

  국내 클라우드 사업자들도 관리형 쿠버네티스에서 Cilium 계열 CNI를 선택지로 제공하는 추세이며, 금융권처럼 대외 기관이 출발지 IP를 화이트리스트로 관리하는 환경에서는 Egress Gateway 기능이 도입 이유로 자주 꼽힌다. 구체적인 구성과 수치는 각 사의 공개 발표(if(kakao), DEVIEW, NHN FORWARD, KubeCon 국내 세션 등)를 직접 확인하자.

  도입 시 공통으로 겪는 함정도 있다. (1) 커널 버전이 낮은 노드(RHEL 8 계열 4.18)에서는 netkit·tcx 같은 최신 기능을 쓸 수 없어 기능 매트릭스를 노드 이미지별로 관리해야 한다. (2) kube-proxy를 제거한 뒤 노드에 남은 `KUBE-*` iptables 규칙을 정리하지 않으면 이중 처리가 일어난다. (3) 보안 장비·IDS가 VXLAN 캡슐화된 트래픽을 해석하지 못하면, 네이티브 라우팅으로 바꾸거나 Hubble 흐름을 SIEM으로 내보내는 방식으로 보완한다.
]

== 대역폭, L2, 그리고 버전 관리

=== Bandwidth Manager와 BBR

파드의 송신 대역폭 제한은 원래 CNI 플러그인 체인의 `bandwidth` 플러그인이 tc TBF(token bucket) qdisc로 했다. TBF는 패킷을 큐에 쌓아 두고 토큰이 생기면 내보내는 방식이라, 큐가 길어질수록 지연이 늘고 잠금 경합으로 CPU를 많이 쓴다. Cilium의 *Bandwidth Manager* 는 접근이 다르다. eBPF가 패킷마다 "언제 나가야 하는가"라는 출발 시각(EDT, Earliest Departure Time)을 `skb->tstamp`에 찍고, 물리 NIC의 멀티큐 *fq* qdisc가 그 시각에 맞춰 내보낸다. Google이 자사 호스트 네트워킹에서 쓰는 Carousel(SIGCOMM 2017) 방식을 따른 것이다. 큐 대신 시간표로 속도를 맞추므로 지연과 CPU가 함께 준다.

```yaml
# Helm values — 파드 송신 제한과 BBR
bandwidthManager:
  enabled: true
  bbr: true          # 파드의 TCP 혼잡 제어를 BBR로 (커널 5.18+ 필요)
---
# 파드 쪽은 표준 어노테이션
metadata:
  annotations:
    kubernetes.io/egress-bandwidth: "200M"
```

BBR(12장)은 원래 컨테이너 네트워크 네임스페이스 안에서 쓰기 어려웠다. 파드에서 나간 패킷이 veth를 넘어 호스트 스택으로 들어가면서 타임스탬프가 지워져, fq가 BBR의 페이싱 정보를 잃었기 때문이다. 커널 5.18에서 네임스페이스 전환 시 출발 시각을 보존하도록 고쳐졌고, Cilium은 이를 이용해 파드별 BBR을 켠다. 인터넷으로 나가는 대용량 전송(영상, 파일 배포)을 다루는 파드라면 손실이 있는 경로에서 처리량 차이가 크다.

=== L2 Announcements: MetalLB 없는 온프레미스 LB

BGP 라우터가 없는 작은 온프레미스 환경에서는 LoadBalancer IP를 ARP(IPv4)·NDP(IPv6)로 광고한다. Cilium 1.14에 도입된 *L2 Announcements* 는 쿠버네티스 Lease로 서비스마다 리더 노드를 뽑고, 리더가 그 IP에 대한 ARP 요청에 응답한다. 리더가 죽으면 Lease가 만료되고 다른 노드가 넘겨받으며 Gratuitous ARP로 스위치의 MAC 테이블을 갱신한다. 장애 전환 시간은 Lease 기간(기본 15초)에 좌우되므로, 수 초 이내 전환이 필요하면 BGP를 쓴다.

```yaml
apiVersion: cilium.io/v2alpha1
kind: CiliumL2AnnouncementPolicy
metadata: { name: lan }
spec:
  serviceSelector: { matchLabels: { expose: lan } }
  nodeSelector:
    matchExpressions: [{ key: node-role.kubernetes.io/control-plane, operator: DoesNotExist }]
  interfaces: ["^eth[0-9]+"]
  loadBalancerIPs: true
```

=== 릴리스와 커널 요구 사항

Cilium은 대략 6개월마다 마이너 릴리스를 내고, 최근 세 개 마이너 버전을 지원한다. 기능은 커널 버전에 강하게 묶여 있으므로, "어느 Cilium 버전인가"와 "노드 커널이 무엇인가"를 함께 봐야 한다.

#table(
  columns: (auto, auto, 1fr),
  [버전], [출시], [이 장과 관련된 변화],
  [1.14], [2023년 7월], [L2 Announcements, mutual authentication(베타), WireGuard 노드 간 암호화 확대],
  [1.15], [2024년 1월], [tcx 자동 사용, Gateway API 1.0 지원],
  [1.16], [2024년 7월], [netkit, BGP v2 API, cilium-envoy 별도 DaemonSet 기본],
  [1.17], [2025년 2월], [대규모 클러스터 성능·정책 개선 지속],
  [1.18], [2025년 7월], [IPv6·암호화 오버레이·정책 성능 개선],
  [1.19], [2026년 2월], [IPsec·WireGuard *strict 모드*(암호화되지 않은 노드 간 파드 트래픽 차단), 멀티풀 IPAM 안정화],
)

#table(
  columns: (auto, auto),
  [기능], [최소 커널(대략)],
  [Cilium 기본 동작], [5.10 (1.16+ 권장 기준)],
  [BPF 기반 호스트 라우팅], [5.10],
  [Bandwidth Manager + BBR], [5.18],
  [tcx 부착], [6.6],
  [netkit 장치], [6.8 (Cilium 문서 기준)],
  [BPF 토큰], [6.9],
)

같은 클러스터의 노드 풀마다 커널이 다르면 Cilium은 노드별로 가능한 기능만 켠다. 겉으로는 정상이지만 한 노드 풀만 netkit 대신 veth로 동작해 성능이 다른, 진단하기 까다로운 상황이 생긴다. 업그레이드 절차는 다음과 같이 고정해 두는 것이 좋다.

```sh
# 1) 사전 점검: 새 버전 이미지를 미리 당겨 두고 호환성 확인
$ helm template cilium cilium/cilium --version 1.19.4 -n kube-system \
    --set preflight.enabled=true --set agent=false --set operator.enabled=false \
    > preflight.yaml && kubectl apply -f preflight.yaml
$ kubectl -n kube-system rollout status ds/cilium-pre-flight-check
# 2) 기존 값 유지한 채 업그레이드, 한 번에 한 마이너 버전씩
$ helm upgrade cilium cilium/cilium --version 1.19.4 -n kube-system \
    --reuse-values --set upgradeCompatibility=1.18
# 3) 상태와 연결성 검증
$ cilium status --wait && cilium connectivity test --test-concurrency 4
```

마이너 버전을 건너뛰는 업그레이드(1.17→1.19)는 지원되지 않는다. `upgradeCompatibility` 는 기본값이 바뀐 옵션을 이전 버전 동작으로 유지해, 업그레이드와 동작 변경을 따로 할 수 있게 해 준다.

== 운영과 디버깅

eBPF 데이터 경로가 문제를 일으키면 `iptables -L`로는 아무것도 보이지 않는다. 도구 상자를 바꿔야 한다.

#table(
  columns: (auto, 1fr),
  [도구], [용도],
  [`bpftool prog / map / net / link`], [적재된 프로그램, 맵 내용, 인터페이스별 부착 상태 확인],
  [`cilium-dbg bpf ct list global`], [Cilium 연결 추적 테이블 조회],
  [`cilium-dbg bpf policy get <ep-id>`], [엔드포인트별 정책 맵 확인],
  [`cilium-dbg monitor --type drop`], [실시간 드롭 이벤트와 사유],
  [`hubble observe`], [레이블 기반 흐름 조회],
  [`pwru`], [Cilium 팀의 eBPF 도구. 패킷이 커널의 어느 함수를 거쳐 어디서 버려졌는지 추적],
  [`bpftrace`, `bcc` 도구들], [임의 커널 지점의 즉석 추적(`tcpretrans`, `tcplife` 등)],
)

```sh
# 이 인터페이스에 어떤 BPF가 붙어 있는가
$ sudo bpftool net show dev eth0
xdp:
eth0(2) driver id 812
tc:
eth0(2) tcx/ingress cil_from_netdev prog_id 845 link_id 31
eth0(2) tcx/egress  cil_to_netdev   prog_id 851 link_id 32

# 특정 목적지로 가는 패킷이 어디서 사라지는지
$ sudo pwru --output-tuple 'dst host 10.0.2.17 and tcp port 8080'
SKB         CPU PROCESS    FUNC                  TUPLE
0xffff9a..  3   [curl]     ip_local_out          10.0.1.8:51234->10.0.2.17:8080(tcp)
0xffff9a..  3   [curl]     __dev_queue_xmit      10.0.1.8:51234->10.0.2.17:8080(tcp)
0xffff9a..  3   [curl]     kfree_skb_reason(SKB_DROP_REASON_TC_EGRESS)
```

운영에서 자주 마주치는 문제는 대개 다음 중 하나다.

- *MTU*: 터널 모드는 VXLAN 50바이트(IPv4)를 더하므로 파드 MTU를 낮춰야 한다. WireGuard를 켜면 추가로 약 80바이트를 더 뺀다. 클라우드 VPC의 MTU(AWS 9001, GCP 기본 1460)와 맞지 않으면 큰 패킷만 사라지는 전형적인 PMTUD 블랙홀(6장)이 생긴다.
- *맵 포화*: conntrack·NAT 맵이 가득 차면 새 연결이 실패한다. `cilium-dbg metrics list | grep map_pressure`로 감시한다.
- *에이전트 재시작*: 데이터 경로는 커널에 남아 있으므로 에이전트가 재시작돼도 기존 트래픽은 계속 흐른다. 다만 재시작 중에는 새 정책·새 엔드포인트가 반영되지 않는다. 업그레이드는 `cilium-dbg preflight`와 단계적 롤아웃으로 진행한다.
- *커널 기능 차이*: 같은 클러스터 안에서도 노드 커널 버전이 다르면 사용 가능한 기능이 다르다. `cilium status`가 보여 주는 기능 탐지 결과를 노드 풀마다 확인한다.

#security("eBPF 자체를 지키기")[
  eBPF는 방어 도구이지만 동시에 *커널 코드를 적재하는 권한* 이다. 공격자 관점에서 eBPF는 탐지 회피형 루트킷(시스템 콜 결과를 바꿔 파일·프로세스를 숨기는 기법이 보안 콘퍼런스에서 여러 차례 시연됐다)이나 커널 권한 상승의 통로가 될 수 있다. 방어 수칙은 다음과 같다.

  - *비특권 BPF 금지*: `sysctl kernel.unprivileged_bpf_disabled=2`(또는 1, 영구 금지)를 기본으로 하고 확인한다. 검증기 버그(CVE-2021-3490, CVE-2022-23222 등)의 대부분이 비특권 적재를 전제로 했다.
  - *권한 최소화*: `CAP_SYS_ADMIN` 대신 `CAP_BPF`, `CAP_NET_ADMIN`, `CAP_PERFMON`을 필요한 만큼만 준다. 일반 워크로드 파드에 이런 권한이나 `privileged: true`를 허용하지 않도록 Pod Security Admission(restricted)이나 Kyverno/Gatekeeper 정책으로 막는다. BPF 토큰(6.9, 위임된 BPF 권한) 같은 새 메커니즘도 범위를 좁게 쓴다.
  - *적재 감사*: 누가 언제 어떤 BPF 프로그램을 적재했는지를 감사한다. `bpftool prog list`의 목록을 기준선과 비교하고, Tetragon이나 auditd로 `bpf()` 시스템 콜과 `BPF_PROG_LOAD`를 기록한다. 기대하지 않은 kprobe·LSM 프로그램은 즉시 조사 대상이다.
  - *서명과 무결성*: 커널 lockdown(`lockdown=integrity`)은 일부 BPF 기능(커널 메모리 읽기 헬퍼 등)을 제한한다. BPF 프로그램 서명은 커널 커뮤니티에서 논의·구현이 진행 중이므로, 그전까지는 에이전트 이미지 서명과 공급망 검증으로 보완한다.
  - *커널 패치*: 검증기·JIT 버그는 커널 업데이트로만 고쳐진다. eBPF 기반 CNI를 쓰는 클러스터는 노드 커널 패치 주기를 일반 서버보다 짧게 잡는다.
  - *정책은 기본 거부로*: Cilium 정책은 엔드포인트에 하나라도 선택되는 순간 기본 거부로 바뀐다. 클러스터 전역 기본 거부를 감사 모드로 먼저 관찰하고, Hubble로 정상 흐름을 확인한 뒤 강제로 전환한다.
]

== 정리

- eBPF는 검증기가 안전성을 증명한 바이트코드를 JIT로 실행하는 커널 내 가상 머신이며, 맵으로 상태를 유지하고 헬퍼·kfunc로만 커널과 상호작용한다. 2024년 RFC 9669로 명령어 집합이 표준화됐다.
- 네트워크 훅은 XDP(가장 이르고 빠름) → tc/tcx(sk_buff, 송수신 양방향) → netkit(파드 장치 내장) → 소켓 훅(연결 시점 변환) 순으로 맥락과 비용이 다르다.
- Cilium은 kube-proxy를 BPF 해시 맵과 소켓 시점 변환으로 대체하고, IP 대신 레이블 기반 숫자 아이덴티티로 정책을 판정하며, L7이 필요할 때만 Envoy를 쓴다.
- Hubble은 드롭 사유가 붙은 흐름 관측을, Tetragon은 커널 내 런타임 강제를 제공한다. BGP, Cluster Mesh, Egress Gateway로 온프레미스·멀티클러스터 요구도 CNI 안에서 해결한다.
- Meta Katran과 Cloudflare L4Drop은 XDP가 하이퍼스케일 L4 로드밸런싱과 DDoS 방어의 표준 도구가 됐음을 보여 준다.
- eBPF 적재 권한은 곧 커널 권한이다. 비특권 BPF 금지, 최소 권한, 적재 감사, 빠른 커널 패치가 기본 방어선이다.

#exercises(
  [본문의 XDP 예제에서 `if ((void *)(udp + 1) > end)` 검사를 지우면 검증기는 어떤 오류를 내는가? IP 옵션이 있는 패킷(ihl > 5)에서도 이 프로그램이 올바르게 동작하는 이유를 설명하라.],
  [서비스 3,000개, 서비스당 엔드포인트 10개인 클러스터에서 kube-proxy iptables 모드와 Cilium eBPF 모드의 (a) 서비스 조회 비용, (b) 엔드포인트 하나가 바뀔 때의 갱신 비용을 비교하라.],
  [veth 대신 netkit을 쓰면 왜 지연이 줄어드는가? 백로그 큐와 소프트IRQ 관점에서 설명하라.],
  [같은 레이블을 가진 파드가 500개에서 5,000개로 늘었다. Cilium의 정책 맵과 ipcache 맵의 크기는 각각 어떻게 변하는가?],
  [Katran이 연결 추적 테이블을 갖고 있음에도 Maglev 같은 일관 해시를 쓰는 이유를, LB 노드가 추가·제거되는 상황을 들어 설명하라.],
  [`hubble observe` 결과에 `CT: Map insertion failed`가 반복적으로 나타난다. 원인과 대응 방안 세 가지를 제시하라.],
  [운영 클러스터의 한 노드에서 Cilium이 적재하지 않은 kprobe 프로그램이 `bpftool prog list`에 나타났다. 조사 절차와 재발 방지 대책을 작성하라.],
  [GCP(VPC MTU 1460)에서 Cilium VXLAN 터널과 WireGuard 암호화를 함께 켤 때 파드 MTU는 얼마로 잡아야 하는가? 계산 과정을 보여라.],
)
