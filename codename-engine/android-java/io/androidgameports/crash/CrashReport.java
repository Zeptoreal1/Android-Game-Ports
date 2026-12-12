package io.androidgameports.crash;

import android.app.ActivityManager;
import android.app.ApplicationExitInfo;
import android.content.Context;
import android.content.pm.PackageInfo;
import android.os.Build;

import java.io.BufferedReader;
import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.InputStream;
import java.io.InputStreamReader;
import java.io.PrintWriter;
import java.io.StringWriter;
import java.nio.charset.StandardCharsets;
import java.text.SimpleDateFormat;
import java.util.ArrayList;
import java.util.Date;
import java.util.List;
import java.util.Locale;

/** Collects what Android kept about the game's last run: exit reason, native backtrace and logcat. */
// Every API 30+ call below is behind a Build.VERSION check.
@android.annotation.TargetApi(31)
final class CrashReport {
	private static final String SEEN_FILE = "crash-report-seen.txt";
	private static final String JAVA_CRASH_FILE = "java-crash.txt";
	private static final int LOG_LINES = 1500;

	private CrashReport() {}

	// ---------------------------------------------------------------- state

	private static final String RUN_START = "run-start.txt";      // when the last run of the game started
	private static final String RUN_ALIVE = "run-alive.txt";      // its last heartbeat
	private static final String RUN_GUARDED = "run-guarded.txt";  // a run that only opened the report
	private static final String RUN_REPORTED = "run-reported.txt"; // the run whose crash was last reported
	private static final String GAME_LOG = "game-log.txt";
	private static final String PREVIOUS_LOG = "previous-game-log.txt";
	/** A run that ends sooner than this after starting counts as a crash, whatever the exit reason. */
	private static final long QUICK_DEATH_MS = 30000;

	/** The start time of the previous run if it crashed and wasn't reported yet, else 0. */
	static long pendingRun(Context context) {
		File dir = context.getFilesDir();
		long start = readLong(new File(dir, RUN_START));
		long alive = readLong(new File(dir, RUN_ALIVE));
		long guarded = readLong(new File(dir, RUN_GUARDED));
		long reported = readLong(new File(dir, RUN_REPORTED));
		if (start == 0 || start == guarded || start == reported) return 0;
		if (alive - start < QUICK_DEATH_MS) return start;
		long seen = readSeen(context);
		ApplicationExitInfo exit = newestCrash(context);
		if (exit != null && exit.getTimestamp() > seen && exit.getTimestamp() > start) return start;
		File java = new File(dir, JAVA_CRASH_FILE);
		if (java.exists() && java.lastModified() > seen && java.lastModified() > start) return start;
		return 0;
	}

	/** Records this run's start, keeps a heartbeat, and writes its live log to a file. */
	static void startRun(final Context context, long start) {
		final File dir = context.getFilesDir();
		writeFile(new File(dir, RUN_START), Long.toString(start));
		writeFile(new File(dir, RUN_ALIVE), Long.toString(start));
		Thread heartbeat = new Thread(new Runnable() {
			public void run() {
				while (true) {
					try { Thread.sleep(2000); } catch (InterruptedException e) { return; }
					writeFile(new File(dir, RUN_ALIVE), Long.toString(System.currentTimeMillis()));
				}
			}
		}, "crash-guard-heartbeat");
		heartbeat.setDaemon(true);
		heartbeat.start();

		File logDir = logDir(context);
		if (logDir == null) return;
		File log = new File(logDir, GAME_LOG), previous = new File(logDir, PREVIOUS_LOG);
		if (log.exists()) { previous.delete(); log.renameTo(previous); }
		try {
			// Only this app's own log lines are readable, which is all that's needed. logcat writes
			// as lines arrive, so the file keeps the last lines before a crash.
			new ProcessBuilder("logcat", "-v", "threadtime", "-T", "1", "-f", log.getAbsolutePath()).start();
		} catch (Throwable ignored) {}
	}

	static void markGuarded(Context context, long start) {
		writeFile(new File(context.getFilesDir(), RUN_GUARDED), Long.toString(start));
	}

	static void markReported(Context context, long run) {
		writeFile(new File(context.getFilesDir(), RUN_REPORTED), Long.toString(run));
		markSeen(context);
	}

	private static File logDir(Context context) {
		try {
			File[] dirs = context.getExternalMediaDirs();
			File dir = dirs != null && dirs.length > 0 && dirs[0] != null ? dirs[0] : context.getExternalFilesDir(null);
			if (dir == null) dir = context.getFilesDir();
			dir.mkdirs();
			return dir;
		} catch (Throwable e) {
			return context.getFilesDir();
		}
	}

