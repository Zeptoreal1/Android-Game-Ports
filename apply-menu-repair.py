#!/usr/bin/env python3
"""Apply after the existing Android patch and before lime update android."""
from pathlib import Path
import sys

root = Path(sys.argv[1])
def patch(name, changes):
    p = root/'source'/name
    s = p.read_text()
    for old,new in changes:
        assert s.count(old)==1, (name,old,s.count(old))
        s=s.replace(old,new)
    p.write_text(s)

def platform(old,new):
    return '#if android\n'+new+'\n#else\n'+old+'\n#end'

p=Path(__file__).with_name('AndroidMenuAtlas.hx')
(root/'source'/p.name).write_text(p.read_text())

patch('Main.hx', [('\t\tif (zoom == -1)', '\t\t#if !android\n\t\tif (zoom == -1)'),
    ('\t\t#if !debug', '\t\t#end\n\n\t\t#if !debug'),
    ('\t\tFlxGraphic.defaultPersist = false;', '''\t\t#if android
        // Original game objects use fixed 1280x720 coordinates and screenCenter.
        FlxG.scaleMode = new flixel.system.scaleModes.RatioScaleMode(false);
        trace('V4 viewport logical=' + FlxG.width + 'x' + FlxG.height + ' stage=' + stageWidth + 'x' + stageHeight);
        #end
        FlxGraphic.defaultPersist = false;''')])
patch('MainMenuState.hx', [
    ("redImpostor.frames = Paths.getSparrowAtlas('menuBooba/redmenu', 'impostor');",
     platform("redImpostor.frames = Paths.getSparrowAtlas('menuBooba/redmenu', 'impostor');",
              "redImpostor.frames = AndroidMenuAtlas.load('redmenu');"))])

patch('AmongStoryMenuState.hx', [
    ('\t\tadd(ship);', '\t\t#if android\n\t\ttrace("V4 Story: map built");\n\t\t#end\n\t\tadd(ship);'),
    ("panel.frames = Paths.getSparrowAtlas('freeplay/difficultyPanel', 'impostor');",
      platform("panel.frames = Paths.getSparrowAtlas('freeplay/difficultyPanel', 'impostor');",
               "trace('V4 Story: loading difficulty panel');\n        panel.frames = AndroidMenuAtlas.load('difficultyPanel');")),
    ('\t\tchangeDifficulty();\n\n\t\tFlxG.camera.follow', '\t\t#if android\n\t\ttrace("V4 Story: difficulty UI built");\n\t\t#end\n\t\tchangeDifficulty();\n\n\t\tFlxG.camera.follow'),
    ('\t\tchangeWeek();\n\t\n\t}', '\t\tchangeWeek();\n\t\t#if android\n\t\ttrace("V4 Story: create complete");\n\t\t#end\n\t}')])

patch('AmongFreeplayState.hx', [
    ("portrait.frames = Paths.getSparrowAtlas('freeplay/portraits', 'impostor');",
     platform("portrait.frames = Paths.getSparrowAtlas('freeplay/portraits', 'impostor');",
              "trace('V4 Freeplay: loading portraits');\n\t\tportrait.frames = AndroidMenuAtlas.load('portraits');")),
    ('\t\tchangePortrait();\n\t\t\n\t\t\n\t}', '\t\tchangePortrait();\n\t\t#if android\n\t\ttrace("V4 Freeplay: create complete");\n\t\t#end\n\t}')])
