# Axiom (`axiom.performance`)

A Geode mod for **Geometry Dash 2.2091 on Android (arm64-v8a)**, built with **Geode SDK v6.1.0**. Axiom shows where each frame's time goes on your phone, unlocks frame pacing above 60 Hz, and cuts rendering and allocation work that produces nothing on screen. It never replaces gameplay, trigger, physics or visibility logic.

> [!IMPORTANT]
> v0.2.0 is built and packaged for Android ARM64 but **has not run inside the game on a device yet**. The culling math is tested (scalar and NEON). Treat every performance claim as unverified until you have compared session reports on the Galaxy A07 (see [Status](docs/STATUS.md)).

> [!NOTE]
> Geode's own guidelines don't allow AI-written mods on the Geode index. Axiom is for private sideloading only.

## What it does

| Area | What actually happens |
| :--- | :--- |
| Frame timing | Times `drawScene`, gameplay update, visibility update and the level's draw traversal every frame. These are wall-clock measurements on the game thread. |
| Statistics | A background worker computes FPS, average, 1% and 0.1% lows, median, p95 and p99 over the last 1,000 frames. The game thread only copies about 45 small records twice a second. |
| Session reports | With diagnostic logging on, leaving a level or the editor writes `sessions/<time>-<level>.txt`. Each report keeps cold frames (the first 10 s) apart from sustained frames and includes the device and the level's trigger census. |
| Spike log | `diagnostics.log` records every frame over 1.5x the budget, with the CPU split, draw calls, active objects, thermal state and the likely cause. The cause is labelled as an estimate. |
| Frame pacing | Reads the display's current and highest refresh rate, asks Android 11+ to run the game's surface at the target rate, and sets the renderer cap 4% above it so VSync paces frames. Turning it off restores the original interval. |
| Device info | Reads the GL vendor, renderer and version, the relevant extensions, Mali detection, CPU core layout (for example `6x Cortex-A55 2000 MHz + 2x Cortex-A76 2200 MHz`), thermal status and headroom (NDK thermal API, loaded at runtime) and resident memory. |
| Workers | 1 to 3 persistent threads at nice +10. They are never pinned to a core, never busy-wait and never touch cocos2d or OpenGL. Automatic mode adds a worker only after two 10 s windows with queue wait over 4 ms. |
| Trigger registry | Built at runtime from the game's own object table (`ObjectToolbox::m_allKeys`, trigger sprites `edit_e*`) plus every object a loaded level flags as `m_isTrigger`. It's saved as `trigger-registry.json`. |
| Batch culling | Every sprite batch skips quads that can't produce a pixel: objects GD hides by collapsing their vertices, and quads fully off screen (exact test with the GPU's own matrix plus a margin). Visible quads keep their order, shader and blending. NEON scan; very large batches share the scan with workers. Indices are streamed through orphaned buffers. Off, Auto or On. |
| Fast formatting | `CCString` formatting uses a stack buffer instead of a 100 KB allocation per call. |
| Profiler | Times trigger processing (move, rotate, transform, area, follow, items, enter effects, command loop), collisions, camera, particles, shaders and colours. |
| GPU time | Timer queries when the driver supports them, otherwise "not measured". |
| Overlay | Optional and off by default. Updates four times a second from numbers that are already computed. |

Files are written to the mod's save folder: `geode/save/axiom.performance/` inside the Geode launcher's data.

## Settings

| Setting | Default |
| :--- | :--- |
| Enable Axiom | On. When off, every hook passes straight through. |
| Compatibility mode | Off. When on, Axiom only measures: no frame cap, display mode, rendering or formatting changes. |
| Rendering optimization | Auto. Off, Auto (on while it removes a useful share of quads) or On. |
| Spatial optimization | On. Also drop fully off-screen quads. |
| Multithreaded preparation | Auto. Off, Auto or On. |
| Memory optimization | On. Fast string formatting. |
| Trigger and subsystem profiler | On. |
| Frame pacing | On. |
| Frame rate target | Auto (the highest rate the display reports, capped at 120). Also 60, 90 or 120. |
| Automatic worker count / Manual worker count | Auto / 1 |
| Performance overlay | Off |
| Diagnostic logging | Off. Turn it on to get session reports and the spike log. |

Use the reset button in Geode's settings popup to reset all settings.

## Building

### Without the NDK or Actions

See [toolchain/BUILD.md](toolchain/BUILD.md). That is how the released files were built.

### GitHub Actions

`.github/workflows/axiom-build.yml` builds on every push that touches `axiom/`, or by hand under **Actions**, then **Axiom Geode mod (Android64)**, then **Run workflow**. It uses `geode-sdk/build-geode-mod` with target `Android64`, Release and LTO, then checks that the package contains an `ARM aarch64` `.android64.so`. Download **axiom.performance.geode** from the run's **Artifacts**.

### Locally

Requirements: the Android NDK (r27 or newer), CMake 3.21+, Ninja, [Geode CLI](https://github.com/geode-sdk/cli) 4.x and Geode SDK v6.1.0.

```sh
geode sdk install --reinstall   # or: git clone -b v6.1.0 https://github.com/geode-sdk/geode && export GEODE_SDK=$PWD/geode
geode sdk install-binaries -p android64
cd axiom
geode build -p android64 --config Release
# output: axiom/build-android64/axiom.performance.geode
```

### Installing

Copy `axiom.performance.geode` into the `geode/mods/` folder of the Geode launcher's data on the phone, then restart the game. Check that Axiom shows in Geode's mod list without a load error.

## Measuring on the Galaxy A07

See [docs/TESTING.md](docs/TESTING.md). In short, run each test level three times with Axiom in compatibility mode (your baseline) and three times with frame pacing on, plus one 20-minute sustained run, then compare the session reports.

## More

- [Status of every requested feature](docs/STATUS.md)
- [Testing and benchmark protocol](docs/TESTING.md)
- [Changelog](changelog.md)
