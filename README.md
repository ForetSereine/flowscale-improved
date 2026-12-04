# FlowScale (improved frame generation)

**English** · [Français](README.fr.md)

[![CI](../../actions/workflows/ci.yml/badge.svg)](../../actions/workflows/ci.yml)

> This repository is based on [FlowScale](https://github.com/Yourself101BRO/flowscale) (MIT) by
> the FlowScale contributors. It keeps their full history and adds a reworked frame-generation
> algorithm and a bug fix. See [What changed in this version](#what-changed-in-this-version).
>
> Maintained by [ForetSereine](https://github.com/ForetSereine).

**Open frame generation & scaling for Windows** — a free, open-source alternative to Lossless
Scaling, built on Direct3D 11 compute shaders, with an optional **neural engine** (ONNX Runtime)
for ML upscaling and ML frame interpolation that you can train yourself.

FlowScale captures any window (or an entire monitor), upscales it to fill your screen, and can
generate intermediate frames to multiply motion smoothness — the same core idea as Lossless
Scaling, plus things LS does not give you.

---

## Feature highlights

| Feature | FlowScale | Notes |
|---|---|---|
| Frame generation (flow-based, no ML) | ✅ x2 / x3 / x4 | Coarse-to-fine block matching with neighbour candidates, per-pixel vector selection by bidirectional consistency, occlusion-aware warping |
| Neural frame interpolation (trainable) | ✅ optional | Drop an ONNX model in `bin/models/`, or train one with the included PyTorch pipeline |
| Upscalers | Nearest, Bilinear, Sharp Bilinear, Lanczos-3, FS1 (edge-adaptive), RCAS/CAS sharpening | All original implementations in HLSL compute |
| **User shader hot-reload** | ✅ | Drop any `.hlsl` compute shader into the shader folder, press F5 — no restart |
| Per-game profiles | ✅ | Auto-matched by executable name or window title, stored as JSON |
| Latency HUD | ✅ | Live capture→present latency p50/p95, input/source FPS, generated FPS |
| Frame limiter + predictive motion | ✅ | Cap present rate, or extrapolate motion past the latest real frame for lower latency |
| HDR passthrough | ✅ (basic) | Float16 path when the capture and monitor support it |
| Any GPU vendor | ✅ | NVIDIA / AMD / Intel — nothing is vendor-locked, nothing is activated |

## About DLSS (please read)

You cannot legally or technically embed NVIDIA DLSS into a third-party program: the DLSS SDK is
proprietary, distributed under NDA, tied to NVIDIA's driver and to per-game integration. Any app
that "includes DLSS" outside the official path does not exist.

FlowScale gives you the **legal routes to the same class of results**:

1. **NIS-class spatial upscaling** — spatial ML-derived upscaling whose public reference (NVIDIA
   Image Scaling) is MIT-licensed; FlowScale ships its own edge-adaptive scaler (FS1) plus RCAS
   sharpening in the same spirit.
2. **A trainable neural upscaler** — `neural/training/train_upscaler.py` trains a residual
   upscaling network on *your* footage and exports ONNX; `bin/models/neural_upscale.onnx` is
   picked up automatically. This is "learning"-based upscaling you own end-to-end.
3. **A trainable neural frame interpolator** — `neural/training/train_interpolator.py` trains a
   RIFE-style interpolation network. Trained models get near-zero ghosting on their training
   distribution and slot into the same engine behind the flow-based generator.

Low latency is treated as a first-class feature: max frame latency 1, waitable swapchain pacing,
zero-copy GPU capture, and a HUD that *measures* capture→present latency so you can verify it.

---

## What changed in this version

**The frame generator was rewritten** (`src/framegen/shaders/*.hlsl`, `FrameGen.cpp`):

| | Before | Now |
|---|---|---|
| Coarse search (1/4 res) | 3×3 block at the cell corner | 4×4 block (16 source px) at the cell centre, tie-break towards short vectors |
| Refinement (1/2 res) | Only the cell's own coarse vector | Zero + own vector ±radius + **the 8 neighbouring vectors ±1**, so small or thin moving objects are kept |
| Warp | One bilinear vector read at the pixel, which belongs to the *current* frame position, not to time *t* | Per pixel, the vector among the 3×3 neighbouring cells whose two warps agree best |
| Occlusion fallback | The **un-warped** current frame (objects jump back: judder) | The nearest **warped** frame |

**Bug fixed:** the flow grid was sized before the quality preset was applied, so the
*Performance* preset (grid step 16) read a grid built for step 8. The grid is now sized after the
preset and reallocated when the preset changes live.

**Measurements.** On synthetic sequences with exact ground truth (camera pan, small / medium /
fast textured objects, t = 0.25 and 0.5), mean absolute error is as follows (lower is better):

| Method | Mean error |
|---|---|
| Plain cross-fade of the two frames | 0.0249 |
| Previous FlowScale algorithm | 0.0322 |
| **This version** | **0.0121** |

On a camera pan, the error goes from 0.068 to 0.006. To reproduce:
`python3 tools/sim/framegen_compare.py subpix` (needs only numpy).

**Not yet verified:** these changes have not been run on a real Windows machine. The C++ was
compile-checked, but the shaders (compiled at runtime) were only reviewed by hand, and the
measurements come from synthetic scenes, not real games. Each generated frame costs more GPU
time than before. Please report any problem in the Issues.

## Requirements

* Windows 10 20H1 (build 19041) or Windows 11
* GPU with D3D11 feature level 11.0+, `DriverConcurrentWrites` recommended
* To build locally: Visual Studio 2022 (C++ workload + C++/WinRT component) + CMake + vcpkg — see
  [docs/BUILDING.md](docs/BUILDING.md)
* **No local toolchain needed** — GitHub Actions compiles it for you (below)

## Download

**[Latest release → `FlowScale-…-win64.exe`](../../releases/latest)**: a single file, no install
and no GitHub account needed. On first launch it writes its shaders to a `shaders\` folder next
to it (or to `%LOCALAPPDATA%\FlowScale\shaders` if that folder is read-only). The same page also
has the zip and the *neural* build.

## Get the exe (built by GitHub)

The repo ships with GitHub Actions workflows that build, test and package everything on
GitHub's own Windows runners (free for public repositories):

1. **Open the Actions tab** of the repo. Every push starts a *CI* run with three jobs:
   * `Windows x64 (standard)` — the app, shaders and math tests
   * `Windows x64 (ONNX neural)` — same + the neural engine linked against official prebuilt
     ONNX Runtime
   * `Linux (portable math tests)` — the dependency-free pacing/optical-flow unit tests
2. **Download your exe:** open the finished run and scroll to *Artifacts* —
   `FlowScale-win64` / `FlowScale-win64-neural` each contain a runnable zip
   (`FlowScale.exe` + `shaders\` + `models\`). You must be signed in to GitHub to download them.
   Unzip anywhere and run.
3. **Publish a release** when ready:
   ```bash
   git tag v0.1.0 && git push origin v0.1.0
   ```
   The *Release* workflow builds both variants and attaches
   `FlowScale-v0.1.0-win64.zip` and `FlowScale-v0.1.0-win64-neural.zip` to a GitHub Release
   with generated release notes.

The workflows are resilient to runner-image changes: vcpkg is a clone **pinned to a fixed
commit** (same commit as the manifest's `builtin-baseline`, binary-cached between runs), Ninja
is installed on demand, and `Ninja Multi-Config` is used so nothing depends on which Visual
Studio version the image ships.

## Quick start (after building)

1. Run `FlowScale.exe`. Pick a window from the drop-down.
2. Choose a scale factor and algorithm, a frame-generation mode, and press **Start**.
3. A borderless topmost window takes over the target monitor; **Ctrl+Alt+S** stops,
   **Ctrl+Alt+G** cycles frame generation, **Ctrl+Alt+H** toggles the HUD.
4. Profiles save per-game; user shaders live in `bin/shaders/user/` (F5 reloads them).

> ⚠️ Anti-cheat: FlowScale never injects into games — it only captures like OBS does. Still, some
> online anti-cheats flag screen-capture or fullscreen-topmost overlays. Use offline/single-player
> first, exactly as you would with any capture-based tool.

## Documentation

* [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) — pipeline, threading model, latency budget
* [docs/BUILDING.md](docs/BUILDING.md) — build from source, step by step
* [docs/NEURAL_ENGINE.md](docs/NEURAL_ENGINE.md) — neural upscaler / interpolator, training, ONNX
* [docs/SHADERS.md](docs/SHADERS.md) — the user-shader contract (write your own scaler in 30 lines)
* [docs/ROADMAP.md](docs/ROADMAP.md) — v0.1 → v1.0 plan

## License

FlowScale code is MIT-licensed. Third-party algorithm attributions (AMD RCAS/CAS references,
ONNX Runtime, nlohmann/json) are listed in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
FlowScale is an original implementation; it contains no code from Lossless Scaling, NVIDIA DLSS,
or AMD FidelityFX binaries.
