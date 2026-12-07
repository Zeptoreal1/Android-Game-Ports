#!/usr/bin/env bash
set -euo pipefail
base="$PWD"; d="$RUNNER_TEMP/v4-tools"; ref=56e5fed954e8b3688529338422484c7a6896fd0c
mkdir -p "$d"/{haxe,neko,libs} "$base"/{evidence,output}
export PATH="$ANDROID_HOME/cmdline-tools/latest/bin:$PATH"
sdkmanager 'ndk;27.2.12479018' 'build-tools;36.0.0' 'platforms;android-35'
curl -fsSL --retry 2 https://github.com/HaxeFoundation/haxe/releases/download/4.3.7/haxe-4.3.7-linux64.tar.gz | tar -xz --strip-components=1 -C "$d/haxe"
curl -fsSL --retry 2 https://github.com/HaxeFoundation/neko/releases/download/v2-4-0/neko-2.4.0-linux64.tar.gz | tar -xz --strip-components=1 -C "$d/neko"
export PATH="$d/haxe:$d/neko:$PATH" LD_LIBRARY_PATH="$d/neko" NEKOPATH="$d/neko"
export ANDROID_SDK="$ANDROID_HOME" ANDROID_NDK_ROOT="$ANDROID_HOME/ndk/27.2.12479018" ANDROID_SETUP=true HXCPP_COMPILE_THREADS=4 HXCPP_EXIT_ON_ERROR=1
export JAVA_HOME="$(printenv JAVA_HOME_17_X64 || printenv JAVA_HOME)"; export PATH="$JAVA_HOME/bin:$PATH"
haxelib setup "$d/libs"
for p in flixel/6.1.2 flixel-addons/4.0.1 flixel-ui/2.6.4 hscript/2.7.0 lime/8.1.3 openfl/9.5.0 hxvlc/2.3.4; do
 curl -fsSL --retry 2 "https://lib.haxe.org/p/$p/download/" -o "$d/pkg.zip"
 haxelib install "$d/pkg.zip" --skip-dependencies --quiet
 rm "$d/pkg.zip"
done
for spec in 'HaxeFoundation/hxcpp 4cff17a5a5e2076750f00a1bf74379a9f1ee57e9 hxcpp' 'superpowers04/linc_luajit daf0664aee99aa8b8d6bdd1eda993a1c3a399067 luajit'; do
 read -r repo pin lib <<< "$spec"
 mkdir -p "$d/$lib"
 curl -fsSL --retry 2 "https://codeload.github.com/$repo/tar.gz/$pin" | tar -xz --strip-components=1 -C "$d/$lib"
done
# Build the portable Lua 5.1 VM for Android; the original script bytes are unchanged.
# Both ARM assembly LuaJIT variants crashed inside the parser under Android translation.
lua_src="$d/lua-5.1.5"
curl -fsSL --retry 2 https://www.lua.org/ftp/lua-5.1.5.tar.gz -o "$d/lua-5.1.5.tar.gz"
printf '%s  %s\n' 2640fc56a795f29d28ef15e13c34a47e223960b0240e8cb0a82d9b0738695333 "$d/lua-5.1.5.tar.gz" | sha256sum -c
tar -xzf "$d/lua-5.1.5.tar.gz" -C "$d"
cp -a "$lua_src" "$d/lua-host"
make -C "$d/lua-host/src" -j4 generic
ndk_bin="$ANDROID_NDK_ROOT/toolchains/llvm/prebuilt/linux-x86_64/bin"
ndk_cc="$ndk_bin/aarch64-linux-android21-clang"
make -C "$lua_src/src" -j4 CC="$ndk_cc" AR="$ndk_bin/llvm-ar rcu" RANLIB="$ndk_bin/llvm-ranlib" MYCFLAGS="-fPIC -DLUA_USE_POSIX" liblua.a
cp "$lua_src/src/liblua.a" "$d/luajit/lib/lua/lib/Android/libluajit-64.a"
cp "$lua_src/src/"{lua.h,luaconf.h,lauxlib.h,lualib.h} "$d/luajit/lib/lua/src/"
cat >"$d/luajit/lib/lua/src/luajit.h" <<'EOF'
#ifndef V4_LUA_VERSION_COMPAT
#define V4_LUA_VERSION_COMPAT
#define LUAJIT_VERSION "Lua 5.1.5 (portable Android VM)"
#endif
EOF
# The binding uses luaL_traceback only in its error handler. Implement it with the standard debug API.
python3 - "$d/luajit/linc/linc_lua.cpp" <<'PY'
from pathlib import Path
import sys
p=Path(sys.argv[1])
s=p.read_text()
old='''            if (msg)
                luaL_traceback(L, L, msg, 1);'''
