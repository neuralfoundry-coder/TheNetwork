# 10부·부록 사실 확인 (2026-11-28)

| 항목 | 위치 | 결과 | 출처 |
|---|---|---|---|
| tokio 1.51+ | code/crates/ch7x-8x Cargo.toml | 최신 1.54.1. 하한 1.51 유효, 변경 없음 | https://crates.io/crates/tokio (cargo search) |
| etherparse 0.21 | ch74 | 최신 0.21.1, 일치 | https://crates.io/crates/etherparse |
| rustls 0.23.46 / tokio-rustls 0.26.4 | ch76, ch77 | rustls 최신 안정 0.23.x(0.24는 dev 프리릴리스), tokio-rustls 최신 0.26.6. 일치 | https://crates.io/crates/rustls , https://crates.io/crates/tokio-rustls |
| quinn 0.11.11 | ch77 | 최신 0.11.12, 일치 | https://crates.io/crates/quinn |
| rcgen 0.13.2 | ch77 | 0.14.10이 있으나 예제는 0.13 API로 고정. 변경 없음 | https://crates.io/crates/rcgen |
| hickory-resolver 0.26 | ch75 | 최신 0.26.4, 일치 | https://crates.io/crates/hickory-resolver |
| aya 최신 버전 | ch79, code/ebpf/ch79-xdp-drop | 0.13 → **0.16.0** 으로 갱신. `Xdp::attach(impl Into<NetworkInterface>, XdpMode)` (이름은 `&CStr`), `XdpFlags` → `XdpMode`, `HashMap::insert(&K,&V,flags)` 로 로더 수정. 본문에 "docs·소스 대조, 미컴파일" 명시 | https://docs.rs/aya/0.16.0/aya/programs/xdp/struct.Xdp.html , https://static.crates.io/crates/aya/aya-0.16.0.crate (src/programs/mod.rs, xdp.rs, maps/) |
| aya-ebpf 버전 | 같음 | 최신 0.3.0. `HashMap::get`(unsafe), `PerCpuArray::get_ptr_mut(u32)`, `XdpContext::data/data_end` 그대로. 변경 없음 | https://static.crates.io/crates/aya-ebpf/aya-ebpf-0.3.0.crate |
| boringtun `Tunn::new` | ch81 | 0.7.1: `new(StaticSecret, PublicKey, Option<[u8;32]>, Option<u16>, u32, Option<Arc<RateLimiter>>) -> Self`. 본문 예제는 이미 맞았음. "버전마다 다르니 확인하라" 문장을 정확한 시그니처로 교체 | https://docs.rs/boringtun/0.7.1/boringtun/noise/struct.Tunn.html |
| RFC 제목 394건 | 부록 B | rfc-index.txt와 자동 대조. 수정: 114(앞의 "A" 삭제), **870(Network Time Protocol → Assigned Numbers)**, 1067·1105(앞의 "A" 삭제), 9280(RFC Editor Model (Version 3)), 9667(Dynamic Flooding on Dense Graphs), 9725(Ingress → Ingestion), 9773(…(ARI) Extension). † 3건(9800, 9849, 9855) 확인 후 † 삭제, 서문의 † 설명 삭제. 나머지 약 120건은 의도된 축약·약어 추가 | https://www.rfc-editor.org/rfc-index.txt |
| Catalyst `show platform hardware fed switch active qos queue stats` | 부록 C | Cat9000 IOS XE 명령. 스택 아닌 경우·타 플랫폼 문법 차이 주석 추가(웹 검색 한도로 문서 재확인 못함) | — |
| `openssl s_client -groups X25519MLKEM768` | 부록 C | OpenSSL 3.5 이상 맞음. 3.5부터 기본 1순위 그룹이라는 주석 추가 | https://groups.google.com/a/openssl.org/g/openssl-announce/c/zxD-fN-sJ8w , https://postquantum.com/security-pqc/openssl-3-5-pqc-default/ |
| `dig +https` | 부록 C | BIND 9.18.0 릴리스 노트 "dig … DoH queries (+https option)" 일치 | https://bind9.readthedocs.io/en/v9.18.0/notes.html |
| `kdig +quic` | 부록 C | kdig 매뉴얼에 "+quic Use QUIC (DNS-over-QUIC)" 있음. 빌드 지원 필요 주석 | https://www.knot-dns.cz/docs/latest/html/man_kdig.html |
| Wireshark `tls.handshake.ja4` 4.2 이상 | 부록 C | 필터 레퍼런스: tls.handshake.ja4 "4.2.0 to 4.6.10" 일치 | https://www.wireshark.org/docs/dfref/t/tls.html |
| `cilium-dbg` | 부록 C | 에이전트 내 CLI. 1.15에서 `cilium` → `cilium-dbg` 로 바뀌었다는 주석 추가 | https://docs.cilium.io/en/stable/cmdref/cilium-dbg/ |
| 고전 단행본·논문 | 부록 D | Halabi 2판 공저자 Danny McPherson 추가, Baran 메모 제목·번호(RM-3420-PR) 보완, Kurose·Ross 8판 2020 발행 병기. 나머지(Stevens 1994/2011, Tanenbaum 6판 2021, Perlman 2판 1999, Comer 6판 2013, Doyle 2판 2005, Peterson·Davie 6판, Shannon 1948, Cerf·Kahn 1974, Metcalfe·Boggs 1976, Saltzer 1984, Clark·Jacobson 1988 등) 서지 지식 기준 일치 | 출판사 서지(웹 검색 한도로 개별 URL 미확인) |
| 부록 D 10부 자료 | 부록 D | aya 0.16 / boringtun 0.7.1 docs.rs 항목 추가 | 위 docs.rs |
| 찾아보기 | 부록 E | `scripts/gen_index.py` 로 재생성(311개 항목). ASCII 단어 경계, 코드 블록 제외, 최소 2회(없으면 1회), 장 최대 10개. 기존 굵은 장은 여전히 목록에 있으면 유지 | — |
