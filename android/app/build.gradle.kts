// MM CLI pro Android. Sestavuje se v GitHub Actions (.github/workflows/android.yml) nebo na Macu
// (android/scripts/install-usb.sh). Release se podepisuje trvalým klíčem z proměnných MMCLI_KEYSTORE
// a MMCLI_KEYSTORE_PASSWORD; bez nich ladicím klíčem a instalační skript ho přepodepíše.
plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
    id("org.jetbrains.kotlin.plugin.compose")
}

val keystore = System.getenv("MMCLI_KEYSTORE")?.let { file(it) }?.takeIf { it.exists() }
val keystorePassword = System.getenv("MMCLI_KEYSTORE_PASSWORD")
val build = System.getenv("GITHUB_RUN_NUMBER") ?: "local"
// Číslo verze podle času (minuty), ať každá další verze jde nainstalovat přes předchozí,
// ať je z GitHubu nebo z tohoto Macu.
val versionMinutes = (System.currentTimeMillis() / 60_000).toInt()

android {
    namespace = "com.abrovagroup.mmcli"
    compileSdk = 35

    defaultConfig {
        applicationId = "com.abrovagroup.mmcli"
        minSdk = 29
        targetSdk = 35
        versionCode = versionMinutes
        versionName = "2.1.$build"
    }

    signingConfigs {
        if (keystore != null && keystorePassword != null) {
            create("release") {
                storeFile = keystore
                storeType = "pkcs12"
                storePassword = keystorePassword
                keyAlias = "mmcli"
                keyPassword = keystorePassword
            }
        }
    }

    buildTypes {
        release {
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
            signingConfig = signingConfigs.findByName("release") ?: signingConfigs.getByName("debug")
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    kotlinOptions {
        jvmTarget = "17"
    }
    buildFeatures {
        compose = true
    }
}

dependencies {
    implementation(project(":terminal"))
    implementation(platform("androidx.compose:compose-bom:2024.12.01"))
    implementation("androidx.compose.ui:ui")
    implementation("androidx.compose.foundation:foundation")
    implementation("androidx.compose.material3:material3")
    implementation("androidx.compose.material:material-icons-extended")
    implementation("androidx.activity:activity-compose:1.9.3")
    implementation("androidx.lifecycle:lifecycle-runtime-compose:2.8.7")
    implementation("androidx.core:core-ktx:1.15.0")
    implementation("com.squareup.okhttp3:okhttp:4.12.0")
}