new='''            if (msg) {
#if defined(__ANDROID__)
                lua_getglobal(L, "debug");
                if (!lua_istable(L, -1)) { lua_pop(L, 1); return 1; }
                lua_getfield(L, -1, "traceback");
                if (!lua_isfunction(L, -1)) { lua_pop(L, 2); return 1; }
                lua_pushvalue(L, 1);
                lua_pushinteger(L, 2);
                if (lua_pcall(L, 2, 1, 0) != 0) lua_pop(L, 2);
#else
                luaL_traceback(L, L, msg, 1);
#endif
            }'''
assert s.count(old)==1
p.write_text(s.replace(old,new))
PY
"$ndk_bin/llvm-readelf" -h "$lua_src/src/liblua.a" >"$base/evidence/lua-architecture.txt"
grep -q 'AArch64' "$base/evidence/lua-architecture.txt"
echo "Android portable Lua 5.1.5 built"
(cd "$d/hxcpp/tools/hxcpp"; haxe compile.hxml)
haxelib dev hxcpp "$d/hxcpp"; haxelib dev linc_luajit "$d/luajit"
git init -q engine
git -C engine remote add origin https://github.com/Clowfoe/IMPOSTOR-UPDATE.git
git -C engine sparse-checkout init --cone
git -C engine sparse-checkout set source art assets
git -C engine fetch --filter=blob:none --depth 1 origin "$ref"
git -C engine checkout --detach "$ref"
cd engine
git apply "$base/impostor-v4-clean.patch"
python3 - <<'PY'
from pathlib import Path
p=Path('source/TitleState.hx'); s=p.read_text()
a="""\t\tif (!initialized)
\t\t{
\t\t\tif(FlxG.sound.music == null) {
\t\t\t\tFlxG.sound.playMusic(Paths.music('freakyMenu'), 0);

\t\t\t\tif (FlxG.sound.music != null) FlxG.sound.music.fadeIn(4, 0, 0.7);
\t\t\t}
\t\t}"""
assert s.count(a)==1,'title audio block'
s=s.replace(a,'\t\t#if !android\n'+a+'\n\t\t#end',1)
a="\t\tvar frontStars = Paths.image('menuBooba/starFG', 'impostor');"
assert s.count(a)==1
s=s.replace(a,'\t\t#if android\n\t\ttrace("[v4-qa] loading original title art");\n\t\t#end\n'+a,1)
a='\t\ttrace("[v4-qa] title controls constructed");'
assert s.count(a)==1
s=s.replace(a,a+'''
		if (!initialized && FlxG.sound.music == null) {
			new FlxTimer().start(0.25, _ -> {
				if (FlxG.state != this || FlxG.sound.music != null) return;
				var music = openfl.utils.Assets.getMusic('assets/music/freakyMenu.ogg');
				trace('[v4-qa] title music asset loaded ' + (music != null));
				if (music != null) {
					FlxG.sound.playMusic(music, 0);
					if (FlxG.sound.music != null) FlxG.sound.music.fadeIn(4, 0, 0.7);
				}
			});
		}''',1)
p.write_text(s)
p=Path('source/Paths.hx');s=p.read_text()
a='''				var bitmap = #if sys (FileSystem.exists(path) ? BitmapData.fromFile(path) : OpenFlAssets.getBitmapData(path)) #else OpenFlAssets.getBitmapData(path) #end;
				final newGraphic = FlxGraphic.fromBitmapData(bitmap, true, key, false);'''
