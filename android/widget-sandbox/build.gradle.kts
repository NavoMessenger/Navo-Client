// Build the unmodified, pinned official runtime with Navo's Android toolchain.
plugins {
    id("com.android.library")
    id("org.jetbrains.kotlin.android")
}
val upstream = file("../../.dart_tool/telegram-widget-sdk/packages/android/widget-sandbox")
android {
    namespace = "org.telegram.widgetsandbox"
    compileSdk = 36
    ndkVersion = "28.2.13676358"
    defaultConfig {
        minSdk = 26
        consumerProguardFiles(File(upstream, "consumer-rules.pro"))
        externalNativeBuild { cmake { arguments += "-DANDROID_STL=none" } }
        ndk { abiFilters += listOf("armeabi-v7a", "arm64-v8a", "x86_64") }
    }
    externalNativeBuild { cmake {
        path = File(upstream, "src/main/cpp/CMakeLists.txt")
        version = "3.31.6"
    } }
    sourceSets {
        getByName("main") {
            manifest.srcFile(File(upstream, "src/main/AndroidManifest.xml"))
            java.srcDir(File(upstream, "src/main/java"))
            assets.srcDir(File(upstream, "src/main/assets"))
        }
        getByName("test").java.srcDirs(File(upstream, "src/test/java"), File(upstream, "src/sharedTest/java"))
    }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
}
kotlin { compilerOptions { jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17) } }
dependencies {
    implementation(libs.androidx.core.ktx)
    implementation(libs.androidx.annotation)
    implementation(libs.androidx.webkit)
    testImplementation(libs.junit)
    testImplementation(libs.org.json)
}
tasks.withType<Test>().configureEach { workingDir = upstream }
