#!/usr/bin/env bash
# Rebase the patch series onto a newer upstream commit and export the
# regenerated series for review:
#
#   scripts/update-upstream.sh --commit <SHA> [--source URL] [--out DIR]
#
# Never edits the layer in place: the regenerated patches land in --out
# (default: patches.new/ next to the target). Promote them by replacing
# patches/, updating the "series"/"upstream" entries in manifest.json, and
# running scripts/verify.sh --reference <original monorepo checkout>.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LAYER_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
MANIFEST="$LAYER_DIR/manifest.json"
NEW_PIN=""
SOURCE=""
OUT=""
WORKTREE="$(mktemp -d)"

usage() { sed -n '2,10p' "$0"; exit 1; }

while [[ $# -gt 0 ]]; do
    case "$1" in
        --commit) NEW_PIN="$2"; shift 2 ;;
        --source)  SOURCE="$2"; shift 2 ;;
        --out)     OUT="$2"; shift 2 ;;
        -h|--help) usage ;;
        *) echo "update-upstream.sh: unknown argument: $1" >&2; usage ;;
    esac
done

[[ -n "$NEW_PIN" ]] || { echo "update-upstream.sh: --commit <SHA> is required" >&2; exit 1; }

read -r OLD_PIN REPO <<<"$(python3 -c '
import json, sys
m = json.load(open(sys.argv[1]))
print(m["upstream"]["commit"], m["upstream"]["repo"])
' "$MANIFEST")"
SOURCE="${SOURCE:-$REPO}"
OUT="${OUT:-$LAYER_DIR/patches.new}"

echo "== rx6700xt-h3 layer upstream update =="
echo "   old pin : $OLD_PIN"
echo "   new pin : $NEW_PIN"

BUILD="$WORKTREE/build"
git clone -q --filter=blob:none --no-checkout "$SOURCE" "$BUILD"
git -C "$BUILD" -c core.autocrlf=false checkout -q -B rx6700xt-h3-layer "$NEW_PIN"

echo "   applying series with 3-way fallback"
series_patch() {  # apply all patches; on conflict print instructions and stop
    local failed=0
    while IFS= read -r patch; do
        if ! git -C "$BUILD" \
              -c user.name='rx6700xt-h3-layer' -c user.email='layer@rx6700xt-h3.invalid' \
              am -3 "$LAYER_DIR/$patch"; then
            failed=1
            break
        fi
    done < <(python3 -c '
import json, sys
print("\n".join(json.load(open(sys.argv[1]))["series"]))' "$MANIFEST")
    return $failed
}

if ! series_patch; then
    cat >&2 <<EOF

   CONFLICT while applying the series onto $NEW_PIN.
   Resolve the conflicts, then run:
       git -C "$BUILD" am --continue     # or --skip / --abort
   The work tree stays at: $BUILD

   After resolving, export the new series yourself:
       git -C "$BUILD" format-patch "$NEW_PIN"..HEAD -o "$OUT"
EOF
    echo "   work tree kept at: $BUILD" >&2
    exit 1
fi

mkdir -p -- "$OUT"
rm -f -- "$OUT"/*.patch
git -C "$BUILD" format-patch --quiet "$NEW_PIN"..HEAD -o "$OUT"

cat <<EOF

   Success: the series applies cleanly onto $NEW_PIN.
   Regenerated patches: $OUT

   To promote the update:
     1. review the patches in $OUT
     2. replace patches/*.patch with the new files (keep the series order)
     3. update patches/series, and the "upstream" and "series" fields
        in manifest.json
     4. run scripts/verify.sh --reference <original monorepo checkout>
        (the reference now only matches after content changes are folded in)
EOF

rm -rf "$WORKTREE"
