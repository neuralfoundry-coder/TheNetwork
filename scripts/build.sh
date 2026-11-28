#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
[ -d /Volumes/BuildSpace/out ] || { echo "BuildSpace 미마운트: 중단"; exit 1; }
(cd code && cargo test --workspace -q)
typst compile --root . book.typ dist/TheNetwork.pdf
python3 -c "import re,sys;d=open('dist/TheNetwork.pdf','rb').read();print('pages:',len(re.findall(rb'/Type\s*/Page[^s]',d)))"
