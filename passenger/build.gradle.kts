plugins { id("com.android.application"); id("org.jetbrains.kotlin.android") }
android {
    namespace = "kz.baketaxi.passenger"
    compileSdk = 35
    defaultConfig {
        applicationId = "kz.jibekzholy.passenger"
        minSdk = 23
        targetSdk = 35
        versionCode = (System.getenv("BUILD_NUMBER") ?: "1001").toInt()
        versionName = "1.0.0"
    }
    signingConfigs {
        create("release") {
            val keyPath = System.getenv("KEYSTORE_PATH")
            if (!keyPath.isNullOrBlank()) {
                storeFile = file(keyPath)
                storePassword = System.getenv("KEYSTORE_PASSWORD")
                keyAlias = System.getenv("KEY_ALIAS")
                keyPassword = System.getenv("KEY_PASSWORD")
            }
        }
    }
    buildTypes {
        getByName("release") {
            signingConfig = if (System.getenv("KEYSTORE_PATH").isNullOrBlank()) {
                signingConfigs.getByName("debug")
            } else {
                signingConfigs.getByName("release")
            }
        }
    }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    kotlinOptions {
        jvmTarget = "17"
    }
}

dependencies {
    implementation("androidx.core:core-ktx:1.15.0")
}
