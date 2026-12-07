import sys
from pathlib import Path
assert sys.argv[1] == '.', 'Run within the patched engine checkout'
from pathlib import Path

def edit(file, old, new, count=1):
    p = Path('source',file)
    s = p.read_text()
    assert s.count(old) >= count, (file,old)
    p.write_text(s.replace(old,new,count))

def point(file, anchor, label):
    edit(file,anchor,'#if android\n\t\ttrace("[v4-level] '+label+'");\n\t\t#end\n\t\t'+anchor)

# Keep original data and stage geometry; use the proven Android AssetManager bridge.
edit('StageData.hx','\t\t#if MODS_ALLOWED\n\t\tvar modPath:',
     '\t\t#if android\n\t\trawJson = AndroidPackagedText.read(path);\n\t\tif (rawJson == null) return null;\n\t\treturn cast Json.parse(rawJson);\n\t\t#elseif MODS_ALLOWED\n\t\tvar modPath:')
# The original conditional ends just before an else; Android needs its own whole branch.
p=Path('source/StageData.hx')
s=p.read_text().replace('\t\t#elseif MODS_ALLOWED\n\t\tvar modPath:', '\t\t#else\n\t\t#if MODS_ALLOWED\n\t\tvar modPath:',1)
s=s.replace('\t\treturn cast Json.parse(rawJson);\n\t}', '\t\treturn cast Json.parse(rawJson);\n\t\t#end\n\t}',1)
p.write_text(s)

# On Android the old pre-load purge could destroy a graphic that was still
# listed in currentTrackedAssets. Prune after creation via clearUnusedMemory.
edit('Paths.hx','\t\t\t// clear anything not in the tracked assets list',
     '\t\t\t#if !android\n\t\t\t// clear anything not in the tracked assets list')
edit('Paths.hx','\t\t\t// clear all sounds that are cached',
     '\t\t\t#end\n\t\t\t// clear all sounds that are cached')
edit('Paths.hx','                if (titleAsset) {\n                    final id',
     '\t\t\t\t{\n                    final id')
edit('Paths.hx',"trace('[v4-qa] png bytes ' + (exactPath == null ? 0 : sys.FileSystem.stat(exactPath).size));",
     "if (titleAsset) trace('[v4-qa] png bytes ' + (exactPath == null ? 0 : sys.FileSystem.stat(exactPath).size));")

# Never pass null into native Lua and keep the original stage scripts enabled.
edit('FunkinLua.hx','\t\tlua = LuaL.newstate();',
     '\t\t#if android\n\t\ttrace("[v4-level] Lua state: " + script);\n\t\t#end\n\t\tlua = LuaL.newstate();\n\t\tif (lua == null) throw "Unable to create Lua state for " + script;')
edit('FunkinLua.hx',
     'var result = LuaL.loadstring(lua, BundledAssets.getText(script));\n\t\tif (result == 0) result = Lua.pcall(lua, 0, 0, 0);',
     '''var path = AndroidPackagedText.resolveFile(script);
        if (path == null) { Lua.close(lua); lua = null; throw "Missing original Lua script: " + script; }
        trace("[v4-level] Lua compile original file: " + script);
        var result = LuaL.loadfile(lua, path);
        trace("[v4-level] Lua compile result " + result + ": " + script);
        if (result == 0) {
            result = Lua.pcall(lua, 0, 0, 0);
            trace("[v4-level] Lua execution result " + result + ": " + script);
        }''')
edit('FunkinLua.hx',"set('songLength', FlxG.sound.music.length);","set('songLength', FlxG.sound.music == null ? 0 : FlxG.sound.music.length);")
point('PlayState.hx','var stageData:StageFile = StageData.getStageFile(curStage);','load original stage metadata')
point('PlayState.hx','defaultCamZoom = stageData.defaultZoom;','stage metadata valid')
point('PlayState.hx','var sky:FlxSprite = new FlxSprite(-400, -400).loadGraphic(Paths.image(\'polus/polus_custom_sky\', \'impostor\'));','Polus textures start')
point('PlayState.hx','speaker.frames = Paths.getSparrowAtlas(\'polus/speakerlonely\', \'impostor\');','Polus speaker atlas')
point('PlayState.hx','luaDebugGroup = new FlxTypedGroup<DebugLuaText>();','stage textures created')
point('PlayState.hx','gf = new Character(0, 0, gfVersion);','character creation')
point('PlayState.hx','generateSong(SONG.song);','generate chart and audio')
point('PlayState.hx','var daSong:String = Paths.formatToSongPath(curSong);','HUD and Lua initialized')

# Skip the separate warning screen on Android; new installs default to flashes off.
edit('TitleState.hx','if(FlxG.save.data.flashing == null && !FlashingState.leftState) {',
  '#if android\n\t\tif (FlxG.save.data.flashing == null) ClientPrefs.flashing = false;\n\t\tif (false) {\n\t\t#else\n\t\tif(FlxG.save.data.flashing == null && !FlashingState.leftState) {\n\t\t#end')
