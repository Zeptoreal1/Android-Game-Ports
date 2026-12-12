package io.androidgameports.crash;

import android.app.Activity;
import android.app.Application;
import android.content.Intent;
import android.os.Build;
import android.os.Bundle;
import android.os.Process;

/**
 * Runs before the game's activity and native libraries load. If the game's
 * last run ended in a crash that has not been shown yet, it opens the crash
 * report screen (in its own process, so it survives the game) instead of the
 * game, so a tester without a computer can copy the log from the phone.
 */
public class CrashGuardApp extends Application {
	@Override
	public void onCreate() {
		super.onCreate();
		String processName = getApplicationInfo().processName;
		if (Build.VERSION.SDK_INT >= 28) processName = Application.getProcessName();
		if (processName == null || !processName.equals(getPackageName())) return; // report process

		final Thread.UncaughtExceptionHandler previous = Thread.getDefaultUncaughtExceptionHandler();
		Thread.setDefaultUncaughtExceptionHandler(new Thread.UncaughtExceptionHandler() {
			@Override
			public void uncaughtException(Thread thread, Throwable error) {
				CrashReport.saveJavaCrash(CrashGuardApp.this, thread, error);
				if (previous != null) previous.uncaughtException(thread, error);
			}
		});

		registerActivityLifecycleCallbacks(new ActivityLifecycleCallbacks() {
			private boolean checked = false;

			private void check(Activity activity) {
				if (checked || activity instanceof CrashReportActivity) return;
				checked = true;
				try {
					if (!CrashReport.hasUnseenCrash(CrashGuardApp.this)) return;
					activity.startActivity(new Intent(activity, CrashReportActivity.class));
					activity.finish();
					// Don't start the game underneath the report: it would crash again.
					Process.killProcess(Process.myPid());
				} catch (Throwable ignored) {
					// The reporter must never be the reason the game can't start.
				}
			}

			// Android 10+: before the game activity's onCreate, so before its native libraries load.
			@Override public void onActivityPreCreated(Activity activity, Bundle state) { check(activity); }
			@Override public void onActivityCreated(Activity activity, Bundle state) { check(activity); }
			@Override public void onActivityStarted(Activity activity) {}
			@Override public void onActivityResumed(Activity activity) {}
			@Override public void onActivityPaused(Activity activity) {}
			@Override public void onActivityStopped(Activity activity) {}
			@Override public void onActivitySaveInstanceState(Activity activity, Bundle state) {}
			@Override public void onActivityDestroyed(Activity activity) {}
		});
	}
}
