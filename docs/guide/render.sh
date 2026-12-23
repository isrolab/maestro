#!/bin/bash
G=$(cd "$(dirname "$0")" && pwd); S=${TMPDIR:-/tmp}/maestro-guide; mkdir -p $S
python3 - "$G" <<'PY'
import re, base64, os
import sys; G=sys.argv[1]
s=open(f'{G}/guide.html').read()
def inline(m):
    p=os.path.join(G, m.group(1)); mime='image/png' if p.endswith('.png') else 'image/jpeg'
    return 'src="data:%s;base64,%s"' % (mime, base64.b64encode(open(p,'rb').read()).decode())
import os; open(os.environ.get('TMPDIR','/tmp')+'/maestro-guide/guide-inline.html','w').write(re.sub(r'src="(img/[^"]+)"', inline, s))
PY
"/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" --headless=new --disable-gpu --no-first-run --user-data-dir=$S/chrome-profile --no-pdf-header-footer --virtual-time-budget=15000 --print-to-pdf=$G/../Maestro-User-Guide.pdf "file://$S/guide-inline.html" 2>&1 | grep "bytes written"
rm -rf $S/pages; mkdir -p $S/pages; swift $G/pdfpages.swift $G/../Maestro-User-Guide.pdf $S/pages | tail -1
