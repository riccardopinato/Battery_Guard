plugins {
    id("com.android.application")
    id("kotlin-android")
    id("dev.flutter.flutter-gradle-plugin")
}

val releaseStorePath = System.getenv("ANDROID_KEYSTORE_PATH")
val releaseStorePassword = System.getenv("ANDROID_KEYSTORE_PASSWORD")
val releaseKeyAlias = System.getenv("ANDROID_KEY_ALIAS")
val releaseKeyPassword = System.getenv("ANDROID_KEY_PASSWORD")

val persistentSigningReady =
    !releaseStorePath.isNullOrBlank() &&
        !releaseStorePassword.isNullOrBlank() &&
        !releaseKeyAlias.isNullOrBlank() &&
        !releaseKeyPassword.isNullOrBlank() &&
        file(releaseStorePath!!).exists()

// Disposable unsigned QA packaging only. No signing material may be mounted.
val d5Unsigned = providers.gradleProperty("batteryGuardD5Unsigned").map { it == "true" }.orElse(false)

gradle.taskGraph.whenReady {
    val releaseArtifactTaskSelected = allTasks.any { task ->
        val taskName = task.name.lowercase()
        taskName.contains("release") &&
            (
                taskName.startsWith("package") ||
                    taskName.startsWith("bundle") ||
                    taskName.startsWith("assemble")
            )
    }

    if (releaseArtifactTaskSelected) {
        if (d5Unsigned.get()) {
            val requestedTasks = gradle.startParameter.taskNames.map { it.substringAfterLast(':') }
            if (requestedTasks != listOf("assembleRelease") ||
                allTasks.any { it.name == "bundleRelease" || it.name == "packageReleaseBundle" } ||
                listOf(releaseStorePath, releaseStorePassword, releaseKeyAlias, releaseKeyPassword)
                    .any { !it.isNullOrBlank() }
            ) {
                throw GradleException("D5 unsigned mode accepts assembleRelease only, with no signing configuration.")
            }
        } else if (!persistentSigningReady) {
            throw GradleException("Persistent signing is required for Battery Guard release artifacts.")
        }
    }
}

android {
    namespace = "com.riccardopinato.batteryguard"
    compileSdk = 36
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_17.toString()
    }

    defaultConfig {
        applicationId = "com.riccardopinato.batteryguard"
        minSdk = 26
        targetSdk = 36
        versionCode = flutter.versionCode
        versionName = flutter.versionName

        manifestPlaceholders["ADMOB_APP_ID"] =
            System.getenv("ADMOB_APP_ID")
                ?: "ca-app-pub-3940256099942544~3347511713"
    }

    signingConfigs {
        create("persistent") {
            if (persistentSigningReady) {
                storeFile = file(releaseStorePath!!)
                storePassword = releaseStorePassword
                keyAlias = releaseKeyAlias
                keyPassword = releaseKeyPassword
            }
        }
    }

    buildTypes {
        release {
            if (persistentSigningReady) {
                signingConfig = signingConfigs.getByName("persistent")
            }
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro",
            )
        }
    }
}

dependencies {
    testImplementation("junit:junit:4.13.2")
}

flutter {
    source = "../.."
}
