plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.ragebaitlabs.wrong_way"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.ragebaitlabs.wrong_way"
        // Godot's library needs 24 or newer.
        minSdk = maxOf(24, flutter.minSdkVersion)
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        // Links to this address open the app. tools/build.sh takes it from SERVER.
        manifestPlaceholders["inviteHost"] = System.getenv("INVITE_HOST") ?: "invite.invalid"
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    // The exported Godot project is unpacked into assets/, dot folders included.
    androidResources {
        ignoreAssetsPattern = "!.svn:!.git:!.gitignore:!.ds_store:!*.scc:!CVS:!thumbs.db:!picasa.ini:!*~"
    }

    // Store the engine compressed: a much smaller file to send to testers.
    packaging { jniLibs.useLegacyPackaging = true }

    buildTypes {
        release {
            // Playtest builds are signed with this machine's debug key. A store
            // release needs its own key.
            signingConfig = signingConfigs.getByName("debug")
            // Godot finds the bridge plugin and its methods by name, so they must
            // not be renamed or stripped.
            isMinifyEnabled = false
            isShrinkResources = false
        }
    }
}

// Phones only. Godot's library also carries 32-bit and x86 engines (65 MB each).
// ANDROID_ABI=x86_64 tools/build.sh apk makes a build for an x86 emulator.
val keepAbi = System.getenv("ANDROID_ABI") ?: "arm64-v8a"
androidComponents {
    onVariants(selector().withBuildType("release")) { variant ->
        listOf("arm64-v8a", "armeabi-v7a", "x86", "x86_64").filter { it != keepAbi }
            .forEach { variant.packaging.jniLibs.excludes.add("lib/$it/**") }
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
    // Must match the editor version that exported the project (see tools/build.sh).
    implementation("org.godotengine:godot:4.8.0.stable")
}