b='''				#if android
				var titleAsset = key.indexOf('menuBooba/') == 0;
				if (titleAsset) trace('[v4-qa] read original packed graphic ' + path);
				var exactPath:String = null;
                if (titleAsset) {
                    final id = path.indexOf(':') < 0 ? path : path.substr(path.indexOf(':') + 1);
                    exactPath = mobile.AndroidApkAssets.resolve(null, id);
                    trace('[v4-qa] png bytes ' + (exactPath == null ? 0 : sys.FileSystem.stat(exactPath).size));
                }
                var bitmap = exactPath != null ? BitmapData.fromFile(exactPath) : OpenFlAssets.getBitmapData(path);
				if (bitmap == null) throw 'Original Android graphic not decoded: ' + path;
				if (titleAsset) trace('[v4-qa] bitmap ' + bitmap.width + 'x' + bitmap.height);
				final newGraphic = FlxGraphic.fromBitmapData(bitmap, !titleAsset, titleAsset ? path : key, false);
				#else
				var bitmap = #if sys (FileSystem.exists(path) ? BitmapData.fromFile(path) : OpenFlAssets.getBitmapData(path)) #else OpenFlAssets.getBitmapData(path) #end;
				final newGraphic = FlxGraphic.fromBitmapData(bitmap, true, key, false);
				#end'''
assert s.count(a)==1,'original graphic load block'
p.write_text(s.replace(a,b,1))
p=Path('source/MainMenuState.hx'); s=p.read_text()
s=s.replace('if (FlxG.sound.music.volume < 0.8)','if (FlxG.sound.music != null && FlxG.sound.music.volume < 0.8)',1)
p.write_text(s)
PY
mkdir -p source/mobile
cat > source/mobile/AndroidApkAssets.hx <<'HAXE'
package mobile;
#if android
import lime.system.JNI;
class AndroidApkAssets {
    static var getContext:Dynamic;
    static var stage:Dynamic;
    static var cache:Map<String,String> = new Map();
    public static function resolve(path:String, id:String):String {
        if (path != null && (path.indexOf("://") >= 0 || (StringTools.startsWith(path, "/") && sys.FileSystem.exists(path)))) return path;
        final key = (path == null ? "" : path) + "|" + id;
        if (cache.exists(key)) return cache.get(key);
        var result = path;
        try {
            if (getContext == null) getContext = JNI.createStaticMethod("org/libsdl/app/SDL", "getContext", "()Landroid/content/Context;", false, true);
            if (stage == null) stage = JNI.createStaticMethod("io/vsimpostor/mobile/OriginalApkAssets", "stage", "(Landroid/content/Context;Ljava/lang/String;Ljava/lang/String;)Ljava/lang/String;", false, true);
            if (getContext == null || stage == null) return path;
            final context = getContext();
            if (context == null) return path;
            final staged:String = stage(context, path, id);
            if (staged != null) result = staged;
        } catch (e:Dynamic) {
            if (id != null && id.indexOf("menuBooba/") >= 0) trace('[v4-qa] Android asset bridge: ' + e);
            return path;
        }
        if (id != null && id.indexOf("menuBooba/") >= 0) trace('[v4-qa] Android asset ' + id + ' staged=' + (result != path));
        cache.set(key, result);
        return result;
    }
}
#end
HAXE
cat > "$d/OriginalApkAssets.java" <<'JAVA'
package io.vsimpostor.mobile;
import android.content.Context;
import android.util.Log;
import java.io.File;
import java.io.FileOutputStream;
import java.io.InputStream;
import java.io.IOException;
import java.util.LinkedHashSet;

