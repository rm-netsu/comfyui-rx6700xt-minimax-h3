# comfyui-rx6700xt-minimax-h3 — thin fork layer

A portable patch layer that rebuilds the **RX 6700 XT / MiniMax H3**
ComfyUI profile on top of a pinned upstream commit. The former
monorepo (one repository containing a full copy of ComfyUI plus ~80
profile files) is reorganized into a thin fork:

| Piece | Count | Meaning |
| --- | --- | --- |
| pinned upstream | `comfyanonymous/ComfyUI` `7eab59be24` (v0.49.2, 2026-12-16) | the only ComfyUI source, fetched at build time |
| `patches/` | 11 commits (14 core files) | `git am` series: 13 upstream files modified + `comfy/queue_state.py` added |
| `overlay/` | 40 files | profile-owned files copied verbatim into the tree |
| `prune` list | 43 files | upstream placeholders/examples/configs removed from the built tree |

`scripts/bootstrap.*` reproduces the full profile working tree from
those four pieces and leaves a clean git history — 11 feature commits
plus one layer-apply commit — that can be rebased or pushed.

## Layout

```
comfyui-rx6700xt-minimax-h3-thin-fork/
├── README.md                 # this file
├── manifest.json             # single source of truth (pin, series, overlay, prune)
├── patches/
│   ├── series                # apply order, mirrors manifest.json
│   ├── 0001-rocm-rdna-compat-core.patch
│   ├── 0002-rdna2-subquad-attention-operands.patch
│   ├── 0003-rdna2-int8-kitchen.patch
│   ├── 0004-pinned-memory-limit.patch
│   ├── 0005-r11-post-prompt-cleanup.patch
│   ├── 0006-r12-supervised-process-recycle.patch
│   ├── 0007-r13-durable-queue.patch
│   ├── 0008-attention-split-final-slice.patch
│   ├── 0009-rdna2-conv-decomposition.patch
│   ├── 0010-rdna2-chunked-sdpa.patch
│   └── 0011-fork-readme-and-ignore-rules.patch
├── docs/
│   └── rocm-fork-research.md  # the 2026-12 community RDNA2 fork survey
├── overlay/                  # 40 profile files, mirroring their target paths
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
5. copies the 40 `overlay/` files in,
6. commits the prune+overlay step, and
7. writes an untracked `build-info.json` (pin, series, patch SHA-256s).

Continue with the profile's own installer (`install.bat`, then the steps in
`overlay/rx6700xt-h3/README.md`).

Options: `--source URL` (mirror), `--pin SHA` (override the manifest
pin), `--eol crlf` (check the tree out Windows-style; default is `lf`
for reproducibility), `--no-commit` (leave the prune+overlay step
uncommitted).

## What the patches do

| Patch | Files | Summary |
| --- | --- | --- |
| `0001-rocm-rdna-compat-core` | `attention.py`, `sd.py`, `supported_models.py`, `.gitattributes` | Inherited from `patientx-cfz/comfyui-rocm@066420e` (the monorepo's former base): skip the `comfy::flash_attn` custom-op registration on RDNA1/2 (`gfx101/102/103`), lower the AMD VAE memory estimate (2.73 → 1.3), replace the LTX placeholder `memory_usage_factor` with a real estimate, and mark the two pruned CI workflows `merge=ours`. Upstream still registers the custom op unconditionally and keeps both memory estimates, so the layer carries them on. |
| `0002-rdna2-subquad-attention-operands` | `attention.py` | Adopted from `comfyui-rocm` master: contiguous sub-quadratic attention operands on RDNA2-and-older AMD GPUs. The launcher forces `--use-quad-cross-attention`, so this is the hot path for every prompt; the key-side GEMM path was up to 10x slower with strided operands (Comfy-Org/ComfyUI#17500, not yet merged upstream). |
| `0003-rdna2-int8-kitchen` | `quant_ops.py`, `model_management.py`, `ops.py` | Adopted from `comfyui-rocm` master: report native INT8 GEMM support on RDNA2 when a capable `comfy-kitchen` backend is registered (the `patientx/comfy-kitchen` RDNA2 fork wheel), instead of disabling the W4A8/INT8 formats or crashing in hipBLASLt's missing INT8 kernels. |
| `0004-pinned-memory-limit` | `cli_args.py`, `model_management.py` | `--pinned-memory-limit GB`: cap pinned host memory for the Performance64GB profile (default launcher value 8 GiB). Upstream still has no equivalent flag. |
| `0005-r11-post-prompt-cleanup` | `cli_args.py`, `model_management.py`, `main.py` | `--free-memory-after-prompt` and the ordered DynamicVRAM/AIMDO cleanup so the next sampler does not spill into shared GPU memory. Diagnostic path; ported to the v0.49.x async `prompt_worker_loop`. See `overlay/rx6700xt-h3/R11-MEMORY-CLEANUP.md`. |
| `0006-r12-supervised-process-recycle` | `cli_args.py`, `main.py` | `--restart-process-after-prompt`: exit with private status 75 after each prompt so the launcher can recycle the degraded HIP/WDDM process. See `R12-PROCESS-RECYCLE.md`. |
| `0007-r13-durable-queue` | `cli_args.py`, `comfy/queue_state.py` (new), `execution.py`, `main.py`, `server.py` | `--queue-state-file`: atomic journal (`user/rx6700xt-h3-queue-state.json`) that survives the r12 restarts — pending prompts, order, history, next queue number; never stores API credentials. See `R13-DURABLE-QUEUE.md`. |
| `0008-attention-split-final-slice` | `attention.py` | Adopted from `unixyo/rdna2-gfx1030-imagegen-recipes`: allow a shorter final `attention_split` slice when the token count is not divisible. The full-width fallback defeats the OOM retry and allocated the whole 13.9 GiB score matrix on an H3 first step; the same expression is still in upstream v0.49.2, so the fix is not arch-gated. |
| `0009-rdna2-conv-decomposition` | `ops.py` | Adopted from `vallicgrr/rx6800-comfyui` (written for gfx1030, widened to the RDNA1/2 family): per-tap `Conv3d`→`Conv2d` and `Conv1d`→matmul decomposition where MIOpen ships no CK conv kernels — 3-6× faster stride-1 video-VAE convolution (and no long-kernel TDR), 40× faster dilated audio-VAE convolution. CPU-validated against eager conv in this repo's build (max deviation ≤ 1.2e-5, fp32). |
| `0010-rdna2-chunked-sdpa` | `ops.py` | Adopted from `vallicgrr/rx6800-comfyui` (same widening): query-chunked math for unmasked SDPA calls over 64M score elements on RDNA1/2, whose SDPA has no memory-efficient backend; VAE-internal, vision-token, and custom-node attention no longer spill multi-GiB scores into shared GPU memory. CPU-validated against `F.scaled_dot_product_attention` (max deviation ≤ 6e-7, fp32). |
| `0011-fork-readme-and-ignore-rules` | `README.md`, `.gitignore` | The profile landing README replaces the upstream one; local install state (`python_env/`, caches, install markers, diagnostic report) is ignored. |

## What the overlay carries

- `*.bat` — Windows entry points (installers, diagnostics, launchers)
  including the AMD/ROCm ones inherited from `comfyui-rocm`.
- `install_kitchen_rdna2.py` — installs the `patientx/comfy-kitchen`
  RDNA2 fork wheel (native HIP INT8 backend) over the official pin;
  wired into `rx6700xt-h3/Install.ps1` after the pinned dependencies.
- `rx6700xt-h3/` — the profile kit: `Install.ps1`, `Install-BuildTools.ps1`,
  `Install-Models.ps1`, `Start-ComfyUI.ps1` (supervisor), `Test-ROCm.ps1`,
  diagnostics, pinned component lists (`constraints.txt`, `models.json`,
  `profile.json`), the R11–R13 design docs, and
  `rx6700xt-h3/patches/comfyui-int8-fast-rocm-gfx1031.patch`.
- `sample-workflows/` — MiniMax H3, LTX-2.3 and Wan 2.2 ROCm workflows,
  including two recent patientx MiniMax H3 AMD reference workflows
  (`H3_Turbo_2Pass_AMD.json`, `minimaxH3-hybrid-workflow-v2.json` — these
  reference patientx/KJ custom nodes and are kept as references only).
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
CRLF working tree, and everything stays LF inside git. When comparing
against a legacy checkout, normalize CRLF first.

## Verify

```bash
# structure only
./scripts/verify.sh
```

Checks: the manifest parses, the series matches `patches/series` and the
directory, the series applies in order onto the pinned upstream commit
(`git apply --check`), every pruned file is absent from the overlay, and
every overlay file exists on disk. `verify.ps1` does the same on Windows.

## Updating upstream

```bash
./scripts/update-upstream.sh --commit <new upstream SHA>
```

The script clones upstream at the new pin, applies the series with
`git am -3`, and exports regenerated patches to `patches.new/` for
review. On conflict it stops and leaves the work tree for manual
resolution (`git am --continue`). To promote: replace `patches/`,
update `patches/series` and the `upstream`/`series` fields in
`manifest.json`, then re-verify.

The v0.33.0 → v0.49.1 move (746 upstream commits) was done exactly this
way and re-checked by hand because the prompt-execution architecture
changed (async `prompt_worker_loop`, concurrent run_prompt tasks,
PromptQueue worker hooks); a small jump usually applies mechanically.

After a pin move, also review the adopted patches: when upstream merges
Comfy-Org/ComfyUI#17500 or gains a capable native INT8 backend for
RDNA2, patches 0002/0003 should be dropped or re-synced with the
`comfyui-rocm` master they were adopted from; the same applies to
0008 (upstream `attention_split` slicing), and 0009/0010 if MIOpen or
SDPA ever grow RDNA1/2 kernels. The full survey behind the December
2026 adoption round — every repository examined, what was adopted,
and what was rejected with reasons — is recorded in
[`docs/rocm-fork-research.md`](docs/rocm-fork-research.md).

## Provenance and license

- Upstream: `comfyanonymous/ComfyUI` (GPL-3.0), pinned at
  `7eab59be245c66aeed421b7999020c748e44399a` (upstream `0.49.2`,
  2026-12-16). The `git am` series records every original author and
  date in its headers.
- The monorepo's former ComfyUI base was
  `patientx-cfz/comfyui-rocm@066420efbe1c689a8bd9158cfe3976c8f7e06156`;
  its four upstream-file changes are carried as patch 0001 and remain
  attributed to `patientx`. Patches 0002 and 0003 are adopted from the
  same fork's current master (2026-11-29) and keep the `patientx`
  authorship; `comfyui-rocm` itself stays a moving target that this
  layer syncs from, not a pin.
- Patch 0008 is adopted from
  `unixyo/rdna2-gfx1030-imagegen-recipes` (MIT; measured on an RX 6900 XT)
  and keeps the `unixyo` authorship. Patches 0009 and 0010 are adopted
  from `vallicgrr/rx6800-comfyui` (GPL-3.0; measured on an RX 6800)
  and keep the `vallicgrr` authorship. See
  [`docs/rocm-fork-research.md`](docs/rocm-fork-research.md) for the
  survey that produced them.
- Profile work by `rm-netsu` (monorepo commits `e21c6e0`..`a17b801`,
  ported to the v0.49.x architecture in this revision).
- Patches are derivative works of GPL-3.0 files; the layer as a whole
  is distributed under GPL-3.0.
