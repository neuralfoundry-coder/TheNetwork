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

// ── 본문: 부별 part.typ 가 자기 장들을 include ──
#include "chapters/p01/part.typ"
#include "chapters/p02/part.typ"
#include "chapters/p03/part.typ"
#include "chapters/p04/part.typ"
#include "chapters/p05/part.typ"
#include "chapters/p06/part.typ"
#include "chapters/p07/part.typ"
#include "chapters/p08/part.typ"
#include "chapters/p09/part.typ"
#include "chapters/p10/part.typ"
#include "chapters/appendix/part.typ"
