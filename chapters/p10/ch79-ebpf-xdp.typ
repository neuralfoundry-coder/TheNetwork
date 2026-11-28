#import "/style/theme.typ": *

= eBPF/XDP와 aya

#intro[
  - eBPF가 무엇이고 왜 "커널을 고치지 않고 커널을 프로그래밍하는" 기술로 불리는가
  - 수신 경로에서 XDP, tc, netfilter 훅의 위치와 비용 차이, XDP의 세 가지 동작 모드
  - 검증기(verifier)가 요구하는 코드 모양과 맵(map)을 통한 커널–사용자 공간 통신
  - aya로 작성한 출발지 IP 차단 XDP 프로그램과 로더 — 그리고 그 판정 로직을 macOS에서도 테스트하는 방법
  - bpftool로 적재된 프로그램을 점검하는 운영 기법과 보안상 주의점
]

지금까지 10부에서 만든 프로그램은 모두 사용자 공간(user space)에서 돌았다. 패킷은 NIC에서 출발해 드라이버, 커널 네트워크 스택, 소켓 버퍼를 거친 뒤에야 우리 프로그램의 `read()` 호출에 도착했다. 이 경로는 범용적이고 안전하지만 비싸다. 패킷 하나마다 `sk_buff` 구조체가 할당되고, 연결 추적(conntrack) 표를 조회하고, 방화벽 규칙을 차례로 평가하고, 마지막으로 커널과 사용자 공간 사이의 경계를 넘어 복사된다. 초당 수천만 개의 작은 패킷이 쏟아지는 DDoS 상황에서는 이 비용이 그대로 장애가 된다. 서버는 공격 트래픽을 "버리는 일"만으로도 CPU를 다 써 버린다.

eBPF(extended Berkeley Packet Filter)는 이 문제에 대한 리눅스의 답이다. 사용자가 작성한 작은 프로그램을 커널에 올려 두면, 커널은 이 프로그램을 안전성 검증기로 검사한 뒤 기계어로 JIT 컴파일하고, 지정된 훅(hook) 지점에서 이벤트가 생길 때마다 실행한다. 그중 XDP(eXpress Data Path)는 네트워크 드라이버가 패킷을 막 받아 `sk_buff` 를 만들기도 전의 지점에 붙는 훅이다. 여기서 `XDP_DROP` 을 반환하면 패킷은 커널 스택에 들어오지도 못하고 사라진다. Cloudflare, Meta(Katran), Cilium 같은 대규모 사업자가 L4 로드밸런서와 DDoS 완화 계층을 XDP로 구현한 이유가 여기에 있다.

이 장에서는 Rust 생태계의 eBPF 라이브러리 aya를 써서 출발지 IPv4 차단 목록을 적용하는 XDP 프로그램을 만든다. 다만 eBPF는 리눅스 커널 기능이므로, 이 책의 다른 예제처럼 macOS에서 `cargo test` 로 바로 돌릴 수는 없다. 그래서 코드를 두 부분으로 나눴다. 패킷 판정 로직과 공유 자료형은 워크스페이스 크레이트 `code/crates/ch79-xdpcommon` 에 `no_std` 로 두어 어떤 운영체제에서도 테스트한다. 실제 커널에 올라가는 eBPF 프로그램과 로더는 워크스페이스 바깥의 `code/ebpf/ch79-xdp-drop` 에 별도 예제로 두고, 리눅스에서만 빌드·실행한다. 이 분리는 단지 교재 사정 때문이 아니라 실무에서도 권장되는 구조다. 검증기와 씨름하기 전에 로직의 정확성을 평범한 단위 테스트로 확정해 두면 개발 속도가 크게 올라간다.

== eBPF 한눈에 보기

=== 고전 BPF에서 eBPF로

BPF라는 이름은 1992년 McCanne와 Jacobson의 논문 "The BSD Packet Filter"에서 나왔다. `tcpdump 'tcp port 80'` 처럼 필터 식을 주면, libpcap은 이를 작은 가상 머신의 바이트코드로 컴파일해 커널에 넘긴다. 커널은 패킷마다 이 바이트코드를 실행해 통과한 패킷만 사용자 공간으로 복사한다. 필요한 패킷만 복사하므로 캡처 비용이 극적으로 줄어든다. 74장에서 pcap 파일을 읽었는데, 그 파일을 만든 캡처 도구가 바로 이 고전 BPF(cBPF)를 쓴다.

2014년 리눅스 3.18에서 Alexei Starovoitov가 이 가상 머신을 대폭 확장한 것이 eBPF다. 레지스터가 2개에서 11개(64비트)로 늘었고, 함수 호출, 커널 헬퍼 함수, 그리고 무엇보다 *맵(map)* 이라는 영속적인 키–값 저장소가 생겼다. 이제 BPF는 "패킷을 거르는 필터"를 넘어 커널 곳곳의 이벤트(시스템 호출, 함수 진입, 스케줄러, 소켓, 네트워크 장치)에 붙어 관측과 제어를 수행하는 범용 실행 환경이 되었다.

#table(
  columns: (auto, 1fr, 1fr),
  [항목], [고전 BPF (cBPF)], [eBPF],
  [레지스터], [32비트 A, X 2개], [64비트 R0–R10 11개],
  [용도], [패킷 필터(소켓, tcpdump)], [네트워킹, 추적, 보안(LSM), 스케줄링],
  [상태 저장], [없음], [맵: 해시, 배열, LRU, 링 버퍼, LPM 트라이 등],
  [실행], [인터프리터 위주], [JIT 컴파일(x86-64, arm64 등)],
  [안전성], [단순 규칙], [검증기가 모든 경로를 기호 실행],
)

