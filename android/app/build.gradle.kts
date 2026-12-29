import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// The store's permanent signing key. make_key.cmd creates both files; neither goes into Git.
// Every version must be signed with this same key, or Android refuses to update the app.
val keyProps = Properties()
val keyPropsFile = rootProject.file("key.properties")
if (keyPropsFile.exists()) {
    keyPropsFile.inputStream().use { keyProps.load(it) }
}
val releasePassword: String = keyProps.getProperty("storePassword", "").trim()
val keyStoreFile = file(keyProps.getProperty("storeFile", "caspe-release.jks").trim())
val hasReleaseKey: Boolean = releasePassword.isNotEmpty() && keyStoreFile.exists()

android {
    namespace = "com.caspe.caspe_inventory"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // Never change this after the store starts using the app: Android would see a different app.
        applicationId = "com.caspe.caspe_inventory"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // Both come from "version:" in pubspec.yaml. release.cmd raises them for every release.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (hasReleaseKey) {
            create("release") {
                storeFile = keyStoreFile
                storePassword = releasePassword
                keyAlias = keyProps.getProperty("keyAlias", "caspe").trim()
                keyPassword = keyProps.getProperty("keyPassword", releasePassword).trim()
            }
        }
    }

    buildTypes {
        release {
            // No fallback to the debug key: see the check below.
            signingConfig = if (hasReleaseKey) signingConfigs.getByName("release") else null
        }
    }
}

// A release without the permanent key could never be updated, so stop instead of building one.
tasks.matching { it.name == "preReleaseBuild" }.configureEach {
    val ready = hasReleaseKey
    doFirst {
        if (!ready) {
            throw GradleException("The permanent signing key is missing. Run make_key.cmd once, or copy caspe-release.jks and key.properties back from your backup.")
        }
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
