//! 루프백 벤치마크: `cargo run --release -p ch82-perf --bin tnbench`
use ch82_perf::*;

fn main() -> std::io::Result<()> {
    println!("== 처리량: write 크기별 (256 MiB, 루프백) ==");
    for chunk in [512usize, 4096, 16 * 1024, 64 * 1024, 256 * 1024] {
        let t = measure_throughput(256 << 20, chunk, Tuning::default())?;
        println!("chunk {:>7} B : {:>6.2} Gbit/s", chunk, t.gbps());
    }
    println!("\n== 요청-응답 지연: Nagle on/off ==");
    for nodelay in [false, true] {
        let h = measure_rtt(2000, 200, Tuning { nodelay, ..Default::default() })?;
        println!("nodelay={nodelay:<5} p50={:>9.1?} p99={:>9.1?} max={:>9.1?}",
            h.quantile(0.5), h.quantile(0.99), h.max());
    }
    let rt = tokio::runtime::Runtime::new()?;
    println!("\n== 동시 연결 1000 x 100 왕복 (tokio) ==");
    let (el, h) = rt.block_on(concurrent_echo_load(1000, 100))?;
    println!("{:.0} req/s  p50={:?} p99={:?} p99.9={:?}",
        h.count() as f64 / el.as_secs_f64(), h.quantile(0.5), h.quantile(0.99), h.quantile(0.999));
    Ok(())
}
