import sys
B="#1f5fa8";R="#b3261e";G="#2a7d4f";S="#eef4fb"
def svg(name,w,h,items):
    o=[f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {w} {h}" font-family="Pretendard, sans-serif" font-size="12">',
    '<defs>'+''.join(f'<marker id="m{c[1:]}" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" orient="auto"><path d="M0,0L10,5L0,10z" fill="{c}"/></marker>' for c in (B,R,G,"#555555"))+'</defs>',
    f'<rect width="{w}" height="{h}" fill="#ffffff"/>']
    for it in items:
        k=it[0]
        if k=='box':
            _,x,y,bw,bh,t,*st=it; fill=st[0] if st else S; tc="#fff" if fill in (B,R,G) else "#222"
            o.append(f'<rect x="{x}" y="{y}" width="{bw}" height="{bh}" rx="6" fill="{fill}" stroke="{B if fill==S else fill}" stroke-width="1.2"/>')
            lines=t.split('|'); n=len(lines)
            for i,l in enumerate(lines):
                yy=y+bh/2+(i-(n-1)/2)*15+4
                o.append(f'<text x="{x+bw/2}" y="{yy}" text-anchor="middle" fill="{tc}"{" font-weight=\"700\"" if i==0 else ""}>{l}</text>')
        elif k=='arr':
            _,x1,y1,x2,y2,*st=it; c=st[0] if st else B; lab=st[1] if len(st)>1 else ''
            o.append(f'<line x1="{x1}" y1="{y1}" x2="{x2}" y2="{y2}" stroke="{c}" stroke-width="1.6" marker-end="url(#m{c[1:]})"{" stroke-dasharray=\"5 4\"" if len(st)>2 else ""}/>')
            if lab:
                if abs(x2-x1)<abs(y2-y1)/2: o.append(f'<text x="{(x1+x2)/2+6}" y="{(y1+y2)/2+4}" font-size="11" fill="{c}" stroke="#ffffff" stroke-width="3" paint-order="stroke">{lab}</text>')
                else: o.append(f'<text x="{(x1+x2)/2}" y="{(y1+y2)/2-5}" text-anchor="middle" font-size="11" fill="{c}" stroke="#ffffff" stroke-width="3" paint-order="stroke">{lab}</text>')
        elif k=='txt':
            _,x,y,t,*st=it; o.append(f'<text x="{x}" y="{y}" font-size="{st[1] if len(st)>1 else 12}" fill="{st[0] if st else "#222"}"{" text-anchor=\"middle\"" if len(st)>2 else ""}>{t}</text>')
        elif k=='vline':
            _,x,y1,y2=it; o.append(f'<line x1="{x}" y1="{y1}" x2="{x}" y2="{y2}" stroke="#888" stroke-dasharray="4 4"/>')
        elif k=='fields':  # header diagram rows: list of (bits,label)
            _,x,y,width,rows=it; rh=30
            o.append(''.join(f'<text x="{x+width*i/32}" y="{y-6}" font-size="10" fill="#666">{i}</text>' for i in (0,8,16,24)))
            for r,row in enumerate(rows):
                cx=x
                for bits,lab,*c in row:
                    ww=width*bits/32; f=c[0] if c else S
                    o.append(f'<rect x="{cx}" y="{y+r*rh}" width="{ww}" height="{rh}" fill="{f}" stroke="{B}"/><text x="{cx+ww/2}" y="{y+r*rh+19}" text-anchor="middle" font-size="11">{lab}</text>'); cx+=ww
    o.append('</svg>')
    open(f"/Users/kangseokju/Projects/Books/TheNetwork/figures/p02/{name}.svg","w").write('\n'.join(o))
exec(open(sys.argv[1]).read())