	private static long readLong(File file) {
		try {
			return Long.parseLong(readFile(file).trim());
		} catch (Throwable e) {
			return 0;
		}
	}

	static void markSeen(Context context) {
		writeFile(new File(context.getFilesDir(), SEEN_FILE), Long.toString(System.currentTimeMillis()));
	}

	private static long readSeen(Context context) {
		try {
			return Long.parseLong(readFile(new File(context.getFilesDir(), SEEN_FILE)).trim());
		} catch (Throwable e) {
			return 0;
		}
	}

	static void saveJavaCrash(Context context, Thread thread, Throwable error) {
		StringWriter text = new StringWriter();
		PrintWriter out = new PrintWriter(text);
		out.println(time(System.currentTimeMillis()) + " uncaught Java exception in thread \"" + thread.getName() + "\"");
		error.printStackTrace(out);
		out.flush();
		writeFile(new File(context.getFilesDir(), JAVA_CRASH_FILE), text.toString());
	}

	// ---------------------------------------------------------------- exit info

	private static boolean isCrash(ApplicationExitInfo exit) {
		switch (exit.getReason()) {
			case ApplicationExitInfo.REASON_CRASH:
			case ApplicationExitInfo.REASON_CRASH_NATIVE:
			case ApplicationExitInfo.REASON_ANR:
			case ApplicationExitInfo.REASON_LOW_MEMORY:
			case ApplicationExitInfo.REASON_INITIALIZATION_FAILURE:
			case ApplicationExitInfo.REASON_EXCESSIVE_RESOURCE_USAGE:
				return true;
			case ApplicationExitInfo.REASON_EXIT_SELF:
				return exit.getStatus() != 0;
			default:
				return false; // includes SIGNALED: the reporter itself stops the game that way
		}
	}

	private static List<ApplicationExitInfo> exits(Context context) {
		List<ApplicationExitInfo> result = new ArrayList<>();
		if (Build.VERSION.SDK_INT < 30) return result;
		try {
			ActivityManager am = (ActivityManager) context.getSystemService(Context.ACTIVITY_SERVICE);
			for (ApplicationExitInfo exit : am.getHistoricalProcessExitReasons(context.getPackageName(), 0, 8))
				if (context.getPackageName().equals(exit.getProcessName())) result.add(exit);
		} catch (Throwable ignored) {}
		return result;
	}

	private static ApplicationExitInfo newestCrash(Context context) {
		for (ApplicationExitInfo exit : exits(context)) // newest first
			if (isCrash(exit)) return exit;
		return null;
	}

	private static String reasonName(int reason) {
		switch (reason) {
			case 1: return "EXIT_SELF";
			case 2: return "SIGNALED";
			case 3: return "LOW_MEMORY (Android ran out of memory and closed the game)";
			case 4: return "CRASH (Java exception)";
			case 5: return "CRASH_NATIVE (native crash)";
			case 6: return "ANR (game froze)";
			case 7: return "INITIALIZATION_FAILURE";
			case 8: return "PERMISSION_CHANGE";
			case 9: return "EXCESSIVE_RESOURCE_USAGE";
			case 10: return "USER_REQUESTED";
			case 11: return "USER_STOPPED";
			case 12: return "DEPENDENCY_DIED";
			case 13: return "OTHER";
			default: return "reason " + reason;
		}
	}

	// ---------------------------------------------------------------- report

