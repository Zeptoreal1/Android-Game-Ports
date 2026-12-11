#!/usr/bin/env python3
"""Applies the Android port changes to a clean Codename Engine checkout.

Every edit must match exactly once, so a pin change that moves upstream code
fails loudly instead of silently producing a different build.

Usage: apply-android.py <engine checkout> <package id> <build id> [keystore props]
"""
import shutil
import sys
from pathlib import Path
from xml.sax.saxutils import quoteattr

engine = Path(sys.argv[1])
package = sys.argv[2]
build_id = sys.argv[3]
keystore = sys.argv[4] if len(sys.argv) > 4 else None
here = Path(__file__).resolve().parent


def edit(rel, old, new):
    path = engine / rel
    text = path.read_text()
    count = text.count(old)
    if count != 1:
        sys.exit(f"{rel}: expected exactly one match, found {count}:\n{old}")
    path.write_text(text.replace(old, new))


# 1. Port sources: touch controls, logcat logging, storage and asset extraction.
dest = engine / "source/mobile"
dest.mkdir(parents=True, exist_ok=True)
for hx in sorted((here / "mobile").glob("*.hx")):
    shutil.copy(hx, dest / hx.name)

# 2. Main: upstream's Android branch imports extension-androidtools (not in
#    building/libs.xml) and uses an undefined VERSION. Replace it with the
#    port's storage setup.
edit("source/funkin/backend/system/Main.hx",
     "#if android\nimport extension.androidtools.content.Context;\nimport extension.androidtools.os.Build;\n#end\n",
     "")
edit("source/funkin/backend/system/Main.hx",
     "\t\tSys.setCwd(haxe.io.Path.addTrailingSlash(VERSION.SDK_INT > 30 ? Context.getObbDir() : Context.getExternalFilesDir()));",
     "\t\tSys.setCwd(mobile.AndroidAssets.prepareStorage());")

# 3. Main: create the game only after the first-launch extraction, then add
#    the touch overlay above it.
edit("source/funkin/backend/system/Main.hx",
     "\t\taddChild(game = new FunkinGame(gameWidth, gameHeight, MainState, Options.framerate, Options.framerate, skipSplash, startFullscreen));",
     "\t\t#if android\n"
     "\t\tif (mobile.AndroidAssets.needsExtraction()) {\n"
     "\t\t\tmobile.AndroidAssets.extract(this, __createGame);\n"
     "\t\t\treturn;\n"
     "\t\t}\n"
     "\t\t#end\n"
     "\t\t__createGame();\n"
     "\t}\n\n"
     "\tfunction __createGame() {\n"
     "\t\taddChild(game = new FunkinGame(gameWidth, gameHeight, MainState, Options.framerate, Options.framerate, skipSplash, startFullscreen));")
edit("source/funkin/backend/system/Main.hx",
     "\t\t#if (!mobile && !web)\n\t\taddChild(framerateSprite = new Framerate());",
     "\t\t#if mobile\n\t\taddChild(new mobile.TouchControls());\n\t\t#end\n\n"
     "\t\t#if (!mobile && !web)\n\t\taddChild(framerateSprite = new Framerate());")

# 4. Assets: never switch to "source assets" found relative to app storage.
edit("source/funkin/backend/assets/AssetsLibraryList.hx",
     "\t\t#elseif USE_ADAPTED_ASSETS\n",
     "\t\t#elseif (USE_ADAPTED_ASSETS && !mobile)\n")

# 5. Gameplay: merge touch lanes into the player's strum input, before scripts
#    receive onInputUpdate.
edit("source/funkin/game/StrumLine.hx",
     "\t\t\t__justReleased[i] = members[i].__getJustReleased(this);\n\t\t}\n",
     "\t\t\t__justReleased[i] = members[i].__getJustReleased(this);\n\t\t}\n"
     "\t\t#if mobile\n"
     "\t\tmobile.TouchControls.mergeLanes(this, __pressed, __justPressed, __justReleased);\n"
     "\t\t#end\n")

