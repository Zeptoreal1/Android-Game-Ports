#!/usr/bin/env python3
"""Fixes mobile-only compile errors in the pinned Codename forks.

The forks' own CI builds desktop, so their `#if mobile` / `#if android`
branches can carry bugs that only show up here. Each fix must match exactly
once in a fresh checkout. Re-running on an already patched tree is a no-op.

Usage: patch-libs.py <CNE_TOOLS>
"""
import sys
from pathlib import Path

src = Path(sys.argv[1]) / "src"

FIXES = [
    # openfl: self-referencing declaration in the mobile BGRA branch.
    ("openfl", "src/openfl/display3D/Context3D.hx",
     '\t\t\tvar bgraExtension:Dynamic = bgraExtension = gl.getExtension("EXT_bgra");\n',
     '\t\t\tvar bgraExtension:Dynamic = gl.getExtension("EXT_bgra");\n'),
    # lime: glClearDepth is desktop GL only; GLES has glClearDepthf (the
    # neighbouring lime_gl_clear_depthf already does this).
    ("lime", "project/src/bindings/opengl/OpenGLBindings.cpp",
     "\tvoid lime_gl_clear_depth(float depth)\n\t{\n\t\tglClearDepth(depth);\n\t}\n",
     "\tvoid lime_gl_clear_depth(float depth)\n\t{\n#ifdef LIME_OPENGL_GL\n\t\tglClearDepth(depth);\n#else\n\t\tglClearDepthf(depth);\n#endif\n\t}\n"),
    ("lime", "project/src/bindings/opengl/OpenGLBindings.cpp",
     "\tHL_PRIM void HL_NAME(hl_gl_clear_depth)(float depth)\n\t{\n\t\tglClearDepth(depth);\n\t}\n",
     "\tHL_PRIM void HL_NAME(hl_gl_clear_depth)(float depth)\n\t{\n#ifdef LIME_OPENGL_GL\n\t\tglClearDepth(depth);\n#else\n\t\tglClearDepthf(depth);\n#endif\n\t}\n"),
    # lime: the bundled ImGui OpenGL3 backend calls GLES 3 functions (samplers,
    # vertex arrays) that Android exports from libGLESv3, not libGLESv2. The
    # app already requires GLES 3 in its manifest; libGLESv3 is a superset.
    ("lime", "project/Build.xml",
     '\t\t\t\t<lib name="-lEGL" />\n\t\t\t\t<lib name="-lGLESv2" />\n\t\t\t\t<lib name="-lOpenSLES" />\n',
     '\t\t\t\t<lib name="-lEGL" />\n\t\t\t\t<lib name="-lGLESv3" />\n\t\t\t\t<lib name="-lOpenSLES" />\n'),
    # lime: the native ImGui debug overlay starts with ImGui_ImplOpenGL3_Init("#version 150"),
    # desktop GLSL that GLES drivers reject, so on Android its first frame aborts with
    # "ImGui_ImplOpenGL3_CreateDeviceObjects() failed!" (seen on a Samsung SM-A075F).
    # The engine uses ImGui on desktop only (lime-imgui is defined only there).
    ("lime", "project/Build.xml",
     '\t<set name="LIME_IMGUI" value="1" if="LIME_SDL" />\n',
     '\t<set name="LIME_IMGUI" value="1" if="LIME_SDL" unless="android" />\n'),
]

for lib, rel, old, new in FIXES:
    path = src / lib / rel
    text = path.read_text()
    if text.count(new) == 1 and text.count(old) == 0:
        print(f"{lib}/{rel}: already patched")
        continue
    count = text.count(old)
    if count != 1:
        sys.exit(f"{lib}/{rel}: expected exactly one match, found {count}:\n{old}")
    path.write_text(text.replace(old, new))
    print(f"{lib}/{rel}: patched")
