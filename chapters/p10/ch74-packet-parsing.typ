#import "/style/theme.typ": *

= 패킷 파싱(etherparse)과 pcap

#intro[
  - 바이트 배열에서 이더넷·IPv4·IPv6·TCP·UDP 헤더를 안전하게 꺼내는 법
  - etherparse의 "슬라이스" 모델: 복사 없는 지연 파싱과 단계별 길이 검증
  - pcap 파일 형식을 직접 구현: 매직 넘버, 바이트 순서, 타임스탬프 정밀도
  - 신뢰할 수 없는 입력에 대한 방어: 레코드 크기 상한, 잘린 프레임, 깨진 헤더
  - 방향과 무관한 플로 키로 트래픽 통계 내기
  - 테스트용 패킷을 코드로 합성하는 법(PacketBuilder)
]

지금까지는 커널이 TCP와 UDP를 처리해 준 뒤의 "바이트 스트림"과 "데이터그램"만 다뤘다. 이 장에서는 그 아래로 내려가 와이어에 실제로 흐르는 프레임을 직접 읽는다. Wireshark와 tcpdump가 하는 일, IDS·NDR 장비가 하는 일, 80장에서 만들 미니 IDS가 하는 일의 출발점이 바로 "바이트 배열을 헤더 구조로 해석하기"다.

패킷 파서는 보안 관점에서 가장 위험한 코드 중 하나다. 입력은 전적으로 공격자가 통제하고, 헤더마다 길이 필드가 있어 그 값을 믿는 순간 버퍼 밖을 읽는다. tcpdump와 Wireshark 해석기에서 지난 20년간 보고된 CVE가 수백 건이고, 그 대부분이 C의 경계 검사 누락이었다. Rust는 슬라이스 인덱싱에서 경계를 강제하므로 메모리 오염은 막아 주지만, 패닉(서비스 거부)과 논리 오류까지 막아 주지는 않는다. 이 장의 목표는 "어떤 바이트가 들어와도 패닉하지 않고, 해석할 수 없으면 정확한 오류를 돌려주는" 파서를 쓰는 것이다.

== 프레임의 해부

#fig("/figures/p10/ch74-layers.svg", [TCP SYN 프레임의 계층 구조와 etherparse 슬라이스])

2부에서 본 캡슐화를 바이트 수준에서 다시 보자. 이더넷 II 프레임은 목적지 MAC 6바이트, 출발지 MAC 6바이트, EtherType 2바이트로 시작한다. 캡처 파일에는 프리앰블과 FCS(CRC)가 보통 빠져 있다. NIC가 떼어 내기 때문이다. EtherType이 `0x0800` 이면 IPv4, `0x86DD` 면 IPv6, `0x0806` 이면 ARP, `0x8100` 이면 802.1Q VLAN 태그가 4바이트 끼어 있고 그 뒤에 진짜 EtherType이 온다.

IPv4 헤더의 첫 바이트는 버전(상위 4비트)과 IHL(하위 4비트)이다. IHL은 헤더 길이를 4바이트 단위로 센 값이므로 최소 5(20바이트), 최대 15(60바이트)다. 5보다 작은 IHL은 그 자체로 잘못된 패킷이다. 오프셋 9는 프로토콜 번호(6=TCP, 17=UDP, 1=ICMP), 오프셋 12\~19는 출발지·목적지 주소다. 전체 길이(오프셋 2) 필드는 IP 헤더를 포함한 데이터그램 길이인데, 이더넷 최소 프레임 크기(60바이트)를 맞추려 붙은 패딩 때문에 실제 프레임보다 짧을 수 있다. 반대로 프레임보다 길다면 캡처가 잘렸거나(snaplen), 패킷이 조작된 것이다.

TCP 헤더는 포트 2개, 순서 번호, 확인 번호, 데이터 오프셋(4바이트 단위 헤더 길이), 플래그, 윈도, 체크섬, 긴급 포인터, 그리고 옵션으로 이뤄진다. UDP 헤더는 8바이트 고정이다.

#table(
  columns: (auto, auto, auto, 1fr),
  [계층], [길이 결정 필드], [최소], [검증할 것],
  [Ethernet II], [고정], [14], [EtherType, VLAN 태그 반복],
  [IPv4], [IHL × 4], [20], [IHL ≥ 5, total_len ≥ IHL×4, total_len ≤ 남은 바이트],
  [IPv6], [고정 + 확장 헤더 체인], [40], [payload_len, 확장 헤더 길이·개수],
  [TCP], [Data Offset × 4], [20], [offset ≥ 5, 옵션 길이],
  [UDP], [고정 / length 필드], [8], [length ≥ 8, length ≤ 남은 바이트],
)

