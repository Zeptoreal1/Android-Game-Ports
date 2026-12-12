package io.androidgameports.crash;

import android.app.Activity;
import android.content.ClipData;
import android.content.ClipboardManager;
import android.content.Context;
import android.content.Intent;
import android.graphics.Typeface;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.os.Process;
import android.view.ViewGroup;
import android.widget.Button;
import android.widget.HorizontalScrollView;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;
import android.widget.Toast;

import java.io.File;

/**
 * Shows the last crash with buttons to copy or share it. Runs in its own
 * process (":crashreport") so the game process can be stopped underneath it.
 */
public class CrashReportActivity extends Activity {
	static final String EXTRA_RUN = "io.androidgameports.crash.RUN";
	// The clipboard and share sheet go through Android's binder, which limits size.
	private static final int SHARE_LIMIT = 150000;

	private String report = "";
	private TextView body;

	@Override
	protected void onCreate(Bundle state) {
		super.onCreate(state);
		int pad = (int) (12 * getResources().getDisplayMetrics().density);

		LinearLayout root = new LinearLayout(this);
		root.setOrientation(LinearLayout.VERTICAL);
		root.setPadding(pad, pad, pad, pad);

		TextView title = new TextView(this);
		title.setText("The game closed unexpectedly last time.\nTap \"Copy report\" and paste it to whoever is helping you fix it.");
		title.setTextSize(16);
		root.addView(title);

		LinearLayout buttons = new LinearLayout(this);
		buttons.setOrientation(LinearLayout.HORIZONTAL);
		buttons.addView(button("Copy report", new Runnable() { public void run() { copy(); } }));
		buttons.addView(button("Share", new Runnable() { public void run() { share(); } }));
		buttons.addView(button("Start game", new Runnable() { public void run() { startGame(); } }));
		root.addView(buttons);

		body = new TextView(this);
		body.setTypeface(Typeface.MONOSPACE);
		body.setTextSize(10);
		body.setTextIsSelectable(true);
		body.setText("Collecting the crash log...");
		HorizontalScrollView wide = new HorizontalScrollView(this);
		wide.addView(body);
		ScrollView scroll = new ScrollView(this);
		scroll.addView(wide);
		root.addView(scroll, new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f));
		setContentView(root);

		try {
			CrashReport.markReported(this, getIntent().getLongExtra(EXTRA_RUN, 0));
		} catch (Throwable ignored) {}
		final Handler main = new Handler(Looper.getMainLooper());
		new Thread(new Runnable() {
			public void run() {
				String built;
				try {
					built = CrashReport.build(CrashReportActivity.this);
				} catch (Throwable e) {
					built = "Could not collect the whole report: " + e;
				}
				final String text = built;
				File where;
				try {
					where = CrashReport.save(CrashReportActivity.this, text);
				} catch (Throwable e) {
					where = null;
				}
				final File saved = where;
				main.post(new Runnable() {
					public void run() {
						report = text;
						String where = saved == null ? "" : "Also saved to " + saved.getAbsolutePath() + "\n\n";
						// A TextView with megabytes of text is slow; the full text is in the file and the copy.
						body.setText(where + (text.length() > 60000 ? text.substring(0, 60000) + "\n(... see the copied report for the rest)" : text));
					}
				});
			}
		}).start();
	}

	private Button button(String label, final Runnable action) {
		Button b = new Button(this);
		b.setText(label);
		b.setAllCaps(false);
		b.setOnClickListener(new android.view.View.OnClickListener() {
			public void onClick(android.view.View v) { action.run(); }
		});
		return b;
	}

	/** Keeps the start (summary and backtrace) and the end (last log lines) when the report is too long. */
	private String shareable() {
		if (report.length() <= SHARE_LIMIT) return report;
		int head = SHARE_LIMIT / 3;
		return report.substring(0, head) + "\n\n(... middle of the log cut to fit ...)\n\n"
			+ report.substring(report.length() - (SHARE_LIMIT - head));
	}

	private void copy() {
		if (report.isEmpty()) { toast("Still collecting, try again in a second."); return; }
		ClipboardManager clipboard = (ClipboardManager) getSystemService(Context.CLIPBOARD_SERVICE);
		clipboard.setPrimaryClip(ClipData.newPlainText("Codename Engine crash report", shareable()));
		toast("Crash report copied.");
	}

	private void share() {
		if (report.isEmpty()) { toast("Still collecting, try again in a second."); return; }
		Intent send = new Intent(Intent.ACTION_SEND);
		send.setType("text/plain");
		send.putExtra(Intent.EXTRA_SUBJECT, "Codename Engine crash report");
		send.putExtra(Intent.EXTRA_TEXT, shareable());
		startActivity(Intent.createChooser(send, "Share crash report"));
	}

	private void startGame() {
		Intent launch = getPackageManager().getLaunchIntentForPackage(getPackageName());
		if (launch != null) {
			launch.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_CLEAR_TASK);
			startActivity(launch);
		}
		finish();
		Process.killProcess(Process.myPid());
	}

	private void toast(String text) {
		Toast.makeText(this, text, Toast.LENGTH_SHORT).show();
	}
}
