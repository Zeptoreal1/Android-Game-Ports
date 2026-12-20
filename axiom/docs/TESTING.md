# Testing and benchmark protocol

[Back to Axiom](../README.md)

Everything here has to be run on the phone. Results from the emulator or the cloud don't count as device results.

## 1. Load check

1. Install `axiom.performance.geode` (see README) and start GD through the Geode launcher.
2. Open Geode's mod list. Axiom should show **v0.2.0** with no error.
3. Turn on **Diagnostic logging** and **Performance overlay**. Open any level. The overlay should appear top-left within a second.
4. Leave the level. `geode/save/axiom.performance/sessions/` should have a new report, and `trigger-registry.json` should exist.

If GD crashes, send `geode/crashlogs/` and `geode/logs/`.

## 2. Baseline vs Axiom

Use the same level, attempt start, brightness, battery above 50%, charger unplugged, and the phone cooled for 5 minutes between sets.

| Pass | Settings |
| :--- | :--- |
| Baseline | Axiom enabled, **Compatibility mode on** (measures only, original 60 FPS cap), overlay off |
| Axiom | Compatibility mode off, Frame pacing on, target Auto, overlay off |

Run each three times on each test level, playing in practice mode from the start for 60 s. Then compare `whole session`, `sustained`, p99 and spikes in the reports. A fully unmodified game can't produce reports, so for a true unmodified check, record the same runs with Android's GPU or frame-rate overlay with Axiom disabled.

Suggested levels: a classic legacy level (Stereo Madness), a 2.1 trigger-heavy level, a 2.2 shader- and camera-heavy level, a platformer level, and the heaviest level you play (100k+ objects).

## 2b. Rendering optimization A/B (v0.2.0)

With the overlay on, play the same 60 s three times with **Rendering optimization Off**, then three times with **Auto**. Note FPS, 1% low, GPU ms (if shown) and "culled %". Then check visuals: no object may be missing, flicker or pop at the screen edges, including while the camera zooms, rotates or shakes and in the editor. If anything looks different, set Rendering optimization Off and send a screenshot or recording.

Do the same for **Memory optimization** Off vs On if a level uses many text objects or counters.

## 3. Sustained run

Play one heavy level (practice mode, auto-retry) for 20 minutes with frame pacing on. Look at the sustained line, the thermal transitions in `diagnostics.log`, and whether the lows drop over time.

## 4. Gameplay equivalence

Frame pacing changes the frame rate, not the physics step, but check anyway:
- Beat the same short level at 60 (target 60) and at 90. Note any timing difference in orbs, pads or the wave.
- In the editor, place, move, undo and redo objects, playtest, then save and reopen.

## What to send back

The `sessions/` folder, `diagnostics.log`, `trigger-registry.json`, and one line per level: what felt different, if anything.