	static String build(Context context) {
		StringBuilder r = new StringBuilder();
		r.append("=== Codename Engine Android crash report ===\n");
		try {
			PackageInfo info = context.getPackageManager().getPackageInfo(context.getPackageName(), 0);
			r.append("app: ").append(context.getPackageName()).append(' ').append(info.versionName)
				.append(" (installed ").append(time(info.lastUpdateTime)).append(")\n");
		} catch (Throwable ignored) {}
		r.append("device: ").append(Build.MANUFACTURER).append(' ').append(Build.MODEL)
			.append(", Android ").append(Build.VERSION.RELEASE).append(" (API ").append(Build.VERSION.SDK_INT).append(")")
			.append(", ").append(java.util.Arrays.toString(Build.SUPPORTED_ABIS)).append('\n');
		r.append("report made: ").append(time(System.currentTimeMillis())).append("\n\n");

		List<ApplicationExitInfo> exits = exits(context);
		if (Build.VERSION.SDK_INT < 30) r.append("(Android older than 11 keeps no exit reasons.)\n\n");
		r.append("--- last exits of the game (newest first) ---\n");
		for (ApplicationExitInfo exit : exits) {
			r.append(time(exit.getTimestamp())).append("  ").append(reasonName(exit.getReason()))
				.append("  status=").append(exit.getStatus())
				.append("  pss=").append(exit.getPss() / 1024).append("MB rss=").append(exit.getRss() / 1024).append("MB");
			if (exit.getDescription() != null) r.append("  \"").append(exit.getDescription()).append('"');
			r.append('\n');
		}
		r.append('\n');

		ApplicationExitInfo crash = null;
		for (ApplicationExitInfo exit : exits) if (isCrash(exit)) { crash = exit; break; }
		if (crash != null && Build.VERSION.SDK_INT >= 31) {
			try (InputStream trace = crash.getTraceInputStream()) {
				if (trace != null) {
					byte[] bytes = readAll(trace);
					if (crash.getReason() == ApplicationExitInfo.REASON_CRASH_NATIVE) {
						r.append("--- native crash (from Android's tombstone) ---\n");
						r.append(Tombstone.describe(bytes)).append('\n');
					} else {
						r.append("--- trace ---\n");
						r.append(tail(new String(bytes, StandardCharsets.UTF_8), 400)).append("\n\n");
					}
				}
			} catch (Throwable e) {
				r.append("(could not read the crash trace: ").append(e).append(")\n\n");
			}
		}

		File java = new File(context.getFilesDir(), JAVA_CRASH_FILE);
		if (java.exists()) r.append("--- last Java exception ---\n").append(tail(readFile(java), 120)).append("\n\n");

		File liveLog = new File(logDir(context), PREVIOUS_LOG);
		if (liveLog.exists())
			r.append("--- live log of the run that crashed (last ").append(LOG_LINES).append(" lines) ---\n")
				.append(tail(readFile(liveLog), LOG_LINES)).append("\n\n");
		else
			r.append("(no live log of the run that crashed was found)\n\n");

		r.append("--- crash log ---\n").append(run("logcat", "-d", "-v", "threadtime", "-b", "crash")).append('\n');
		r.append("--- system log buffer (last ").append(LOG_LINES).append(" lines) ---\n")
			.append(run("logcat", "-d", "-v", "threadtime", "-b", "main", "-b", "system", "-t", Integer.toString(LOG_LINES)));
		return r.toString();
	}

	/**
	 * Saves the report where a file manager can see it: Internal storage/CodenameEngine/logs/
	 * when the game has "All files access", and Android/media/<package>/ always.
	 */
	static File save(Context context, String report) {
		File shown = null;
		try {
			File pub = new File(android.os.Environment.getExternalStorageDirectory(), "CodenameEngine/logs");
			pub.mkdirs();
			File file = new File(pub, "crash-report.txt");
			if (writeFile(file, report)) shown = file;
		} catch (Throwable ignored) {}
		try {
			File file = new File(logDir(context), "crash-report.txt");
			if (writeFile(file, report) && shown == null) shown = file;
		} catch (Throwable ignored) {}
		return shown;
	}

	// ---------------------------------------------------------------- helpers

	static String time(long millis) {
		return new SimpleDateFormat("yyyy-MM-dd HH:mm:ss", Locale.US).format(new Date(millis));
	}

	private static String run(String... command) {
		try {
			java.lang.Process process = new ProcessBuilder(command).redirectErrorStream(true).start();
			StringBuilder out = new StringBuilder();
			try (BufferedReader reader = new BufferedReader(new InputStreamReader(process.getInputStream(), StandardCharsets.UTF_8))) {
				String line;
				while ((line = reader.readLine()) != null) out.append(line).append('\n');
			}
			process.waitFor();
			return out.toString();
		} catch (Throwable e) {
			return "(could not run " + command[0] + ": " + e + ")\n";
		}
	}

	private static String tail(String text, int lines) {
		String[] all = text.split("\n");
		if (all.length <= lines) return text;
		StringBuilder out = new StringBuilder("(... " + (all.length - lines) + " earlier lines cut)\n");
		for (int i = all.length - lines; i < all.length; i++) out.append(all[i]).append('\n');
		return out.toString();
	}

	private static byte[] readAll(InputStream in) throws java.io.IOException {
		ByteArrayOutputStream out = new ByteArrayOutputStream();
		byte[] buffer = new byte[16384];
		int n;
		while ((n = in.read(buffer)) > 0) out.write(buffer, 0, n);
		return out.toByteArray();
	}

	private static String readFile(File file) {
		try (FileInputStream in = new FileInputStream(file)) {
			return new String(readAll(in), StandardCharsets.UTF_8);
		} catch (Throwable e) {
			return "";
		}
	}

	private static boolean writeFile(File file, String text) {
		try (FileOutputStream out = new FileOutputStream(file)) {
			out.write(text.getBytes(StandardCharsets.UTF_8));
			return true;
		} catch (Throwable ignored) {
			return false;
		}
	}
}
