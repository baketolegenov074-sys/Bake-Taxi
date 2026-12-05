import java.nio.ByteBuffer as NioByteBuffer
import java.nio.ByteOrder as NioByteOrder
import kotlin.math.exp
import kotlin.math.sin

plugins { id("com.android.application"); id("org.jetbrains.kotlin.android") }
android {
    namespace = "kz.baketaxi.driverapp"
    compileSdk = 35
    defaultConfig {
        applicationId = "kz.baketaxi.driverapp.experimental"
        minSdk = 23
        targetSdk = 35
        versionCode = (System.getenv("BUILD_NUMBER") ?: providers.gradleProperty("BAKE_VERSION_CODE").orNull ?: "1003").toInt()
        versionName = "2.1.0-kotlin-experimental"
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

// Generate the original BAKE incoming-order chime before Android resources are merged.
val generateNewOrderAlert = tasks.register("generateNewOrderAlert") {
    val wavFile = layout.projectDirectory.file("src/main/res/raw/new_order_alert.wav").asFile
    outputs.file(wavFile)
    doLast {
        wavFile.parentFile.mkdirs()
        val sampleRate = 44_100
        val sampleCount = (sampleRate * 1.5).toInt()
        val pcm = java.nio.ByteBuffer.allocate(sampleCount * 2).order(java.nio.ByteOrder.LITTLE_ENDIAN)
        for (i in 0 until sampleCount) {
            val t = i.toDouble() / sampleRate
            var sample = 0.0
            val notes = arrayOf(
                doubleArrayOf(880.0, 0.02, 0.58),
                doubleArrayOf(1174.66, 0.70, 0.58)
            )
            for (note in notes) {
                val frequency = note[0]
                val start = note[1]
                val duration = note[2]
                val local = t - start
                if (local >= 0.0 && local <= duration) {
                    val attack = minOf(1.0, local / 0.012)
                    val decay = kotlin.math.exp(-4.0 * local / duration)
                    val envelope = attack * decay
                    val phase = 2.0 * Math.PI * frequency * local
                    val bell = kotlin.math.sin(phase) +
                        0.42 * kotlin.math.sin(phase * 2.756) +
                        0.18 * kotlin.math.sin(phase * 4.12)
                    sample += 0.42 * envelope * bell
                }
            }
            val value = (sample.coerceIn(-1.0, 1.0) * 32767.0).toInt()
            pcm.putShort(value.toShort())
        }
        val data = pcm.array()
        val header = java.nio.ByteBuffer.allocate(44).order(java.nio.ByteOrder.LITTLE_ENDIAN)
        header.put("RIFF".toByteArray(Charsets.US_ASCII))
        header.putInt(36 + data.size)
        header.put("WAVE".toByteArray(Charsets.US_ASCII))
        header.put("fmt ".toByteArray(Charsets.US_ASCII))
        header.putInt(16)
        header.putShort(1.toShort())
        header.putShort(1.toShort())
        header.putInt(sampleRate)
        header.putInt(sampleRate * 2)
        header.putShort(2.toShort())
        header.putShort(16.toShort())
        header.put("data".toByteArray(Charsets.US_ASCII))
        header.putInt(data.size)
        wavFile.outputStream().use { stream ->
            stream.write(header.array())
            stream.write(data)
        }
    }
}

tasks.named("preBuild").configure {
    dependsOn(generateNewOrderAlert)
}
