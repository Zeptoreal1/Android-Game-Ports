# Axiom status

[Back to Axiom](../README.md) · Last updated 2026-12-19 · Version v0.2.2

Statuses follow the brief: **Fully Done (Tested)**, **Fully Done (Not Tested)**, **Partial**, **Incomplete**, **Blocked**. "Tested" here means tested off the device (unit tests, emulated ARM64, real link). Nothing has run inside Geometry Dash on a phone yet.

## Checkpoint

| | |
| :--- | :--- |
| Completed work | v0.1.0 instrumentation and frame pacing, plus: exact sprite-batch culling with a NEON scan, streamed index buffers, multithreaded scan for large batches, fast `CCString` formatting, GPU timer queries, a trigger and subsystem CPU profiler, an adaptive controller, new settings, overlay and spike-log fields. |
| Build status | Built and linked locally for Android ARM64 with `--no-undefined` against GD 2.2091's link stub and the real Geode v6.1.0 loader, then packaged by the Geode CLI 4.0.2 (`axiom.performance.geode`). The recipe is in `toolchain/BUILD.md`. GitHub Actions is still refused by billing. |
| Test results | `tests/run-tests.sh`: 3,060,781 randomized quads (rotation, zoom, flip, perspective) through the scalar path on x86_64 and the NEON path on emulated aarch64. 0 failures: no visible quad was dropped, kept quads stay in order, and both paths agree. |
| Not tested | Loading and running in GD on the Galaxy A07. FPS gains are not measured, so none are claimed. |
| Next steps | Load v0.2.0 on the A07, compare Rendering optimization Off vs Auto with the overlay on (TESTING.md), and send the session reports. |

## Features