public final class OriginalApkAssets {
    private OriginalApkAssets() {}
    private static void add(LinkedHashSet<String> paths, String name) {
        if (name == null) return;
        final int colon = name.indexOf(':');
        if (colon >= 0) name = name.substring(colon + 1);
        while (name.startsWith("./")) name = name.substring(2);
        if (name.isEmpty() || name.startsWith("/") || name.contains("..") || name.contains("\\") || name.contains("?")) return;
        paths.add(name);
        if (name.startsWith("assets/assets/")) paths.add(name.substring("assets/".length()));
    }
    private static String resolveO2Alias(String name) {
        final String data = "assets/data/o2/";
        final String songs = "assets/songs/o2/";
        if (name.startsWith(data)) {
            String leaf = name.substring(data.length());
            if (leaf.startsWith("o2-") || leaf.equals("o2.json")) leaf = "O2" + leaf.substring(2);
            return "assets/data/O2/" + leaf;
        }
        if (name.startsWith(songs)) return "assets/songs/O2/" + name.substring(songs.length());
        return null;
    }
    public static synchronized String stage(Context context, String manifestPath, String assetId) {
        if (context == null) return null;
        final LinkedHashSet<String> candidates = new LinkedHashSet<>();
        add(candidates, manifestPath);
        add(candidates, assetId);
        // Keep original archive paths byte-for-byte; try only this song's known aliases.
        for (String name : new LinkedHashSet<>(candidates)) {
            final String alias = resolveO2Alias(name);
            if (alias != null) candidates.add(alias);
        }
        final File root = new File(context.getCacheDir(), "v4-original-" + new File(context.getApplicationInfo().sourceDir).lastModified());
        for (String path : candidates) {
            if (path.startsWith("assets/data/O2/") || path.startsWith("assets/songs/O2/"))
                Log.d("OriginalApkAssets", "Resolving original O2 asset " + path);
            final File out = new File(root, path);
            if (out.isFile() && out.length() > 0) return out.getAbsolutePath();
            try (InputStream in = context.getAssets().open(path)) {
                final File dir = out.getParentFile();
                if (!dir.isDirectory() && !dir.mkdirs()) continue;
                final File tmp = File.createTempFile("asset-", ".part", dir);
                try {
                    try (FileOutputStream copy = new FileOutputStream(tmp)) {
                        byte[] buf = new byte[32768];
                        int n;
                        while ((n = in.read(buf)) != -1) copy.write(buf, 0, n);
                    }
                    if (tmp.length() > 0 && tmp.renameTo(out)) return out.getAbsolutePath();
                } finally {
                    if (tmp.exists()) tmp.delete();
                }
            } catch (IOException e) {
                if (path.contains("menuBooba/")) Log.d("OriginalApkAssets", "Asset read failed: " + path, e);
            }
        }
        return null;
    }
}
JAVA
python3 - "$d/libs/lime/8,1,3/src/lime/utils/AssetLibrary.hx" <<'PY'
import pathlib,sys
p=pathlib.Path(sys.argv[1]); s=p.read_text()
a='return paths.get(id);'; b='return pathGroups.get(id)[0];'
assert s.count(a)==1 and s.count(b)==1
s=s.replace(a,'return #if android mobile.AndroidApkAssets.resolve(paths.get(id), id) #else paths.get(id) #end;')
s=s.replace(b,'return #if android mobile.AndroidApkAssets.resolve(pathGroups.get(id)[0], id) #else pathGroups.get(id)[0] #end;')
p.write_text(s)
PY
python3 - "$base/evidence/original-assets.json" <<'PY'
import hashlib,json,pathlib,subprocess,sys
P=pathlib.Path
orig=subprocess.check_output(['git','show','HEAD:source/FlashingState.hx']).decode()
assert orig.split('override function update',1)[0]==P('source/FlashingState.hx').read_text().split('override function update',1)[0]
out={}
for row in subprocess.check_output(['git','ls-tree','-rz','HEAD','--','assets']).split(b'\0'):
 if not row: continue
 info,name=row.split(b'\t',1); p=P(name.decode())
 h=hashlib.sha1(f'blob {p.stat().st_size}\0'.encode())
 with p.open('rb') as f:
  for b in iter(lambda:f.read(2**20),b''):h.update(b)
 assert h.hexdigest()==info.split()[-1].decode(),str(p)
 out[str(p)]=h.hexdigest()
assert len(out)==2117,len(out)
P(sys.argv[1]).write_text(json.dumps(out))
print('Verified original warning rendering code and 2117 upstream assets.')
PY
bash tests/check-mobile-lanes.sh | tee "$base/evidence/touch.txt"
bash tests/stage-vslice-note-art.sh | tee "$base/evidence/notes.txt"
python3 -m venv --system-site-packages "$d/menu-pack-venv"
"$d/menu-pack-venv/bin/python" -m pip install --disable-pip-version-check 'Pillow==11.3.0'
"$d/menu-pack-venv/bin/python" "$base/prepare-menu-atlases.py" assets/impostor/images | tee "$base/evidence/menu-atlases.txt"
python3 "$base/apply-menu-repair.py" .
python3 - <<'PY'
from pathlib import Path

