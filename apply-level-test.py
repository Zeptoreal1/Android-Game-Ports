"""Apply the private Android test-build features after the clean18 fixes."""
from pathlib import Path
import sys
assert sys.argv[1] == '.'

def rep(name, old, new, n=1):
    path = Path('source', name)
    s = path.read_text()
    assert s.count(old) == n, (name, old, s.count(old))
    path.write_text(s.replace(old, new))

rep('MobileLaneRouter.hx', 'touch.y >= height * 0.5', 'touch.y >= 0')

# Game-space coordinates are independent of stage/camera zoom. Keep the pause
# corner reserved and never route its presses to Right, including on a hold.
rep('PlayState.hx', '  var mobilePause = false;', '''  var mobilePause = false;
  final mobileLaneTint:Array<FlxSprite> = [];
  final mobilePauseGlyph:Array<FlxSprite> = [];
  function initMobileTestLanes():Void {
    final colors:Array<Int> = [0xFFAC48DD, 0xFF43A6E3, 0xFF57B959, 0xFFE44850];
    for (i in 0...4) {
      final lane = new FlxSprite(i * FlxG.width / 4, 0).makeGraphic(1, 1, colors[i]);
      lane.setGraphicSize(Math.ceil(FlxG.width / 4), FlxG.height);
      lane.updateHitbox();
      lane.scrollFactor.set();
      lane.cameras = [camOther];
      lane.alpha = 0.19;
      lane.visible = false;
      add(lane);
      mobileLaneTint.push(lane);
    }
    for (i in 0...2) {
      final bar = new FlxSprite(FlxG.width - 70 + i * 22, 24).makeGraphic(13, 37, 0xFFF3F3F3);
      bar.alpha = 0.75;
      bar.scrollFactor.set();
      bar.cameras = [camOther];
      bar.visible = false;
      add(bar);
      mobilePauseGlyph.push(bar);
    }
  }

  inline function mobilePauseBounds(x:Float, y:Float):Bool {
    return x >= FlxG.width - 100 && x < FlxG.width && y >= 0 && y < 90;
  }

  function updateMobileTestLaneTint(elapsed:Float):Void {
    final show = startedCountdown && !paused && !inCutscene && !endingSong;
    for (i in 0...mobileLaneTint.length) {
      final lane = mobileLaneTint[i];
      lane.visible = show;
      lane.alpha = FlxMath.lerp(lane.alpha, mobileLanes.held(i) ? 0.35 : 0.19, Math.min(1., elapsed * 24.));
    }
    for (bar in mobilePauseGlyph) bar.visible = show && canPause;
  }''')
rep('PlayState.hx', 'touch.viewX >= FlxG.width - 100 && touch.viewY < 90', 'mobilePauseBounds(touch.gameX, touch.gameY)', 2)
rep('PlayState.hx', 'if (touch.pressed) contacts.push({id:touch.touchPointID,x:touch.viewX,y:touch.viewY});',
    'if (touch.pressed && !mobilePauseBounds(touch.gameX, touch.gameY)) contacts.push({id:touch.touchPointID,x:touch.gameX,y:touch.gameY});')
rep('PlayState.hx', 'lane -> judgeLane(lane, true), releaseMobileLane);',
    'lane -> { trace("[v4-test] lane press " + lane); judgeLane(lane, true); }, releaseMobileLane);')
rep('PlayState.hx', '\t\tFlxG.cameras.add(camOther,false);',
    '\t\tFlxG.cameras.add(camOther,false);\n\t\t#if android\n\t\tinitMobileTestLanes();\n\t\t#end')
rep('PlayState.hx', '\t\tflashSprite.alpha = FlxMath.lerp(flashSprite.alpha, 0,',
    '\t\t#if android\n\t\tupdateMobileTestLaneTint(elapsed);\n\t\t#end\n\t\tflashSprite.alpha = FlxMath.lerp(flashSprite.alpha, 0,')
rep('PlayState.hx', '\t\t\t\tpaused = true;\n\t\t\t\tif (FlxG.sound.music != null)',
    '\t\t\t\tpaused = true;\n\t\t\t\t\t#if android\n\t\t\t\t\tupdateMobileTestLaneTint(0);\n\t\t\t\t\t#end\n\t\t\t\tif (FlxG.sound.music != null)')

# Override runtime lock checks without requiring a manufactured save. Leave
# the original metadata, song groupings, difficulties and unlock data alone.
rep('AmongFreeplayState.hx', 'localWeeks[prevI].songs[i][7]));',
    '(#if android true #else localWeeks[prevI].songs[i][7] #end)));', 2)
rep('AmongFreeplayState.hx', 'weeks[prevI].songs[i][7]));',
    '(#if android true #else weeks[prevI].songs[i][7] #end)));', 2)
rep('AmongFreeplayState.hx', '\t\tweeks = addWeeks();',
    '''\t\tweeks = addWeeks();
        #if android
        var songCount = 0;
        for (week in weeks) songCount += week.songs.length;
        trace("[v4-test] Freeplay songs available: " + songCount);
        #end''')
rep('AmongStoryMenuState.hx', '\t\tdoTheThing();',
    '''\t\tdoTheThing();
        #if android
        for (i in 0...unlockedWeek.length) unlockedWeek[i] = true;
        #end''')
rep('AmongStoryMenuState.hx', 'function weekIsLocked(weekNum:Int)\n\t{',
    '''function weekIsLocked(weekNum:Int)
    {
        #if android
        return false;
        #else''')
rep('AmongStoryMenuState.hx', '!weekCompleted.get(leWeek.weekBefore)));\n\t}',
    '!weekCompleted.get(leWeek.weekBefore)));\n        #end\n\t}')
rep('AmongStoryMenuState.hx', '\t\tWeekData.reloadWeekFiles(true);',
    '''\t\tWeekData.reloadWeekFiles(true);
        #if android
        trace("[v4-test] Story weeks available: " + WeekData.weeksList.length);
        #end''')
# The original week-four slot alternates between Defeat and Finale based on
# a save flag. The test APK runs both in order as a normal Story playlist.
rep('AmongStoryMenuState.hx', '\t\t\tPlayState.isStoryMode = true;',
    '''            #if android
            if (curWeek == 4) PlayState.storyPlaylist = ['defeat', 'finale'];
            #end
\t\t\tPlayState.isStoryMode = true;''')

# The bundled V1 bonus week has data but no planet in the original layout.
# Link it from the last original planet without moving or redrawing the map.
rep('AmongStoryMenuState.hx', '\t\t\t\t\tcase 11:\n',
    '''                    #if android
                    case 12:
                        if (controls.UI_LEFT_P || mobileGesture.left) {
                            changeWeek(-1);
                            shipPlayAnim("left");
                        }
                    #end
\t\t\t\t\tcase 11:
                    #if android
                        if (WeekData.weeksList.length > 12 && (controls.UI_RIGHT_P || mobileGesture.right)) {
                            changeWeek(1);
                            shipPlayAnim("right");
                        }
                        else
                    #end
''')
rep('AmongStoryMenuState.hx', 'function openDiff()\n\t{',
    '''function openDiff()
    {
        #if android
        if (curWeek == 4) {
            selectWeek();
            return;
        }
        #end''')
