/*
 * Datei:        android-agent/build.gradle.kts
 * Projekt:      RIMPERIO-App
 * Autor:        Phydran6
 * Version:      2026.12.28.23.55.00
 * Beschreibung: Bau der Verwaltungs-App. Version kommt aus agent.properties. Signiert wird mit demselben Schlüssel wie RIMPERIO-MGMT (../key.properties) – er darf sich nie ändern, sonst nehmen verwaltete Geräte kein Update mehr an.
 */
import java.util.Properties

plugins {
    id("com.android.application") version "8.13.0"
    id("org.jetbrains.kotlin.android") version "2.2.20"
}

fun load(name: String) = Properties().apply { file(name).takeIf { it.exists() }?.inputStream()?.use { load(it) } }

val versions = load("agent.properties")
val signing = load("../key.properties")

/** Fassung [name] aus agent.properties und der Versionscode dazu (1.10.0 → 1010000). */
fun version(name: String): Pair<String, Int> {
    val semver = versions.getProperty(name).orEmpty()
    // Je Stelle höchstens 999, sonst liefen die Stellen im Versionscode ineinander.
    require(Regex("""(0|[1-9]\d{0,2})(\.(0|[1-9]\d{0,2})){2}""").matches(semver)) { "agent.properties: $name muss MAJOR.MINOR.PATCH sein (z. B. 1.7.0), ist aber „$semver“" }
    return semver to semver.split(".").fold(0) { code, part -> code * 1000 + part.toInt() }
}
val main = version("version")

/** „-Psms“: Fassung, die auch SMS sichert. Mit ihren Rechten sperrt Google Play Protect die Installation aus dem Browser, darum nie im Release. */
val sms = providers.gradleProperty("sms").isPresent

android {
    namespace = "de.phytech.rimperio.mdm"
    compileSdk = 36

    defaultConfig {
        applicationId = "de.phytech.rimperio.mdm"
        minSdk = 28
        targetSdk = 36
        versionName = main.first
        versionCode = main.second
        buildConfigField("boolean", "SMS", "$sms")
    }
    signingConfigs {
        if (signing.containsKey("storeFile")) create("upload") {
            storeFile = file(signing.getProperty("storeFile"))
            storePassword = signing.getProperty("storePassword")
            keyAlias = signing.getProperty("keyAlias")
            keyPassword = signing.getProperty("keyPassword")
        }
    }
    buildFeatures.buildConfig = true
    if (sms) listOf("debug", "release").forEach { sourceSets.getByName(it).manifest.srcFile("src/sms/AndroidManifest.xml") }
    buildTypes {
        release {
            isMinifyEnabled = false
            signingConfig = signingConfigs.findByName("upload") ?: signingConfigs.getByName("debug")
        }
    }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    // Keine Liste der Bibliotheken in der APK (verschlüsselter Block von Google).
    dependenciesInfo {
        includeInApk = false
        includeInBundle = false
    }
    lint {
        abortOnError = true
        // Geräteverwaltung braucht genau das, wovor Lint normale Apps warnt.
        disable += setOf("QueryAllPackagesPermission", "HardwareIds", "ProtectedPermissions", "SetTextI18n",
                         "GradleDependency", "AndroidGradlePluginVersion", "OldTargetApi", "BatteryLife")
    }
    testOptions {
        unitTests.isIncludeAndroidResources = true
        unitTests.all {
            it.testLogging {
                exceptionFormat = org.gradle.api.tasks.testing.logging.TestExceptionFormat.FULL
                showStandardStreams = System.getenv("CI") != null
            }
            // Robolectric lädt sein Android beim Testen selbst nach. Maven Central weist Bauserver dabei gern mit „429“ ab
            // (daran scheiterte das Release 0.46.0) – Googles Abbild davon nicht.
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