여기서 이미 파서가 해야 할 검사가 열 개가 넘는다. 직접 짜면 빠뜨리기 쉽다. 그래서 이 장은 프레임 해석을 etherparse에 맡기고, 그보다 단순한 pcap 파일 형식은 직접 구현하는 방식을 택한다. 검증된 파서를 쓰는 부분과 직접 쓰는 부분을 둘 다 경험하는 것이 목적이다.

== etherparse의 설계

=== 슬라이스와 헤더

etherparse(이 책은 0.21을 쓴다)는 두 가지 API를 제공한다.

#table(
  columns: (auto, 1fr, auto),
  [API], [동작], [용도],
  [`SlicedPacket::from_ethernet`], [원본 버퍼를 가리키는 슬라이스들. 필요한 필드만 그때그때 읽는다], [고속 분석, 필터],
  [`PacketHeaders::from_ethernet_slice`], [헤더를 구조체로 복사해 꺼낸다], [헤더를 수정·재조립할 때],
  [`PacketBuilder`], [헤더를 조립하고 길이·체크섬을 계산해 쓴다], [테스트 데이터, 패킷 생성],
)

`SlicedPacket` 은 할당이 없다. `Ipv4Slice` 는 내부적으로 `&[u8]` 하나를 들고 있고, `source_addr()` 를 부르면 그 순간 오프셋 12에서 4바이트를 읽는다. 초당 수백만 패킷을 보는 도구에서 이 차이는 크다. 대신 슬라이스는 원본 버퍼의 수명에 묶이므로, 패킷을 오래 보관하려면 필요한 필드를 꺼내 별도 구조체에 담아야 한다. 예제의 `Summary` 가 그 역할을 한다.

`SlicedPacket` 의 필드 구조는 다음과 같다(0.14 이후 정리된 형태).

```rust
pub struct SlicedPacket<'a> {
    pub link: Option<LinkSlice<'a>>,        // Ethernet2 등
    pub link_exts: ...,                      // VLAN 태그들 (vlan_ids()로 조회)
    pub net: Option<NetSlice<'a>>,          // Ipv4 / Ipv6 / Arp
    pub transport: Option<TransportSlice<'a>>, // Tcp / Udp / Icmpv4 / Icmpv6
}
```

모든 계층이 `Option` 이라는 점이 중요하다. ARP 프레임은 `net` 이 IP가 아니고 `transport` 가 없다. IP 조각(fragment)의 두 번째 이후 조각은 전송 계층 헤더가 없으므로 `transport` 가 `None` 이다. 파서가 모르는 프로토콜(GRE, ESP 등)도 `transport` 는 `None` 이다. 코드는 이 모든 경우를 패턴 매칭으로 다뤄야 하고, Rust 컴파일러는 빠뜨린 경우를 경고해 준다.

=== 오류 모델

`from_ethernet` 은 실패하면 `SliceError` 를 돌려준다. 오류에는 "어느 계층에서, 어떤 길이가, 얼마나 모자랐는지"가 담겨 있다. 예를 들어 IPv4 헤더 도중 잘린 프레임은 `Len(LenError { required_len: 20, len: 6, layer: Ipv4Header, .. })` 같은 형태다. 예제는 이를 `to_string()` 으로 문자열로 바꿔 넘기지만, IDS라면 오류 종류별로 카운터를 따로 두는 것이 좋다. "잘못된 IHL" 패킷이 갑자기 늘면 그것 자체가 회피 시도(evasion)의 신호다.

== 예제 구조

`code/crates/ch74-pktparse` 는 세 부분으로 나뉜다.

#table(
  columns: (auto, 1fr),
  [부분], [내용],
  [1. pcap 형식], [`PcapHeader`, `PcapRecord`, `PcapReader`(반복자), `PcapWriter`, `PcapError`],
  [2. 프레임 요약], [`summarize(frame) -> Summary`, `Proto`, `TcpFlags`, tcpdump 스타일 `Display`],
  [3. 플로 통계], [`FlowKey`(방향 무관), `FlowStat`, `analyze(reader) -> Stats`],
)

```sh
$ cargo test -p ch74-pktparse
test tests::summarizes_tcp_syn ... ok
test tests::summarizes_udp_payload ... ok
test tests::rejects_truncated_frame ... ok
test tests::pcap_round_trip_and_flows ... ok
test tests::big_endian_header_is_detected ... ok
test tests::rejects_bad_magic_and_huge_record ... ok
```

80장의 미니 IDS는 이 크레이트를 경로 의존성으로 가져다 `summarize` 를 그대로 쓴다. 파서와 탐지 로직이 분리되어 있으므로, 입력이 pcap 파일이든 라이브 캡처든 eBPF가 보내 준 이벤트든 탐지기는 바뀌지 않는다.

== pcap 파일 형식 구현

=== 형식 개요