def replace(file, old, new):
    p = Path("source") / file
    s = p.read_text()
    assert s.count(old) == 1, (file, old)
    p.write_text(s.replace(old, new))

Path('source/AndroidPackagedText.hx').write_text("""package;
#if android
class AndroidPackagedText {
    public static function resolveFile(id:String):Null<String> {
        // Ask AssetManager first: a valid APK file need not be registered under this Lime ID.
        var path = mobile.AndroidApkAssets.resolve(null, id);
        if (path == null && lime.utils.Assets.exists(id))
            path = lime.utils.Assets.getPath(id);
        return path != null && sys.FileSystem.exists(path) ? path : null;
    }
    public static function read(id:String):Null<String> {
        var path = resolveFile(id);
        if (path != null) {
            var text = sys.io.File.getContent(path);
            if (text.length > 0) return text;
        }
        return null;
    }
}
#end
""")

replace('CoolUtil.hx',
    "\t\t#if sys\n\t\tif(FileSystem.exists(path)) daList = File.getContent(path).trim().split('\\n');",
    "\t\t#if android\n\t\tvar packaged = AndroidPackagedText.read(path);\n\t\tif (packaged != null) daList = packaged.trim().split('\\n');\n\t\t#elseif sys\n\t\tif(FileSystem.exists(path)) daList = File.getContent(path).trim().split('\\n');")
replace('WeekData.hx',
    '\t\tvar rawJson:String = null;\n\t\t#if MODS_ALLOWED',
    '\t\tvar rawJson:String = null;\n\t\t#if android\n\t\trawJson = AndroidPackagedText.read(path);\n\t\t#elseif MODS_ALLOWED')
replace('Song.hx',
    "\t\t\t#if sys\n\t\t\trawJson = File.getContent(Paths.json(formattedFolder + '/' + formattedSong)).trim();",
    """\t\t\t#if android
            var id = Paths.json(formattedFolder + '/' + formattedSong);
            var chart = AndroidPackagedText.read(id);
            if (chart == null) throw 'Missing original Android chart: ' + id;
            rawJson = chart.trim();
            trace('V4 Android chart: ' + id);
            #elseif sys
            rawJson = File.getContent(Paths.json(formattedFolder + '/' + formattedSong)).trim();""")
replace('AmongStoryMenuState.hx',
    '\t\tWeekData.reloadWeekFiles(true);',
    """\t\tWeekData.reloadWeekFiles(true);
        #if android
        trace('V4 Story: bundled weeks=' + WeekData.weeksList.join(','));
        if (WeekData.weeksList.length < 12)
            throw 'Original Android Story week list did not load';
        #end""")
replace('RimlightShader.hx','overlapAlpha = 0;','overlapAlpha = 0.0;')
replace('RimlightShader.hx', '\t\tshader.bounds.value = [refSprite.frame.uv.left',
    """        final parent = refSprite.frame.parent;
        shader.pixelSize.value = [1 / parent.width, 1 / parent.height];
        shader.bounds.value = [refSprite.frame.uv.left""")
PY
python3 "$base/apply-level-mobile-repair.py" .
python3 "$base/apply-level-test.py" .
python3 - <<'PY'
from pathlib import Path
shader = Path("source/ChromaticAbberation.hx")
original = shader.read_text()
assert original.count("texture(tex, PincushionDistortion(") == 3
shader.write_text(original.replace("texture(tex, PincushionDistortion(", "texture2D(tex, PincushionDistortion("))
print("Android GLSL: kept Boiling Point RGB offsets and changed only the three sampler calls.")
PY
mkdir -p "$d/lane-unit"
cp source/MobileLaneRouter.hx "$base/tests/MobileLaneRouterTest.hx" "$d/lane-unit/"
(cd "$d/lane-unit"; haxe -cp . -main MobileLaneRouterTest --interp) | tee "$base/evidence/mobile-lanes.txt"
# Check every original script against the portable parser before starting the native build.
find assets -type f -name '*.lua' -print0 | xargs -0 -r -n1 -P4 "$d/lua-host/src/luac" -p
find assets -type f -name '*.lua' | wc -l | tee "$base/evidence/lua-parsed-count.txt"
test "$(cat "$base/evidence/lua-parsed-count.txt")" -gt 0

