import java.util.Properties

plugins { id("com.android.application") version "9.0.1" }

val config = file("../key.properties")
val keys = Properties().also { if (config.exists()) config.inputStream().use(it::load) }
android {
    namespace = "im.navo.linux"
    compileSdk = 36
    ndkVersion = "28.2.13676358"
    defaultConfig {
        applicationId = "im.navo.linux"
        minSdk = 26
        targetSdk = 36
        versionCode = 1
        versionName = "1.0"
        ndk { abiFilters += "arm64-v8a" }
        externalNativeBuild.cmake.arguments += "-DANDROID_SUPPORT_FLEXIBLE_PAGE_SIZES=ON"
    }
    if (config.exists()) signingConfigs.create("navo") {
        storeFile = file("../app").resolve(keys.getProperty("storeFile"))
        storePassword = keys.getProperty("storePassword")
        keyAlias = keys.getProperty("keyAlias")
        keyPassword = keys.getProperty("keyPassword")
    }
    buildTypes.getByName("release") {
        if (config.exists()) signingConfig = signingConfigs.getByName("navo")
    }
    packaging.jniLibs.useLegacyPackaging = true
    externalNativeBuild { cmake { path = file("src/main/cpp/CMakeLists.txt"); version = "3.22.1" } }
    sourceSets.getByName("main") {
        assets.srcDir("build/runtime/assets")
        jniLibs.srcDir("build/runtime/jniLibs")
    }
}
val prepareLinux = tasks.register<Exec>("prepareLinux") {
    inputs.files("prepare.py", "proot.tar.xz", "checksums.txt")
    outputs.dir("build/runtime")
    commandLine("python3", "prepare.py")
}
tasks.named("preBuild") { dependsOn(prepareLinux) }
