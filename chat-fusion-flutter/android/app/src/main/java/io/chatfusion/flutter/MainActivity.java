package io.chatfusion.flutter;

import android.os.Build;

import androidx.annotation.NonNull;

import io.flutter.embedding.android.FlutterActivity;
import io.flutter.embedding.engine.FlutterEngine;
import io.flutter.plugin.common.MethodChannel;

public class MainActivity extends FlutterActivity {
    @Override
    public void configureFlutterEngine(@NonNull FlutterEngine flutterEngine) {
        super.configureFlutterEngine(flutterEngine);
        new MethodChannel(flutterEngine.getDartExecutor().getBinaryMessenger(), "chatfusion/system")
                .setMethodCallHandler((call, result) -> {
                    if ("accent".equals(call.method)) {
                        // Material You: the wallpaper-derived accent (Android 12+).
                        if (Build.VERSION.SDK_INT >= 31) result.success(getColor(android.R.color.system_accent1_500));
                        else result.success(null);
                    } else result.notImplemented();
                });
    }
}
