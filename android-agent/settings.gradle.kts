/*
 * Datei:        android-agent/settings.gradle.kts
 * Projekt:      RIMPERIO-App
 * Autor:        Phydran6
 * Version:      2026.12.25.14.00.00
 * Beschreibung: Verwaltungs-App für Android (MDM) – eigenes, kleines Gradle-Projekt.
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