=== 프로그램 유형과 훅

eBPF 프로그램은 *프로그램 유형(program type)* 에 따라 붙을 수 있는 훅, 입력 문맥(context), 쓸 수 있는 헬퍼 함수, 반환값의 의미가 정해진다. 네트워크와 관련된 대표 유형은 다음과 같다.

#table(
  columns: (auto, auto, 1fr),
  [유형], [훅 위치], [대표 용도],
  [XDP], [드라이버 수신 직후], [DDoS 드롭, L4 로드밸런서, 패킷 리다이렉트(AF_XDP)],
  [tc (`sched_cls`)], [qdisc ingress/egress], [정책, NAT, 송신 방향 처리(Cilium)],
  [socket filter], [소켓 수신 큐], [tcpdump식 캡처 필터],
  [`sk_msg`, sockops], [소켓 계층], [소켓 간 단축 경로, TCP 파라미터 조정],
  [cgroup skb/sock], [cgroup 단위], [컨테이너별 송수신 제한],
  [kprobe, tracepoint], [커널 함수·추적점], [관측: 지연, 재전송, 드롭 원인 추적],
)

이 장의 대상은 XDP지만, 원리와 도구(검증기, 맵, 로더)는 모든 유형에 공통이다. 같은 aya로 kprobe를 붙여 TCP 재전송을 관측하는 프로그램도 거의 같은 구조로 만들 수 있다.

== 수신 경로와 XDP의 위치

#fig("/figures/p10/ch79-hook-points.svg", [수신 경로에서 eBPF 훅의 위치. 앞쪽일수록 싸고, 뒤쪽일수록 문맥이 풍부하다.])

그림은 패킷이 NIC에서 애플리케이션까지 가는 동안 만나는 훅을 왼쪽에서 오른쪽, 위에서 아래 순서로 보여 준다. 드라이버 XDP는 NIC의 수신 링(RX ring)에서 DMA로 들어온 원시 프레임 버퍼를 그대로 본다. 이 시점에는 아직 `sk_buff` 가 없으므로 할당 비용도, 메타데이터 초기화 비용도 없다. 여기서 버린 패킷은 커널이 존재조차 모르는 패킷이 된다. 반대로 말하면 XDP 프로그램은 패킷의 바이트 외에는 거의 아무것도 모른다. 어느 소켓으로 갈지, 어떤 연결에 속하는지, 라우팅 결과가 무엇인지는 아직 정해지지 않았다.

tc 훅은 `sk_buff` 가 만들어진 뒤 트래픽 제어 계층에서 실행된다. 메타데이터(마크, 우선순위, 터널 정보)를 쓸 수 있고, 무엇보다 *송신(egress)* 방향에도 붙는다는 장점이 있다. XDP는 수신 전용이다. Kubernetes CNI인 Cilium이 정책 적용의 대부분을 tc BPF로 하는 이유다. netfilter(nftables, iptables)는 더 뒤쪽에서 연결 추적과 함께 동작하므로 "이미 수립된 연결의 응답은 허용" 같은 상태 기반 규칙을 쉽게 표현할 수 있지만, 패킷당 비용은 가장 크다.

=== XDP 반환 코드

XDP 프로그램은 패킷 하나를 받아 다음 다섯 가지 중 하나를 돌려준다. `ch79-xdpcommon` 의 `XdpAction` 열거형은 커널 헤더 `linux/bpf.h` 의 `enum xdp_action` 과 같은 값을 쓰도록 정의했다.

#table(
  columns: (auto, auto, 1fr),
  [코드], [값], [의미],
  [`XDP_ABORTED`], [0], [프로그램 오류. 드롭하면서 `xdp_exception` 추적점을 발생시킨다.],
  [`XDP_DROP`], [1], [즉시 버린다. 가장 싼 드롭.],
  [`XDP_PASS`], [2], [평소처럼 커널 스택으로 올린다.],
  [`XDP_TX`], [3], [같은 NIC로 되돌려 보낸다(헤더를 고친 뒤 반사, 로드밸런서).],
  [`XDP_REDIRECT`], [4], [다른 NIC, CPU, 또는 AF_XDP 소켓으로 보낸다.],
)

`XDP_ABORTED` 와 `XDP_DROP` 의 차이는 운영에서 중요하다. 둘 다 패킷을 버리지만, ABORTED는 "프로그램이 예상치 못한 상황을 만났다"는 신호다. 우리 코드는 패킷이 너무 짧아 헤더를 읽을 수 없을 때 ABORTED를 낸다. 운영자는 `perf` 나 `bpftrace` 로 `xdp:xdp_exception` 추적점을 관찰해 이 사건의 빈도를 볼 수 있다. 의도된 차단(DROP)과 버그 또는 비정상 입력(ABORTED)을 구분해야 경보가 의미를 갖는다.

=== 세 가지 동작 모드

#table(
  columns: (auto, 1fr, 1fr),
  [모드], [동작 위치], [특징],
  [네이티브(드라이버, `DRV_MODE`)], [NIC 드라이버의 NAPI 폴 루프], [가장 흔한 고성능 모드. 드라이버 지원 필요(mlx5, i40e, ice, ixgbe, virtio_net, veth 등).],
  [제네릭(`SKB_MODE`)], [`sk_buff` 생성 후], [모든 장치에서 동작. 성능 이점은 작지만 개발·시험용으로 유용.],
  [오프로드(`HW_MODE`)], [SmartNIC 하드웨어], [호스트 CPU 사용 0. 지원 NIC와 프로그램 기능이 제한적.],
)

