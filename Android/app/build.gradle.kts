plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.plugin.compose")
}

android {
    namespace = "com.cafarovceyxun.korpu"
    compileSdk { version = release(37) }
    defaultConfig {
        applicationId = "com.cafarovceyxun.korpu"
        minSdk = 28
        targetSdk = 36
        versionCode = 2
        versionName = "1.1"
        ndk { abiFilters += listOf("arm64-v8a", "armeabi-v7a") }
    }
    // Açar yalnız release.sh ilə verilir, repoda saxlanmır.
    signingConfigs {
        System.getenv("KORPU_KEYSTORE")?.let { path ->
            create("release") {
                storeFile = file(path)
                storePassword = System.getenv("KORPU_PASSWORD")
                keyAlias = "korpu"
                keyPassword = System.getenv("KORPU_PASSWORD")
            }
        }
    }
    buildTypes { release { signingConfig = signingConfigs.findByName("release") } }
    buildFeatures { compose = true }
    packaging { jniLibs.useLegacyPackaging = true } // mühərrik böyükdür, APK-da sıxılmış qalır
    lint { disable += "OldTargetApi" }
}

dependencies {
    implementation(files("../../Vendor/engine.aar"))
    implementation(platform("androidx.compose:compose-bom:2026.06.01"))
    implementation("androidx.compose.material3:material3")
    implementation("androidx.compose.material:material-icons-core")
    implementation("androidx.activity:activity-compose:1.13.1")
    implementation("com.journeyapps:zxing-android-embedded:4.3.0")
}
