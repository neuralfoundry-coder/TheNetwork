//! 사용자 공간 로더: eBPF 오브젝트를 적재·부착하고 차단 목록을 채운 뒤 카운터를 주기적으로 출력한다.
use anyhow::Context;
use aya::maps::{HashMap, PerCpuArray};
use aya::programs::{Xdp, XdpMode};
use aya::{include_bytes_aligned, Ebpf};
use clap::Parser;
use std::ffi::CString;
use std::net::Ipv4Addr;

#[derive(Parser)]
struct Opt {
    #[arg(long, default_value = "eth0")]
    iface: String,
    /// 차단할 출발지 IPv4 (여러 번 지정 가능)
    #[arg(long)]
    block: Vec<Ipv4Addr>,
    /// 네이티브 드라이버 모드 대신 범용(SKB) 모드
    #[arg(long)]
    skb: bool,
}

#[tokio::main(flavor = "current_thread")]
async fn main() -> anyhow::Result<()> {
    let opt = Opt::parse();
    let mut bpf = Ebpf::load(include_bytes_aligned!(
        "../../target/bpfel-unknown-none/release/xdp-drop-ebpf"
    ))?;
    let prog: &mut Xdp = bpf.program_mut("xdp_drop").context("program")?.try_into()?;
    prog.load()?;
    // aya 0.16: 인터페이스는 C 문자열(이름) 또는 ifindex(u32), 모드는 XdpMode 열거형
    let iface = CString::new(opt.iface.as_str())?;
    let mode = if opt.skb { XdpMode::Skb } else { XdpMode::Default };
    prog.attach(&iface, mode).context("attach 실패: --skb 로 재시도")?;

    let mut list: HashMap<_, u32, u32> = HashMap::try_from(bpf.map_mut("BLOCKLIST").context("map")?)?;
    for ip in &opt.block {
        // 커널은 패킷의 바이트를 그대로 읽으므로 네트워크 순서 그대로 키로 쓴다
        list.insert(&u32::from_ne_bytes(ip.octets()), &0, 0)?;
    }
    println!("attached to {} ({} blocked). Ctrl-C to stop", opt.iface, opt.block.len());

    let counters: PerCpuArray<_, u64> = PerCpuArray::try_from(bpf.map("COUNTERS").context("map")?)?;
    let mut tick = tokio::time::interval(std::time::Duration::from_secs(2));
    loop {
        tokio::select! {
            _ = tokio::signal::ctrl_c() => break,
            _ = tick.tick() => {
                let pass: u64 = counters.get(&0, 0)?.iter().sum();
                let drop: u64 = counters.get(&1, 0)?.iter().sum();
                println!("pass={pass} drop={drop}");
            }
        }
    }
    Ok(()) // Ebpf 드롭 시 프로그램이 분리된다
}
