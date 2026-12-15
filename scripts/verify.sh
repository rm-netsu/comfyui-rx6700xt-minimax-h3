#!/usr/bin/env bash
# Verify the layer end to end:
#
#   scripts/verify.sh [--reference DIR] [--keep] [--target DIR]
#
# 1. runs bootstrap.sh into a temporary directory,
# 2. checks the patch series, prune list, and overlay inventory,
# 3. optionally compares the built tree against --reference (a checkout
#    of the original monorepo) with CRLF normalized to LF.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LAYER_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
MANIFEST="$LAYER_DIR/manifest.json"
TARGET=""
REFERENCE=""
KEEP=0

usage() { sed -n '2,9p' "$0"; exit 1; }

while [[ $# -gt 0 ]]; do
    case "$1" in
        --reference) REFERENCE="$2"; shift 2 ;;
        --target)    TARGET="$2"; shift 2 ;;
        --keep)      KEEP=1; shift ;;
        -h|--help)   usage ;;
        *) echo "verify.sh: unknown argument: $1" >&2; usage ;;
    esac
done

if [[ -n "$TARGET" ]]; then
    BUILD="$TARGET"
    OWN_TEMP=0
else
    TMPROOT="$(mktemp -d)"
    BUILD="$TMPROOT/build"
    OWN_TEMP=1
fi

echo "== verify: bootstrap =="
bash "$SCRIPT_DIR/bootstrap.sh" --target "$BUILD"

PIN="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["upstream"]["commit"])' "$MANIFEST")"

# All structural checks in one deterministic pass.
python3 - "$MANIFEST" "$BUILD" "$PIN" "$REFERENCE" <<'PYEOF'
import json
import os
import subprocess
import sys

manifest_path, build, pin, reference = sys.argv[1:5]
m = json.load(open(manifest_path))
layer_dir = os.path.dirname(manifest_path)
ok = True

# -- patch series ---------------------------------------------------------
log = subprocess.run(['git', '-C', build, 'log', '--format=%s', f'{pin}..HEAD'],
                     capture_output=True, text=True, check=True).stdout.splitlines()
expected = []
for p in m['series']:
    subject = None
    with open(os.path.join(layer_dir, p), encoding='utf-8') as fh:
        for line in fh:
            if subject is None:
                if line.startswith('Subject: '):
                    subject = line[len('Subject: '):].rstrip('\n')
            elif line[:1] in (' ', '\t'):
                subject += ' ' + line.strip()          # folded header continuation
            else:
                break
    subject = subject.strip()
    if subject.startswith('[') and '] ' in subject:
        subject = subject.split('] ', 1)[1]
    expected.append(subject)
print('== verify: patch series ==')
applied = [s for s in log if s in expected]   # git log is newest-first
expected_newest_first = list(reversed(expected))
if applied == expected_newest_first and len(expected) > 0:
    print(f'   ok: all {len(expected)} patch commits present in order')
else:
    print('   FAIL: patch commits do not match the series')
    print('     expected:', expected)
    print('     applied :', applied)
    ok = False

# -- prune ----------------------------------------------------------------
print('== verify: prune ==')
leftovers = [p for p in m['prune'] if os.path.exists(os.path.join(build, p))]
if leftovers:
    for p in leftovers:
        print(f'   FAIL: pruned file still present: {p}')
    ok = False
else:
    print(f'   ok: all {len(m["prune"])} pruned upstream files are absent')

# -- overlay --------------------------------------------------------------
print('== verify: overlay ==')
absent = [p for p in m['overlay'] if not os.path.exists(os.path.join(build, p))]
if absent:
    for p in absent:
        print(f'   FAIL: overlay file missing: {p}')
    ok = False
else:
    print(f'   ok: all {len(m["overlay"])} overlay files are present')

# -- tree comparison ------------------------------------------------------
if reference:
    print(f'== verify: tree comparison against reference ({reference}) ==')
    IGNORE = {'.git', 'build-info.json'}

    def walk(root):
        out = {}
        for base, dirs, files in os.walk(root):
            dirs[:] = [d for d in dirs if d not in IGNORE]
            for f in files:
                if f in IGNORE:
                    continue
                p = os.path.join(base, f)
                out[os.path.relpath(p, root).replace(os.sep, '/')] = p
        return out

    b, r = walk(build), walk(reference)
    problems = []
    for p in sorted(set(r) - set(b)):
        problems.append(f'missing in build: {p}')
    for p in sorted(set(b) - set(r)):
        problems.append(f'extra in build: {p}')
    eol_only = []
    for rel in sorted(set(b) & set(r)):
        with open(b[rel], 'rb') as fh:
            cb = fh.read()
        with open(r[rel], 'rb') as fh:
            cr = fh.read()
        if cb == cr:
            continue
        if cb.replace(b'\r\n', b'\n') == cr.replace(b'\r\n', b'\n'):
            eol_only.append(rel)
        else:
            problems.append(f'content differs: {rel}')
    for msg in problems[:40]:
        print('   FAIL:', msg)
    if len(problems) > 40:
        print(f'   ... and {len(problems) - 40} more')
    print(f'   eol-only differences: {len(eol_only)} (expected: the 13 .ci files dropped by the EOL policy)')
    for p in eol_only:
        print('     ', p)
    if problems:
        ok = False
    else:
        print('   tree comparison: OK')

sys.exit(0 if ok else 1)
PYEOF

if [[ "$OWN_TEMP" == "1" && "$KEEP" == "0" ]]; then
    rm -rf "$TMPROOT"
else
    echo "== build kept at: $BUILD"
fi

echo "== verify: PASS"