로더 코드에 `--skb` 옵션을 둔 이유가 이것이다. 노트북의 Wi-Fi 드라이버나 일부 클라우드 가상 NIC는 네이티브 XDP를 지원하지 않는다. 기본 플래그로 부착이 실패하면 제네릭 모드로 재시도하라고 안내하는 것이 Aya 공식 문서의 권고이기도 하다.

== 검증기: 커널이 내 코드를 믿게 만드는 법

eBPF가 커널 모듈과 결정적으로 다른 점은 검증기다. 커널 모듈은 한 줄만 잘못 써도 시스템 전체를 멈추게 할 수 있지만, eBPF 프로그램은 적재 시점에 검증기를 통과해야만 실행된다. 검증기는 프로그램의 모든 실행 경로를 기호적으로 따라가며 다음을 증명하려 한다.

- 프로그램이 반드시 끝난다(유한 루프, 명령어 수 상한 — 현재 복잡도 한도 100만 명령어).
- 초기화되지 않은 레지스터나 스택을 읽지 않는다.
- 모든 메모리 접근이 경계 안에 있다. 특히 패킷 데이터는 `data` 와 `data_end` 사이만 읽을 수 있다.
- 포인터 산술이 허용된 범위를 벗어나지 않고, 커널 포인터를 사용자 공간으로 흘리지 않는다.
- 호출하는 헬퍼 함수가 해당 프로그램 유형에서 허용된 것이고 인자 타입이 맞다.

=== 경계 검사의 모양

검증기와 가장 자주 싸우게 되는 부분이 패킷 경계 검사다. 규칙은 단순하다. *패킷의 어떤 바이트를 읽기 전에, 그 바이트의 끝이 `data_end` 를 넘지 않는다는 비교문이 같은 경로상에 있어야 한다.* 검증기는 이 비교문을 보고 "이 분기 안에서는 포인터 p부터 n바이트가 안전하다"는 사실을 기억한다. 비교 없이 읽으면 다음과 같은 거절 메시지를 받는다.

```text
invalid access to packet, off=26 size=4, R2(id=0,off=26,r=14)
R2 offset is outside of the packet
```

`r=14` 는 "지금까지 증명된 안전 범위가 14바이트(이더넷 헤더)까지"라는 뜻이다. 26번째 바이트에서 4바이트(IPv4 출발지 주소)를 읽으려면 먼저 `data + 30 <= data_end` 를 검사해야 한다. aya 예제들은 이 패턴을 `ptr_at` 이라는 작은 함수로 감싼다. 우리 eBPF 프로그램도 같다.

```rust
#[inline(always)]
fn ptr_at<T>(ctx: &XdpContext, off: usize) -> Result<*const T, ()> {
    let start = ctx.data();
    let end = ctx.data_end();
    if start + off + mem::size_of::<T>() > end {
        return Err(());
    }
    Ok((start + off) as *const T)
}
```

`#[inline(always)]` 는 장식이 아니다. 함수가 인라인되지 않고 별도 BPF 함수로 남으면, 호출 경계 너머로 경계 정보가 전달되지 않아 검증기가 호출자 쪽 접근을 거부하는 일이 생긴다. 인라인시키면 비교문과 접근이 같은 함수 안, 같은 경로에 놓인다.

=== 판정 로직을 같은 모양으로 쓰기

`ch79-xdpcommon` 의 `load` 함수는 이 패턴을 일반 Rust 슬라이스로 옮긴 것이다.

```rust
#[inline(always)]
fn load<const N: usize>(data: &[u8], off: usize) -> Option<[u8; N]> {
    if off + N > data.len() {
        return None;
    }
    let mut out = [0u8; N];
    out.copy_from_slice(&data[off..off + N]);
    Some(out)
}
```

여기서 `data.len()` 은 `data_end - data` 에 해당한다. 일반 Rust라면 `data.get(off..off+N)` 으로 충분하지만, eBPF 쪽 코드와 *같은 모양* 으로 써 두면 두 구현을 나란히 놓고 비교하기 쉽다. 테스트 `truncated_frames_never_panic` 은 0바이트부터 전체 길이까지 모든 길이로 잘린 프레임을 넣어 판정 함수가 한 번도 패닉하지 않음을 확인한다. 이 테스트는 검증기가 하는 일 — "어떤 입력에서도 경계를 넘지 않는다" — 의 사용자 공간판 근사다. 검증기가 증명으로 하는 일을 우리는 전수 시험으로 흉내 낸다.

=== 검증기와 친해지는 요령

- 루프는 상한이 분명해야 한다. 리눅스 5.3 이후 유계 루프가 허용되지만, IPv6 확장 헤더를 따라가는 루프라면 `for _ in 0..8` 처럼 상수 상한을 둔다.
- 가변 길이 헤더(IPv4 IHL, TCP 데이터 오프셋)를 더한 오프셋으로 접근할 때는 그 오프셋에 상한을 먼저 걸어야 검증기가 범위를 추적할 수 있다. 우리 코드에서 `ihl < 20` 검사를 둔 것도 같은 맥락이다.
- 스택은 512바이트로 제한된다. 큰 버퍼는 Per-CPU 배열 맵을 스크래치 공간으로 쓴다.
- 거절 로그는 길지만 마지막 수십 줄에 원인이 있다. aya 로더에서 `EbpfLoader::new().verifier_log_level(...)` 로 자세한 로그를 얻을 수 있다.

== 맵: 커널과 사용자 공간의 공유 상태

XDP 프로그램은 패킷 하나를 처리하고 끝나는 짧은 함수다. 전역 변수처럼 상태를 유지하고, 사용자 공간과 정보를 주고받으려면 맵을 쓴다. 맵은 커널이 관리하는 자료구조로, eBPF 프로그램은 헬퍼 함수로, 사용자 공간은 `bpf()` 시스템 호출(파일 디스크립터)로 접근한다.

