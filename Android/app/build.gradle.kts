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
        versionCode = 1
        versionName = "1.0"
        ndk { abiFilters += listOf("arm64-v8a", "armeabi-v7a") }
    }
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
