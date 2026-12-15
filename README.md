# comfyui-rx6700xt-minimax-h3 — thin fork layer

A portable patch layer that rebuilds the **RX 6700 XT / MiniMax H3**
ComfyUI profile on top of a pinned upstream commit. The former
monorepo (one repository containing a full copy of ComfyUI plus ~80
profile files) is reorganized into a thin fork:

| Piece | Count | Meaning |
| --- | --- | --- |
| pinned upstream | `comfyanonymous/ComfyUI` `eb8cad737517` (v0.33.0 line, 2026-08-24) | the only ComfyUI source, fetched at build time |
| `patches/` | 6 commits (12 core files) | `git am` series: 11 upstream files modified + `comfy/queue_state.py` added |
| `overlay/` | 37 files | profile-owned files copied verbatim into the tree |
| `prune` list | 43 files | upstream placeholders/examples/configs removed from the built tree |

`scripts/bootstrap.*` reproduces the full monorepo working tree
(1051 files) from those four pieces; `scripts/verify.sh
--reference <old monorepo checkout>` proves byte-for-byte equivalence
modulo the EOL policy below.

## Layout

```
comfyui-rx6700xt-minimax-h3-thin-fork/
├── README.md                 # this file
├── manifest.json             # single source of truth (pin, series, overlay, prune)
├── patches/
│   ├── series                # apply order, mirrors manifest.json
│   ├── 0001-rocm-rdna-compat-core.patch
│   ├── 0002-pinned-memory-limit.patch
│   ├── 0003-r11-post-prompt-cleanup.patch
│   ├── 0004-r12-supervised-process-recycle.patch
│   ├── 0005-r13-durable-queue.patch
│   └── 0006-fork-readme-and-ignore-rules.patch
├── overlay/                  # 37 profile files, mirroring their target paths
└── scripts/
    ├── bootstrap.sh / bootstrap.ps1
    ├── verify.sh / verify.ps1
    └── update-upstream.sh / update-upstream.ps1
```

## Quick start

Windows (the profile's target platform):

```powershell
git clone <this layer repo> layer
cd layer
powershell -ExecutionPolicy Bypass -File scripts\bootstrap.ps1 -Target D:\AI\minimax-h3-rx6700xt
```

Linux / WSL (for inspection or CI; the profile itself does not run under WSL):

```bash
./scripts/bootstrap.sh --target ./comfyui-build
```

The build:

1. clones upstream ComfyUI (partial clone when the git/server support it),
2. checks out the pinned commit onto branch `rx6700xt-h3-layer`,
3. applies `patches/` with `git am` (authorship and dates are preserved),
4. deletes the 43 pruned upstream files and their now-empty directories,
5. copies the 37 `overlay/` files in,
6. commits the prune+overlay step, and
7. writes an untracked `build-info.json` (pin, series, patch SHA-256s).

The result is a clean git history — 6 feature commits plus one
layer-apply commit — that can be rebased or pushed. Continue with the
profile's own installer (`install.bat`, then the steps in
`overlay/rx6700xt-h3/README.md`).

Options: `--source URL` (mirror), `--pin SHA` (override the manifest
pin), `--eol crlf` (check the tree out Windows-style; default is `lf`
for reproducibility), `--no-commit` (leave the prune+overlay step
uncommitted).

## What the patches do

