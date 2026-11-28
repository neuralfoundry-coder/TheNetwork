import re,sys
# escape bare ~ (Typst non-breaking space) in markup, skipping ``` blocks and `inline raw`
for p in sys.argv[1:]:
    s=open(p).read(); out=[]; n=0
    parts=re.split(r'(```.*?```|`[^`\n]*`|"(?:[^"\\\n]|\\.)*")',s,flags=re.S)
    for i,seg in enumerate(parts):
        if i%2==0:
            new=re.sub(r'(?<!\\)~',r'\\~',seg); n+=new.count('\\~')-seg.count('\\~'); seg=new
        out.append(seg)
    if n: open(p,'w').write(''.join(out)); print(p,n)
