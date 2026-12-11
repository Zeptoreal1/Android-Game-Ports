package mobile;

#if android
import haxe.io.Path;
import lime.system.JNI;
import openfl.Lib;
import openfl.display.Shape;
import openfl.display.Sprite;
import openfl.events.Event;
import openfl.text.TextField;
import openfl.text.TextFormat;
import sys.FileSystem;
import sys.io.File;

using StringTools;

/**
 * Codename Engine reads `./assets/` and `./mods/` from the working directory,
 * exactly like the desktop build. On Android the packaged files live inside the
 * APK, where `sys.FileSystem` cannot see them (folder listing, song lists and
 * video playback all need real files). On the first launch of each build, this
 * copies the packaged files into the app's external files folder and makes that
 * the working directory. User mods in `mods/` and `addons/` are never touched.
 */
class AndroidAssets {
	public static var root(default, null):String = null;

	static inline final STAMP_FILE = ".cne-android-assets";
	static final BUILD_ID:String = haxe.macro.Compiler.getDefine("CNE_ANDROID_BUILD");

	/** Picks the storage folder, creates the mod folders and returns the path. */
	public static function prepareStorage():String {
		var dir:String = null;
		try {
			final activity:Dynamic = JNI.createStaticField("org/haxe/extension/Extension", "mainActivity", "Landroid/app/Activity;").get();
			final getExternalFilesDir:Dynamic = JNI.createMemberMethod("android/content/Context", "getExternalFilesDir", "(Ljava/lang/String;)Ljava/io/File;");
			final getAbsolutePath:Dynamic = JNI.createMemberMethod("java/io/File", "getAbsolutePath", "()Ljava/lang/String;");
			final file:Dynamic = getExternalFilesDir(activity, null);
			if (file != null) dir = getAbsolutePath(file);
		} catch (e:Dynamic) {
			AndroidLog.i('[cne-android] external files folder unavailable: $e');
		}
		if (dir == null || dir.length == 0) dir = lime.system.System.applicationStorageDirectory;
		dir = Path.addTrailingSlash(dir);
		for (sub in ["mods", "addons"]) {
			try {
				if (!FileSystem.exists(dir + sub)) FileSystem.createDirectory(dir + sub);
			} catch (e:Dynamic) {
				AndroidLog.i('[cne-android] could not create $sub: $e');
			}
		}
		root = dir;
		AndroidLog.i('[cne-android] storage $dir');
		return dir;
	}

	static function stampValue():String
		return 'build=' + (BUILD_ID == null ? "dev" : BUILD_ID);

	public static function needsExtraction():Bool {
		final stamp = root + STAMP_FILE;
		try {
			if (FileSystem.exists(stamp) && File.getContent(stamp) == stampValue()) {
				AndroidLog.i('[cne-android] packaged files already extracted (${stampValue()})');
				return false;
			}
		} catch (_:Dynamic) {}
		return true;
	}

	/**
	 * Copies the packaged files a slice per frame behind a progress bar, then
	 * calls `onDone`. The game is only created after this finishes.
	 */
	public static function extract(parent:Sprite, onDone:Void->Void):Void {
		final library = lime.utils.Assets.getLibrary("default");
		final ids = [for (id in library.list(null)) if (id.startsWith("assets/") || id.startsWith("mods/")) id];
		ids.sort(Reflect.compare);
		AndroidLog.i('[cne-android] extracting ${ids.length} packaged files');

		final stage = Lib.current.stage;
		final screen = new Sprite();
		final bar = new Shape();
		screen.addChild(bar);
		var label:TextField = null;
		try {
			label = new TextField();
			label.defaultTextFormat = new TextFormat("_sans", 22, 0xFFFFFF);
			label.selectable = false;
			label.mouseEnabled = false;
			label.width = 900;
			label.height = 40;
			screen.addChild(label);
		} catch (_:Dynamic) label = null;
		parent.addChild(screen);

		var index = 0, failed = 0;
		var bytes:Float = 0;
		final started = haxe.Timer.stamp();

		function draw() {
			final w = stage.stageWidth, h = stage.stageHeight;
			final progress = ids.length == 0 ? 1 : index / ids.length;
			final barW = w * 0.6, barH = Math.max(8, h * 0.02);
			final x = (w - barW) / 2, y = h * 0.55;
			bar.graphics.clear();
			bar.graphics.beginFill(0x000000);
			bar.graphics.drawRect(0, 0, w, h);
			bar.graphics.endFill();
			bar.graphics.lineStyle(2, 0xFFFFFF, 0.8);
			bar.graphics.drawRect(x, y, barW, barH);
			bar.graphics.lineStyle();
			bar.graphics.beginFill(0xFFFFFF);
			bar.graphics.drawRect(x, y, barW * progress, barH);
			bar.graphics.endFill();
			if (label != null) {
				label.text = 'Preparing game files (first launch): ${Std.int(progress * 100)}%';
				label.x = x;
				label.y = y - 44;
			}
		}

		function tick(_:Event) {
			final frameStart = haxe.Timer.stamp();
			while (index < ids.length && haxe.Timer.stamp() - frameStart < 0.05) {
				final size = copy(library, ids[index]);
				if (size < 0) failed++; else bytes += size;
				index++;
			}
			draw();
			if (index < ids.length) return;

			stage.removeEventListener(Event.ENTER_FRAME, tick);
			parent.removeChild(screen);
			final seconds = Math.round((haxe.Timer.stamp() - started) * 10) / 10;
			AndroidLog.i('[cne-android] extracted ${ids.length - failed}/${ids.length} files, ${Math.round(bytes / 1048576)} MB in ${seconds}s');
			if (failed == 0) {
				try File.saveContent(root + STAMP_FILE, stampValue()) catch (e:Dynamic) AndroidLog.i('[cne-android] could not write stamp: $e');
			}
			onDone();
		}

		draw();
		stage.addEventListener(Event.ENTER_FRAME, tick);
	}

	/** Returns the number of bytes written, 0 if skipped, or -1 on failure. */
	static function copy(library:lime.utils.AssetLibrary, id:String):Float {
		final dest = root + id;
		// Never overwrite a user's mods; only the packaged base game is refreshed.
		if (id.startsWith("mods/") && FileSystem.exists(dest)) return 0;
		try {
			var source = library.getPath(id);
			if (source == null) source = id;
			final data = lime.utils.Bytes.fromFile(source);
			if (data == null) {
				AndroidLog.i('[cne-android] could not read packaged file $id');
				return -1;
			}
			final folder = Path.directory(dest);
			if (!FileSystem.exists(folder)) FileSystem.createDirectory(folder);
			File.saveBytes(dest, data);
			return data.length;
		} catch (e:Dynamic) {
			AndroidLog.i('[cne-android] could not copy $id: $e');
			return -1;
		}
	}
}
#end
