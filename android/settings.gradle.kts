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

// flutter_inappwebview_android 1.1.3 still references an R8 template removed
// in AGP 9. Stage only this module in the project cache. Shared pub packages
// must stay untouched for other Flutter projects.
findProject(":flutter_inappwebview_android")?.let { plugin ->
    val source = plugin.projectDir
    val script = File(source, "build.gradle")
    if (script.isFile && script.readText().contains("proguard-android.txt")) {
        val local = file("../.dart_tool/navo-android-plugins/${plugin.name}")
        local.mkdirs()
        val target = File(local, "build.gradle")
        val updated = script.readText().replace("proguard-android.txt", "proguard-android-optimize.txt")
        if (!target.isFile || target.readText() != updated) target.writeText(updated)
        val files = (File(source, "src").walkTopDown().filter { it.isFile } +
            File(source, "proguard-rules.pro")).associateBy { it.relativeTo(source) }
        File(local, "src").walkBottomUp().filter { it.isFile && it.relativeTo(local) !in files }
            .forEach { it.delete() }
        for ((relative, input) in files) {
            val copy = File(local, relative.path)
            if (!copy.isFile || java.nio.file.Files.mismatch(input.toPath(), copy.toPath()) != -1L) {
                input.copyTo(copy, overwrite = true)
            }
        }
        plugin.projectDir = local
    }
}

// CargoKit in these pinned plugins uses Project.exec, removed by Gradle 9.
// Stage the native source together with its relative toolchain paths.
for (name in listOf("irondash_engine_context", "super_native_extensions")) {
    val plugin = findProject(":$name") ?: continue
    val origin = plugin.projectDir.parentFile
    val script = File(origin, "cargokit/gradle/plugin.gradle")
    if (!script.isFile || !script.readText().contains("project.exec {")) continue
    val local = file("../.dart_tool/navo-android-plugins/$name")
    val roots = listOf("android", "rust", "cargokit")
    val sources = roots.asSequence().flatMap { folder ->
        File(origin, folder).walkTopDown().onEnter {
            it.name !in listOf("build", ".dart_tool", ".gradle", "target", ".cxx")
        }.filter { it.isFile }
    }.associateBy { it.relativeTo(origin) }
    for ((relative, input) in sources) {
        val target = File(local, relative.path)
        if (input == script) {
            val updated = input.readText().replace(
                "abstract class CargoKitBuildTask extends DefaultTask {",
                "abstract class CargoKitBuildTask extends DefaultTask {\n" +
                    "    @javax.inject.Inject abstract org.gradle.process.ExecOperations getExecOperations()"
            ).replace("project.exec {", "execOperations.exec {")
            if (!target.isFile || target.readText() != updated) {
                target.parentFile.mkdirs()
                target.writeText(updated)
            }
        } else if (!target.isFile || java.nio.file.Files.mismatch(input.toPath(), target.toPath()) != -1L) {
            input.copyTo(target, overwrite = true)
        }
    }
    plugin.projectDir = File(local, "android")
}
