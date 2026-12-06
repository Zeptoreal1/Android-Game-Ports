package;

#if android
import flixel.FlxG;
import flixel.graphics.frames.FlxAtlasFrames;
import openfl.display.BitmapData;
import sys.FileSystem;
import sys.io.File;

class AndroidMenuAtlas {
    static inline final ROOT = 'impostor:assets/impostor/images/mobile-menu-atlases/';

    static function assetPath(file:String):String {
        var path = lime.utils.Assets.getPath(ROOT + file);
        if (path == null || !FileSystem.exists(path))
            throw 'Android menu asset not staged: ' + file;
        return path;
    }

    public static function load(name:String):FlxAtlasFrames {
        var lines = StringTools.trim(File.getContent(assetPath(name + '.txt'))).split('\n');
        var counts = lines.shift().split(' ');
        var pageCount = Std.parseInt(counts[0]);
        var frameCount = Std.parseInt(counts[1]);
        var atlas:FlxAtlasFrames = null;
        if (pageCount == null || frameCount == null || pageCount < 1 || frameCount < 1 || lines.length != frameCount)
            throw 'Invalid Android atlas manifest: ' + name;
        for (i in 0...pageCount) {
            var stem = name + '-' + i;
            var key = ROOT + stem;
            var graphic = FlxG.bitmap.get(key);
            if (graphic == null) {
                var bitmap = BitmapData.fromFile(assetPath(stem + '.png'));
                if (bitmap == null) throw 'Android menu asset decode failed: ' + stem;
                graphic = FlxG.bitmap.add(bitmap, false, key);
            }
            var page = FlxAtlasFrames.fromSparrow(graphic, File.getContent(assetPath(stem + '.xml')));
            if (page == null) throw 'Malformed Android atlas page: ' + stem;
            if (atlas == null) {
                atlas = page;
                if (atlas.frames.length == frameCount) break; // Single page or already combined.
            } else {
                atlas.addAtlas(page);
            }
        }
        if (atlas == null || atlas.frames.length != frameCount)
            throw 'Wrong Android atlas frame count: ' + name;
        final order = new Map<String, Int>();
        for (i in 0...lines.length) order.set(lines[i], i);
        for (frame in atlas.frames)
            if (!order.exists(frame.name)) throw 'Unexpected Android atlas frame: ' + frame.name;
        atlas.frames.sort((a, b) -> order.get(a.name) - order.get(b.name));
        trace('V4 menu atlas ' + name + ': ' + frameCount + ' frames, ' + pageCount + ' page(s)');
        return atlas;
    }
}
#end
