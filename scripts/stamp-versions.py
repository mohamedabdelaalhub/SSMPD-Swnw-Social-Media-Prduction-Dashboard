#!/usr/bin/env python3
"""Stamp cache-busting versions from file CONTENT, on a release staging copy.

Why: every PR used to bump `?v=` by hand on the same lines of index.html and the
help guide, so parallel PRs conflicted. This script computes them at build time
instead, so the repository values stop mattering once it runs in the release.

Usage:  python3 scripts/stamp-versions.py STAGE_DIR
  STAGE_DIR is a COPY of the repository being prepared for release. The script
  refuses to run on a git checkout (a directory containing .git) so it can never
  rewrite the repository itself.

What it rewrites (in .html / .js / .css files outside tests/, test/, docs/,
node_modules/):
  * `<path>.(js|css|json)?v=<token>` where <path> resolves to a real file
    -> `?v=h-<first 12 hex of sha256(file bytes after stamping)>`
    Resolution order: relative to the referencing file, then to STAGE_DIR, then
    (for bare names like 'x.js') assets/js or assets/css.
  * `"version": "..."` at the top of assets/js/dashboard-help-data.js
    -> `"version": "h-<hash of the file with the version value blanked>"`.
  Dynamic values such as `?v='+VERSION` are left alone (no literal token).

Repeats until nothing changes (a file that references a changed file changes
too). Deterministic: the same input bytes always give the same output.

Exit code is non-zero (and the build MUST stop) when: STAGE_DIR is missing or is
a git checkout, a `assets/...?v=` reference points at a missing file, a path
contains `..` above STAGE_DIR, or the values do not settle within 10 passes.
Only the Python 3 standard library is used.
"""
import hashlib
import os
import re
import sys

SKIP_DIRS = {'.git', 'node_modules', 'tests', 'test', 'docs'}
EXTS = ('.html', '.js', '.css')
REF = re.compile(r'(?P<path>(?:\.{1,2}/|/)?(?:[A-Za-z0-9_.-]+/)*[A-Za-z0-9_.-]+\.(?:js|css|json))\?v=(?P<tok>[A-Za-z0-9._-]+)')
HELP_DATA = os.path.join('assets', 'js', 'dashboard-help-data.js')
HELP_VERSION = re.compile(r'^(\s*"version":\s*")([^"]*)(")', re.M)
MAX_PASSES = 10


class StampError(Exception):
    pass


def digest(data):
    return hashlib.sha256(data).hexdigest()[:12]


def source_files(stage):
    out = []
    for dirpath, dirnames, filenames in os.walk(stage):
        dirnames[:] = sorted(d for d in dirnames if d not in SKIP_DIRS and not os.path.islink(os.path.join(dirpath, d)))
        for name in sorted(filenames):
            if name.endswith(EXTS):
                out.append(os.path.join(dirpath, name))
    return out


def resolve(stage, referrer, ref):
    if ref.startswith('/'):
        # A site root: the stage itself, or a sub-site folder such as legal-site/ (nearest first).
        candidates, d = [], os.path.dirname(referrer)
        while True:
            candidates.append(os.path.join(d, ref.lstrip('/')))
            if os.path.realpath(d) == os.path.realpath(stage) or d == os.path.dirname(d):
                break
            d = os.path.dirname(d)
    else:
        candidates = [os.path.join(os.path.dirname(referrer), ref)]
        # A path relative to the page that loads the script (e.g. sono-dashboard/assets/js/x.js asking for
        # 'assets/js/worker.js'): try each folder between the referrer and the stage, nearest first.
        d = os.path.dirname(os.path.dirname(referrer))
        while os.path.realpath(d).startswith(os.path.realpath(stage)) and d != os.path.dirname(d):
            candidates.append(os.path.join(d, ref))
            if os.path.realpath(d) == os.path.realpath(stage):
                break
            d = os.path.dirname(d)
        candidates.append(os.path.join(stage, ref))
        if '/' not in ref:
            sub = 'css' if ref.endswith('.css') else 'js'
            candidates.append(os.path.join(stage, 'assets', sub, ref))
    stage_real = os.path.realpath(stage)
    for c in candidates:
        real = os.path.realpath(c)
        if not (real == stage_real or real.startswith(stage_real + os.sep)):
            continue
        if os.path.isfile(real):
            return real
    if '..' in ref.split('/') and not any(os.path.isfile(c) for c in candidates):
        raise StampError('unsafe or missing path %r in %s' % (ref, referrer))
    return None


def stamp_help_version(stage):
    path = os.path.join(stage, HELP_DATA)
    if not os.path.isfile(path):
        return False
    text = open(path, encoding='utf-8').read()
    m = HELP_VERSION.search(text[:2000])
    if not m:
        raise StampError('dashboard-help-data.js has no "version" line')
    blank = text[:m.start(2)] + text[m.end(2):]
    want = 'h-' + digest(blank.encode('utf-8'))
    if m.group(2) == want:
        return False
    new = text[:m.start(2)] + want + text[m.end(2):]
    with open(path, 'w', encoding='utf-8', newline='') as f:
        f.write(new)
    return True


def stamp_pass(stage, files):
    changed = 0
    for path in files:
        raw = open(path, 'rb').read()
        try:
            text = raw.decode('utf-8')
        except UnicodeDecodeError:
            continue
        if '?v=' not in text:
            continue

        def repl(m):
            ref = m.group('path')
            target = resolve(stage, path, ref)
            if target is None:
                if 'assets/' in ref:
                    raise StampError('%s references a missing file: %s' % (os.path.relpath(path, stage), ref))
                return m.group(0)
            return ref + '?v=h-' + digest(open(target, 'rb').read())

        new = REF.sub(repl, text)
        if new != text:
            with open(path, 'w', encoding='utf-8', newline='') as f:
                f.write(new)
            changed += 1
    return changed


def stamp(stage, allow_git=False):
    if not os.path.isdir(stage):
        raise StampError('not a directory: %s' % stage)
    if os.path.exists(os.path.join(stage, '.git')) and not allow_git:
        raise StampError('refusing to stamp a git checkout; pass the release staging copy '
                         '(or --release-copy-with-git if the staging copy itself keeps a .git folder)')
    files = source_files(stage)
    for n in range(1, MAX_PASSES + 1):
        changed = int(stamp_help_version(stage)) + stamp_pass(stage, files)
        if changed == 0:
            return n
    raise StampError('versions did not settle after %d passes (circular references?)' % MAX_PASSES)


def main(argv):
    flag = '--release-copy-with-git'
    allow_git = flag in argv
    args = [a for a in argv[1:] if a != flag]
    if len(args) != 1:
        print('usage: python3 scripts/stamp-versions.py [%s] STAGE_DIR' % flag, file=sys.stderr)
        return 2
    try:
        passes = stamp(args[0], allow_git)
    except StampError as e:
        print('stamp-versions: FAILED: %s' % e, file=sys.stderr)
        return 1
    print('stamp-versions: OK (%d passes)' % passes)
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv))
