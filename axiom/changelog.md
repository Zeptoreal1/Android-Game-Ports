# Changelog

## v0.1.0 (first build, not yet tested on a device)
- Frame-time instrumentation around `CCDirector::drawScene`, `GJBaseGameLayer::update`, `GJBaseGameLayer::visit` and `updateVisibility` (play and editor).
- Rolling FPS, average, 1% and 0.1% lows, median, p95 and p99, computed on a background worker.
- Per-level session reports with cold (first 10 s) and sustained statistics, CPU split and spike counts.
- Frame spike log with a likely cause (gameplay update, scene traversal, or outside the game frame).
- Refresh-rate detection (JNI) and frame pacing: renderer frame cap plus `Surface.setFrameRate` on Android 11+.
- GL vendor/renderer/version and extension detection, Mali detection.
- Thermal status and headroom (NDK thermal API, Android 11+/12+), resident memory, CPU core layout.
- Persistent bounded worker pool (1-3 threads, automatic or manual) with hysteresis.
- Runtime trigger registry built from the game's own object table plus triggers seen in loaded levels.
- Optional overlay, off by default.
