#!/bin/sh
# usage: check.sh NN  -> compiles chapter NN alone, prints page count
cd /Users/kangseokju/Projects/Books/TheNetwork
f=$(ls chapters/p03/ch$1-*.typ)
w=chapters/p03/_check$1.typ
printf '#import "/style/theme.typ": *\n#include "/%s"\n' "$f" > $w
typst compile --root . $w /Volumes/BuildSpace/tmp/p03/ch$1.pdf && python3 -c "import re;print('pages',len(re.findall(rb'/Type\s*/Page[^s]',open('/Volumes/BuildSpace/tmp/p03/ch$1.pdf','rb').read())))"
rm -f $w
