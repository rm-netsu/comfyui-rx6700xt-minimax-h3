#!/usr/bin/env bash
# Build a full rx6700xt-h3 ComfyUI working tree from upstream + this layer.
#
#   scripts/bootstrap.sh [--target DIR] [--source URL] [--pin SHA]
#                        [--eol lf|crlf] [--no-commit]
#
# Steps: clone upstream -> checkout pinned commit -> git am patches/
# -> prune -> copy overlay/ -> commit the layer step -> write build-info.json.
set -euo pipefail

LAYER_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
MANIFEST="$LAYER_DIR/manifest.json"
TARGET="./comfyui-build"
SOURCE=""
PIN_OVERRIDE=""
EOL="lf"
NO_COMMIT=0

usage() {
    sed -n '2,8p' "$0"; exit 1
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --target)   TARGET="$2"; shift 2 ;;
        --source)   SOURCE="$2"; shift 2 ;;
        --pin)       PIN_OVERRIDE="$2"; shift 2 ;;
        --eol)       EOL="$2"; shift 2 ;;
        --no-commit) NO_COMMIT=1; shift ;;
        -h|--help)   usage ;;
        *) echo "bootstrap.sh: unknown argument: $1" >&2; usage ;;
    esac
done

[[ -r "$MANIFEST" ]] || { echo "bootstrap.sh: manifest.json not found in $LAYER_DIR" >&2; exit 1; }
command -v git >/dev/null || { echo "bootstrap.sh: git is required" >&2; exit 1; }
command -v python3 >/dev/null || { echo "bootstrap.sh: python3 is required to read manifest.json" >&2; exit 1; }

read -r UPSTREAM_REPO UPSTREAM_COMMIT <<<"$(python3 -c '
import json, sys
m = json.load(open(sys.argv[1]))
print(m["upstream"]["repo"], m["upstream"]["commit"])
' "$MANIFEST")"

SOURCE="${SOURCE:-$UPSTREAM_REPO}"
PIN="${PIN_OVERRIDE:-$UPSTREAM_COMMIT}"
TARGET="$(realpath -m "$TARGET")"
[[ -e "$TARGET" ]] && { echo "bootstrap.sh: target already exists: $TARGET" >&2; exit 1; }

echo "== rx6700xt-h3 layer bootstrap =="
echo "   upstream : $SOURCE"
echo "   pin      : $PIN"
echo "   target   : $TARGET"
echo "   eol      : $EOL"

# 1. clone upstream (partial clone preferred, full clone fallback)
if ! git clone -q --filter=blob:none --no-checkout "$SOURCE" "$TARGET" 2>/dev/null; then
    echo "   (partial clone unavailable, falling back to a full clone)"
    git clone -q "$SOURCE" "$TARGET"
fi

# 2. checkout the pinned commit on a named branch
GIT_EOL=(-c core.autocrlf=false)
[[ "$EOL" == "crlf" ]] && GIT_EOL=(-c core.autocrlf=true)
git -C "$TARGET" "${GIT_EOL[@]}" checkout -q -B rx6700xt-h3-layer "$PIN"

# 3. apply the patch series (git am keeps authorship and dates)
while IFS= read -r patch; do
    echo "   am  $patch"
    git -C "$TARGET" \
        -c user.name='rx6700xt-h3-layer' -c user.email='layer@rx6700xt-h3.invalid' \
        am "$LAYER_DIR/$patch"
done < <(python3 -c '
import json, sys
m = json.load(open(sys.argv[1]))
print("\n".join(m["series"]))
' "$MANIFEST")

# 4. prune upstream files the profile does not ship
while IFS= read -r path; do
    if [[ -e "$TARGET/$path" ]]; then
        rm -f -- "$TARGET/$path"
        d="$(dirname -- "$TARGET/$path")"
        while [[ "$d" == "$TARGET"* && -d "$d" && "$d" != "$TARGET" && -z "$(ls -A "$d" 2>/dev/null)" ]]; do
            rmdir "$d" || break
            d="$(dirname -- "$d")"
        done
    fi
done < <(python3 -c '
import json, sys
m = json.load(open(sys.argv[1]))
print("\n".join(m["prune"]))
' "$MANIFEST")

# 5. copy the overlay
while IFS= read -r path; do
    dest="$TARGET/$path"
    mkdir -p -- "$(dirname -- "$dest")"
    cp -- "$LAYER_DIR/overlay/$path" "$dest"
done < <(python3 -c '
import json, sys
m = json.load(open(sys.argv[1]))
print("\n".join(m["overlay"]))
' "$MANIFEST")

# 6. commit the prune + overlay step so the tree is clean and rebaseable
if [[ "$NO_COMMIT" == "0" ]]; then
    git -C "$TARGET" add -A
    git -C "$TARGET" \
        -c user.name='rx6700xt-h3-layer' -c user.email='layer@rx6700xt-h3.invalid' \
        commit -q -m "layer: apply rx6700xt-h3 overlay and prune

Overlay assets (launchers, rx6700xt-h3 profile kit, workflows, tests)
copied in and pruned upstream placeholder/example files removed,
as declared in the layer manifest."
fi

# 7. build record (untracked; listed in the layer README)
python3 - "$MANIFEST" "$TARGET" "$PIN" "$SOURCE" "$EOL" <<'PYEOF'
import datetime
import hashlib
import json
import os
import sys

manifest, target, pin, source, eol = sys.argv[1:6]
m = json.load(open(manifest))
root = os.path.dirname(manifest)
info = {
    "built_by": "bootstrap.sh",
    "built_at": datetime.datetime.now(datetime.timezone.utc).isoformat(timespec="seconds"),
    "upstream_repo": source,
    "upstream_commit": pin,
    "layer_series": m["series"],
    "patch_sha256": {
        p: hashlib.sha256(open(os.path.join(root, p), "rb").read()).hexdigest()
        for p in m["series"]
    },
    "eol": eol,
}
with open(os.path.join(target, "build-info.json"), "w") as fh:
    json.dump(info, fh, indent=2)
    fh.write("\n")
PYEOF

echo "   done: $TARGET"
echo "   branch rx6700xt-h3-layer, $(git -C "$TARGET" log --oneline "$PIN"..HEAD | wc -l) layer commit(s) on top of upstream $PIN"