#fig("/figures/p10/ch74-pcap-format.svg", [pcap 파일: 24바이트 글로벌 헤더와 16바이트 레코드 헤더 + 프레임의 반복])

libpcap이 1990년대 초에 정한 pcap 형식은 놀랄 만큼 단순하다. 파일 맨 앞에 24바이트 글로벌 헤더가 오고, 그 뒤로 "16바이트 레코드 헤더 + 프레임 바이트"가 반복된다. 끝을 알리는 표식은 없다. 파일이 끝나면 레코드도 끝난다. 이 단순함 덕분에 거의 모든 도구가 pcap을 읽고 쓴다. 최근 Wireshark의 기본 저장 형식은 블록 구조로 된 pcapng(여러 인터페이스, 주석, 이름 해석 정보 포함)지만, `tcpdump -w` 의 기본 출력과 대부분의 보안 장비 내보내기는 여전히 pcap이다.

#table(
  columns: (auto, auto, 1fr),
  [오프셋], [크기], [필드],
  [0], [4], [magic: `0xa1b2c3d4`(µs) 또는 `0xa1b23c4d`(ns)],
  [4], [2], [version_major = 2],
  [6], [2], [version_minor = 4],
  [8], [4], [thiszone (항상 0)],
  [12], [4], [sigfigs (항상 0)],
  [16], [4], [snaplen: 캡처한 최대 길이],
  [20], [4], [linktype (1 = 이더넷). 상위 비트는 FCS 정보],
)

레코드 헤더는 `ts_sec`, `ts_usec`(또는 `ts_nsec`), `incl_len`(파일에 저장된 바이트 수), `orig_len`(회선상 원래 길이) 네 개의 32비트 정수다. `tcpdump -s 96` 처럼 snaplen을 작게 주면 `incl_len` 은 96, `orig_len` 은 1514처럼 차이가 난다. 트래픽 양을 셀 때는 반드시 `orig_len` 을 써야 한다. 예제의 `analyze` 가 `rec.orig_len` 을 더하는 이유다.

=== 바이트 순서 판별

pcap에는 바이트 순서 필드가 따로 없다. 파일을 쓴 기계의 네이티브 순서로 모든 정수를 쓰고, 읽는 쪽은 매직 넘버가 어떻게 보이는지로 판단한다. 리틀 엔디언 기계(x86, ARM 대부분)가 쓴 파일의 첫 4바이트는 `d4 c3 b2 a1` 이고, 빅 엔디언 기계(옛 SPARC, 일부 네트워크 장비)가 쓴 파일은 `a1 b2 c3 d4` 다.

```rust
let magic_le = u32::from_le_bytes(g[0..4].try_into().unwrap());
let (le, nanos) = match magic_le {
    MAGIC_US => (true, false),
    MAGIC_NS => (true, true),
    m if m.swap_bytes() == MAGIC_US => (false, false),
    m if m.swap_bytes() == MAGIC_NS => (false, true),
    m => return Err(PcapError::BadMagic(m)),
};
```

첫 4바이트를 리틀 엔디언으로 해석해 본다. 매직과 같으면 파일이 리틀 엔디언이다. 바이트를 뒤집은 값이 매직과 같으면 빅 엔디언이다. 둘 다 아니면 pcap이 아니다. pcapng 파일(`0a 0d 0d 0a`)도 여기서 `BadMagic` 으로 걸러진다. 오류에 실제 매직 값을 담아 두면 "pcapng를 넘겼다"는 사실을 사용자 메시지로 안내할 수 있다.

헤더의 나머지 필드는 판별된 순서로 읽는다. 이후 레코드를 읽을 때 매번 "파일 순서 → 호스트 순서" 변환을 해야 하는데, 예제는 이를 `swapped` 플래그 하나로 표현한다.

```rust
swapped: le != cfg!(target_endian = "little"),
...
fn u32_at(&self, b: &[u8]) -> u32 {
    let a: [u8; 4] = b.try_into().unwrap();
    let v = u32::from_ne_bytes(a);
    if self.header.swapped { v.swap_bytes() } else { v }
}
```

`from_ne_bytes` 는 호스트 네이티브 순서로 읽는다. 파일 순서가 호스트와 같으면 그대로, 다르면 뒤집는다. `cfg!(target_endian = ...)` 은 컴파일 시점 상수이므로 비용이 없다. 이 방식은 libpcap 자체의 구현과 같다. 물론 `le` 플래그를 들고 `from_le_bytes`/`from_be_bytes` 중 하나를 고르는 방식도 똑같이 정확하다. 헤더를 읽는 클로저 `rd` 는 그 방식을 썼다. 두 방식을 한 파일에 둔 것은 비교를 위해서다.

