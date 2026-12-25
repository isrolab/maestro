#!/bin/bash
# Prints docs/Maestro-User-Guide.pdf from docs/guide/guide.html with headless Chrome, images inlined first
# (headless Chrome printed before file images loaded). CHROME=/path/to/chrome overrides the browser.
set -euo pipefail
G="$(cd "$(dirname "$0")" && pwd)"
S="${TMPDIR:-/tmp}/maestro-guide"
PDF="$G/../Maestro-User-Guide.pdf"
CHROME="${CHROME:-/Applications/Google Chrome.app/Contents/MacOS/Google Chrome}"
[ -x "$CHROME" ] || { echo "Chrome not found at $CHROME: install Google Chrome or set CHROME=/path/to/chrome" >&2; exit 1; }
mkdir -p "$S"

python3 - "$G" "$S/guide-inline.html" <<'PY'
import base64, os, re, sys
G, out = sys.argv[1], sys.argv[2]
s = open(os.path.join(G, 'guide.html')).read()
def inline(m):
    p = os.path.join(G, m.group(1))
    mime = 'image/png' if p.endswith('.png') else 'image/jpeg'
    return 'src="data:%s;base64,%s"' % (mime, base64.b64encode(open(p, 'rb').read()).decode())
open(out, 'w').write(re.sub(r'src="(img/[^"]+)"', inline, s))
PY

before=$(stat -f %m "$PDF" 2>/dev/null || echo 0)
"$CHROME" --headless=new --disable-gpu --no-first-run --user-data-dir="$S/chrome-profile" --no-pdf-header-footer \
  --virtual-time-budget=15000 --print-to-pdf="$PDF" "file://$S/guide-inline.html" 2>&1 | grep "bytes written" || true
after=$(stat -f %m "$PDF" 2>/dev/null || echo 0)
if [ ! -s "$PDF" ] || [ "$after" = "$before" ]; then
  echo "The PDF wasn't written: $PDF" >&2
  exit 1
fi
rm -rf "$S/pages"; mkdir -p "$S/pages"
swift "$G/pdfpages.swift" "$PDF" "$S/pages" | tail -1
