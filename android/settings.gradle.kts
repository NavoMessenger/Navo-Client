pluginManagement {
    val flutterSdkPath =
        run {
            val properties = java.util.Properties()
            file("local.properties").inputStream().use { properties.load(it) }
            val flutterSdkPath = properties.getProperty("flutter.sdk")
            require(flutterSdkPath != null) { "flutter.sdk not set in local.properties" }
            flutterSdkPath
        }

    includeBuild("$flutterSdkPath/packages/flutter_tools/gradle")

    repositories {
        google()
        mavenCentral()
        gradlePluginPortal()
    }
}

plugins {
    id("dev.flutter.flutter-plugin-loader") version "1.0.0"
    id("com.android.application") version "9.0.1" apply false
    id("com.google.gms.google-services") version "4.4.4" apply false
    id("org.jetbrains.kotlin.android") version "2.3.20" apply false
}

include(":app")

// Download the official pinned SDK into build cache. This works even when
// the parent repository has no widget-sandbox submodule registration.
val widgetManifest = java.util.Properties().apply {
    file("../native/widget/sdk.properties").inputStream().use { load(it) }
}
val widgetRevision = widgetManifest.getProperty("revision")
check(widgetRevision != null && widgetRevision.matches(Regex("[0-9a-f]{40}"))) {
    "Invalid Widget SDK revision in native/widget/sdk.properties"
}
val widgetSdk = file("../.dart_tool/telegram-widget-sdk")
fun widgetGit(vararg arguments: String): String {
    val command = listOf("git") + arguments
    val process = ProcessBuilder(command).redirectErrorStream(true).start()
    val output = process.inputStream.bufferedReader().use { it.readText() }
    check(process.waitFor() == 0) {
        "Widget SDK preparation failed: ${command.joinToString(" ")}\n$output"
    }
    return output.trim()
}
if (!File(widgetSdk, ".git").exists()) {
    widgetSdk.parentFile.mkdirs()
    widgetGit("clone", "--no-checkout", widgetManifest.getProperty("repository"), widgetSdk.absolutePath)
}
// Fetch only when the requested revision isn't already in the object cache.
val hasRevision = ProcessBuilder("git", "-C", widgetSdk.absolutePath,
    "cat-file", "-e", "$widgetRevision^{commit}").redirectErrorStream(true).start()
hasRevision.inputStream.use { it.readBytes() }
if (hasRevision.waitFor() != 0) {
    widgetGit("-C", widgetSdk.absolutePath, "fetch", "--depth", "1", "origin", widgetRevision)
}
if (!File(widgetSdk, "Package.swift").isFile ||
    widgetGit("-C", widgetSdk.absolutePath, "rev-parse", "HEAD") != widgetRevision) {
    widgetGit("-C", widgetSdk.absolutePath, "checkout", "--detach", widgetRevision)
}
widgetGit("-C", widgetSdk.absolutePath, "submodule", "update", "--init", "--recursive", "--depth", "1")
check(File(widgetSdk, "packages/ios/Sources/CQuickJS/quickjs/quickjs.c").isFile) {
    "Widget SDK QuickJS sources are missing under $widgetSdk"
}

// Official Telegram widget sandbox, pinned by the git submodule revision.
include(":telegram-widget-sandbox")
project(":telegram-widget-sandbox").projectDir = file("widget-sandbox")
dependencyResolutionManagement {
    versionCatalogs {
        create("libs") {
            from(files(File(widgetSdk, "packages/android/gradle/libs.versions.toml")))
            // Use the app's toolchain; the sandbox sources/assets stay pinned.
            version("agp", "9.0.1")
            version("kotlin", "2.3.20")
        }
    }
}