`linktype` 의 상위 4비트는 FCS 포함 여부 등 부가 정보에 쓰이므로 `& 0x0fff_ffff` 로 지운다. linktype이 1(이더넷)이 아닌 파일, 예를 들어 리눅스 "any" 인터페이스에서 뜬 캡처(113, Linux cooked SLL)나 루프백 캡처(macOS `lo0` 은 0, BSD loopback)는 `from_ethernet` 으로 해석하면 안 된다. 예제는 linktype을 노출만 하고 분기는 호출자에게 맡긴다. 연습문제에서 SLL 지원을 추가해 보자.

=== 레코드 읽기와 크기 상한

```rust
pub fn next_record(&mut self) -> Result<Option<PcapRecord>, PcapError> {
    let mut h = [0u8; 16];
    match self.inner.read_exact(&mut h) {
        Ok(()) => {}
        Err(e) if e.kind() == io::ErrorKind::UnexpectedEof => return Ok(None),
        Err(e) => return Err(e.into()),
    }
    let incl = self.u32_at(&h[8..12]);
    if incl > MAX_RECORD {
        return Err(PcapError::TooLarge(incl));
    }
    let mut data = vec![0u8; incl as usize];
    self.inner.read_exact(&mut data)?;
    ...
}
```

이 함수에서 가장 중요한 줄은 `incl > MAX_RECORD` 검사다. `incl_len` 은 파일이 주장하는 값일 뿐이다. 이 값을 믿고 바로 `vec![0; incl]` 을 하면, 공격자가 만든 16바이트짜리 레코드 헤더 하나(`incl_len = 0xffffffff`)로 4GiB 할당을 일으킬 수 있다. 메모리 부족으로 프로세스가 죽거나(OOM), 운이 나쁘면 시스템 전체가 스왑에 빠진다. 서버에 업로드된 pcap을 분석하는 서비스, 메일 첨부 pcap을 자동 분석하는 샌드박스라면 이것이 곧 원격 서비스 거부다.

상한 값은 어떻게 정할까? 이더넷 점보 프레임이 9KB 남짓, 오프로드(TSO/GRO)가 켜진 상태에서 호스트에서 뜬 캡처는 64KB까지 커질 수 있다. libpcap은 최대 snaplen을 262144(256KiB)로 정해 두었으므로 예제도 같은 값을 쓴다. 더 엄격하게 하려면 글로벌 헤더의 `snaplen` 과 비교해, 그보다 큰 레코드를 거부할 수도 있다.

파일 끝 처리도 눈여겨보자. 레코드 헤더를 읽다가 `UnexpectedEof` 가 나면 "정상 종료"로 본다. 그러나 레코드 헤더는 다 읽었는데 프레임 바이트를 읽다가 EOF가 나면 그것은 오류다. 캡처 도중 디스크가 가득 차거나 프로세스가 죽어 마지막 레코드가 잘린 파일은 흔하다. 엄밀히 하면 "헤더를 1~15바이트만 읽고 EOF"도 잘린 파일이지만, `read_exact` 는 그 둘을 구분해 주지 않는다. 실무 도구는 보통 잘린 마지막 레코드를 경고와 함께 버린다.

=== 반복자로 감싸기

```rust
impl<R: Read> Iterator for PcapReader<R> {
    type Item = Result<PcapRecord, PcapError>;
    fn next(&mut self) -> Option<Self::Item> {
        self.next_record().transpose()
    }
}
```

`Result<Option<T>, E>` 를 `Option<Result<T, E>>` 로 바꾸는 `transpose()` 한 번으로 반복자가 된다. 덕분에 `for rec in reader { let rec = rec?; ... }` 처럼 쓸 수 있고, `filter_map`, `take`, `count` 같은 반복자 어댑터를 모두 쓸 수 있다. `PcapReader<R: Read>` 로 일반화했으므로 `File`, `BufReader<File>`, 메모리의 `Cursor<Vec<u8>>`, 심지어 `TcpStream`(원격 캡처 스트림)도 넣을 수 있다. 파일을 읽을 때는 반드시 `BufReader` 로 감싸자. 레코드마다 `read_exact` 가 두 번씩 불리므로 버퍼 없이 읽으면 시스템 호출이 패킷 수의 두 배가 된다.

=== 쓰기

`PcapWriter` 는 리틀 엔디언·마이크로초 형식으로만 쓴다. 테스트 데이터를 만드는 것이 주목적이다. 생성자가 글로벌 헤더를 쓰고, `write` 가 레코드 헤더와 프레임을 쓴다. `incl_len` 과 `orig_len` 을 모두 프레임 길이로 둔다. 이렇게 만든 파일은 Wireshark로 그대로 열린다. 실제로 예제 테스트의 바이트를 파일로 저장해 열어 보면 세 패킷이 정상 해석되고 네 번째(0으로 채운 10바이트)는 "Malformed Packet"으로 표시된다.

== 프레임 요약

=== Summary 구조

