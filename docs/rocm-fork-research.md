# Community ROCm/RDNA2 fork survey — December 2026

Survey date: 2026-12-17. Scope: ComfyUI forks, node packs, and recipe
repositories that ship optimizations or fixes for AMD ROCm / RDNA2 GPUs
(`gfx101/102/103`, with the profile's own target being `gfx1031`
RX 6700 XT on native Windows). Goal: adopt anything that measurably
improves this profile, record everything else with reasons.

The upstream pin was moved from v0.49.1 to v0.49.2 as part of this round;
v0.49.2 only changes `comfy_api_nodes/*` partner nodes and version files,
touching none of the patch anchors.

## Adopted

| # | Donor | What | Where it landed |
| --- | --- | --- | --- |
| 1 | `unixyo/rdna2-gfx1030-imagegen-recipes` (MIT, measured on RX 6900 XT) | `attention_split` ceil-division slice fix: the full-width fallback for non-divisible token counts allocated the whole 13.9 GiB score matrix on an H3 first step and defeated the OOM retry. Still present in upstream v0.49.2, so the fix is not arch-gated. | `patches/0008-attention-split-final-slice.patch` |
| 2 | `vallicgrr/rx6800-comfyui` (GPL-3.0, measured on RX 6800) | Per-tap `Conv3d`→`Conv2d` decomposition (3-6× on stride-1 video-VAE convs, no long-kernel TDR) and `Conv1d`→per-tap matmul (436→9 ms per dilated audio-VAE layer). MIOpen ships no CK conv kernels for RDNA1/2. Widened from their gfx1030 gate to the RDNA1/2 family so it covers gfx1031. | `patches/0009-rdna2-conv-decomposition.patch` |
| 3 | `vallicgrr/rx6800-comfyui` (same) | Query-chunked math for unmasked SDPA over 64M score elements: RDNA1/2 SDPA has no memory-efficient backend, so VAE-internal and vision-token attention materialized multi-GiB scores that spilled to shared GPU memory (Hunyuan3D ~7.5 GiB; H3 364→34 s/step when routed through SDPA on the donor's card). Guards everything outside the launcher-forced sub-quadratic path. | `patches/0010-rdna2-chunked-sdpa.patch` |
| 4 | `0c33/minimax-h3-rdna4` (H3 on RX 9070 XT) | `HSA_TOOLS_DISABLE_REGISTER=1`: disables the ROCruntime profiler-tool hook whose `AsyncEventsLoop` thread busy-polls a full CPU core forever after the first kernel on AMD's wheel-bundled runtimes. Harmless when no profiler is attached. | `overlay/rx6700xt-h3/Start-ComfyUI.ps1` env block + troubleshooting section |
| 5 | `eviscerations/comfyui-rinsei` (gfx1031 docs/launcher) | Operational note: async weight offloading access-violates (`0xC0000005`) in the HIP cast-buffer allocator on the 2nd model swap on gfx1031/Windows; `--disable-async-offload` is their fix. We keep async offload (it is the point of the Performance64GB profile) and document the flag as the fallback. | `overlay/rx6700xt-h3/README.md` troubleshooting |
| 6 | `GabrielSalerno03/minimax-h3-rdna2` (RX 6700 XT, ComfyUI 0.33) | `--use-split-cross-attention` measured 1.75× faster than stock sub-quadratic attention on their card — but that predates the contiguous-operand fix (`0002`) that removes the strided-GEMM penalty. Recorded as a re-benchmark option, not a default change. | troubleshooting section, same file |

## Examined and not adopted

| Repository | What it is | Decision |
| --- | --- | --- |
| `patientx-cfz/comfyui-rocm` (master re-checked 2026-12-17) | The inherited base; commits after the 2026-11-29 merges (0002/0003 donors) are upstream merges plus a gfx1102-only default (`Enable pytorch attention by default on gfx1102`, 2026-12-14) — not our architecture. | Nothing new to adopt; 0002/0003 already current. |
| `vallicgrr/rx6800-comfyui`, other parts | rocBLAS INT8 GEMM via ctypes (64 MiB fixed workspace); MiniMax Music 3 window batching / `aligned_condition` GEMM-grid fix / FP16 depth-decoder cache; stage-boundary idle-model unload; ComfyUI-GGUF loader patches (comfy-layout H3 text encoder, 5-D patch-embed reshape, `minimax_h3` arch signature). | INT8: our `0003` + `patientx/comfy-kitchen` RDNA2 fork wheel already provides native INT8; the ctypes binding is wheel-layout-fragile. Music 3: this profile does not ship that model. Stage-boundary unload: fights the AIMDO/DynamicVRAM residency model that the Performance64GB profile relies on (the donor ran estimate-based loading without dynamic VRAM). GGUF: this profile ships W4A8/INT4 convrot safetensors, not GGUF; the loader patches are recorded here for GGUF users (city96/ComfyUI-GGUF#476 carries the arch allowlist upstream). |
| `0xra0/ComfyUI` (core fork at v0.38.0) | `main.py` aimdo patch: detect HIP torch and pass `impl="rocm"` to `comfy_aimdo.control.init`; `expandable_segments:False` correctness note (Trellis2 NaN on gfx1030); CPU-VAE conservative launcher; Pixal3D/Trellis2 GGUF fixes. | The aimdo patch is obsolete: comfy-aimdo 0.6.2 (our pin) auto-detects ROCm via `torch.version.hip` and loads `aimdo_rocm.dll` itself (verified in the 0.6.2 wheel source). The expandable_segments finding is folded into the troubleshooting section (we never enable it). Rest targets models we do not ship. |
| `d1c0n/ComfyUI-RDNA2-Attention` | Hand-written HIP attention + INT8/INT4 GEMM node pack, compiled by `hipcc` at first use; 2.5× on Krea 2 / Anima / MOSS image models on an RX 6900 XT. | Kernels are built for gfx1030 only (README: RX 6800/6900 family), need `hipcc` on PATH at runtime, and are a custom-node distribution — none of that fits a portable core patch series for gfx1031. Image-model focus, not H3. Recorded as an optional companion for gfx1030 owners. |
| `0c33/minimax-h3-rdna4`, other parts | RDNA4 WMMA flash-attention HIP/Triton kernels; `disk_readahead`; `text_encoder_cache` (disk cache of TE outputs, 85 s per repeated prompt); `long_video_memory`; `triton_rms_rope`; `fused_elementwise`; EasyCache fast mode. | The kernels are gfx1200/1201-only. `disk_readahead` matters when weights stream from disk; our Performance64GB profile keeps compressed weights in RAM. `text_encoder_cache` is a real win for repeated identical prompts but is a node-level feature with its own hashing rules; it would need a core re-implementation and its hit rate for new prompts is low. Documented here as a companion idea. |
| `penguinhelmet/ComfyUI-RDNA4-Accel` | R9700 (gfx1201) node pack: bf16 text encoder, bf16 VAE + Triton kernels, unpinned offload, frame-chunked Conv3d for LTX/H3 VAEs ("a third of the VRAM, no driver hangs, no 7 GB buffers in H3 reference-video encodes"). | RDNA4 kernels do not apply. Their VAE chunked-Conv3d node independently confirms the same Conv3d disease that our core-level `0009` addresses for RDNA1/2 — cross-validation, no adoption. |
| `eviscerations/comfyui-rinsei`, launcher parts | gfx1031 launcher: `HSA_OVERRIDE_GFX_VERSION=10.3.0`, `AMDGPU_TARGETS=gfx1031`, SDPA backend disablement, MIOpen tuning, `PYTORCH_HIP_ALLOC_CONF=expandable_segments:True`, `--disable-async-offload`. | Our launcher already disables flash/mem-eff SDPA and tunes MIOpen identically. HSA override conflicts with this profile's native-gfx1031 wheel policy (`amd-torch-device-gfx1031`, no spoofing). expandable_segments is contradicted by `0xra0`'s correctness report and stays off. The async-offload note was adopted (row 5). |
| `corundex/ComfyUI-ROCm` | Docker compose + build script for RX 6000/7000 on Linux. No core patches. | Nothing to adopt (packaging-only, different platform). |
| `sh4den/ComfyUI-AMD` | UV-based Windows installer for RDNA3/3.5/4. | Installer only; no patches; newer-arch focus. |
| `markb-1/rx6700xt-local-ai` | Knowledge base for RX 6700 XT local AI: version/flag/benchmark matrix; confirms the pip-installed gfx1031 kernel-package route and MIOpen's first-run tuning cost. | Documentation pointer; no code to adopt. |
| `RYZENNAVI/comfyui-zluda-rdna2` / `-gfx1031` | ZLUDA (CUDA-on-AMD) one-click stacks for RDNA2/gfx1031 on Windows. | Different runtime stack; this profile is native ROCm by design. Recorded as an alternative when native ROCm fails on a given machine. |
| `LBH-123-AI/Comfyui_Minimax_h3_latent_Upscaler` | Latent-domain upscaler for MiniMax H3 (24ch), bypassing the 5B-param VAE decode/encode. | Optional companion custom node (changes the output pipeline and quality); not something a core patch series should force. Useful for 12 GiB cards; recorded. |
| `veda-sparse/Veda-on-ComfyUI` | Sparse-attention custom nodes (approximate). | Out of scope: approximate outputs, node-level. |
| `kyuz0/amd-strix-halo-*`, `Repeerc/*`, `IxMxAMAR/*` | RDNA3.5 / ZLUDA-RDNA3 / RDNA4 attention kernels. | Wrong architecture family. |
| AMD blog: "Understanding Attention Algorithms and Their Backends for Image and Video Generation" | Official guidance on attention backends in ComfyUI on AMD. | Reference for future tuning; consistent with the backend policy our launcher already applies. |

## Verification of this round

- Series rebuilt on v0.49.2 (`7eab59be245c66aeed421b7999020c748e44399a`);
  all 11 patches apply in order via `git am` onto the pin.
- Ported decomposition math validated on CPU against eager PyTorch:
  `_conv3d_as_conv2d` vs `F.conv3d` (stride-1/dilation-1/groups-1, several
  paddings and kernel widths incl. a causal-window slice): max deviation
  ≤ 1.2e-5 (fp32); `_conv1d_as_matmul` vs `F.conv1d` (incl. dilation 3):
  ≤ 2e-6; `_rdna2_chunked_sdpa` vs `F.scaled_dot_product_attention`
  (incl. custom scale, non-divisible chunking): ≤ 6e-7. All eligibility
  gates (mask, causal, GQA, dropout, positional args, rank) fall through
  correctly.
- `scripts/verify.sh` re-run against the refreshed layer (see the layer
  README for how to reproduce).

## Follow-ups worth watching

- Upstream `attention_split` slicing (patch 0008) and
  Comfy-Org/ComfyUI#17500 (sub-quadratic operands, patch 0002) — drop or
  re-sync the corresponding patches when they land upstream.
- MIOpen CK conv kernels or a memory-efficient SDPA backend for RDNA1/2
  would obsolete patches 0009/0010.
- `patientx/comfy-kitchen` RDNA2 fork releases remain the native-INT8 path;
  re-pin `comfy-kitchen==0.2.44` only after testing on gfx1031.
