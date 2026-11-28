// The Network — 조판 테마 (2판 디자인)
#let accent = rgb("#1f5fa8")
#let accent2 = rgb("#0f8b8d")
#let ink = rgb("#1d2733")
#let muted = rgb("#6b7785")
#let soft = rgb("#eef4fb")
#let part-name = state("part-name", none)

#let book(title: "", body) = {
  set document(title: title)
  set page(
    width: 182mm, height: 257mm,
    margin: (inside: 24mm, outside: 20mm, top: 24mm, bottom: 22mm),
    header: context {
      let p = here().page()
      if p > 3 and not query(heading.where(level: 1)).any(x => x.location().page() == p) {
        set text(7.8pt, fill: muted, tracking: 0.3pt)
        let hs = query(heading.where(level: 1).before(here()))
        let ch = if hs.len() > 0 { hs.last() } else { none }
        let pn = part-name.get()
        if calc.even(p) {
          [#text(fill: accent, weight: 700)[THE NETWORK] #h(6pt) #if pn != none [#pn] #h(1fr)]
        } else {
          [#h(1fr) #if ch != none and ch.numbering != none [#text(fill: accent, weight: 700)[#counter(heading).at(ch.location()).first()] #h(6pt)] #if ch != none [#ch.body]]
        }
        v(-1.5mm)
        line(length: 100%, stroke: 0.4pt + rgb("#d5dce4"))
      }
    },
    footer: context {
      let p = here().page()
      if p > 3 {
        set text(8.5pt, fill: accent, weight: 700)
        let n = counter(page).get().first()
        let mark = box(width: 6mm, height: 0.8pt, fill: accent, baseline: -2.5pt)
        if calc.even(p) [#n #h(4pt) #mark #h(1fr)] else [#h(1fr) #mark #h(4pt) #n]
      }
    },
  )
  set text(font: ("Pretendard", "Apple SD Gothic Neo"), size: 10.3pt, lang: "ko", weight: 400, fill: ink)
  set par(justify: true, leading: 1.0em, first-line-indent: 0em, spacing: 1.35em)
  set strong(delta: 200)
  show link: set text(fill: accent)
  show raw: set text(font: ("Menlo", "Apple SD Gothic Neo"), size: 8.5pt)
  show raw.where(block: false): r => box(fill: rgb("#f0f3f7"), inset: (x: 2.5pt), outset: (y: 2pt), radius: 2pt, r)
  show raw.where(block: true): b => block(
    fill: rgb("#f7f9fc"), inset: (left: 11pt, rest: 9pt), radius: (right: 3pt), width: 100%,
    stroke: (left: 2.5pt + accent.lighten(40%)), above: 1.1em, below: 1.2em,
    { set par(leading: 0.62em, justify: false); b })

  set heading(numbering: "1.1")
  show heading.where(level: 1): hd => {
    pagebreak(weak: true, to: "odd")
    counter(figure.where(kind: image)).update(0)
    // 상단 색띠 (장 시작은 항상 홀수 쪽 → 안쪽 여백이 왼쪽)
    place(top + left, dx: -24mm, dy: -24mm, rect(width: 182mm, height: 7mm, fill: accent))
    place(top + left, dx: -24mm, dy: -17mm, rect(width: 182mm, height: 1.2mm, fill: accent2))
    v(22mm)
    block(spacing: 0pt, stack(dir: ttb, spacing: 0pt,
      ..if hd.numbering != none {(
        text(9pt, fill: accent2, weight: 700, tracking: 3pt)[CHAPTER],
        v(4mm),
        text(64pt, weight: 900, fill: accent.lighten(15%), top-edge: "cap-height", bottom-edge: "baseline")[#counter(heading).display("1")],
        v(8mm),
      )} else {()},
      text(25pt, weight: 800, fill: ink, hd.body),
      v(6mm),
      stack(dir: ltr, rect(width: 22mm, height: 2.2pt, fill: accent), rect(width: 10mm, height: 2.2pt, fill: accent2)),
    ))
    v(12mm)
  }
  show heading.where(level: 2): hd => block(above: 2.2em, below: 1.1em, sticky: true, {
    set text(14.5pt, weight: 750, fill: ink)
    if hd.numbering != none {
      text(fill: accent)[#counter(heading).display("1.1")]
      h(8pt)
    }
    hd.body
    v(-2.5mm)
    line(length: 100%, stroke: 0.5pt + accent.lighten(70%))
  })
  show heading.where(level: 3): hd => block(above: 1.7em, below: 0.9em, sticky: true, {
    set text(11.5pt, weight: 700, fill: ink)
    box(width: 3pt, height: 9pt, fill: accent2, baseline: 0pt)
    h(6pt)
    hd.body
  })
  show heading.where(level: 4): set text(10.5pt, weight: 700, fill: accent)

  set figure(gap: 9pt)
  set figure(numbering: n => context numbering("1-1", counter(heading).get().first(), n))
  set figure.caption(separator: [ #h(4pt)])
  show figure.caption: c => text(8.8pt, fill: muted)[#text(fill: accent, weight: 700)[#c.supplement #context c.counter.display(c.numbering)]#c.separator#c.body]
  show figure: set block(above: 1.4em, below: 1.6em)

  set table(
    stroke: (x, y) => (
      top: if y == 0 { 1pt + accent } else { 0.3pt + rgb("#d5dce4") },
      bottom: 0.8pt + accent.lighten(30%),
    ),
    fill: (x, y) => if y == 0 { accent.lighten(88%) } else if calc.even(y) { rgb("#f6f8fb") },
    inset: (x: 6pt, y: 5.5pt),
  )
  show table: set text(9.2pt)
  show table: set par(justify: false, leading: 0.7em)
  show table.cell.where(y: 0): set text(weight: 700, fill: accent.darken(25%))

  show outline.entry.where(level: 1): e => {
    v(5pt)
    text(weight: 700, fill: ink, e)
  }
  show outline.entry.where(level: 2): set text(fill: muted)
  body
}

#let part(n, name, desc) = {
  pagebreak(to: "odd")
  part-name.update(if type(n) == int [PART #n · #name] else [#name])
  set page(header: none, footer: none, fill: accent)
  place(top + right, dx: 20mm, dy: -24mm,
    text(if type(n) == int { 260pt } else { 150pt }, weight: 900, fill: white.transparentize(88%))[#if type(n) == int [#n] else [A]])
  place(bottom + left, dx: -24mm, dy: 22mm, rect(width: 182mm, height: 9mm, fill: accent2))
  v(70mm)
  text(12pt, fill: white.transparentize(15%), weight: 700, tracking: 4pt)[PART #n]
  v(2mm)
  rect(width: 18mm, height: 2pt, fill: rgb("#ffcf5a"))
  v(4mm)
  text(32pt, weight: 900, fill: white, name)
  v(8mm)
  block(width: 85%, text(11pt, fill: white.transparentize(8%), desc))
}

#let callout(kind, title, body, color: accent) = block(
  width: 100%, inset: (left: 12pt, rest: 10pt), radius: (right: 4pt), fill: color.lighten(93%),
  stroke: (left: 3pt + color), breakable: true, above: 1.3em, below: 1.4em,
)[#box(fill: color, inset: (x: 5pt, y: 2.5pt), radius: 2pt, text(8pt, weight: 700, fill: white, tracking: 0.5pt, kind))#if title != "" [ #h(3pt) #text(weight: 700, fill: color.darken(15%), title)] #v(1pt) #body]

#let intro(body) = callout("이 장에서는", "", body)
#let practice(title, body) = callout("현장 사례", title, body, color: rgb("#2a7d4f"))
#let security(title, body) = callout("보안 관점", title, body, color: rgb("#b3261e"))
#let note(title, body) = callout("NOTE", title, body, color: rgb("#8a6a00"))

#let fig(path, caption, width: 100%) = figure(
  block(width: 100%, inset: 6pt, radius: 3pt, stroke: 0.4pt + rgb("#e1e6ec"), align(center, image(path, width: width))),
  caption: caption, supplement: [그림])

#let exercises(..items) = {
  heading(level: 2, numbering: none, outlined: false)[연습문제]
  set enum(numbering: n => text(fill: accent, weight: 700)[Q#n.])
  enum(..items.pos())
}