```rust
pub struct Summary {
    pub src: IpAddr,
    pub dst: IpAddr,
    pub sport: u16,
    pub dport: u16,
    pub proto: Proto,
    pub payload_len: usize,
    pub vlan: Option<u16>,
}
```

`IpAddr` 는 V4와 V6를 아우르는 열거형이다. 분석 코드가 주소 체계를 신경 쓰지 않게 하려면 가능한 한 빨리 `IpAddr` 로 통일하는 것이 좋다. `Proto` 열거형은 TCP일 때만 플래그를 들고 있다. "UDP인데 SYN 플래그가 있다" 같은 불가능한 상태를 타입으로 표현할 수 없게 만드는 것이다.

=== summarize 읽기

```rust
pub fn summarize(frame: &[u8]) -> Result<Summary, String> {
    let pkt = SlicedPacket::from_ethernet(frame).map_err(|e| e.to_string())?;
    let vlan = pkt.vlan_ids().first().map(|id| id.value());
    let (src, dst, ipproto): (IpAddr, IpAddr, u8) = match &pkt.net {
        Some(NetSlice::Ipv4(v4)) => {
            let h = v4.header();
            (h.source_addr().into(), h.destination_addr().into(), h.protocol().0)
        }
        Some(NetSlice::Ipv6(v6)) => {
            let h = v6.header();
            (h.source_addr().into(), h.destination_addr().into(), h.next_header().0)
        }
        _ => return Err("not an IP packet".into()),
    };
```

`vlan_ids()` 는 802.1Q/802.1ad 태그를 바깥에서 안쪽 순으로 돌려준다. Q-in-Q(이중 태그) 망에서는 두 개가 나온다. 예제는 바깥 태그만 기록한다. 데이터센터 캡처를 분석할 때 VLAN별로 트래픽을 나눠 보는 것은 흔한 요구다.

`h.protocol()` 은 `IpNumber` 라는 새 타입을 돌려준다. `.0` 으로 안의 `u8` 을 꺼낸다. etherparse는 이런 새 타입(`IpNumber`, `EtherType`)을 써서 "프로토콜 번호"와 "그냥 숫자"를 타입으로 구분한다. IPv6의 `next_header` 는 확장 헤더가 있으면 그 확장 헤더의 번호다. etherparse는 알려진 확장 헤더를 건너뛰고 전송 계층을 찾아 주므로, `transport` 필드는 확장 헤더 뒤의 TCP/UDP를 정확히 가리킨다. 다만 `ipproto` 변수는 첫 next_header이므로 `Proto::Other` 에 쓰이는 값은 확장 헤더 번호일 수 있다. 정밀한 도구라면 `v6.payload().ip_number` 를 쓰자.

```rust
    let (sport, dport, proto, payload_len) = match &pkt.transport {
        Some(TransportSlice::Tcp(t)) => (
            t.source_port(),
            t.destination_port(),
            Proto::Tcp { flags: TcpFlags { syn: t.syn(), ack: t.ack(), fin: t.fin(), rst: t.rst() } },
            t.payload().len(),
        ),
        Some(TransportSlice::Udp(u)) => (u.source_port(), u.destination_port(), Proto::Udp, u.payload().len()),
        Some(TransportSlice::Icmpv4(i)) => (0, 0, Proto::Icmp, i.payload().len()),
        Some(TransportSlice::Icmpv6(i)) => (0, 0, Proto::Icmp, i.payload().len()),
        _ => (0, 0, Proto::Other(ipproto), 0),
    };
```

TCP 페이로드 길이는 "IP 전체 길이 − IP 헤더 − TCP 헤더"로 계산되며, etherparse가 이 계산과 검증을 대신 해 준다. 이더넷 패딩은 IP 전체 길이 기준으로 잘려 나가므로 페이로드에 섞이지 않는다. 직접 짠 파서에서 흔한 버그가 패딩을 페이로드로 착각하는 것이다. 60바이트 최소 프레임의 순수 ACK가 "페이로드 6바이트"로 집계되는 식이다.

ICMP는 포트가 없으므로 0을 넣는다. 더 자세히 하려면 ICMP type/code를 넣을 자리를 따로 만들어야 한다. 80장에서 ICMP 스윕(ping sweep)을 탐지하려면 이 확장이 필요하다.

=== tcpdump 스타일 출력

`Display` 구현은 `10.0.0.1:40000 > 10.0.0.2:443 TCP[S] len=0` 처럼 tcpdump와 비슷한 한 줄 요약을 만든다. 플래그는 tcpdump 관례대로 SYN=`S`, ACK=`.`, FIN=`F`, RST=`R` 이다. 요약 문자열을 테스트에서 직접 비교하면(`summarizes_tcp_syn`) 출력 형식이 바뀔 때 테스트가 알려 준다. 로그 형식은 다른 시스템(SIEM 파서)이 의존하는 인터페이스이므로, 이렇게 고정해 두는 것이 좋다.