#table(
  columns: (auto, 1fr, 1fr),
  [맵 유형], [구조], [이 장에서의 쓰임 / 대표 용도],
  [`HASH`], [해시 테이블], [`BLOCKLIST`: 차단할 출발지 IP],
  [`PERCPU_ARRAY`], [CPU별 고정 배열], [`COUNTERS`: pass/drop 카운터],
  [`LRU_HASH`], [LRU 축출 해시], [플로 표, 레이트 리미터 (가득 차도 삽입 가능)],
  [`LPM_TRIE`], [최장 접두사 일치], [CIDR 차단 목록(`203.0.113.0/24`)],
  [`RINGBUF`], [다중 생산자 링 버퍼], [이벤트(`PacketLog`) 전송],
  [`DEVMAP`, `XSKMAP`], [장치·소켓 표], [`XDP_REDIRECT` 대상],
)

=== Per-CPU 카운터를 쓰는 이유

XDP는 수신 큐마다, 즉 CPU마다 동시에 실행된다. 일반 배열 맵의 카운터 하나를 여러 CPU가 동시에 증가시키면 원자 연산이 필요하고, 캐시 라인이 CPU 사이를 오가는 핑퐁이 일어나 초당 수천만 패킷 규모에서는 그 자체가 병목이 된다. `PerCpuArray` 는 CPU마다 독립된 복사본을 두므로 잠금 없이 `+= 1` 할 수 있다. 대신 사용자 공간에서 읽을 때 모든 CPU의 값을 더해야 한다. 로더의 `counters.get(&0, 0)?.iter().sum()` 이 그 일이다.

=== 공유 자료형과 `repr(C)`

커널이 링 버퍼로 보낸 구조체를 사용자 공간이 해석하려면 두 쪽의 메모리 배치가 정확히 같아야 한다. Rust의 기본 구조체 배치는 컴파일러가 필드 순서를 바꿀 수 있으므로 `#[repr(C)]` 로 C와 같은 배치를 강제한다.

```rust
#[repr(C)]
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct PacketLog {
    pub src_ipv4: u32, // 네트워크 바이트 순서 그대로
    pub dst_port: u16,
    pub proto: u8,
    pub action: u8,
}
```

필드를 큰 것부터 작은 것 순으로 놓아 패딩이 생기지 않게 했고, 테스트 `log_layout_is_stable` 이 크기가 정확히 8바이트임을 고정한다. 누군가 필드를 추가하거나 순서를 바꾸면 이 테스트가 먼저 실패해, 커널 쪽과 사용자 쪽이 어긋난 채 배포되는 일을 막는다. 이 크레이트를 `no_std` 로 만든 이유도 여기 있다. eBPF 프로그램은 표준 라이브러리 없이 `core` 만으로 컴파일되므로, 공유 크레이트도 `no_std` 여야 양쪽에서 같은 정의를 가져다 쓸 수 있다. 테스트에서만 `extern crate std;` 로 표준 라이브러리를 불러 `HashSet` 등을 쓴다.

=== 바이트 순서 함정

IPv4 주소를 맵의 키로 쓸 때 가장 흔한 버그가 바이트 순서다. 패킷 안의 주소는 네트워크 바이트 순서(빅 엔디언)로 저장되어 있다. eBPF 프로그램이 이 4바이트를 `u32` 로 그대로 읽으면, x86이나 arm64 같은 리틀 엔디언 CPU에서는 "뒤집힌" 정수가 된다. 해결책은 두 가지다. 커널 쪽에서 `u32::from_be` 로 변환해 키를 만들거나, 변환하지 않고 사용자 공간에서도 같은 방식으로 키를 만들거나. 우리는 후자를 택했다. 커널은 패킷의 바이트를 그대로 키로 쓰고, 로더는 `u32::from_ne_bytes(ip.octets())` 로 "옥텟 배열을 메모리에 그대로 놓은 정수"를 만든다. 판정 로직도 `u32::from_ne_bytes(src)` 를 쓰고, 테스트의 정책도 같은 방식으로 키를 만든다. 핵심은 한 가지 규칙을 정하고 세 곳(eBPF, 로더, 공용 로직) 모두가 그 규칙을 따르게 하는 것이다.

== aya: Rust로 eBPF 쓰기

C로 eBPF를 쓰는 전통적인 경로는 clang으로 BPF 오브젝트를 만들고 libbpf(또는 그 이전의 BCC)로 적재하는 것이다. aya는 이 과정 전체를 Rust로 대체한다. eBPF 쪽 코드는 `aya-ebpf` 크레이트로, 사용자 공간 로더는 `aya` 크레이트로 쓰며, libbpf나 BCC 같은 C 의존성이 없다. 사용자 공간은 순수 Rust로 `bpf()` 시스템 호출을 직접 부른다.

#fig("/figures/p10/ch79-aya-workflow.svg", [aya 프로젝트의 빌드·적재 흐름. 검증기를 통과한 프로그램만 JIT되어 부착된다.])

=== 툴체인과 bpf-linker

eBPF 쪽 크레이트는 일반 타깃이 아니라 `bpfel-unknown-none`(리틀 엔디언 BPF) 타깃으로 컴파일한다. 이 타깃용 표준 라이브러리는 미리 빌드되어 있지 않으므로 nightly 툴체인과 `-Z build-std=core` 로 `core` 를 직접 빌드한다. rustc가 만든 LLVM 비트코드를 BPF ELF 오브젝트로 묶는 링커가 `bpf-linker` 다. 정리하면 리눅스 개발 환경에는 다음이 필요하다.

