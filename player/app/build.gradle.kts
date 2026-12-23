import java.util.Properties

plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
}

// Release signing comes from outside git: player/keystore.properties or ONEMORE_* environment
// variables. A password is given directly or, better, as a file that holds it. Without all of it
// the release build stays unsigned.
val keystore = Properties().apply {
    val file = rootProject.file("keystore.properties")
    if (file.isFile) file.inputStream().use { load(it) }
}

fun signing(property: String, variable: String): String? =
    keystore.getProperty(property) ?: System.getenv(variable)

fun password(property: String, variable: String): String? =
    signing("${property}File", "${variable}_FILE")
        ?.let { rootProject.file(it).readText().trimEnd('\r', '\n') }
        ?: signing(property, variable)

val releaseStore = signing("storeFile", "ONEMORE_KEYSTORE")
val releaseAlias = signing("keyAlias", "ONEMORE_KEY_ALIAS")
val releasePassword = password("storePassword", "ONEMORE_STORE_PASSWORD")

android {
    namespace = "app.onemore.player"
    compileSdk = 36

    defaultConfig {
        applicationId = "app.onemore.player"
        minSdk = 26
        targetSdk = 36
        versionCode = 12
        versionName = "1.4.3"
    }

    val releaseSigning = if (releaseStore != null && releaseAlias != null && releasePassword != null) {
        signingConfigs.create("release") {
            storeFile = rootProject.file(releaseStore)
            storePassword = releasePassword
            keyAlias = releaseAlias
            keyPassword = password("keyPassword", "ONEMORE_KEY_PASSWORD") ?: releasePassword
        }
    } else {
        null
    }

    buildTypes {
        release {
            isMinifyEnabled = false
            signingConfig = releaseSigning
        }
    }

    bundle {
        // Every language stays in the download: Android's per-app language setting can ask for
        // one the phone itself is not set to.
        language {
            enableSplit = false
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    testOptions {
        unitTests.isIncludeAndroidResources = true
        unitTests.all {
            // Без настоящей отрисовки Robolectric не меряет текст и не видит пиксели кадра.
            it.systemProperty("robolectric.graphicsMode", "NATIVE")
            it.maxHeapSize = "3g"
            it.maxParallelForks = 3
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17)
    }
}

dependencies {
    implementation("androidx.media3:media3-exoplayer:1.11.2")

    testImplementation("junit:junit:4.13.2")
    testImplementation("org.robolectric:robolectric:4.16")
}
