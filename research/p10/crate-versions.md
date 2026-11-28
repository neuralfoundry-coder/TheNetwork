# 10부 크레이트 버전·API 확인 메모 (2026-11-28)

cargo search / 로컬 레지스트리 캐시 기준. 모든 예제는 `cargo test -p <name>` 로 macOS(Darwin 25)에서 검증.

| 크레이트 | 사용 버전 | 확인 사항 |
|---|---|---|
| tokio | 1.51+ | net/io-util/time/sync, test-util(start_paused) |
| etherparse | 0.21 (최신 0.21.1) | SlicedPacket::from_ethernet, NetSlice/TransportSlice, PacketBuilder |
| rustls | 0.23.46 | builder_with_provider(ring), ResolvesServerCertUsingSni, sign::any_supported_type |
| tokio-rustls | 0.26.4 | default-features=false, ring |
| rcgen | 0.13.2 | generate_simple_self_signed → CertifiedKey{cert,key_pair} (0.14 존재) |
| quinn | 0.11.11 | rustls-ring, QuicServerConfig/QuicClientConfig::try_from, finish() 동기 |
| x25519-dalek | 2.0.1 (3.0.0 존재) | static_secrets, StaticSecret::random_from_rng |
| chacha20poly1305 / blake2 / hmac | 0.10.1 / 0.10.6 / 0.12.1 | SimpleHmac<Blake2s256>, Blake2sMac<U16> |
| socket2 | 0.6 | set_send_buffer_size, SockRef |
| aya / aya-ebpf | 0.16.0 / 0.3.0 | 비워크스페이스 예제(Linux 전용, 미빌드). docs.rs·크레이트 소스 대조: Xdp::attach(impl Into<NetworkInterface> (&CStr|u32), XdpMode), HashMap::insert(&K,&V,flags), PerCpuArray::get(&u32,flags), Ebpf::load+include_bytes_aligned! 유지 |
| boringtun | 0.7.1 | 본문에서 소개만, 예제는 순수 암호 기본 요소로 구현 |
| hickory-resolver | 0.26.4 | 본문 비교용 언급, 예제는 직접 구현 |

참고: Aya book https://aya-rs.dev/book/start/hello-xdp, WireGuard 백서(Donenfeld, NDSS 2017), RFC 1035/4271/6793/6066/8446/9000/9001/9221/6479.

tnbench 실측(MacBook, 루프백, release): chunk 512B 0.44 Gbit/s, 4KiB 3.3, 16KiB 33, 64KiB 7.8(편차), 256KiB 83 Gbit/s;
RTT p50 nodelay=false 19.5µs / true 13.1µs; 1000 연결×100 왕복 ≈ 110k req/s, p99 67ms.