```sh
$ rustup toolchain install nightly --component rust-src
$ cargo install bpf-linker
$ cargo +nightly build -p xdp-drop-ebpf \
    --target bpfel-unknown-none -Z build-std=core --release
$ cargo build -p xdp-drop --release
```

실제 aya 템플릿(`cargo generate https://github.com/aya-rs/aya-template`)은 사용자 공간 크레이트의 `build.rs` 에서 `aya-build` 로 eBPF 크레이트를 자동 빌드하고 `OUT_DIR` 에 오브젝트를 두는 방식을 쓴다. 이 책의 예제는 단계를 눈으로 보이게 하려고 두 번의 `cargo build` 로 나눴다. 템플릿 방식으로 옮기는 것은 연습문제로 남긴다.

=== CO-RE와 BTF

추적용 eBPF 프로그램은 커널 내부 구조체(`struct sock`, `struct task_struct`)의 필드를 읽는다. 문제는 커널 버전과 빌드 옵션마다 이 구조체의 필드 오프셋이 다르다는 것이다. 예전 BCC는 대상 서버에서 커널 헤더로 매번 컴파일하는 방식으로 이를 피했지만, 서버마다 clang과 헤더가 있어야 했다. CO-RE(Compile Once – Run Everywhere)는 커널이 자기 자료형 정보를 BTF(BPF Type Format)로 `/sys/kernel/btf/vmlinux` 에 공개하고, 로더가 적재 시점에 오브젝트 안의 필드 접근을 실제 커널의 오프셋으로 재배치(relocation)하는 방식이다. aya도 BTF 재배치를 지원하며, `aya-tool generate` 로 커널 BTF에서 Rust 바인딩을 생성할 수 있다.

XDP 프로그램은 패킷 바이트만 다루므로 CO-RE가 꼭 필요하지는 않다. 이더넷, IPv4 헤더 배치는 커널 버전과 무관하기 때문이다. 하지만 같은 프로젝트에 kprobe 기반 관측 프로그램을 추가하는 순간 CO-RE가 배포 가능성을 좌우하게 되므로, BTF가 켜진 커널(대부분의 배포판 5.4 이상 기본값)을 운영 기준으로 삼는 것이 좋다.

== 예제 코드 구조

이 장의 코드는 세 덩어리다.

#table(
  columns: (auto, auto, 1fr),
  [경로], [빌드 환경], [역할],
  [`code/crates/ch79-xdpcommon`], [모든 OS, 워크스페이스], [`no_std` 공용 자료형과 판정 로직, 단위 테스트],
  [`code/ebpf/ch79-xdp-drop/xdp-drop-ebpf`], [리눅스, nightly, bpf-linker], [커널에서 실행되는 XDP 프로그램],
  [`code/ebpf/ch79-xdp-drop/xdp-drop`], [리눅스], [사용자 공간 로더(aya, tokio, clap)],
)

#note("macOS에서 빌드되지 않는 예제")[
  `code/ebpf/ch79-xdp-drop` 은 자체 `[workspace]` 를 가진 독립 예제이며 책의 `code/Cargo.toml` 워크스페이스(`crates/*`)에 포함되지 않는다. 따라서 macOS에서 `cargo test` 를 돌려도 이 디렉터리는 빌드되지 않고, 이 책의 검증 과정에서도 컴파일하지 않았다. 버전은 2026년 11월 crates.io 기준 최신인 `aya-ebpf 0.3`, 로더 `aya 0.16` 에 맞췄다. 이 코드는 docs.rs의 aya 0.16.0 / aya-ebpf 0.3.0 API 문서와 크레이트 소스(`Xdp::attach(impl Into<NetworkInterface>, XdpMode)`, `HashMap::insert(&K, &V, flags)`, `PerCpuArray::get(&u32, flags)`)에 대조해 검증했을 뿐, 여기서 컴파일하지는 않았다. 확인 내역은 `research/p10/crate-versions.md` 에 있다. 판정 로직의 정확성은 `cargo test -p ch79-xdpcommon` 으로 어디서나 검증된다.
]

=== README와 Cargo 설정

#raw(read("/code/ebpf/ch79-xdp-drop/README.md"), lang: "markdown", block: true)

최상위 `Cargo.toml` 은 두 크레이트를 묶는 독립 워크스페이스다. eBPF 프로그램에는 언와인딩이 없으므로 `panic = "abort"` 를 쓴다. 이 프로파일 설정은 워크스페이스 루트에만 둘 수 있다.

#raw(read("/code/ebpf/ch79-xdp-drop/Cargo.toml"), lang: "toml", block: true)

eBPF 크레이트는 `aya-ebpf` 와 공용 크레이트 `ch79-xdpcommon` 을 경로 의존성으로 가져온다. 바이너리 이름을 `xdp-drop-ebpf` 로 사용자 공간 바이너리와 다르게 둔 이유는 같은 `target` 디렉터리 안에서 산출물이 겹치지 않게 하기 위해서다.

#raw(read("/code/ebpf/ch79-xdp-drop/xdp-drop-ebpf/Cargo.toml"), lang: "toml", block: true)

#raw(read("/code/ebpf/ch79-xdp-drop/xdp-drop/Cargo.toml"), lang: "toml", block: true)

== 커널 쪽: XDP 프로그램

#raw(read("/code/ebpf/ch79-xdp-drop/xdp-drop-ebpf/src/main.rs"), lang: "rust", block: true)

=== `no_std`, `no_main`, 패닉 핸들러

