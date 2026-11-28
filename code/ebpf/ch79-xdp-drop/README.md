# ch79-xdp-drop (Linux 전용, 워크스페이스 밖 예제)

이 디렉터리는 `code/Cargo.toml` 워크스페이스에 속하지 않는다(자체 `[workspace]`).
macOS에서는 빌드되지 않으며, 판정 로직은 `code/crates/ch79-xdpcommon` 에서 테스트한다.

요구 사항(Linux 5.15+ 권장): rustup nightly + `rust-src`, `bpf-linker` (`cargo install bpf-linker`).

    cargo +nightly build -p xdp-drop-ebpf --target bpfel-unknown-none -Z build-std=core --release
    cargo build -p xdp-drop --release
    sudo ./target/release/xdp-drop --iface eth0 --block 203.0.113.66