IPv6 주소는 `[2001:db8::1]:443` 처럼 대괄호로 감싸야 포트와 구분된다. 현재 구현은 이를 하지 않으므로 IPv6 출력이 모호하다. 연습문제로 남긴다.

== 플로 통계

=== 방향과 무관한 키

TCP 연결 하나는 양방향 패킷으로 이뤄진다. 클라이언트→서버 패킷의 (출발지, 목적지)는 서버→클라이언트 패킷에서 뒤바뀐다. 둘을 같은 플로로 묶으려면 순서를 정규화해야 한다.

```rust
pub fn from_summary(s: &Summary) -> Self {
    ...
    let x = (s.src, s.sport);
    let y = (s.dst, s.dport);
    if x <= y { FlowKey { a: x, b: y, proto: p } } else { FlowKey { a: y, b: x, proto: p } }
}
```

`(IpAddr, u16)` 튜플은 사전식 순서(`PartialOrd`)가 정의되어 있으므로 작은 쪽을 `a` 에 둔다. 어떤 방향 패킷이 와도 같은 키가 나온다. 이것을 흔히 "5-튜플의 정규화" 또는 대칭 해시라고 부른다. NIC의 RSS(수신 측 분산)가 같은 연결의 양방향을 같은 CPU 큐에 보내려면 대칭 해시 키를 써야 하는데, 원리가 같다.

단점도 있다. 키만 보고는 누가 클라이언트인지 알 수 없다. 방향을 알려면 플로의 첫 SYN을 본 쪽을 클라이언트로 기록하거나, "포트 번호가 작은 쪽이 서버"라는 휴리스틱을 쓴다(정확하지 않다). 실무 플로 기록(NetFlow/IPFIX)은 단방향 플로 두 개를 따로 기록하고, 분석 단계에서 묶는다.

=== analyze

```rust
pub fn analyze<R: Read>(reader: PcapReader<R>) -> Result<Stats, PcapError> {
    let mut st = Stats::default();
    for rec in reader {
        let rec = rec?;
        match summarize(&rec.data) {
            Ok(s) => {
                let e = st.flows.entry(FlowKey::from_summary(&s)).or_default();
                e.packets += 1;
                e.bytes += rec.orig_len as u64;
            }
            Err(_) => st.errors += 1,
        }
    }
    Ok(st)
}
```

파일 형식 오류(`PcapError`)와 프레임 해석 오류는 다르게 다룬다. 파일 형식이 깨지면 이후 레코드의 경계를 알 수 없으므로 중단한다(`?`). 프레임 하나가 해석되지 않는 것은 흔한 일(비IP 프레임, 잘린 캡처)이므로 세기만 하고 계속한다. 분석 결과에 오류 수를 함께 보고해야 "통계가 전체 트래픽의 몇 %를 반영하는지" 알 수 있다.

`HashMap::entry(...).or_default()` 는 키가 없으면 기본값을 넣고 가변 참조를 돌려준다. 조회와 삽입을 한 번의 해시 계산으로 끝내는 관용구다.

이 통계 표에는 상한이 없다. 공격자가 출발지 포트를 바꿔 가며 패킷 100만 개를 보내면 플로도 100만 개가 된다. pcap 파일 분석에서는 파일 크기가 상한 역할을 하지만, 라이브 트래픽에서는 반드시 표 크기 상한과 오래된 항목 제거가 필요하다. 80장의 탐지기가 `max_sources` 와 `gc` 를 갖는 이유다.

== 전체 코드

#raw(read("/code/crates/ch74-pktparse/src/lib.rs"), lang: "rust", block: true)

== 테스트용 패킷 합성

=== PacketBuilder

실제 캡처 파일을 테스트 픽스처로 저장소에 넣는 방법도 있지만, 바이너리 파일은 리뷰하기 어렵고 무엇을 시험하는지 드러나지 않는다. 예제는 etherparse의 `PacketBuilder` 로 필요한 패킷을 코드에서 만든다.

```rust
fn tcp(src: [u8; 4], dst: [u8; 4], sp: u16, dp: u16, syn: bool, payload: &[u8]) -> Vec<u8> {
    let b = PacketBuilder::ethernet2([2, 0, 0, 0, 0, 1], [2, 0, 0, 0, 0, 2])
        .ipv4(src, dst, 64)
        .tcp(sp, dp, 1000, 65535);
    let b = if syn { b.syn() } else { b.ack(1) };
    let mut v = Vec::with_capacity(b.size(payload.len()));
    b.write(&mut v, payload).unwrap();
    v
}
```

