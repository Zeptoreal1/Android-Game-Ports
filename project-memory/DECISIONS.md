# Decisions and debugging notes

These are practical handoff notes. Each entry says what was observed, why the change was made, and what is still open.

| Decision | Why it matters | Evidence / next check |
| :--- | :--- | :--- |
| Keep the original V4 UI, art, songs and unlocks | The request is an Android port, not a redesign or Legacy build. Touch lanes stay invisible. | [Pinned upstream](https://github.com/Clowfoe/IMPOSTOR-UPDATE/tree/56e5fed954e8b3688529338422484c7a6896fd0c). Keep original progress gates when testing Voting Time. |
| Keep the app ID and generated Android launcher package aligned | A signed APK installed but exited before the title because its manifest named a launcher class that was not in the DEX. Older installs may also use a different signing key. | [Packaging failure and correction](https://github.com/Zeptoreal1/Android-Game-Ports/actions/runs/47697430661). Preflight now checks the actual launcher class. Don’t suggest clearing saves as the first fix. |
| Keep Red’s original sprite and animation | Android distinguishes the uppercase letter in the original PNG filename. The original art also contains large sheets, so the Android packing step splits them without changing frame pixels. | [Restored main menu test](https://github.com/Zeptoreal1/Android-Game-Ports/actions/runs/47703819538). Check centering on widescreen and a physical phone separately. |
| Verify the screen, not only the process or log | An older run logged that Freeplay initialized and reported success, but the screenshot was Android Home after a shader failure. | [Failed visual check](https://github.com/Zeptoreal1/Android-Game-Ports/actions/runs/47703819538). Require the actual foreground activity and inspect the screenshot. |
| Read packaged week and chart files on Android and preserve the Freeplay shader | Story reached the difficulty UI but then crashed; the original reader assumed desktop files. Freeplay specifically logged an invalid int-to-float assignment in the portrait shader. | [Replacement run](https://github.com/Zeptoreal1/Android-Game-Ports/actions/runs/47707020668). Re-check actual menu opening and song starts before calling either fix verified. |
| Keep crash repairs separate from later navigation | Preserves the known baseline while adding one behavior at a time. | Next: original X asset, system Back, Credits swipe, then the requested flashing-warning touch changes. |

Add a row or update an existing one only when a fact changes or a user approves a project decision. Do not store personal data, raw chat transcripts, or signing material.
