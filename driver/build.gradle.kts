plugins { id("com.android.application"); id("org.jetbrains.kotlin.android") }
android {
    namespace = "kz.baketaxi.driverapp"
    compileSdk = 35
    defaultConfig {
        applicationId = "kz.baketaxi.driverapp.experimental"
        minSdk = 23
        targetSdk = 35
        versionCode = providers.gradleProperty("BAKE_VERSION_CODE").orElse("1003").get().toInt()
        versionName = "2.1.0-kotlin-experimental"
    }
    signingConfigs {
        // TEMPORARY: CI debug key allows installation, but is not a permanent update key.
        getByName("debug")
    }
    buildTypes {
        getByName("release") {
            signingConfig = signingConfigs.getByName("debug")
        }
    }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    kotlinOptions { jvmTarget = "17" }
}
dependencies {
    implementation("androidx.activity:activity-ktx:1.10.1")
    implementation("androidx.lifecycle:lifecycle-runtime-ktx:2.8.7")
    implementation("androidx.core:core-ktx:1.15.0")
    implementation("org.maplibre.gl:android-sdk:13.7.1")
    implementation("com.squareup.okhttp3:okhttp:4.12.0")
    implementation("com.google.android.gms:play-services-location:21.3.0")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.9.0")
}