`PacketBuilder` 는 타입 상태(type-state) 패턴을 쓴다. `ethernet2()` 다음에는 `ipv4()`/`ipv6()` 만, 그다음에는 `tcp()`/`udp()` 만 부를 수 있다. TCP 헤더 다음에 IP 헤더를 붙이는 잘못된 조립은 컴파일되지 않는다. `write` 는 IP 전체 길이, IP 헤더 체크섬, TCP 체크섬(의사 헤더 포함)을 모두 계산해 준다. MAC 주소 `02:...` 는 "로컬 관리 주소" 비트가 켜진 값으로, 실제 장비와 겹치지 않는다. IP 주소도 문서용 대역이나 사설 대역(10.0.0.0/8)을 쓴다.

=== 테스트가 확인하는 것

#table(
  columns: (auto, 1fr),
  [테스트], [확인 내용],
  [`summarizes_tcp_syn`], [포트·플래그 해석, 출력 문자열 형식],
  [`summarizes_udp_payload`], [UDP 페이로드 길이],
  [`rejects_truncated_frame`], [20바이트로 자른 프레임은 패닉 없이 `Err`],
  [`pcap_round_trip_and_flows`], [쓰기→읽기 왕복, TCP 양방향이 한 플로, 깨진 프레임은 `errors`],
  [`big_endian_header_is_detected`], [빅 엔디언 파일의 snaplen·linktype 해석],
  [`rejects_bad_magic_and_huge_record`], [잘못된 매직, `incl_len` 상한 초과],
)

빅 엔디언 테스트는 글로벌 헤더를 손으로 조립한다. 리틀 엔디언 기계에서 개발하면 빅 엔디언 경로는 실제로 실행될 일이 거의 없으므로, 이런 테스트가 없으면 버그가 몇 년씩 숨어 있을 수 있다.

=== 퍼징으로 한 걸음 더

"어떤 입력에도 패닉하지 않는다"는 성질은 예제 몇 개로 증명할 수 없다. 이런 성질을 시험하는 도구가 퍼저다. `cargo fuzz`(libFuzzer 기반)로 다음 하나만 작성해 두면, 퍼저가 커버리지를 넓혀 가며 수억 개의 입력을 시도한다.

```rust
// fuzz/fuzz_targets/summarize.rs
#![no_main]
libfuzzer_sys::fuzz_target!(|data: &[u8]| {
    let _ = ch74_pktparse::summarize(data);
    if let Ok(r) = ch74_pktparse::PcapReader::new(std::io::Cursor::new(data)) {
        for rec in r.take(1000) { let _ = rec; }
    }
});
```

퍼징은 nightly 툴체인과 리눅스/macOS의 sanitizer 지원이 필요해 이 책의 `cargo test` 범위 밖이지만, 패킷 파서를 운영에 내보내기 전에는 반드시 돌려 볼 것을 권한다. 예를 들어 `MAX_RECORD` 검사를 지운 뒤 퍼저를 돌리면 몇 초 만에 메모리 할당 실패로 멈추는 입력을 찾아낸다.

== 라이브 캡처로 확장하기

이 장의 코드는 파일만 읽는다. 라이브 인터페이스에서 패킷을 받으려면 다음 중 하나를 쓴다.

#table(
  columns: (auto, 1fr, auto),
  [방법], [특징], [권한],
  [`pcap` 크레이트(libpcap 바인딩)], [BPF 필터, 모든 OS 지원. libpcap 설치 필요], [root 또는 `CAP_NET_RAW`/BPF 장치 접근],
  [리눅스 `AF_PACKET` 소켓], [libpcap 없이 직접. `TPACKET_V3` 링 버퍼로 고속], [`CAP_NET_RAW`],
  [macOS `/dev/bpf*`], [BPF 장치를 직접 열기], [root 또는 `access_bpf` 그룹],
  [eBPF/XDP(79장)], [커널에서 요약만 만들어 사용자 공간으로], [`CAP_BPF`, `CAP_NET_ADMIN`],
  [`tcpdump -w - \| 프로그램`], [표준 입력으로 pcap 스트림 받기], [tcpdump만 권한 필요],
)

가장 손쉽고 안전한 방법은 마지막 줄이다. `PcapReader` 는 `R: Read` 를 받으므로 `std::io::stdin().lock()` 을 그대로 넣으면 된다. 권한이 필요한 캡처는 검증된 tcpdump에 맡기고, 우리 분석기는 권한 없이 돈다. 권한 분리의 좋은 예다.

```sh
$ sudo tcpdump -i en0 -U -w - 'tcp or udp' | cargo run -p myanalyzer
```

`-U` 는 패킷마다 출력을 비워(flush) 파이프로 즉시 보내게 한다. 없으면 버퍼가 찰 때까지 분석기가 아무것도 받지 못한다.

