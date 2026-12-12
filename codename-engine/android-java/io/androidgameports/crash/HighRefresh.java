package io.androidgameports.crash;

import android.app.Activity;
import android.content.Context;
import android.hardware.display.DisplayManager;
import android.os.Build;
import android.view.Display;
import android.view.WindowManager;

/**
 * Asks Android for the screen's fastest refresh rate (90/120 Hz phones run games
 * at 60 Hz unless the window asks), and tells the game what that rate is so its
 * frame rate can follow ("Auto Framerate" in Options > Mobile).
 */
public final class HighRefresh {
	private static int maxRate = 0;

	private HighRefresh() {}

	private static Display.Mode fastest(Display display) {
		Display.Mode current = display.getMode();
		Display.Mode best = current;
		for (Display.Mode mode : display.getSupportedModes()) {
			if (mode.getPhysicalWidth() != current.getPhysicalWidth() || mode.getPhysicalHeight() != current.getPhysicalHeight()) continue;
			if (mode.getRefreshRate() > best.getRefreshRate() + 0.5f) best = mode;
		}
		return best;
	}

	/** Called for the game activity before it draws anything. */
	static void apply(Activity activity) {
		if (Build.VERSION.SDK_INT < 23) return;
		try {
			Display display = activity.getWindowManager().getDefaultDisplay();
			Display.Mode best = fastest(display);
			WindowManager.LayoutParams params = activity.getWindow().getAttributes();
			params.preferredDisplayModeId = best.getModeId();
			activity.getWindow().setAttributes(params);
			maxRate = Math.round(best.getRefreshRate());
		} catch (Throwable ignored) {}
	}

	/** The fastest refresh rate of the screen in Hz (60 when unknown). Called from Haxe through JNI. */
	public static int maxRefreshRate() {
		if (maxRate > 0) return maxRate;
		try {
			if (Build.VERSION.SDK_INT >= 23 && org.haxe.extension.Extension.mainContext != null) {
				DisplayManager dm = (DisplayManager) org.haxe.extension.Extension.mainContext.getSystemService(Context.DISPLAY_SERVICE);
				Display display = dm.getDisplay(Display.DEFAULT_DISPLAY);
				if (display != null) maxRate = Math.round(fastest(display).getRefreshRate());
			}
		} catch (Throwable ignored) {}
		return maxRate > 0 ? maxRate : 60;
	}
}
