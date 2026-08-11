import java.util.Properties

plugins {
    id("com.android.application")
    id("kotlin-android")
    id("dev.flutter.flutter-gradle-plugin")
}

val releaseSigningPropertiesFile = rootProject.file("key.properties")
val releaseSigningProperties = Properties()
if (releaseSigningPropertiesFile.isFile) {
    releaseSigningPropertiesFile.inputStream().use { input -> releaseSigningProperties.load(input) }
}

fun releaseSigningValue(propertyName: String, environmentName: String): String? =
    System.getenv(environmentName)?.trim()?.takeIf(String::isNotEmpty)
        ?: releaseSigningProperties
            .getProperty(propertyName)
            ?.trim()
            ?.takeIf(String::isNotEmpty)

val releaseSigningValues =
    mapOf(
        "storeFile" to releaseSigningValue("storeFile", "BRUTAL_BEATS_STORE_FILE"),
        "storePassword" to releaseSigningValue("storePassword", "BRUTAL_BEATS_STORE_PASSWORD"),
        "keyAlias" to releaseSigningValue("keyAlias", "BRUTAL_BEATS_KEY_ALIAS"),
        "keyPassword" to releaseSigningValue("keyPassword", "BRUTAL_BEATS_KEY_PASSWORD"),
    )
val configuredReleaseSigningValues = releaseSigningValues.filterValues { it != null }
if (configuredReleaseSigningValues.isNotEmpty() &&
    configuredReleaseSigningValues.size != releaseSigningValues.size
) {
    val missingValues = releaseSigningValues.filterValues { it == null }.keys.sorted().joinToString()
    throw GradleException(
        "Incomplete release signing configuration. Missing: $missingValues. " +
            "Set every value in android/key.properties or through the BRUTAL_BEATS_* environment variables.",
    )
}

val hasReleaseSigningConfig = configuredReleaseSigningValues.size == releaseSigningValues.size
val releaseStoreFile =
    releaseSigningValues["storeFile"]?.let { path ->
        rootProject.file(path).also { file ->
            if (!file.isFile) {
                throw GradleException("Release keystore does not exist: ${file.absolutePath}")
            }
        }
    }

android {
    namespace = "com.brutalbeats.brutal_beats"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = "28.2.13676358"

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.brutalbeats.brutal_beats"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (hasReleaseSigningConfig) {
            create("release") {
                storeFile = requireNotNull(releaseStoreFile)
                storePassword = requireNotNull(releaseSigningValues["storePassword"])
                keyAlias = requireNotNull(releaseSigningValues["keyAlias"])
                keyPassword = requireNotNull(releaseSigningValues["keyPassword"])
            }
        }
    }

    buildTypes {
        release {
            isMinifyEnabled = false
            isShrinkResources = false
            // Without explicit credentials this variant intentionally stays
            // unsigned. A release must never inherit the development key.
            if (hasReleaseSigningConfig) {
                signingConfig = signingConfigs.getByName("release")
            }
        }
    }
}

flutter {
    source = "../.."
}
