#import "style/theme.typ": *
#show: book.with(title: "The Network — 네트워크 바이블")
#set document(author: "neuralfoundry-coder")

// 표지 (원본 생성 벡터 아트: figures/cover/cover-art.svg, 외부 이미지·폰트 라이선스 문제 없음)
#page(header: none, footer: none, margin: 0pt)[
  #place(image("figures/cover/cover-art.svg", width: 100%, height: 100%))
  #place(top + left, dx: 18mm, dy: 26mm)[
    #text(10pt, fill: rgb("#7fd4ff"), tracking: 3pt, weight: 600)[THE COMPLETE NETWORK REFERENCE]
    #v(4mm)
    #text(46pt, weight: 900, fill: white)[The Network]
    #v(-2mm)
    #text(26pt, weight: 700, fill: rgb("#d8f1ff"))[네트워크 바이블]
    #v(5mm)
    #box(width: 40mm, height: 1.5mm, fill: rgb("#ffcf5a"))
    #v(5mm)
    #text(11pt, fill: white)[고전에서 미래까지 · 글로벌 망 설계 · 국내 금융·기관 망 \ 네트워크 보안 · AI 보안 · Rust 실전]
  ]
  #place(bottom + left, dx: 18mm, dy: -18mm)[
    #text(14pt, weight: 700, fill: white)[neuralfoundry-coder 지음]
    #v(3mm)
    #text(9pt, fill: rgb("#a9c6ea"), tracking: 2pt)[CLASSIC · MODERN · FUTURE · SECURITY · AI · RUST]
    #v(2mm)
    #text(9pt, fill: rgb("#7fd4ff"))[github.com/neuralfoundry-coder/TheNetwork]
  ]
]

// 판권
#page(header: none, footer: none)[
  #v(1fr)
  #text(14pt, weight: 800)[The Network — 네트워크 바이블]
  #v(3mm)
  저자: neuralfoundry-coder #text(8.5pt, fill: gray.darken(20%))[(#link("https://www.yatavai.com/")[YATAV] CPO · #link("https://www.yatavai.com/")[www.yatavai.com])] \
  소스·예제 코드·정오표: #link("https://github.com/neuralfoundry-coder/TheNetwork")[https://github.com/neuralfoundry-coder/TheNetwork] \
  조판: Typst · 본문 서체: Pretendard (SIL Open Font License) \
  표지·도식: 저자 제작 벡터 그래픽
  #v(6mm)
  #text(9pt)[© 2026 neuralfoundry-coder. 본문·도식은 CC BY-NC-SA 4.0, 예제 코드는 PolyForm Noncommercial 1.0.0 라이선스를 따릅니다. 개인 학습·연구·교육 등 비상업적 이용은 출처를 밝히면 자유이며, 상업적 이용은 금지됩니다. 상업적 이용 허락은 저자에게 문의하십시오.]
  #v(20mm)
]

#page(header: none, footer: none)[
  #outline(title: [차례], depth: 2, indent: auto)
]

#counter(page).update(1)
#context [#metadata(here().page()) <body-start>]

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
