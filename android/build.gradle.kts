allprojects {
    repositories {
        google()
        mavenCentral()
    }
}

// Some plugins (e.g. file_picker) pin an older compileSdk than newer transitive
// deps (flutter_plugin_android_lifecycle) require. Force every Android subproject
// to compileSdk 36. Registered first — before the evaluationDependsOn block below
// triggers evaluation — so the afterEvaluate hook lands before each subproject is
// evaluated. Reflection avoids a compile-time AGP dependency on the root script.
//
// Also force Java/Kotlin JVM 17: plugins like photo_manager set Java 17 but omit
// kotlinOptions when android.builtInKotlin=false, so Kotlin silently targets the
// JDK version (e.g. 21) and release builds fail with "Inconsistent JVM-target".
subprojects {
    afterEvaluate {
        val android = extensions.findByName("android") ?: return@afterEvaluate
        runCatching {
            android.javaClass
                .getMethod("compileSdkVersion", Int::class.javaPrimitiveType)
                .invoke(android, 36)
        }
        runCatching {
            val compileOptions =
                android.javaClass.getMethod("getCompileOptions").invoke(android)
            compileOptions.javaClass
                .getMethod("setSourceCompatibility", JavaVersion::class.java)
                .invoke(compileOptions, JavaVersion.VERSION_17)
            compileOptions.javaClass
                .getMethod("setTargetCompatibility", JavaVersion::class.java)
                .invoke(compileOptions, JavaVersion.VERSION_17)
        }
        runCatching {
            val kotlinOptions =
                android.javaClass.getMethod("getKotlinOptions").invoke(android)
            kotlinOptions.javaClass
                .getMethod("setJvmTarget", String::class.java)
                .invoke(kotlinOptions, "17")
        }
        tasks.matching { it.javaClass.name.contains("KotlinCompile") }.configureEach {
            runCatching {
                val kotlinOptions =
                    javaClass.methods
                        .firstOrNull { it.name == "getKotlinOptions" && it.parameterCount == 0 }
                        ?.invoke(this) ?: return@runCatching
                kotlinOptions.javaClass
                    .getMethod("setJvmTarget", String::class.java)
                    .invoke(kotlinOptions, "17")
            }
            runCatching {
                val compilerOptions =
                    javaClass.methods
                        .firstOrNull { it.name == "getCompilerOptions" && it.parameterCount == 0 }
                        ?.invoke(this) ?: return@runCatching
                val jvmTargetProp =
                    compilerOptions.javaClass.methods
                        .firstOrNull { it.name == "getJvmTarget" && it.parameterCount == 0 }
                        ?.invoke(compilerOptions) ?: return@runCatching
                val jvmTargetClass =
                    Class.forName("org.jetbrains.kotlin.gradle.dsl.JvmTarget")
                val jvm17 = jvmTargetClass.getField("JVM_17").get(null)
                jvmTargetProp.javaClass.methods
                    .first { it.name == "set" && it.parameterCount == 1 }
                    .invoke(jvmTargetProp, jvm17)
            }
        }
    }
}

// fvp 0.37.2 calls MDK_setGlobalOptionInt32("profiler.gpu", 1) from
// JNI_OnLoad. On Android 14/15 devices that can abort the process while
// System.loadLibrary("fvp") initializes, before Dart can configure fvp. Keep
// fvp enabled, but remove that optional profiler switch before native build.
subprojects {
    if (name == "fvp") {
        tasks.matching { it.name == "preBuild" }.configureEach {
            doFirst {
                val source = file("fvp_plugin.cpp")
                if (!source.exists()) return@doFirst
                val original = source.readText()
                val patched = original.replace(
                    "    mdk::SetGlobalOption(\"profiler.gpu\", 1);\n\n",
                    "    // Disabled by Navo: crashes inside MDK on Android 14/15 during library load.\n",
                )
                if (patched != original) {
                    source.writeText(patched)
                }
            }
        }
    }
}

val newBuildDir: Directory =
    rootProject.layout.buildDirectory
        .dir("../../build")
        .get()
rootProject.layout.buildDirectory.value(newBuildDir)

subprojects {
    val newSubprojectBuildDir: Directory = newBuildDir.dir(project.name)
    project.layout.buildDirectory.value(newSubprojectBuildDir)
}
subprojects {
    project.evaluationDependsOn(":app")
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
