// The Network — 조판 테마
#let accent = rgb("#1f5fa8")
#let soft = rgb("#eef4fb")

#let book(title: "", body) = {
  set document(title: title)
  set page(
    width: 182mm, height: 257mm,
    margin: (inside: 24mm, outside: 20mm, top: 22mm, bottom: 22mm),
    header: context {
      let p = here().page()
      if p > 2 and not query(heading.where(level: 1)).any(x => x.location().page() == p) {
        set text(8pt, fill: gray.darken(30%))
        let hs = query(heading.where(level: 1).before(here()))
        let name = if hs.len() > 0 { hs.last().body } else { [] }
        if calc.even(p) [#title #h(1fr)] else [#h(1fr) #name]
        line(length: 100%, stroke: 0.3pt + gray)
      }
    },
    footer: context {
      set text(8pt)
      let p = counter(page).get().first()
      if calc.even(here().page()) [#p #h(1fr)] else [#h(1fr) #p]
    },
  )
  set text(font: ("Pretendard", "Apple SD Gothic Neo"), size: 10.5pt, lang: "ko", weight: 400)
  set par(justify: true, leading: 0.95em, first-line-indent: 0em, spacing: 1.3em)
  show raw: set text(font: ("Menlo", "Apple SD Gothic Neo"), size: 8.6pt)
  show raw.where(block: true): b => block(
    fill: rgb("#f6f8fa"), inset: 9pt, radius: 3pt, width: 100%, stroke: 0.4pt + rgb("#d0d7de"), b)
  set heading(numbering: "1.1")
  show heading.where(level: 1): h => {
    pagebreak(weak: true, to: "odd")
    v(30mm)
    if h.numbering != none { text(12pt, fill: accent, weight: 600)[Chapter #counter(heading).display("1")] }
    v(2mm)
    text(24pt, weight: 800, h.body)
    v(4mm); line(length: 30%, stroke: 2pt + accent); v(10mm)
  }
  show heading.where(level: 2): set text(15pt, weight: 700, fill: accent)
  show heading.where(level: 2): set block(above: 2em, below: 1em)
  show heading.where(level: 3): set text(12pt, weight: 700)
  set figure(gap: 8pt)
  show figure.caption: set text(9pt, fill: gray.darken(40%))
  set table(stroke: 0.4pt + gray, inset: 6pt)
  show table.cell.where(y: 0): set text(weight: 700)
  body
}

#let part(n, name, desc) = {
  pagebreak(to: "odd")
  set page(header: none, footer: none, fill: accent)
  v(60mm)
  text(14pt, fill: white.darken(10%))[PART #n]
  v(4mm)
  text(30pt, weight: 800, fill: white, name)
  v(8mm)
  text(11pt, fill: white, desc)
}

#let callout(kind, title, body, color: accent) = block(
  width: 100%, inset: 10pt, radius: 4pt, fill: color.lighten(90%),
  stroke: (left: 3pt + color), breakable: true,
)[#text(weight: 700, fill: color)[#kind#if title != "" [ · #title]] \ #body]

#let intro(body) = callout("이 장에서는", "", body)
#let practice(title, body) = callout("현장 사례", title, body, color: rgb("#2a7d4f"))
#let security(title, body) = callout("보안 관점", title, body, color: rgb("#b3261e"))
#let note(title, body) = callout("NOTE", title, body, color: rgb("#7a5c00"))

#let fig(path, caption, width: 100%) = figure(image(path, width: width), caption: caption)

#let exercises(..items) = {
  heading(level: 2, numbering: none, outlined: false)[연습문제]
  enum(..items.pos())
}