# 6. Logs: Android discards stdout; send engine logs to logcat.
edit("source/funkin/backend/system/Logs.hx",
     "\t\t#elseif mobile\n\t\twhile(__showing) {\n\t\t\tSys.sleep(0.05);\n\t\t}\n\t\t__showing = true;\n"
     "\t\t@:privateAccess\n\t\tSys.print([for(t in text) t.text].join(\"\"));\n",
     "\t\t#elseif android\n\t\tmobile.AndroidLog.i([for(t in text) t.text].join(\"\"));\n"
     "\t\t#elseif mobile\n\t\twhile(__showing) {\n\t\t\tSys.sleep(0.05);\n\t\t}\n\t\t__showing = true;\n"
     "\t\t@:privateAccess\n\t\tSys.print([for(t in text) t.text].join(\"\"));\n")

# 7. Console: upstream's non-ImGui path does not compile; ImGui only exists on
#    desktop (lime-imgui). Guard the two unguarded ImGui-typed static blocks.
edit("source/funkin/backend/system/console/ConsoleUI.hx",
     "\tstatic final CONSOLE_BG_COLOR = new ImGuiFloat3Ptr(0.22, 0.0, 0.32);\n",
     "\t#if IMGUI_ENABLED\n\tstatic final CONSOLE_BG_COLOR = new ImGuiFloat3Ptr(0.22, 0.0, 0.32);\n")
edit("source/funkin/backend/system/console/ConsoleUI.hx",
     "\tstatic final SEARCH_ARGS_COLOR = new ImGuiFloat3Ptr(0.35, 0.5, 0.31);\n",
     "\tstatic final SEARCH_ARGS_COLOR = new ImGuiFloat3Ptr(0.35, 0.5, 0.31);\n\t#end\n")
edit("source/funkin/backend/system/console/ConsoleUI.hx",
     "\tpublic static final consoleColors:Map<ConsoleColor, ImGuiFloat3Ptr> = [\n",
     "\t#if IMGUI_ENABLED\n\tpublic static final consoleColors:Map<ConsoleColor, ImGuiFloat3Ptr> = [\n")
edit("source/funkin/backend/system/console/ConsoleUI.hx",
     "\t\treturn (consoleColors.get(color) ?? consoleColors.get(WHITE)).toImColor();\n\t}\n",
     "\t\treturn (consoleColors.get(color) ?? consoleColors.get(WHITE)).toImColor();\n\t}\n\t#end\n")

# 8. Project: test package id, arm64 only, build stamp and optional signing.
android_xml = [
    "\t<!-- Android port (android-game-ports/codename-engine) -->",
    f"\t<app package={quoteattr(package)} packageName={quoteattr(package)} if=\"android\"/>",
    "\t<architecture exclude=\"armv7\" if=\"android\"/>",
    f"\t<haxedef name=\"CNE_ANDROID_BUILD\" value={quoteattr(build_id)} if=\"android\"/>",
]
# Lime's tools run with -nocffi (no host native library), so they can copy an
# icon but not resize one. Provide every Android launcher size, made from
# upstream's own icon.png.
from PIL import Image  # noqa: E402  (installed by build-android.sh)
icon_dir = engine / "android-icons"
icon_dir.mkdir(exist_ok=True)
with Image.open(engine / "assets/images/icon.png") as icon:
    icon = icon.convert("RGBA")
    for size in (36, 48, 72, 96, 144, 192):
        icon.resize((size, size), Image.LANCZOS).save(icon_dir / f"icon-{size}.png")
        android_xml.append(f'\t<icon path="android-icons/icon-{size}.png" size="{size}" priority="1" if="android"/>')
if keystore:
    props = dict(line.split("=", 1) for line in Path(keystore).read_text().splitlines() if "=" in line)
    android_xml.append(
        f"\t<certificate path={quoteattr(props['path'])} password={quoteattr(props['password'])} "
        f"alias={quoteattr(props['alias'])} alias-password={quoteattr(props['password'])} if=\"android\"/>")
edit("project.xml",
     "\t<!--Switch Export with Unique ApplicationID and Icon-->",
     "\n".join(android_xml) + "\n\n\t<!--Switch Export with Unique ApplicationID and Icon-->")

print(f"Applied the Android port to {engine} (package {package}, build {build_id}).")
