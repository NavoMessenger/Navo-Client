import java.io.FileInputStream
import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
    id("com.google.gms.google-services")
}

// Navo release signing. Credentials live in android/key.properties
// (git-ignored). Store / production uploads must set NAVO_REQUIRE_RELEASE_SIGNING=1
// so a missing keystore fails the build instead of silently using debug signing.
// Local CI / fresh clones can omit the env var to keep a debug-signed release APK.
val keystorePropertiesFile = rootProject.file("key.properties")
val keystoreProperties = Properties()
if (keystorePropertiesFile.exists()) {
    keystoreProperties.load(FileInputStream(keystorePropertiesFile))
}
val requireReleaseSigning =
    providers.environmentVariable("NAVO_REQUIRE_RELEASE_SIGNING").orNull == "1"
val bundleAbis = providers.gradleProperty("navo-bundle-abis").orNull

val playBundle = bundleAbis != null || gradle.startParameter.taskNames.any {
    it.substringAfterLast(':').startsWith("bundle", ignoreCase = true)
}

android {
    sourceSets.getByName("main").java.srcDir(if (playBundle) "src/play/kotlin" else "src/direct/kotlin")
    if (playBundle) sourceSets.getByName("release").manifest.srcFile("src/play/AndroidManifest.xml")
    namespace = "im.navo.app"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    // FVP and FFmpegKit ship the shared NDK runtime. Package a single
    // copy per ABI so both native modules resolve the same C++ symbols.
    packaging {
        jniLibs.pickFirsts += "lib/*/libc++_shared.so"
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
        isCoreLibraryDesugaringEnabled = true
    }

    defaultConfig {
        applicationId = "im.navo.app"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        // TDLib (tdjson) needs API 21+. jniLibs/<abi>/libtdjson.so is bundled
        // automatically by the Android Gradle plugin (see scripts/build-tdjson-android.sh).
        minSdk = maxOf(23, flutter.minSdkVersion)
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        if (bundleAbis != null) {
            // Match the AAB's Flutter targets so dependencies can't add a partial ABI.
            ndk {
                abiFilters.clear()
                abiFilters.addAll(bundleAbis.split(','))
            }
        }
        // Custom Application silences noisy Google Mobile Ads log tags.
        manifestPlaceholders["applicationName"] = "im.navo.app.NavoApplication"
        externalNativeBuild {
            cmake {
                cppFlags += "-std=c++17"
            }
        }
    }

    externalNativeBuild {
        cmake {
            path = file("src/main/cpp/CMakeLists.txt")
        }
    }

    sourceSets {
        getByName("main") {
            // Flutter owns src/main/assets during builds; keep this stable source
            // for Android Developer Verification while packaging it as an APK asset.
            assets.srcDir("src/developerVerification/assets")
        }
    }

    packaging {
        jniLibs {
            // The APK is distributed directly from CI. Store native libraries
            // compressed so the arm64 APK is small enough for Telegram upload;
            // Android will extract them at install time.
            useLegacyPackaging = true
        }
    }

    signingConfigs {
        if (keystorePropertiesFile.exists()) {
            create("release") {
                keyAlias = keystoreProperties["keyAlias"] as String
                keyPassword = keystoreProperties["keyPassword"] as String
                storeFile = file(keystoreProperties["storeFile"] as String)
                storePassword = keystoreProperties["storePassword"] as String
            }
        }
    }

    buildTypes {
        release {
            // Signed with the Navo release key when android/key.properties
            // is present; otherwise debug-signed so CI / fresh clones still build
            // unless NAVO_REQUIRE_RELEASE_SIGNING=1 (store upload builds).
            if (!keystorePropertiesFile.exists() && requireReleaseSigning) {
                throw GradleException(
                    "NAVO_REQUIRE_RELEASE_SIGNING=1 but android/key.properties is missing. " +
                        "Create key.properties for store release builds.",
                )
            }
            signingConfig = if (keystorePropertiesFile.exists()) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
            }
            // Keep Release optimized. JNI-facing packages are protected by the
            // narrow rules in proguard-rules.pro; the rest of the Android bytecode
            // remains eligible for shrinking, optimization and obfuscation.
            isMinifyEnabled = true
            isShrinkResources = true
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}

dependencies {
    implementation("androidx.browser:browser:1.9.0")
    if (playBundle) implementation("com.google.android.play:app-update:2.1.0")
    implementation(project(":telegram-widget-sandbox"))
    implementation("androidx.webkit:webkit:1.14.0")
    testImplementation("junit:junit:4.13.2")
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.5")
    // Queried explicitly before Firebase Messaging token work so devices
    // without usable GMS fall back to the existing local-notification path.
    implementation("com.google.android.gms:play-services-base:18.7.2")
    // ntgcalls — a from-scratch C++ Telegram-calls engine (WebRTC + opus + libvpx
    // statically bundled inside a self-contained libntgcalls.so per ABI). This is
    // the real media transport behind the CallMediaEngine seam; CallMediaPlugin
    // drives its 1:1 P2P API from the TDLib callStateReady payload.
    val navoNtgcalls = file("libs/ntgcalls-2.2.5-navo.aar")
    check(navoNtgcalls.exists()) {
        "Patched ntgcalls missing. Run scripts/build-ntgcalls-android.sh before packaging."
    }
    implementation(files(navoNtgcalls))
    implementation("com.google.mlkit:language-id:17.0.6")
    implementation("com.google.mlkit:translate:17.0.3")
}
