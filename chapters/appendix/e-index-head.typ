#import "common.typ": *
#show: appendix.with("E")
= 찾아보기

본문의 주요 용어와 그 용어가 나오는 쪽 번호를 모았다. *굵은 쪽 번호*는 해당 용어를 가장 집중적으로 다루는 쪽이고, 이어진 쪽은 범위(예: 245–247)로 묶었다. 영문·숫자 항목을 먼저, 한글 항목을 가나다순으로 배열했다. 자주 나오는 용어는 가장 많이 다루는 12쪽만 실었다. 쪽 번호는 `scripts/gen_index_pages.py` 가 조판된 본문에서 직접 찾아 산출한다.

#let ix(term, pages) = block(spacing: 0.5em, breakable: false,
  par(hanging-indent: 1.2em, justify: false)[#text(weight: 600, fill: ink, term) #box(width: 1fr, repeat(text(fill: rgb("#c3ccd6"))[.#h(2pt)])) #text(fill: muted, pages)])

#set text(8.6pt)
#set par(justify: false, leading: 0.55em)
