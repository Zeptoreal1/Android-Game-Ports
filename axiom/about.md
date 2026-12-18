# Axiom

Frame-time diagnostics and refresh-rate aware frame pacing for Geometry Dash 2.2091 on Android.

Axiom never removes or simplifies anything. Every hook calls the original game code once, unchanged, and only measures around it. The one behaviour change, frame pacing, changes how often frames are drawn: it lets a 90 Hz or 120 Hz screen show more frames instead of the default 60 FPS cap. Gameplay physics keeps its own fixed step.

Settings: enable/disable, compatibility mode (measurement only), frame pacing and target (Auto/60/90/120), worker threads, performance overlay and diagnostic logs.