eBPF 프로그램에는 운영체제도, 힙도, `main` 도 없다. `#![no_std]` 는 `core` 만 쓰겠다는 선언이고, `#![no_main]` 은 진입점을 컴파일러가 만들지 말라는 뜻이다. 진입점은 `#[xdp]` 매크로가 붙은 함수이며, 매크로가 이 함수를 ELF의 `xdp` 섹션에 배치해 로더가 이름(`xdp_drop`)으로 찾을 수 있게 한다. 패닉 핸들러는 형식상 필요하지만 실제로 호출될 수 없어야 한다. 검증기는 무한 루프 `loop {}` 를 허용하지 않으므로, 패닉으로 이어지는 코드(배열 인덱스 범위 검사 실패, `unwrap`)가 하나라도 남아 있으면 적재가 거부된다. 그래서 eBPF 쪽 코드에서는 `unwrap` 대신 `?` 와 `Result` 를 쓰고, 슬라이스 인덱싱 대신 검사된 포인터를 쓴다.

=== 맵 선언

```rust
#[map]
static BLOCKLIST: HashMap<u32, u32> = HashMap::with_max_entries(4096, 0);
#[map]
static COUNTERS: PerCpuArray<u64> = PerCpuArray::with_max_entries(2, 0);
```

`#[map]` 매크로는 이 정적 변수를 ELF의 `maps` 섹션에 맵 정의로 기록한다. 로더가 오브젝트를 적재할 때 이 정의를 읽어 커널에 실제 맵을 만들고, 프로그램 안의 맵 참조를 새 파일 디스크립터로 재배치한다. `max_entries` 는 맵 생성 시 메모리를 미리 확보하는 상한이다. 해시 맵이 가득 차면 삽입이 실패하므로, 차단 목록처럼 운영자가 관리하는 맵은 상한을 넉넉하게, 자동으로 늘어나는 플로 표는 `LruHashMap` 으로 만드는 것이 보통이다.

=== 판정 흐름

`try_xdp_drop` 은 세 단계로 판정한다. 첫째, 이더넷 헤더의 EtherType(오프셋 12)을 읽어 IPv4(`0x0800`)가 아니면 통과시킨다. ARP나 IPv6까지 막으면 서버가 네트워크에서 사라지므로, 모르는 것은 통과시키는 것이 XDP 필터의 기본 자세다. 둘째, IPv4 헤더의 출발지 주소(이더넷 14 + IP 오프셋 12 = 26)를 읽는다. 셋째, 그 주소가 `BLOCKLIST` 에 있으면 드롭 카운터를 올리고 `XDP_DROP`, 아니면 통과 카운터를 올리고 `XDP_PASS` 를 돌려준다.

`BLOCKLIST.get(&src)` 가 `unsafe` 인 이유는, 커널 맵의 값 포인터가 다른 CPU의 갱신과 동시에 읽힐 수 있어 Rust의 별칭 규칙으로 안전을 보장할 수 없기 때문이다. 우리는 값이 있는지만 확인하므로 실제 위험은 없다. 802.1Q VLAN 태그가 붙은 프레임이라면 EtherType이 `0x8100` 이 되어 통과되는데, VLAN 트렁크에 붙는 서버라면 태그를 건너뛰는 처리를 추가해야 한다(연습문제 2).

== 사용자 공간 쪽: 로더

#raw(read("/code/ebpf/ch79-xdp-drop/xdp-drop/src/main.rs"), lang: "rust", block: true)

=== 적재와 부착

`include_bytes_aligned!` 는 eBPF 오브젝트 파일을 실행 파일 안에 8바이트 정렬로 포함시킨다. 일반 `include_bytes!` 는 1바이트 정렬만 보장하는데, aya의 ELF 파서는 정렬된 버퍼를 기대한다. 실행 파일 하나만 배포하면 되므로 운영이 편하다.

`Ebpf::load` 는 ELF를 파싱해 맵을 만들고, `program_mut("xdp_drop")` 은 이름으로 프로그램을 찾는다. `try_into()` 로 `Xdp` 타입으로 바꾼 뒤 `load()` 를 부르는 순간 커널 검증기가 실행된다. 검증 실패는 여기서 에러로 돌아온다. `attach(&iface, mode)` 가 성공하면 그 순간부터 해당 인터페이스로 들어오는 모든 패킷이 우리 프로그램을 지난다. aya 0.16에서는 인터페이스를 `&CStr`(이름) 또는 ifindex(`u32`)로, 모드는 `XdpFlags` 비트 플래그 대신 `XdpMode` 열거형으로 넘긴다(0.13의 `attach(&str, XdpFlags)` 에서 바뀜). `XdpMode::Default` 는 커널이 가능한 최선의 모드(보통 네이티브)를 고르게 하며, 실패하면 `--skb` 로 제네릭 모드를 쓰라고 안내한다.

=== 맵으로 정책 넣기

`HashMap::try_from(bpf.map_mut("BLOCKLIST"))` 로 맵 핸들을 얻고 `insert(key, value, flags)` 로 항목을 넣는다(0.16에서는 키와 값을 참조 `&K`, `&V` 로 받는다). 맵 갱신은 즉시 커널에 반영되며 프로그램을 다시 적재할 필요가 없다. 이것이 eBPF 정책 엔진의 큰 장점이다. 프로그램(로직)은 고정해 두고, 데이터(정책)만 바꾼다. 실제 DDoS 완화 시스템은 이 로더를 상주 데몬으로 만들고, 탐지 계층(80장의 미니 IDS 같은)이 만든 차단 목록을 API로 받아 맵에 반영한다.

=== 관측 루프와 종료

