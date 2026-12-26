# DaoStream Android Release R8 / ProGuard Rules

# Keep Flutter embedding & MainActivity NIP-55 channel
-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.** { *; }
-keep class io.flutter.util.** { *; }
-keep class io.flutter.view.** { *; }
-keep class io.flutter.embedding.** { *; }
-keep class org.daostream.app.MainActivity { *; }
-dontwarn com.google.android.play.core.**

# Keep flutter_secure_storage / Google Tink / AndroidX Security Crypto classes
-keep class com.it_nomads.fluttersecurestorage.** { *; }
-keep class androidx.security.crypto.** { *; }
-keep class com.google.crypto.tink.** { *; }
-dontwarn com.google.crypto.tink.**

# Keep sqlite3_flutter_libs native JNI bindings
-keep class eu.simonbinder.sqlite3_flutter_libs.** { *; }

# Keep file_picker & url_launcher plugins
-keep class com.mr.flutter.plugin.filepicker.** { *; }
-keep class io.flutter.plugins.urllauncher.** { *; }

# Keep Start.io (StartApp) SDK classes for release R8 minification
-keep class com.startapp.** { *; }
-dontwarn com.startapp.**
-keepattributes Exceptions, InnerClasses, Signature, Deprecated, SourceFile, LineNumberTable, *Annotation*, EnclosingMethod

# Keep Unity Ads SDK classes for release R8 minification
-keep class com.unity3d.** { *; }
-dontwarn com.unity3d.**

# Keep Media3 / ExoPlayer classes used by video_player
-keep class androidx.media3.** { *; }
-dontwarn androidx.media3.**

# Silence JVM-only StAX references inside transitive Apache Tika utilities
-dontwarn javax.xml.stream.**
-dontwarn org.apache.tika.**