# Keep the generated Java package and the Android application ID identical.
python3 - <<'PY'
from pathlib import Path
p = Path('Project.xml')
s = p.read_text()
old = 'packageName="io.vsimpostor.v4.clean9" package="io.vsimpostor.v4.clean9"'
new = 'packageName="io.vsimpostor.v4.clean20" package="io.vsimpostor.v4.clean20"'
assert s.count(old) == 1
p.write_text(s.replace(old, new))
PY
rm -rf .git
T=export/release/android
haxelib run lime update android -Dandroid_v4_arm64 -Dandroid_v4_video -Dandroid_v4_lua 2>&1 | tee "$base/evidence/lime.txt"
a="$T/bin/app/src/main"
python3 - "$T/haxe/ManifestResources.hx" "$a/assets/manifest" <<'PY'
import pathlib,re,json,sys
p=pathlib.Path(sys.argv[1]); source=p.read_text(); root=pathlib.Path(sys.argv[2])
def sub(m):
 lib=m[1]; data=(root/(lib+'.json')).read_text(); assert len(json.loads(data)['assets'])>80,lib
 q=data.replace(chr(92),chr(92)*2).replace("'",chr(92)+"'").replace(chr(10),chr(92)+'n').replace(chr(13),chr(92)+'r').replace('$',chr(92)+'x24')
 return f"\t\tdata = '{q}';\n\t\tmanifest = AssetManifest.parse (data, rootPath);\n\t\tlibrary = AssetLibrary.fromManifest (manifest);\n\t\tAssets.registerLibrary (\"{lib}\", library);"
source,n=re.subn(r'^\t\tAssets\.libraryPaths\["(videos|songs|shared|impostor|default)"\] = rootPath \+ "manifest/[^"]+";$',sub,source,flags=re.M); assert n==5,n
p.write_text(source)
PY
haxe "$T/haxe/release.hxml" -D android -D PLATFORM=android-21 -D HXCPP_ARM64 |& tee "$base/evidence/haxe.txt"
(
 cd "$T/obj"
 haxelib run hxcpp Build.xml -options "$PWD/Options.txt" -Dandroid -DPLATFORM=android-21 -DHXCPP_ARM64 |& tee "$base/evidence/native.txt"
 so=$(find . -maxdepth 2 -name 'libApplicationMain-64.so' -print -quit)
 readelf -h "$so" | grep -F AArch64
 "$ANDROID_NDK_ROOT/toolchains/llvm/prebuilt/linux-x86_64/bin/llvm-strip" --strip-unneeded -o "$base/output/game.so" "$so"
)
rm -rf "$T/obj"
bt="$ANDROID_HOME/build-tools/36.0.0"; plat="$ANDROID_HOME/platforms/android-35/android.jar"
w="$RUNNER_TEMP/v4-package"; mkdir -p "$w"/{java,classes,dex}
python3 - "$a/AndroidManifest.xml" "$w/AndroidManifest.xml" <<'PY'
import sys,xml.etree.ElementTree as E
ns='http://schemas.android.com/apk/res/android'; E.register_namespace('android',ns)
doc=E.parse(sys.argv[1]); root=doc.getroot(); root.set('package','io.vsimpostor.v4.clean20')
root.set('{'+ns+'}versionCode','20'); root.find('application').set('{'+ns+'}extractNativeLibs','true'); root.find('application').set('{'+ns+'}label','VS Impostor V4 Level Test')
doc.write(sys.argv[2],encoding='utf-8',xml_declaration=True)
PY
"$bt/aapt2" compile --dir "$a/res" -o "$w/resources.zip"
"$bt/aapt2" link -I "$plat" --manifest "$w/AndroidManifest.xml" --min-sdk-version 21 --target-sdk-version 30 --java "$w/java" -o "$w/unsigned.apk" "$w/resources.zip"
find "$a/java" "$T/bin/deps/extension-api/src/main/java" "$w/java" -type f -name '*.java' -print > "$w/sources.txt"
printf '%s\n' "$base/OpeningVideo.java" "$d/OriginalApkAssets.java" >>"$w/sources.txt"
javac -encoding UTF-8 -source 8 -target 8 -classpath "$plat" -d "$w/classes" @"$w/sources.txt"
jar --create --file "$w/classes.jar" -C "$w/classes" .
"$bt/d8" --lib "$plat" --min-api 21 --output "$w/dex" "$w/classes.jar"
for dex in "$w"/dex/classes*.dex; do "$bt/dexdump" "$dex"; done > "$w/dex-check.txt"
grep -E "Class descriptor.*'Lio/vsimpostor/v4/clean20/MainActivity;'" "$w/dex-check.txt"
python3 - "$a" "$w" "$d/libs" "$base" <<'PY'
import sys,zipfile,hashlib,json
from pathlib import Path
a,w,libs,base=map(Path,sys.argv[1:]); vlc=libs/'hxvlc/2,3,4/project/vlc/lib/Android'
with zipfile.ZipFile(w/'unsigned.apk','a',compresslevel=4,allowZip64=False) as z:
 for p in (w/'dex').glob('classes*.dex'): z.write(p,p.name,zipfile.ZIP_DEFLATED)
 for n,p in {'libApplicationMain.so':base/'output/game.so','liblime.so':libs/'lime/8,1,3/ndll/Android/liblime-64.so','libvlc.so':vlc/'libvlc-64.so','libc++_shared.so':vlc/'libc++_shared-64.so'}.items():
  with p.open('rb') as f: assert f.read(20)[18:20]==b'\xb7\x00'
  z.write(p,'lib/arm64-v8a/'+n,zipfile.ZIP_STORED)
 for p in sorted((a/'assets').rglob('*')):
  if not p.is_file():continue
  dest=p.relative_to(a).as_posix(); f=p
  if dest.startswith('assets/assets/'):
   rel=Path(dest.removeprefix('assets/assets/')); f=next((q for q in (Path('assets')/rel,Path('assets/preload')/rel) if q.is_file()),p)
  z.write(f,dest,zipfile.ZIP_STORED if f.suffix.lower() in ('.mp4','.ogg','.png','.jpg','.mp3','.webp') else zipfile.ZIP_DEFLATED)
 for n,digest in json.loads((base/'evidence/original-assets.json').read_text()).items():
  if not (n.endswith(('.mp4','.lua')) or '/menuBooba/' in n or (n.startswith('assets/songs/') and n.endswith('.ogg')) or (n.startswith('assets/preload/data/O2/') and n.endswith('.json'))):continue
  name='assets/'+n.replace('assets/preload/','assets/',1); info=z.getinfo(name)
  h=hashlib.sha1(f'blob {info.file_size}\0'.encode())
  with z.open(name) as f:
   for b in iter(lambda:f.read(2**20),b''):h.update(b)
  assert h.hexdigest()==digest,n