edit('ClientPrefs.hx','public static var framerate:Int = 60;',
  'public static var framerate:Int = #if android 90 #else 60 #end;')
edit('ClientPrefs.hx','framerate = FlxG.save.data.framerate;',
  'framerate = #if android Std.int(Math.min(90, FlxG.save.data.framerate)) #else FlxG.save.data.framerate #end;')
edit('Main.hx','var framerate:Int = 60;', 'var framerate:Int = #if android 90 #else 60 #end;')
p=Path('Project.xml');s=p.read_text();
a='<window width="1280" height="720" fps="60" background="#000000" hardware="true" vsync="false" />'
assert s.count(a)==1
s=s.replace(a,a+'\n\t<window if="android" fps="90" vsync="true" />')
p.write_text(s)

edit('MobileMenuGesture.hx','public function new() {}',"""var hasTopX = false;
  public function new() {}

  public function addOriginalBack(owner:flixel.FlxState, overlayCamera:Bool = false):Void {
    #if android
    hasTopX = true;
    var button = new flixel.FlxSprite(12, 10).loadGraphic(Paths.image('freeplay/menuBack', 'impostor'));
    button.setGraphicSize(56, 56);
    button.updateHitbox();
    button.scrollFactor.set();
    button.antialiasing = true;
    if (overlayCamera) {
      final overlay = new flixel.FlxCamera();
      overlay.bgColor.alpha = 0;
      FlxG.cameras.add(overlay, false);
      button.cameras = [overlay];
    }
    owner.add(button);
    #end
  }""")
edit('MobileMenuGesture.hx','    var found = false;',
     '    if (FlxG.keys.justPressed.ESCAPE) { back = true; id = -1; return; }\n    var found = false;')
# Use game-space coordinates for the original X drawn on an unzoomed overlay.
# The Credits camera is zoomed to 0.8, making its view-space origin negative.
edit('MobileMenuGesture.hx','x = t.viewX;','x = hasTopX ? t.gameX : t.viewX;')
edit('MobileMenuGesture.hx','y = t.viewY;','y = hasTopX ? t.gameY : t.viewY;')
edit('MobileMenuGesture.hx','var dx = t.viewX - x;','var dx = (hasTopX ? t.gameX : t.viewX) - x;')
edit('MobileMenuGesture.hx','var dy = t.viewY - y;','var dy = (hasTopX ? t.gameY : t.viewY) - y;')
edit('MobileMenuGesture.hx','back = x < 120 && y > FlxG.height - 100;',
     'back = (hasTopX && x >= 0 && x < 82 && y >= 0 && y < 80) || (x < 120 && y > FlxG.height - 100);')
edit('OptionsState.hx','\t\tchangeSelection();\n\t}\n\n\toverride function closeSubState()',
     '\t\tchangeSelection();\n\t\tmobileGesture.addOriginalBack(this);\n\t}\n\n\toverride function closeSubState()')
p=Path('source/OptionsState.hx');s=p.read_text()
for name in ['NotesSubstate','ControlsSubState','PreferencesSubstate']:
    a=s.index('class '+name)
    b=s.find('\nclass ',a+1)
    if b<0: b=len(s)
    seg=s[a:b]
    # Add to the top of the draw order after each constructor has populated its UI.
    n=seg.index('public function new')
    start=seg.index('{',n)
    tail=seg.index('\n\t}',start)
    seg=seg[:tail]+'\n\t\tmobileGesture.addOriginalBack(this);'+seg[tail:]
    s=s[:a]+seg+s[b:]
p.write_text(s)
edit('AmongCreditsState.hx','        updateDescription();\n    }',
     '        updateDescription();\n        mobileGesture.addOriginalBack(this, true);\n    }')
edit('AmongCreditsState.hx','var leftP = (controls.UI_LEFT_P || mobileGesture.left);',
     'var leftP = (controls.UI_LEFT_P || mobileGesture.right || mobileGesture.up);')
edit('AmongCreditsState.hx','var rightP = (controls.UI_RIGHT_P || mobileGesture.right);',
     'var rightP = (controls.UI_RIGHT_P || mobileGesture.left || mobileGesture.down);')
edit('AmongCreditsState.hx','if((controls.ACCEPT || mobileGesture.accept)) {','if(controls.ACCEPT) {')
# Preserve the existing Pause menu; use the same action for Android Escape/Back.
p=Path('source/PlayState.hx');s=p.read_text()
anchor='mobilePause = false;\n    if (paused || inCutscene || endingSong)'
assert s.count(anchor)==1
s=s.replace(anchor,'mobilePause = FlxG.keys.justPressed.ESCAPE;\n    if (paused || inCutscene || endingSong)')
p.write_text(s)

