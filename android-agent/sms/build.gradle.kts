/*
 * Datei:        android-agent/sms/build.gradle.kts
 * Projekt:      RIMPERIO-App
 * Autor:        Phydran6
 * Version:      2026.12.28.20.19.00
 * Beschreibung: Bau der Zusatz-App „RIMPERIO SMS“. Version (sms=) und Signaturschlüssel wie bei der Verwaltungs-App, siehe ../build.gradle.kts.
 */
import java.util.Properties

plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
}

@Suppress("UNCHECKED_CAST")
val version = rootProject.extra["sms"] as Pair<String, Int>
val signing = rootProject.extra["signing"] as Properties

android {
    // Derselbe Namensraum wie die Verwaltungs-App: Die gemeinsame Oberfläche (src/shared) sucht dort ihre Farben und Bilder.
    namespace = "de.phytech.rimperio.mdm"
    compileSdk = 36

    defaultConfig {
        applicationId = "de.phytech.rimperio.sms"
        minSdk = 28
        targetSdk = 36
        versionName = version.first
        versionCode = version.second
    }
    signingConfigs {
        if (signing.containsKey("storeFile")) create("upload") {
            storeFile = file(signing.getProperty("storeFile"))
            storePassword = signing.getProperty("storePassword")
            keyAlias = signing.getProperty("keyAlias")
            keyPassword = signing.getProperty("keyPassword")
        }
    }
    buildTypes {
        release {
            // Klein und durchschaubar: Alles, was nicht gebraucht wird, fliegt hinaus. Umbenannt wird nichts.
            isMinifyEnabled = true
            proguardFiles("proguard.pro")
            signingConfig = signingConfigs.findByName("upload") ?: signingConfigs.getByName("debug")
        }
    }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    sourceSets["main"].kotlin.srcDir("../src/shared/kotlin")
    sourceSets["main"].res.srcDir("../src/shared/res")
    dependenciesInfo {
        includeInApk = false
        includeInBundle = false
    }
    lint {
        abortOnError = true
        disable += setOf("SetTextI18n", "GradleDependency", "AndroidGradlePluginVersion", "OldTargetApi")
    }
    testOptions {
        unitTests.isIncludeAndroidResources = true
        unitTests.all {
            it.testLogging { exceptionFormat = org.gradle.api.tasks.testing.logging.TestExceptionFormat.FULL }
            it.systemProperty("robolectric.dependency.repo.id", "maven-central-abbild")
            it.systemProperty("robolectric.dependency.repo.url", "https://maven-central.storage-download.googleapis.com/maven2")
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17)
    }
}

dependencies {
    testImplementation("junit:junit:4.13.2")
    testImplementation("org.robolectric:robolectric:4.16")
}
