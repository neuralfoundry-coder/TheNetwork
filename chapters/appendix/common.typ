// 부록 공통 설정 — 장 번호 대신 "Appendix X" 표시
#import "/style/theme.typ": *

#let appendix(letter, body) = {
  set heading(numbering: none)
  show heading.where(level: 1): h => {
    pagebreak(weak: true, to: "odd")
    v(30mm)
    text(12pt, fill: accent, weight: 600)[Appendix #letter]
    v(2mm)
    text(24pt, weight: 800, h.body)
    v(4mm); line(length: 30%, stroke: 2pt + accent); v(10mm)
  }
  body
}

// 용어·색인용 그룹 머리
#let group-head(t) = block(above: 1.2em, below: 0.6em, sticky: true,
  text(13pt, weight: 800, fill: accent, t))
