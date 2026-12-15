#!/usr/bin/env python3
# Embeds the 3 files of «modification-request-notify» into scripts/deploy/modification-request-notify-edge.sh (base64 + md5).
# Run after changing index.ts / core.mjs / service-report-notify/core.mjs:  python3 scripts/deploy/embed-modification-request-notify.py
# tests/modification-request-deploy-script.cjs fails while the embedded copies differ from the repo files.
import base64, hashlib, os, re
ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), '..', '..'))
SH = os.path.join(ROOT, 'scripts/deploy/modification-request-notify-edge.sh')
FILES = [('IDX', 'supabase/functions/modification-request-notify/index.ts'),
         ('CORE', 'supabase/functions/modification-request-notify/core.mjs'),
         ('SHARED', 'supabase/functions/service-report-notify/core.mjs')]
s = open(SH).read()
m = re.search(r"# >>> embedded files >>>\n(.*?)# <<< embedded files <<<\n", s, flags=re.S)
if m:  # already embedded: block → marker, then old md5s → placeholders
    olds = [(k, re.search(r'"\$TMP/%s" \| cut -d\' \' -f1\)" = ([0-9a-f]{32})' % k, m.group(1)).group(1)) for k, _ in FILES]
    s = s[:m.start()] + '@EMBED@\n' + s[m.end():]
    for k, old in olds:
        s = s.replace(old, '@%s_MD5@' % k)
block = '# >>> embedded files >>>\n'
for k, p in FILES:
    raw = open(os.path.join(ROOT, p), 'rb').read()
    b, md5 = base64.b64encode(raw).decode(), hashlib.md5(raw).hexdigest()
    block += "base64 -d > \"$TMP/%s\" <<'B64'\n%s\nB64\n" % (k, '\n'.join(b[i:i + 3000] for i in range(0, len(b), 3000)))
    block += '[ "$(md5sum "$TMP/%s" | cut -d\' \' -f1)" = @%s_MD5@ ] || die "embedded %s md5 mismatch"\n' % (k, k, p)
    s = s.replace('@%s_MD5@' % k, md5)
    block = block.replace('@%s_MD5@' % k, md5)
block += '# <<< embedded files <<<\n'
s = s.replace('@EMBED@\n', block)
assert '@' + 'EMBED@' not in s and '_MD5@' not in s
open(SH, 'w').write(s)
print('embedded:', ', '.join(p for _, p in FILES))