| Patch | Files | Summary |
| --- | --- | --- |
| `0001-rocm-rdna-compat-core` | `attention.py`, `sd.py`, `supported_models.py`, `.gitattributes` | Inherited from `patientx-cfz/comfyui-rocm@066420e` (the monorepo's former base): skip the `comfy::flash_attn` custom-op registration on RDNA1/2 (`gfx101/102/103`), lower the AMD VAE memory estimate (2.73 → 1.3), replace the LTX placeholder `memory_usage_factor` with a real estimate, and mark the two pruned CI workflows `merge=ours`. |
| `0002-pinned-memory-limit` | `cli_args.py`, `model_management.py` | `--pinned-memory-limit GB`: cap pinned host memory for the Performance64GB profile (default launcher value 8 GiB). |
| `0003-r11-post-prompt-cleanup` | `cli_args.py`, `model_management.py`, `main.py` | `--free-memory-after-prompt` and the ordered DynamicVRAM/AIMDO cleanup so the next sampler does not spill into shared GPU memory. Diagnostic path; see `overlay/rx6700xt-h3/R11-MEMORY-CLEANUP.md`. |
| `0004-r12-supervised-process-recycle` | `cli_args.py`, `main.py` | `--restart-process-after-prompt`: exit with private status 75 after each prompt so the launcher can recycle the degraded HIP/WDDM process. See `R12-PROCESS-RECYCLE.md`. |
| `0005-r13-durable-queue` | `cli_args.py`, `comfy/queue_state.py` (new), `execution.py`, `main.py`, `server.py` | `--queue-state-file`: atomic journal (`user/rx6700xt-h3-queue-state.json`) that survives the r12 restarts — pending prompts, order, history, next queue number; never stores API credentials. See `R13-DURABLE-QUEUE.md`. |
| `0006-fork-readme-and-ignore-rules` | `README.md`, `.gitignore` | The profile landing README replaces the upstream one; local install state (`python_env/`, caches, diagnostic report) is ignored. |

## What the overlay carries

- `*.bat` — Windows entry points (installers, diagnostics, launchers)
  including the AMD/ROCm ones inherited from `comfyui-rocm`.
- `rx6700xt-h3/` — the profile kit: `Install.ps1`, `Install-BuildTools.ps1`,
  `Install-Models.ps1`, `Start-ComfyUI.ps1` (supervisor), `Test-ROCm.ps1`,
  diagnostics, pinned component lists (`constraints.txt`, `models.json`,
  `profile.json`), the R11–R13 design docs, and
  `rx6700xt-h3/patches/comfyui-int8-fast-rocm-gfx1031.patch`.
- `sample-workflows/` — MiniMax H3, LTX-2.3 and Wan 2.2 ROCm workflows.
- `tests-rx6700xt/` — profile smoke tests.
- `.github/README.md` — the fork's GitHub landing notes.

**Note on the external-node patch:** `rx6700xt-h3/patches/comfyui-int8-fast-rocm-gfx1031.patch`
is intentionally *not* part of the `patches/` series. It targets the pinned
external custom node `patientx/ComfyUI-INT8-Fast-ROCM@78e9875` and is applied
by `rx6700xt-h3/Install.ps1` at install time, after hash verification.
Core patches and node patches stay on separate pipelines.

## Prune and EOL policies

**Prune (43 files):** upstream ships `models/**/put_*_here` placeholder
files, SD1.x/2.x inference YAML configs, `input/example.png`, two CI
workflows, and custom-node examples. The profile deletes them at build
time (`manifest.json: prune`). The list is explicit and forward-safe:
paths that disappear upstream are skipped, and `.gitattributes` marks
the two CI workflows `merge=ours` so upstream merges cannot resurrect
them.

**EOL:** upstream blobs are LF; every blob in this layer is LF. The
monorepo had committed CRLF for 13 `.ci/*` launcher files — pure
clone-toolchain noise with no content change. This layer drops that
noise: on Windows the usual `core.autocrlf=true` smudge reproduces the
CRLF working tree, and everything stays LF inside git. Verification
compares trees with CRLF normalized to LF and expects exactly those
13 files to differ by line endings only.

## Verify

```bash
# structure only
./scripts/verify.sh

# full equivalence against the original monorepo checkout
./scripts/verify.sh --reference /path/to/comfyui-rx6700xt-minimax-h3
```

Checks: the series applies in order, all pruned files are absent, all
overlay files are present, and (with `--reference`) the built tree
matches the old monorepo tree with CRLF normalized. `verify.ps1` takes
`-Reference` on Windows.

## Updating upstream

```bash
./scripts/update-upstream.sh --commit <new upstream SHA>
```

The script clones upstream at the new pin, applies the series with
`git am -3`, and exports regenerated patches to `patches.new/` for
review. On conflict it stops and leaves the work tree for manual
resolution (`git am --continue`). To promote: replace `patches/`,
update `patches/series` and the `upstream`/`series` fields in
`manifest.json`, then re-verify. A new pin should stay within the
v0.33.x compatibility window unless the R11–R13 integrations have been
re-checked against the moved upstream code.

## Provenance and license

- Upstream: `comfyanonymous/ComfyUI` (GPL-3.0), pinned at
  `eb8cad737517717b65244dd5ede09fb447f95cd7` (upstream `0.33.0`,
  2026-08-24). The `git am` series records every original author and
  date in its headers.
- The monorepo's former ComfyUI base was
  `patientx-cfz/comfyui-rocm@066420efbe1c689a8bd9158cfe3976c8f7e06156`;
  its four upstream-file changes are carried as patch 0001 and remain
  attributed to `patientx`.
- Profile work by `rm-netsu` (monorepo commits `e21c6e0`..`a17b801`).
- Patches are derivative works of GPL-3.0 files; the layer as a whole
  is distributed under GPL-3.0.