tokio의 `select!` 로 Ctrl-C 신호와 2초 주기 타이머를 함께 기다린다. 타이머가 울릴 때마다 Per-CPU 카운터를 모든 CPU에 걸쳐 합산해 출력한다. 종료 시 `Ebpf` 값이 드롭되면 aya가 프로그램을 인터페이스에서 분리한다. 프로세스가 비정상 종료되어도 파일 디스크립터가 닫히면 커널이 링크를 정리한다. 반대로 프로세스가 죽은 뒤에도 프로그램을 유지하고 싶다면 bpffs(`/sys/fs/bpf`)에 프로그램과 맵을 *고정(pin)* 해야 한다. 운영 환경에서는 로더 재시작 동안 보호가 끊기지 않도록 고정을 쓰는 경우가 많다.

== 어디서나 테스트되는 판정 로직

이제 워크스페이스 크레이트 전체를 보자.

#raw(read("/code/crates/ch79-xdpcommon/src/lib.rs"), lang: "rust", block: true)

=== `Policy` 트레이트

커널 쪽에서 정책은 맵 조회다. 사용자 공간 테스트에서는 `HashSet` 이다. 이 차이를 `Policy` 트레이트로 추상화했다. `decide` 는 `Policy` 를 구현한 무엇이든 받으므로, 테스트는 `HashSet` 기반 `Sets` 를, 향후 사용자 공간 시뮬레이터나 AF_XDP 기반 구현은 다른 저장소를 쓸 수 있다. 판정 로직은 eBPF 프로그램보다 한 단계 더 나아가 목적지 포트 차단도 지원한다. IHL로 IPv4 헤더 길이를 계산하고, TCP/UDP라면 그 뒤 2바이트 오프셋의 목적지 포트를 읽는다. 이 확장을 eBPF 쪽으로 옮기는 것이 연습문제 1이다. 로직을 먼저 공용 크레이트에서 테스트하고, 검증된 형태 그대로 커널 코드로 옮기는 흐름을 체험할 수 있다.

=== 테스트가 보증하는 것

#table(
  columns: (auto, 1fr),
  [테스트], [보증 내용],
  [`drops_blocked_source`], [차단 목록 IP는 DROP, 로그에 목적지 포트 기록],
  [`drops_blocked_port_passes_others`], [텔넷(23) 포트 차단, DNS는 통과],
  [`truncated_frames_never_panic`], [모든 절단 길이에서 패닉 없음, 짧은 프레임은 ABORTED],
  [`non_ipv4_passes`], [IPv6(`0x86dd`)는 통과 — 모르는 것은 막지 않는다],
  [`log_layout_is_stable`], [`PacketLog` 크기 8바이트 고정],
)

```sh
$ cargo test -p ch79-xdpcommon
test result: ok. 5 passed; 0 failed
```

리눅스에서는 한 걸음 더 나갈 수 있다. 커널은 `BPF_PROG_TEST_RUN` 명령으로 적재된 XDP 프로그램에 임의의 바이트 배열을 넣고 반환 코드를 받아 볼 수 있게 해 준다. 같은 테스트 프레임을 공용 로직과 커널 프로그램 양쪽에 넣어 결과가 일치하는지 비교하는 *차분 테스트(differential testing)* 를 CI의 리눅스 러너에서 돌리면, 두 구현이 어긋나는 순간을 바로 잡아낼 수 있다.

== 실행과 디버깅

=== 실험 환경 만들기

운영 서버의 인터페이스에 바로 XDP를 붙이는 것은 위험하다. 네트워크 네임스페이스와 veth 쌍으로 격리된 실험실을 만드는 것이 좋다.

```sh
$ sudo ip netns add lab
$ sudo ip link add veth0 type veth peer name veth1
$ sudo ip link set veth1 netns lab
$ sudo ip addr add 10.99.0.1/24 dev veth0 && sudo ip link set veth0 up
$ sudo ip -n lab addr add 10.99.0.2/24 dev veth1
$ sudo ip -n lab link set veth1 up
$ sudo ./target/release/xdp-drop --iface veth0 --block 10.99.0.2
$ sudo ip netns exec lab ping -c 3 10.99.0.1   # 응답 없음, drop 카운터 증가
```

veth는 네이티브 XDP를 지원하므로 기본 모드로 붙는다. 차단 목록에서 주소를 빼면(맵에서 삭제) 즉시 핑이 다시 통한다.

=== bpftool로 들여다보기

`bpftool` 은 커널에 적재된 BPF 객체를 조회하는 표준 도구다.

```sh
$ sudo bpftool prog show                 # 적재된 프로그램 목록, id, 태그
$ sudo bpftool net show dev veth0        # 인터페이스에 붙은 XDP/tc 프로그램
$ sudo bpftool map dump name BLOCKLIST   # 맵 내용(키는 16진 바이트)
$ sudo bpftool prog dump xlated id 42    # 검증 후 변환된 명령어
$ sudo bpftool prog profile id 42 duration 5 cycles instructions
```

`map dump` 의 키가 `0a 63 00 02` 로 보인다면 네트워크 바이트 순서 그대로 저장된 것이다. 앞서 정한 규칙이 지켜지고 있는지 운영 중에 확인하는 방법이다. 디버그 출력이 필요하면 `aya-log` 크레이트로 eBPF 프로그램 안에서 `info!` 를 쓰고 사용자 공간에서 받아 볼 수 있다. 다만 로그는 링 버퍼를 지나므로 패킷마다 찍으면 성능이 크게 떨어진다. 개발 중에만 쓴다.

=== 성능 감각

