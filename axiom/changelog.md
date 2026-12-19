# Changelog

## v0.3.0-beta.16 (not tested on a device)
- GPU overdraw cut: culling now also leaves out quads whose four vertex colours are all exactly zero (fully transparent: for example glow sprites at opacity 0, or objects faded out by alpha triggers, which GD still draws). It is only done when the batch's blend state proves such a quad can't change a pixel: blending on, ADD equation, source factor ONE or SRC_ALPHA, destination factor ONE or ONE_MINUS_SRC_ALPHA, and no depth or stencil test. Covered by the culling unit tests (scalar and NEON paths agree, and no visible quad is dropped).

## v0.3.0-beta.15 (not tested on a device)
- Far-away solids (beta.14): when a far group's waiting moves pass the limit, Axiom now stops deferring at the end of that pass instead of in the middle, so an object in several groups can't end up deferred in one and moved in another. Level restarts and checkpoint loads now redo the near/far decisions straight away.
- GPU time split: the log's frames line now shows the level layer's GPU time (objects, background, ground, player) apart from everything else in the frame (shader effects, UI, other mods' overlays). Even frames time the whole frame and odd frames only the level layer, because GPU timers can't nest. This shows whether object overdraw or something else uses the GPU budget.
- Not done, on purpose: a GPU movement path (moving sprites by a shader offset instead of rewriting their quads). On harvester only a few hundred on-screen sprites move per frame, so skipping their quad rewrite would save well under 0.1 ms, and it would make positions differ from GD by up to one float step.

## v0.3.0-beta.14 (not tested on a device)
- Move fast path, part 2: solid blocks, spikes and slopes now skip undrawn physics steps too, but only while they are more than 1200 units (plus their own size) away in x from both players. Each object's near/far state is decided once per frame, so an object in several groups is handled the same way in all of them. The frame stops deferring (everything is applied at once and the rest of the frame runs normally) if a player moves more than 150 units in x, or a far group's waiting moves add up to more than 150 units. Not used for: orbs, pads, portals, triggers and other special objects, collision blocks, objects with a group or area parent, objects in rotate/scale target groups, and levels that contain teleports.
- Exactness fixes for every deferred object, decoration included: the replay now writes GD's "last position" and step stamp the way moveObjects, processFollowActions and processRotationActions do (moving platforms and follow speed use these), and rotate replays now update the oriented hitbox and the rotation-dirty flags the way GD does.
- Known difference: deferred objects re-enter GD's collision sections at the drawn step instead of on every step, so two blocks in the same section may be listed in a different order. This only matters if a player touches both in the same step, after they moved while far away.
- The move summary in the log has a new "far-away solids" line: how many objects qualify, how many of their moves were deferred, and how many frames stopped early.

## v0.3.0-beta.13 (not tested on a device)
- Object visibility pass (first part of the object-rendering rewrite). Every frame GD walks every on-screen object and re-applies colours, opacity, the screen-edge fade and the enter effect, even when nothing changed (6.2 ms per frame on harvester). Axiom now leaves out the objects for which that walk would write nothing: on screen already, not moved, same group opacity, colour channels unchanged, fully inside the fade window, enter effect idle, and none of the special kinds (animated, audio-scaled, rotating, glow-coloured, custom enter effects, interactive). GD's per-channel colour cache is still filled from the same first object, the list is put back before GD's enter-effect and particle updates, and the last processed position GD leaves behind is set as GD would.
- Self-check: one frame in 32 nothing is skipped and every object that would have been skipped is compared before and after GD's pass. If GD changed one, Axiom never skips that object again and the log names it. The level log has an "object visibility" line with how many objects were skipped per frame.

## v0.3.0-beta.12 (not tested on a device)
- Fast paths: objects that happened to be on screen when their group first moved were wrongly kept out of the move/rotate/scale/follow fast path for the rest of the level (the check read GameObject::m_isActivated, i.e. "on screen now"). That check is gone, so more objects skip undrawn steps. It is also why the harvester log showed the scale self-check "catching" object 1887: that object was never deferred in the first place.
- The frames line in the log now also shows the average number of objects on screen.

## v0.3.0-beta.11 (not tested on a device)
- The per-level frames line in the log now also shows the time GD spends on object visibility and colours (PlayLayer::updateVisibility), the CPU half of object rendering. Together with GPU time and level draw time, this shows whether rewriting object rendering would help on a given level.

## v0.3.0-beta.10 (not tested on a device)
- Light triggers: every trigger with a target or centre group used to keep that group's decoration off the move/rotate/scale/follow fast path unless it was on a 27-trigger list. 33 more are now cleared after checking GD 2.2091's code: they only ever read the main object of a group, which Axiom never defers. These are the camera triggers (zoom, static, offset, rotate, guide, edge, mode, gameplay offset), all 18 shader triggers, gradient, checkpoint, end, options, gravity and BG/MG speed. Light triggers with no groups never blocked anything. These still block, because they read or move every object in their groups: song and SFX (proximity), spawn particle, UI, keyframes, teleport, area and enter effects, advanced follow and follow player Y.
- The move summary in the log now lists which trigger IDs keep groups on GD's normal path on that level, with counts.
- Culling: a batch that culling fails to shorten 16 times in a row isn't scanned for the next 60 frames, so its scan time goes away. Worker chunks are now 1024 quads instead of 2048, so batches from 2048 quads up can be split across cores. The existing per-batch measurement still picks single- or multi-threaded, whichever is faster.

## v0.3.0-beta.9 (not tested on a device)
- Rendering audit. Axiom already had GPU-side culling (quads with no visible pixels left out of each batch's element list), a cull scan split across worker threads for big batches, and orphaned stream buffers for culled index lists. Changed now:
  - Batch cache: Axiom keeps a CPU copy of what each sprite batch's vertex buffer holds. When GD marks a batch dirty but no quad changed, the upload is skipped. Batches that change every frame stop being compared for 120 frames, so they cost nothing extra. Capped at 24 MB, cleared when GD rebuilds a buffer (init, resize, resume).
  - Efficient GPU buffers: full-batch uploads now go into fresh buffer storage (orphaning), so the Mali driver doesn't copy or wait for a buffer the GPU may still be reading. This now applies to every stock sprite batch, not only the ones culling shortened.
  - Batches where culling drops little are drawn from the atlas's own index buffer, as GD does, with no streamed indices.
- Logging: at the end of every level the Geode log now has a frame line (FPS, p99, CPU split into gameplay and level draw, GPU time, draw calls, quads) and a rendering line (culling state, cache hits, upload MB, scan time). Before this, those numbers were only in the session report file, so a laggy level with cheap triggers (for example Dash: 0.4 to 0.8 ms of triggers per frame) didn't show where the time went.
- Not added, on purpose: indirect drawing (GD issues one draw per batch from the CPU either way; an indirect call doesn't remove that work) and GPU colour processing (GD computes sprite colours on the CPU per sprite; moving that to the GPU means replacing GD's sprite renderer, which is the later GPU object renderer step).

## v0.3.0-beta.8 (not tested on a device)
- Scale triggers (2067, with a centre object) join the deferred path: eligible decoration in a scale target group skips undrawn steps. Axiom records GD's parent matrix (taken from GD's own helper node after prepareTransformParent), the centre, the claimed move and rotation, and on the drawn step runs GD's per-object block for each recorded step in order: same float/double steps, fused multiply-adds, 1e7 position clamp, rotation offsets, oriented box, custom scale and step stamps. Scale without a centre object (scale-only mode) stays on GD's normal path.
- Rotate, follow and scale target groups no longer block decoration from the move fast path, so more objects qualify on levels that mix them.
- Not changed, on purpose: advanced follow (3016) and follow player Y (1814). Both read each target object's own position (advanced follow also its physics state) every physics step and move it from there, so skipping steps would change where objects end up. Replaying them later costs the same work, so there is nothing to gain without changing results.

## v0.3.0-beta.7 (not tested on a device)
- Start-position loading (GD fast-forwards thousands of undrawn steps outside the normal frame) no longer goes through the area/move/rotate/follow fast paths, so nothing piles up and gets applied in one go when the level starts.

## v0.3.0-beta.6 (not tested on a device)
- Rotate triggers join the deferred path: eligible decoration rotated around a centre (or spun in place) skips undrawn steps; on the drawn step each recorded rotation is replayed in GD's order with GD's arithmetic (same cocos affine transform built from the centre and the claimed angle, the claimed move folded in, object rotation via GameObject::addRotation). Centres stay on GD's normal path.

## v0.3.0-beta.5 (not tested on a device)
- Area triggers in ease-state mode (EnterEffectObject 0x7b5, used by jingle jumps) are now on the fast path: deferred decoration keeps its place in GD's walk but is given an out-of-range section for undrawn steps, and its ease slot is moved forward on the drawn step as if processed on the step before. Approximation: if an object crosses its ease range during skipped steps, the in/out side can differ from vanilla.
- Fade and tint area triggers no longer stay normal in ease-state mode (they keep no per-object state).
- No optimization switches a whole level back to normal GD any more (user's choice). The move self-check still drops single objects that something else moves, so they don't end up in the wrong place.

## v0.3.0-beta.4 (not tested on a device)
- Move fast path: when the self-check catches an object moved by something Axiom doesn't track, only that object leaves the fast path (pending moves applied first); the level falls back to vanilla only after 20 such objects. The first 5 are named in the level log. (Linger fell back after one object in beta.3.)
- Instant (silent) moves fired by move triggers apply pending moves first, keeping GD's order.
- Known: area move in jingle jumps stays vanilla because its area triggers keep per-object ease state (EnterEffectObject 0x7b5); not handled yet.

## v0.3.0-beta.3 (not tested on a device)
- Follow triggers join the move fast path: followers that are eligible decoration skip undrawn steps; GD's own per-step follow deltas are replayed in order on the drawn step (same arithmetic as GD, bit-identical). Followees stay on GD's normal path.

## v0.3.0-beta.2 (not tested on a device)
- Move fast path: on jingle jumps the self-check caught a decoration object being moved by something other than a move trigger during an undrawn step, and switched to vanilla as designed. Objects touched by any area or enter effect are now taken off the deferred move path the moment GD first processes them (pending moves are applied first).
- The self-check now runs after every GD pass, so a fallback names the pass that moved the object.

## v0.3.0-beta.1 (not tested on a device)
- Area triggers (move, rotate, scale, fade, tint): decoration objects skip the physics steps that are never drawn; GD processes them as normal on the drawn step. Per-call vanilla fallback for triggers that keep per-object state (EnterEffectObject 0x7b5) and target-group mode. Level falls back to vanilla if frames end without a drawn step 3 times.
- Move triggers: decoration objects that nothing else reads are moved once per drawn frame instead of every physics step, replaying GD's own additions in the same order (bit-identical doubles). Self-check: sampled deferred objects must stay still during undrawn steps, otherwise everything pending is applied and the level goes back to vanilla, with the reason in the log.
- Level-end log says, per optimization, whether it was ON, OFF or switched to vanilla and why, how many object updates it skipped, and the per-frame CPU time of every trigger pass.
- Freeze recovery also turns the trigger optimizations off after a freeze or crash.

## v0.3.0-alpha.1 (diagnostic test build, not tested on a device)
- First step toward the GPU object renderer: a trigger parity harness (runs only with Diagnostic logging on, in real levels). Changes no game state.
  - Builds group combinations at level start.
  - Follows 64 sampled objects at a time through every one of GD's per-step position passes (dynamic, transform/scale, rotate, move, follow player Y, advanced follow, follow, area) and records which pass moved each one.
  - Move, rotate and follow triggers are predicted from GD's own action data and checked against GD's result (exact / within 0.001 / wrong). These are the families the renderer can take over first if they match.
  - Level-end log: per-family counts and mismatches (first 30 logged in detail).
- Level-end log also gives average CPU time per frame for every trigger pass, collisions, camera, particles, shader and colours.

## v0.2.3
- Settings reduced to Enable, Performance overlay and Diagnostic logging. Every optimization is always on and self-tuning (Auto modes); freeze recovery stays automatic.
- Frame rate target is automatic; if the display rate can't be read, the cap is lifted to 120 and VSync limits it.

## v0.2.2
- Fixed the freeze on entering the first level: building the trigger registry locked the same mutex twice (present since v0.1.0). Found from the Geode log: the game thread stopped right after the registry line.
- Refresh-rate detection and Surface.setFrameRate now also find GD's surface view through its static field when getInstance() is missing.

## v0.2.1
- Freeze and crash recovery: if a level freezes or crashes, the next launch turns every optimization off (a second freeze also turns off frame pacing) and shows a notice. A setting allows them again.
- Frame pacing no longer calls into Android on every level start and exit, only at startup, resume and setting changes.
- GPU timer queries only run while the overlay or diagnostic logging is on.

## v0.2.0 (not yet tested on a device)
- Rendering optimization: sprite batches skip quads that can't produce a pixel (hidden by collapse, or fully off screen with Spatial optimization). Exact clip-space test with the GPU's own matrix, NEON scan, original draw order.
- Streamed, orphaned index buffers for culled batches.
- Multithreaded preparation: large batch scans shared with worker threads.
- Adaptive controller for Auto modes.
- Memory optimization: `CCString` formatting without a 100 KB allocation per call.
- GPU frame time via timer queries where supported.
- Trigger and subsystem profiler (move, rotate, transform, area, follow, items, enter effects, command loop, collisions, camera, particles, shaders, colours).
- New bottleneck causes: trigger processing, collision checks, measured GPU.
- Overlay and spike log show the new numbers.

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
