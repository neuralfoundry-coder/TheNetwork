// 부록 공통 설정 — 장 번호 대신 "Appendix X" 표시
#import "/style/theme.typ": *

#let appendix(letter, body) = {
  set heading(numbering: none)
  show heading.where(level: 1): h => {
    pagebreak(weak: true, to: "odd")
    place(top + left, dx: -24mm, dy: -24mm, rect(width: 182mm, height: 7mm, fill: accent))
    place(top + left, dx: -24mm, dy: -17mm, rect(width: 182mm, height: 1.2mm, fill: accent2))
    v(22mm)
    block(spacing: 0pt, stack(dir: ttb, spacing: 0pt,
      text(9pt, fill: accent2, weight: 700, tracking: 3pt)[APPENDIX], v(4mm),
      text(64pt, weight: 900, fill: accent.lighten(15%), top-edge: "cap-height", bottom-edge: "baseline", letter), v(8mm),
      text(25pt, weight: 800, fill: ink, h.body), v(6mm),
      stack(dir: ltr, rect(width: 22mm, height: 2.2pt, fill: accent), rect(width: 10mm, height: 2.2pt, fill: accent2))))
    v(12mm)
  }
  body
}

// 용어·색인용 그룹 머리
#let group-head(t) = block(above: 1.3em, below: 0.7em, sticky: true,
  box(fill: accent, inset: (x: 6pt, y: 3pt), radius: 2pt, text(10.5pt, weight: 800, fill: white, t)))
