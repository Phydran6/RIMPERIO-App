/*
 * Datei:        android-agent/settings.gradle.kts
 * Projekt:      RIMPERIO-App
 * Autor:        Phydran6
 * Version:      2026.12.28.20.19.00
 * Beschreibung: Verwaltungs-App für Android (MDM) – eigenes, kleines Gradle-Projekt. Darin sms/: die Zusatz-App „RIMPERIO SMS“.
 */
pluginManagement {
    repositories {
        google()
        mavenCentral()
        gradlePluginPortal()
    }
}
dependencyResolutionManagement {
    repositoriesMode.set(RepositoriesMode.FAIL_ON_PROJECT_REPOS)
    repositories {
        google()
        mavenCentral()
    }
}
rootProject.name = "rimperio-mdm"
include(":sms")
