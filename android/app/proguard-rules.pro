# v2.0: R8 rules for NeonDL. The Flutter Gradle plugin already contributes the
# engine's default rules; these keep the parts of the app and plugins that are
# reached only reflectively.

# Keep our method-channel surface (names referenced from Dart as strings).
-keep class com.neondl.neondl.** { *; }

# flutter_foreground_task and the notification service are looked up by name
# from the manifest and the plugin.
-keep class com.pravera.flutter_foreground_task.** { *; }

# Home-screen widget provider / boot receiver / quick-settings tiles are
# instantiated by name from AndroidManifest.xml.
-keep class * extends android.appwidget.AppWidgetProvider { *; }
-keep class * extends android.content.BroadcastReceiver { *; }
-keep class * extends android.service.quicksettings.TileService { *; }

# FileProvider (androidx) + its XML paths.
-keep class androidx.core.content.FileProvider { *; }

# Keystore crypto (Crypto.kt) — reflection-free but tiny and safety-critical.
-keep class com.neondl.neondl.Crypto { *; }

# Generic keeps that keep crash reports readable.
-keepattributes SourceFile,LineNumberTable
-renamesourcefileattribute SourceFile