print('Verified every original MP4, Lua script and song Ogg, and both O2 JSONs in the new APK.')
PY
"$bt/zipalign" -f -P 16 4 "$w/unsigned.apk" "$w/aligned.apk"
rm "$w/unsigned.apk"
umask 077
export pass="$(openssl rand -hex 24)"
key="$RUNNER_TEMP/v4-clean.p12"
keytool -genkeypair -keystore "$key" -storetype PKCS12 -storepass:env pass -alias v4test -keyalg RSA -keysize 2048 -validity 10000 -dname 'CN=VS Impostor V4 Android'
apk="$base/output/VS-Impostor-V4-Clean-Android-arm64.apk"
"$bt/apksigner" sign --ks "$key" --ks-pass env:pass --ks-key-alias v4test --v4-signing-enabled false --alignment-preserved false --lib-page-alignment 16384 --out "$apk" "$w/aligned.apk"
rm "$key" "$w/aligned.apk"; unset pass
"$bt/apksigner" verify --verbose "$apk" | tee "$base/evidence/signature.txt"
"$bt/zipalign" -c -P 16 4 "$apk"
"$bt/aapt2" dump badging "$apk" >"$base/evidence/badging.txt"
grep -F "package: name='io.vsimpostor.v4.clean20' versionCode='20'" "$base/evidence/badging.txt"
grep -F "native-code: 'arm64-v8a'" "$base/evidence/badging.txt"
chmod 644 "$apk"
(cd "$base/output"; sha256sum VS-Impostor-V4-Clean-Android-arm64.apk | tee SHA256.txt)
chmod 644 "$base/output/SHA256.txt"
