# Dart calls NativeBridge methods by name (reflection); keep the app's classes and Shizuku's.
-keep class io.chatfusion.flutter.** { *; }
-keep class rikka.shizuku.** { *; }
-keep class moe.shizuku.** { *; }
-dontwarn rikka.**
-dontwarn moe.shizuku.**