#practice("보안관제센터의 pcap 자동 분석")[
  국내 한 금융권 보안관제센터는 침해 의심 이벤트가 뜨면 NDR 장비에서 전후 5분의 pcap을 자동으로 내려받아 분석 파이프라인에 넣는다. 초기 파이프라인은 파이썬 scapy로 짜여 있었는데, 1GB짜리 pcap 하나에 수십 분이 걸려 분석가가 기다리다 수동으로 Wireshark를 여는 일이 잦았다. 이 장과 같은 구조(직접 짠 pcap 리더 + etherparse 슬라이스 + 플로 집계)로 다시 쓰자 같은 파일이 수 초 안에 처리됐다. 더 중요한 교훈은 따로 있었다. 재작성 과정에서 장비가 가끔 `incl_len` 이 비정상적으로 큰 잘린 레코드를 내보낸다는 사실이 드러났고, 기존 파이프라인은 그 지점에서 조용히 멈춰 이후 트래픽을 통째로 놓치고 있었다. 오류를 세고 보고하는 코드가 데이터 품질 문제를 처음으로 드러낸 것이다.
]

#security("파서는 공격 표면이다")[
  - *길이 필드를 믿지 말 것*: pcap의 `incl_len`, IP의 IHL·total_len, TCP data offset, DNS의 압축 포인터(75장) 모두 공격자가 쓴 값이다. 할당 전에 상한을, 접근 전에 경계를 검사한다.
  - *패닉도 서비스 거부다*: Rust는 버퍼 오버플로를 막지만 `unwrap()`·인덱스 패닉은 프로세스를 죽인다. 입력 경로에서는 `get()`·`checked_add()`·`?` 를 쓴다.
  - *회피(evasion) 기법을 알 것*: IP 조각 겹침, TTL 조작, 잘못된 체크섬 패킷은 IDS와 종단 호스트가 서로 다르게 해석하도록 노린다. 해석 불가 패킷 수 자체를 지표로 감시한다.
  - *캡처 파일은 개인정보다*: pcap에는 쿠키·토큰·평문 비밀번호가 들어 있을 수 있다. 보관 기간, 접근 통제, 필요 시 페이로드 제거(snaplen 축소, 헤더만 저장)를 정책으로 정한다.
  - *권한 분리*: 캡처 권한이 필요한 부분(tcpdump)과 분석 부분을 나눠, 파서 취약점이 root 권한으로 이어지지 않게 한다.
]

== 요약

- 이더넷·IP·TCP/UDP 헤더는 각자 길이 필드를 갖고, 파서는 각 단계에서 그 값을 검증해야 한다.
- etherparse의 `SlicedPacket` 은 복사 없이 원본을 가리키고, 모든 계층이 `Option` 이며, 실패 시 위치와 원인을 알려 준다.
- pcap은 24바이트 글로벌 헤더 + (16바이트 레코드 헤더 + 프레임)의 반복이다. 매직 넘버로 바이트 순서와 타임스탬프 정밀도를 판별한다.
- `incl_len` 같은 신뢰할 수 없는 길이에는 할당 전에 상한을 건다. 파일 형식 오류는 중단, 프레임 해석 오류는 집계 후 계속.
- 방향과 무관한 플로 키는 두 끝점을 정렬해 만든다. 라이브 트래픽의 플로 표에는 크기 상한과 만료가 필요하다.
- 테스트 패킷은 `PacketBuilder` 로 합성하고, "패닉하지 않음" 같은 성질은 퍼저로 검증한다.

#exercises(
  [linktype 113(Linux cooked capture, SLL) 파일을 읽을 수 있도록 `summarize` 에 링크 계층 분기를 추가하라. 리눅스에서 `tcpdump -i any -w any.pcap` 으로 만든 파일로 검증하라.],
  [`Summary` 의 `Display` 가 IPv6 주소를 `[2001:db8::1]:443` 형식으로 출력하도록 고치고 테스트를 추가하라.],
  [`analyze` 결과에서 바이트 기준 상위 10개 플로를 출력하는 CLI(`cargo run -p ... -- file.pcap`)를 작성하라. 표준 입력에서도 읽을 수 있게 하라.],
  [글로벌 헤더의 snaplen보다 큰 `incl_len` 을 가진 레코드를 거부하는 옵션을 추가하고, 두 정책(256KiB 고정 상한 vs snaplen 기준)의 장단점을 논하라.],
  [ICMP type/code를 `Proto::Icmp` 에 담도록 확장하고, Echo Request만 세는 함수를 작성하라. 80장의 ICMP 스윕 탐지에 어떻게 쓸 수 있는지 설명하라.],
  [`cargo fuzz` 로 `summarize` 와 `PcapReader` 에 대한 퍼즈 타깃을 만들어 10분 이상 돌려 보라. `MAX_RECORD` 검사를 일시적으로 지웠을 때 퍼저가 문제를 찾는 데 걸린 시간을 기록하라.],
)
