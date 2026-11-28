#!/usr/bin/env python3
"""Appendix E (찾아보기) with page numbers, built from the compiled PDF.

usage: $BUILDSPACE/tmp/pdfvenv/bin/python scripts/gen_index_pages.py dist/TheNetwork.pdf
needs PyMuPDF. Run after a full compile; the index lives at the end of the book, so
regenerating it does not move any page it points to. Compile again afterwards.

Terms and search keys come from scripts/gen_index.py. Body pages are those between the
<body-start> and <appendix-start> markers (typst query); running heads and folios are
clipped away so a chapter title in the header is not counted as a mention.
"""
import json, os, re, subprocess, sys
import fitz

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "scripts"))
import gen_index as gi

MAX_PAGES = 12
MM = 72 / 25.4


def marker(label):
    out = subprocess.run(["typst", "query", "--root", ROOT, os.path.join(ROOT, "book.typ"),
                          f"<{label}>", "--field", "value"], capture_output=True, text=True, check=True)
    return json.loads(out.stdout)[0]


def ranges(pages, bold):
    out, i = [], 0
    while i < len(pages):
        j = i
        while j + 1 < len(pages) and pages[j + 1] == pages[j] + 1:
            j += 1
        a, b = pages[i], pages[j]
        s = str(a) if a == b else f"{a}–{b}"
        out.append(f"*{s}*" if bold in range(a, b + 1) else s)
        i = j + 1
    return ", ".join(out)


def main():
    pdf = sys.argv[1]
    start, end = marker("body-start"), marker("appendix-start")
    doc = fitz.open(pdf)
    texts = {}
    for phys in range(start, end):
        pg = doc[phys - 1]
        r = pg.rect
        clip = fitz.Rect(0, 20 * MM, r.width, r.height - 17 * MM)
        t = re.sub(r"\s+", " ", pg.get_text("text", clip=clip))
        texts[phys - start + 1] = t
    entries = []
    for term in gi.TERMS:
        pats = [gi.pattern(k) for k in gi.keys_for(term)]
        counts = {}
        for n, t in texts.items():
            spans = {m.start() for p in pats for m in p.finditer(t)}
            if spans:
                counts[n] = len(spans)
        if not counts:
            print("no hits:", term, file=sys.stderr)
            continue
        if len(counts) > MAX_PAGES:
            strong = {n: c for n, c in counts.items() if c >= 2} or counts
            top = sorted(strong, key=lambda n: (-strong[n], n))[:MAX_PAGES]
        else:
            top = list(counts)
        bold = max(counts, key=lambda n: (counts[n], -n))
        entries.append((term, ranges(sorted(top), bold)))
    entries.sort(key=lambda e: gi.sort_key(e[0]))
    head = open(os.path.join(ROOT, "chapters/appendix/e-index-head.typ"), encoding="utf-8").read()
    lines = [head, "#columns(2, gutter: 7mm)["]
    cur = None
    for term, cells in entries:
        g = gi.group(term)
        if g != cur:
            lines.append(f"#group-head[{g}]")
            cur = g
        lines.append(f"#ix[{gi.esc(term)}][{cells}]")
    lines.append("]\n")
    open(gi.OUT, "w", encoding="utf-8").write("\n".join(lines))
    print(f"wrote {gi.OUT}: {len(entries)} entries, body pages 1–{end - start}", file=sys.stderr)


if __name__ == "__main__":
    main()
