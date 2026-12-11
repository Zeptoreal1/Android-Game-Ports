package mobile;

#if android
/**
 * Writes to Android's logcat. Codename's own logger prints to stdout, which
 * Android discards, so engine logs and port markers are routed here instead.
 */
@:cppFileCode('#include <android/log.h>')
class AndroidLog {
	public static function i(message:String):Void {
		if (message == null) return;
		untyped __cpp__('__android_log_write(ANDROID_LOG_INFO, "CodenameEngine", {0}.utf8_str())', message);
	}
}
#end
