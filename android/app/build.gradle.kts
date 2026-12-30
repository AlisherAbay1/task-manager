plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Обновление встаёт поверх старой версии, только если подписано тем же ключом.
// Сам ключ в репозиторий не попадает: путь к нему передаёт сборка. Пароль без
// файла ничего не даёт.
val signingKey: String? = System.getenv("SIGNING_KEY")

android {
    namespace = "com.skilltimer.skill_timer"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.skilltimer.skill_timer"
        minSdk = 26
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    if (signingKey != null) {
        signingConfigs.create("release") {
            storeFile = file(signingKey)
            storePassword = "skill_timer"
            keyAlias = "skill_timer"
            keyPassword = "skill_timer"
        }
    }

    buildTypes {
        release {
            signingConfig =
                signingConfigs.getByName(if (signingKey == null) "debug" else "release")
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

dependencies {
    implementation("com.google.android.gms:play-services-base:18.11.1")
    implementation("com.google.android.gms:play-services-code-scanner:16.1.0")
}

flutter {
    source = "../.."
}
