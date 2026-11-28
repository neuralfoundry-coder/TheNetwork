#import "style/theme.typ": *
#show: book.with(title: "The Network — 네트워크 바이블")

// 표지
#page(header: none, footer: none, fill: rgb("#0d2747"))[
  #v(70mm)
  #text(36pt, weight: 800, fill: white)[The Network]
  #v(2mm)
  #text(20pt, fill: white)[네트워크 바이블]
  #v(8mm)
  #text(11pt, fill: rgb("#a9c6ea"))[고전에서 미래까지 · 글로벌 망 설계 · 보안과 AI · Rust 실전]
]

#page(header: none, footer: none)[
  #outline(title: [차례], depth: 2, indent: auto)
]

#counter(page).update(1)

// ── 본문: 부(Part)별 include. 집필 진행에 따라 추가 ──
#part(2, "고전 프로토콜", [IP, TCP/UDP, 라우팅, DNS — 인터넷을 지탱해 온 프로토콜을 바닥부터.])
#counter(heading).update(11)
#include "chapters/p02/ch12-tcp.typ"

#part(10, "Rust 네트워크 프로그래밍 실전", [std::net에서 tokio, QUIC, eBPF까지 — 직접 만들며 이해한다.])
#counter(heading).update(71)
#include "chapters/p10/ch72-tcp-proxy.typ"
