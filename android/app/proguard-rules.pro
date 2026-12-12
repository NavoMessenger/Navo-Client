# Navo Release R8 rules.
# Flutter's Gradle plugin also supplies proguard-android-optimize.txt and its
# FlutterPlugin rule. Do not add blanket AndroidX/Kotlin/Flutter keep rules here.

# Full-mode R8 may otherwise remove metadata inspected by Kotlin/reflection-based
# libraries. These attributes do not keep otherwise unreachable application code.
-keepattributes RuntimeVisibleAnnotations,RuntimeInvisibleAnnotations,AnnotationDefault
-keepattributes Signature,InnerClasses,EnclosingMethod
-keep class kotlin.Metadata { *; }

# ntgcalls ships Java models and a WebRTC jar without consumer R8 rules. Native
# code resolves these classes, callbacks, fields and methods by their JVM names.
# Keep their ABI stable while still permitting method-body optimization.
-keep,allowoptimization class io.github.pytgcalls.** { *; }
-keep,allowoptimization class org.webrtc.** { *; }
-keep,allowoptimization class org.jni_zero.** { *; }

# The WebRTC JAR references this optional generated multiplexing bridge, but
# ntgcalls does not package it and its native library does not use that Java
# call path. Suppress this one known missing type only; all other missing-class
# diagnostics remain fatal.
-dontwarn org.jni_zero.JniZeroJni

# FVP exports name-based JNI symbols and registers its platform/video-view types
# through Flutter. Preserve that small Java bridge; media/native libraries remain
# outside R8 and are unaffected by these rules.
-keep,allowoptimization class com.mediadevkit.fvp.** { *; }

# WorkManager 2.7.0 currently arrives transitively through Google Mobile Ads
# and uses Room 2.2.5. Room creates generated database implementations by
# class name and then invokes their no-argument constructor reflectively. Its
# old consumer rule keeps the class name only, so R8 full mode can remove the
# constructor and crash in InitializationProvider before Flutter starts.
# Keep only the reflected Room database ABI; method bodies remain optimizable.
-keep,allowoptimization class * extends androidx.room.RoomDatabase {
    public <init>();
}

# Preserve application-owned JNI entry points (currently the native log filter)
# together with descriptor types, without keeping unrelated application classes.
-keepclasseswithmembernames,includedescriptorclasses class im.navo.app.** {
    native <methods>;
}

# QuickJS registers the complete native method table in JNI_OnLoad, including
# bytecode helpers unused by the product's Kotlin paths. Keep this narrow ABI
# intact; keepclassmembers/native names alone still allows R8 to remove methods.
-keep class org.telegram.widgetsandbox.QuickJSContext { *; }