드라이버 XDP 드롭은 최신 서버 CPU 코어 하나당 초당 1,000만–2,000만 패킷 수준을 처리하는 것으로 보고된다. 같은 드롭을 nftables 규칙으로 하면 대략 그 몇 분의 일, 사용자 공간에서 받아 버리면 훨씬 더 낮다. 정확한 수치는 NIC, 드라이버, 패킷 크기에 따라 크게 달라지므로 82장의 측정 원칙대로 직접 재야 한다. 측정에는 보통 패킷 생성기(`pktgen`, TRex)를 다른 서버에 두고, 대상 서버의 `ethtool -S` 카운터와 BPF 카운터를 함께 본다.

#practice("DDoS 방어 계층의 XDP")[
  대규모 사업자의 공개 발표를 일반화하면 구조는 비슷하다. 엣지 서버마다 XDP 프로그램이 상주하고, 별도 분석 계층이 샘플링된 트래픽에서 공격 시그니처(출발지 대역, 패킷 길이, 특정 UDP 포트, 비정상 TCP 플래그 조합)를 뽑아 맵에 규칙을 밀어 넣는다. 규칙은 수 초 안에 전 세계 서버에 반영되고, 공격이 끝나면 TTL로 자동 만료된다. 국내 금융권·공공기관 망에서는 회선 앞단의 전용 DDoS 장비와 ISP 클린존이 1차 방어를 맡고, 서버 단 XDP는 장비를 우회해 들어온 잔여 트래픽이나 내부 확산을 막는 2차 계층으로 쓰는 것이 현실적이다. 어떤 경우든 핵심은 "로직은 고정, 정책은 데이터"라는 분리다.
]

#security("eBPF 자체가 공격 표면이다")[
  eBPF는 강력한 만큼 위험하다. (1) 프로그램 적재에는 `CAP_BPF` 와 네트워크 프로그램이라면 `CAP_NET_ADMIN` 이 필요하다. 로더 컨테이너에 `privileged` 를 주지 말고 필요한 능력만 준다. (2) 비특권 사용자의 eBPF 사용(`kernel.unprivileged_bpf_disabled`)은 검증기 버그를 이용한 권한 상승 사례가 반복되어 대부분의 배포판에서 기본 비활성화되어 있다. 켜지 않는다. (3) 공격자가 루트를 얻으면 eBPF 루트킷으로 특정 패킷을 숨기거나 백도어 트래픽을 은밀히 처리할 수 있다. 정상 상태의 `bpftool prog show` 목록을 기준선으로 남기고, 낯선 프로그램이 나타나면 경보를 내야 한다. (4) XDP 드롭은 커널 로그도 conntrack 기록도 남기지 않는다. 차단 사실이 감사 기록에서 사라지지 않도록 카운터와 샘플 로그를 반드시 SIEM으로 보낸다. (5) 잘못된 차단 목록 하나가 서버 전체를 고립시킬 수 있으므로, 관리망 대역은 항상 통과시키는 예외 규칙을 프로그램 로직에 박아 두는 것이 안전하다.
]

== 요약

- eBPF는 검증기를 통과한 작은 프로그램을 커널 훅에서 실행하는 기술이며, XDP는 `sk_buff` 생성 전 드라이버 수준에서 패킷을 처리하는 가장 앞단의 훅이다.
- 앞쪽 훅(XDP)은 싸지만 문맥이 적고, 뒤쪽 훅(tc, netfilter)은 비싸지만 메타데이터와 연결 상태를 안다. 송신 방향 처리는 tc의 몫이다.
- 검증기는 모든 경로에서 경계·종료·타입 안전을 증명하려 한다. 패킷 접근 앞의 `data_end` 비교와 `#[inline(always)]` 가 핵심 패턴이다.
- 맵은 커널과 사용자 공간의 공유 상태다. 카운터는 Per-CPU 배열, 정책은 해시나 LPM 트라이, 이벤트는 링 버퍼를 쓴다. 공유 구조체는 `repr(C)` 로 배치를 고정한다.
- aya는 eBPF 쪽(`aya-ebpf`, `bpfel-unknown-none`, bpf-linker)과 로더(`aya`)를 모두 Rust로 쓰게 해 준다.
- 판정 로직을 `no_std` 공용 크레이트로 분리하면 리눅스가 아닌 환경에서도 단위 테스트로 정확성을 확정할 수 있다.

#exercises(
  [`ch79-xdpcommon` 의 목적지 포트 차단 기능을 eBPF 프로그램으로 옮기고, `BLOCKED_PORTS` 해시 맵을 추가하라. IHL을 더한 가변 오프셋 접근이 검증기를 통과하도록 상한 검사를 어떻게 넣어야 하는지 설명하라.],
  [802.1Q VLAN 태그(EtherType `0x8100`)를 하나 건너뛰는 처리를 판정 로직에 추가하고, 태그가 붙은 프레임으로 테스트를 작성하라.],
  [`BLOCKLIST` 를 `LpmTrie` 로 바꿔 `203.0.113.0/24` 같은 CIDR 단위 차단을 지원하라. 키 구조(접두사 길이 + 주소)를 설명하라.],
  [`RingBuf` 맵으로 드롭된 패킷의 `PacketLog` 를 사용자 공간에 보내고, 초당 최대 100건만 보내도록 샘플링하라. 샘플링이 없으면 어떤 문제가 생기는가?],
  [같은 차단 규칙을 nftables로 구현하고, veth 실험실에서 pktgen으로 초당 패킷을 늘려 가며 XDP와 nftables의 CPU 사용률을 비교하라.],
  [예제를 aya 템플릿 구조(`build.rs` 의 `aya-build`)로 옮기고, 프로그램과 맵을 bpffs에 고정해 로더를 재시작해도 차단이 유지되게 하라.],
)
