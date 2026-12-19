# Axiom

Performance mod for Geometry Dash 2.2091 on Android.

- Frame pacing for 90 Hz and 120 Hz screens. Gameplay physics keeps its own fixed step.
- Sprite batches skip quads that can't produce a pixel (hidden or fully off screen). Every visible object is drawn exactly as before.
- String formatting without a 100 KB allocation per call.
- Overlay and logs with FPS, lows, CPU split, trigger, collision and GPU time.

Gameplay, trigger, physics and visibility logic is never replaced. Each optimization has its own setting, and Compatibility mode turns them all off.