| Feature | Status | Notes |
| :--- | :--- | :--- |
| Android ARM64 `.geode` package | Fully Done (Tested) | Real compile, link and package. Not yet loaded by Geode on a phone. |
| Hidden and off-screen quad culling (Rendering + Spatial optimization) | Fully Done (Not Tested) | Hooks `CCTextureAtlas::drawNumberOfQuads` (every sprite batch, label and atlas). A quad is dropped only if its 4 vertices are identical (GD's hide-by-collapse) or all lie beyond the same clip edge plus a margin, using the exact `CC_MVPMatrix` the GPU uses. Only the two stock pass-through shaders are handled; every other shader, size or layout goes to the original function. The cull math is tested; the GL path is not. |
| Buffer orphaning / streamed indices | Fully Done (Not Tested) | 4 rotating element buffers, orphaned with `glBufferData(NULL)` before each fill, so the Mali driver doesn't stall on in-flight buffers. Vertex upload is byte-for-byte the original dirty upload. |
| NEON SIMD | Fully Done (Tested) | The quad scan transforms 4 vertices per instruction group. Tested under qemu-aarch64. |
| Multithreaded preparation | Fully Done (Not Tested) | Batches of 4096+ quads are scanned in 2048-quad chunks by the game thread plus idle workers. Workers only read vertex data; all GL calls stay on the game thread. Auto picks serial or parallel by measured ns per quad. |
| Adaptive controller | Fully Done (Not Tested) | In Auto, culling stays on while it removes at least 2% of quads at a reasonable scan cost, turns off after two poor 2 s windows, and re-probes every 10 s. |
| Memory optimization (fast string formatting) | Fully Done (Not Tested) | Replaces `CCString::initWithFormatAndValist`, which mallocs 100 KB on every call, with a 512-byte stack buffer. Longer strings use the original truncation rule. Output is identical. |
| GPU timing | Fully Done (Not Tested) | `GL_EXT_disjoint_timer_query` when the driver has it, read without blocking. Shows "not measured" otherwise. |
| Trigger and subsystem profiler | Fully Done (Not Tested) | Times processCommands, move (step and actions), rotate, transform, area, follow (all three), dynamic, items, enter effects, collisions, collision blocks, camera, particles, shaders and level colours. The trigger total counts nested calls once. Pure timing wrappers. |
| Bottleneck classification | Fully Done (Not Tested) | Adds "CPU: trigger processing", "CPU: collision checks" and "GPU: rendering (measured)". |
| Trigger registry | Fully Done (Not Tested) | Built at runtime from the game's own object table plus every trigger seen in a loaded level. |
| Trigger parity harness (v0.3.0-alpha.1) | Partial (Not Tested) | Shadow mode, Diagnostic logging only. Attributes every sampled position change to GD's pass that made it. Move, rotate (around a centre object) and follow are predicted from GD 2.2091's own action data, read from the user's binary, and checked exactly. Transform/scale, area, advanced follow, follow player Y and dynamic are attributed but not predicted. Object rotation and scale values aren't checked yet, positions only. |
| Area trigger fast path (v0.3.0-beta.1) | Fully Done (Not Tested) | Decoration skips undrawn physics steps in area move/rotate/scale/fade/tint. Positions match vanilla up to double rounding (~1e-11 units). |
| Move trigger fast path (v0.3.0-beta.1) | Fully Done (Not Tested) | Deferred decoration moves replayed bit-identically on the drawn step; runtime self-check with vanilla fallback. |
| Move, follow, rotate and scale fast paths (beta.1 to beta.8) | Fully Done (Not Tested) | Eligible decoration skips undrawn physics steps; GD's recorded per-step operations are replayed in order on the drawn step with GD's own arithmetic (scale: GD's per-object block, parent matrix taken from GD's helper node). Scale without a centre object stays normal. |
| Advanced follow, follow player Y fast paths | Not possible without changing results | Both read each target object's own position (advanced follow also its physics state) every step and move it from there. Skipping steps changes the outcome, and a replay costs the same work. |
| GPU object renderer | Incomplete | Waits on harness results: a trigger family moves to the GPU path only after its predictions match GD exactly on real levels. |
| Trigger workload optimization | **Blocked** | GD 2.2 already indexes groups in vectors (`m_groups`, `m_staticGroups`, `m_optimizedGroups`), so a cached group lookup adds nothing. Changing how move, rotate or transform triggers are evaluated (dirty tracking, batching) would replace GD logic whose exact order and float behaviour can't be checked without the game binary and a replay harness. The profiler now measures exactly which trigger zones cost time on your levels, which is what this needs first. |
| Particle draw batching | **Blocked** | GD's `CCParticleSystemQuad::draw` differs from stock cocos2d (extra opacity fields), so it isn't replaced. |
| Frame pacing / 90 Hz | Fully Done (Not Tested) | Unchanged from v0.1.0. |
| Overlay | Fully Done (Not Tested) | Adds GPU ms, batches, quads, culled %, upload KB, scan ms, parallel scans, fast-format hits, trigger and collision ms and the top three CPU zones. |
| Diagnostic logging | Fully Done (Not Tested) | Spikes now include trigger, collision, GPU and culling numbers. |
| Thermal, memory and device sampling | Fully Done (Not Tested) | Unchanged. |
| Worker pool | Fully Done (Not Tested) | Adds `parallelFor` (the caller always participates, so it can't deadlock). |
| Compatibility mode | Fully Done (Not Tested) | Turns off frame pacing, culling and fast formatting; keeps measurement. |
| Crash recovery | Fully Done (Not Tested) | Every replaced path validates its inputs and falls back to the original function. GL state is reset after resume. A marker file is armed on level entry and cleared after 20 s, on exit or when backgrounded; if it's still armed at the next launch, the optimizations are turned off automatically. |
| Level freeze reported on v0.2.0 | Fully Done (Not Tested) | Cause found in the user's Geode log: `TriggerRegistry::buildFromGame` called `save()` while holding the same non-recursive mutex, deadlocking the game thread on the first level entry. Fixed in v0.2.2. |
| Spatial partitioning of game objects | **Incomplete** | GD already sections objects. Axiom culls at the draw level instead, which doesn't touch game state. |
| PGO | **Blocked** | Needs profile runs on the device. |
| Visual regression testing | **Blocked** | Needs a device or emulator that runs GD. |
| Benchmarks | **Blocked** | Needs the device. No numbers have been made up. |

## Known limitations

- Culling only helps when batches contain many hidden or off-screen quads. Levels whose cost is triggers or collisions won't speed up from it; the profiler will show that.
- `glGetUniformfv` is read once per culled batch. It's a client-side read on Mali drivers, but its real cost is unmeasured.
- The overlay adds a few draw calls while it's visible.

| Batch cache and Mali buffer uploads (v0.3.0-beta.9) | Fully Done (Not Tested) | Unchanged dirty batches skip the upload (CPU copy compared byte for byte; disabled per batch after 8 misses for 120 frames; 24 MB cap; cleared on buffer rebuild). Full-batch uploads go into orphaned storage. All stock pass-through sprite batches are drawn by Axiom with GD's state order. |
| Indirect drawing, GPU colour processing | Not added | Indirect draws don't remove GD's per-batch CPU work. GPU colour needs the GPU object renderer (later step). |
