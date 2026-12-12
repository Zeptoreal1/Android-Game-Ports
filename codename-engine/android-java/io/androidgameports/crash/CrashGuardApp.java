package io.androidgameports.crash;

import android.app.Activity;
import android.app.Application;
import android.content.Intent;
import android.os.Build;
import android.os.Bundle;
import android.os.Process;

import java.io.File;

/**
 * Runs before the game's activity and native libraries load.
 *
 * Every run of the game records its live logcat to a file and a heartbeat, so
 * a crash leaves evidence whatever Android calls the exit. If the previous run
 * died within a few seconds of starting (or Android recorded a crash), the next
 * launch opens the crash report screen, in its own process, instead of the game,
 * so a tester without a computer can copy the log from the phone.
 */
public class CrashGuardApp extends Application {
	private static long runStart;

	@Override
	public void onCreate() {
		super.onCreate();
		String processName = getApplicationInfo().processName;
		if (Build.VERSION.SDK_INT >= 28) processName = Application.getProcessName();
		if (processName == null || !processName.equals(getPackageName())) return; // report process

		final long pendingRun;
		long pending = 0;
		try {
			pending = CrashReport.pendingRun(this);
		} catch (Throwable ignored) {}
		pendingRun = pending;

		try {
			runStart = System.currentTimeMillis();
			CrashReport.startRun(this, runStart);
		} catch (Throwable ignored) {}

		final Thread.UncaughtExceptionHandler previous = Thread.getDefaultUncaughtExceptionHandler();
		Thread.setDefaultUncaughtExceptionHandler(new Thread.UncaughtExceptionHandler() {
			@Override
			public void uncaughtException(Thread thread, Throwable error) {
				try { CrashReport.saveJavaCrash(CrashGuardApp.this, thread, error); } catch (Throwable ignored) {}
				if (previous != null) previous.uncaughtException(thread, error);
			}
		});

		registerActivityLifecycleCallbacks(new ActivityLifecycleCallbacks() {
			private boolean checked = false;

			private void check(Activity activity) {
				if (activity instanceof CrashReportActivity) return;
				HighRefresh.apply(activity);
				if (checked || pendingRun == 0) return;
				checked = true;
				try {
					// This run only shows the report: don't count it as a crash next time.
					CrashReport.markGuarded(CrashGuardApp.this, runStart);
					Intent intent = new Intent(activity, CrashReportActivity.class);
					intent.putExtra(CrashReportActivity.EXTRA_RUN, pendingRun);
					activity.startActivity(intent);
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
