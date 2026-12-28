import java.util.Properties
import java.io.FileInputStream

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val keystoreProperties = Properties()
val keystorePropertiesFile = file("key.properties")
if (keystorePropertiesFile.exists()) {
    keystoreProperties.load(FileInputStream(keystorePropertiesFile))
}

android {
    namespace = "com.neondl.neondl"
    compileSdk = 37

    packaging {
        jniLibs {
            // The linux-arm64 sandbox has no NDK, so AGP can't strip and the hooks below strip
            // with /usr/bin/strip instead. On GitHub Actions (NDK available) AGP strips itself —
            // keeping debug symbols there shipped an unstripped 170 MB libflutter.so (v1.8.0 run 1).
            if (System.getenv("GITHUB_ACTIONS") == null) keepDebugSymbols += "**/*.so"
            // arm64 only (Xiaomi & other modern phones).
            excludes += setOf("lib/x86/**", "lib/x86_64/**", "lib/armeabi-v7a/**")
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.neondl.neondl"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = 24
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        ndk { abiFilters += listOf("arm64-v8a") }
    }

    signingConfigs {
        create("release") {
            if (keystorePropertiesFile.exists()) {
                keyAlias = keystoreProperties["keyAlias"] as String
                keyPassword = keystoreProperties["keyPassword"] as String
                storeFile = file(keystoreProperties["storeFile"] as String)
                storePassword = keystoreProperties["storePassword"] as String
            }
        }
    }

    buildTypes {
        release {
            // Release signing: android/app/key.properties (storeFile relative to android/app,
            // e.g. storeFile=neondl-release.jks). GitHub Actions (.github/workflows/build.yml)
            // writes both from repo secrets. On CI a missing key.properties is a hard error —
            // never ship a debug-signed APK. Locally the debug key is still used so
            // `flutter run --release` works without the release key.
            if (!keystorePropertiesFile.exists() && System.getenv("CI") != null) {
                throw GradleException("android/app/key.properties is missing: refusing to sign the release APK with the debug key")
            }
            signingConfig = if (keystorePropertiesFile.exists()) signingConfigs.getByName("release") else signingConfigs.getByName("debug")
            // v2.0: R8 minification + resource shrinking. Keeps the APK smaller
            // and strips unused code. Keeps what Flutter needs (see
            // proguard-rules.pro); the flutter gradle plugin ships default
            // consumer rules for the engine/plugins.
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

dependencies {
    // androidx.core.content.FileProvider for "Open" on finished downloads. Same version the
    // flutter_foreground_task plugin already pulls in (core-ktx 1.15.0), so nothing new is resolved.
    implementation("androidx.core:core:1.15.0")
}

flutter {
    source = "../.."
}

// Strip tool for arm64 .so files: on GitHub Actions the NDK's llvm-strip (belt and braces —
// AGP strips there too), in the linux-arm64 sandbox (no NDK) the host's aarch64 binutils strip.
fun hostStrip(): File? {
    if (System.getenv("GITHUB_ACTIONS") != null) {
        val ndk = System.getenv("ANDROID_NDK_LATEST_HOME") ?: System.getenv("ANDROID_NDK_HOME") ?: return null
        return File(ndk, "toolchains/llvm/prebuilt/linux-x86_64/bin/llvm-strip").takeIf { it.exists() }
    }
    return File("/usr/bin/strip").takeIf { it.exists() }
}

// The build host has no Android NDK (linux-arm64), so AGP cannot strip
// native libs. Strip the (unstripped, ~170MB) libflutter.so with the host's
// aarch64 binutils right after native libs are merged. libapp.so (Dart AOT)
// is stripped too, as AGP does on CI: --strip-unneeded keeps .dynsym, which
// the engine uses to find the snapshot symbols.
tasks.matching { it.name == "mergeReleaseNativeLibs" }.configureEach {
    doLast {
        val strip = hostStrip() ?: return@doLast
        outputs.files.asFileTree.matching { include("**/arm64-v8a/libflutter.so", "**/arm64-v8a/libapp.so") }.forEach { so ->
            val code = ProcessBuilder(strip.path, "--strip-unneeded", so.absolutePath)
                .inheritIO().start().waitFor()
            logger.lifecycle("Stripped ${so.name} (exit $code) -> ${so.length() / 1024 / 1024} MB")
        }
    }
}

// Same for debug builds: the debug engine (~400MB with symbols) and the Vulkan
// validation layer (~270MB) would otherwise make a ~700MB debug APK. Stripping
// debug symbols does not change behaviour (JIT/hot reload still work).
tasks.matching { it.name == "mergeDebugNativeLibs" }.configureEach {
    doLast {
        val strip = hostStrip() ?: return@doLast
        outputs.files.asFileTree.matching { include("**/arm64-v8a/*.so") }.forEach { so ->
            val code = ProcessBuilder(strip.path, "--strip-unneeded", so.absolutePath)
                .inheritIO().start().waitFor()
            logger.lifecycle("Stripped ${so.name} (exit $code) -> ${so.length() / 1024 / 1024} MB")
        }
    }
}

// AGP's optimizeReleaseResources step silently produces no output with the
// community-built aarch64 aapt2, which would package an APK with no manifest
// or resources. If that happens, fall back to the linked (unoptimized)
// resources so packaging always gets a complete resource archive.
tasks.matching { it.name == "optimizeReleaseResources" }.configureEach {
    doLast {
        val outDirs = outputs.files.files.filter { it.isDirectory || !it.name.contains('.') }
        val linked = inputs.files.files.flatMap { f ->
            if (f.isDirectory) f.walkTopDown().filter { it.name.endsWith(".ap_") }.toList()
            else if (f.name.endsWith(".ap_")) listOf(f) else emptyList()
        }.firstOrNull()
        outDirs.forEach { dir ->
            val target = File(dir, "resources-release-optimize.ap_")
            if (!target.exists() && linked != null) {
                dir.mkdirs()
                linked.copyTo(target, overwrite = true)
                logger.lifecycle("optimizeReleaseResources produced nothing; using ${linked.name}")
            }
        }
    }
}