edit('OptionsState.hx','else if(ClientPrefs.framerate > 240) ClientPrefs.framerate = 240;',
     """#if android
                        else if(ClientPrefs.framerate > 90) ClientPrefs.framerate = 90;
                        #else
                        else if(ClientPrefs.framerate > 240) ClientPrefs.framerate = 240;
                        #end""")

# On Android the filesystem-backed Ogg path works for songs and other original packed audio.
# Original dialogue filenames contain spaces while the song title is normalized in scripts.
edit('Paths.hx', '\tpublic static function returnSound(path:String, key:String, ?library:String) {',
     '''\tpublic static function returnSound(path:String, key:String, ?library:String) {
        #if android
        final relative = '$path/$key.$SOUND_EXT';
        final dialogue = path == "music" && StringTools.startsWith(key, "dialogue/");
        final candidates:Array<String> = [];
        if (path == "songs") {
            candidates.push("assets/" + relative);
        } else {
            if (library != null) candidates.push(getLibraryPath(relative, library));
            if (dialogue) candidates.push(getLibraryPath(relative, "impostor"));
            if (currentLevel != null && currentLevel.length > 0) candidates.push(getLibraryPath(relative, currentLevel));
            candidates.push(getLibraryPath(relative, "shared"));
            candidates.push("assets/" + relative);
            if (dialogue) {
                final title = key.substr("dialogue/".length);
                if (title.indexOf("-") >= 0) {
                    final spaced = "music/dialogue/" + StringTools.replace(title, "-", " ") + "." + SOUND_EXT;
                    if (library != null) candidates.push(getLibraryPath(spaced, library));
                    candidates.push(getLibraryPath(spaced, "impostor"));
                    candidates.push("assets/" + spaced);
                }
            }
        }
        for (id in candidates) {
            if (!currentTrackedSounds.exists(id)) {
                final packaged = mobile.AndroidApkAssets.resolve(null, id);
                if (packaged == null || !sys.FileSystem.exists(packaged)) continue;
                if (path == "songs" || dialogue) trace("[v4-level] decode original audio: " + id);
                final decoded = Sound.fromFile(packaged);
                if (decoded == null) throw "Could not decode original Android audio: " + id;
                currentTrackedSounds.set(id, decoded);
                if (path == "songs" || dialogue) trace("[v4-level] original audio ready: " + id);
            }
            localTrackedAssets.push(id);
            return currentTrackedSounds.get(id);
        }
        if (path == "songs" || dialogue) throw "Missing original Android audio: " + relative;
        #end''')
# Original dialogue takes the same advance action on touch release as on the keyboard.
edit('DialogueBoxPsych.hx','\t\t\tif(PlayerSettings.player1.controls.ACCEPT) {',
     '''\t\t\tvar accepted = PlayerSettings.player1.controls.ACCEPT;
            #if android
            for (touch in FlxG.touches.justReleased()) accepted = true;
            #end
            if(accepted) {''')
edit('DialogueBoxPsych.hx','\t\tadd(box);\n\n\t\tstartNextDialog();',
     '\t\tadd(box);\n\n\t\tstartNextDialog();\n\t\t#if android\n\t\ttrace("[v4-level] original dialogue ready");\n\t\t#end')
edit('DialogueBoxPsych.hx','\t\t\t\tfinishThing();',
     '\t\t\t\t#if android\n\t\t\t\ttrace("[v4-level] original dialogue finished");\n\t\t\t\t#end\n\t\t\t\tfinishThing();')
edit('PlayState.hx', '\t\tvar file:String = Paths.json(songName + \'/events\');\n\t\t#if sys',
     '\t\tvar file:String = Paths.json(songName + \'/events\');\n\t\t#if android\n\t\tif (AndroidPackagedText.resolveFile(file) != null)\n\t\t{\n\t\t#elseif sys')
point('PlayState.hx','rmtjData = Song.loadFromJson(otherChartData + \'-other\', otherChartData).notes;','load original voting chart')
point('PlayState.hx','var playerCounter:Int = 0;','auxiliary chart loaded')

# V4's main Story route uses the custom DialogueBox, not the Psych dialogue class.
edit('DialogueBox.hx','\t\tif(PlayerSettings.player1.controls.ACCEPT)\n\t\t{',
     '''\t\tvar accepted = PlayerSettings.player1.controls.ACCEPT;
        #if android
        for (touch in FlxG.touches.justReleased()) accepted = true;
        #end
        if(accepted)
        {''')
edit('DialogueBox.hx','\t\t\tFlxG.sound.music.fadeIn(1, 0, 0.8);',
     '\t\t\tFlxG.sound.music.fadeIn(1, 0, 0.8);\n\t\t\t#if android\n\t\t\ttrace("[v4-level] original dialogue ready");\n\t\t\t#end')
edit('DialogueBox.hx','\t\t\t\t\t\tfinishThing();',
     '\t\t\t\t\t\t#if android\n\t\t\t\t\t\ttrace("[v4-level] original dialogue finished");\n\t\t\t\t\t\t#end\n\t\t\t\t\t\tfinishThing();')
