/*
 * Datei:        android-agent/src/test/kotlin/de/phytech/rimperio/mdm/ClosePages.kt
 * Projekt:      RIMPERIO-App
 * Autor:        Phydran6
 * Version:      2026.12.28.23.55.00
 * Beschreibung: Beendet nach jedem Test die geöffneten Seiten. Sonst zeichnet sich eine nach ihrem Abgleich neu, während schon der nächste Test startet.
 */
package de.phytech.rimperio.mdm

import android.app.Activity
import android.app.Application
import android.os.Bundle
import org.junit.rules.ExternalResource
import org.robolectric.RuntimeEnvironment
import org.robolectric.util.ReflectionHelpers

class ClosePages : ExternalResource() {
    private val open = mutableListOf<Activity>()

    override fun before() = (RuntimeEnvironment.getApplication() as Application).registerActivityLifecycleCallbacks(object : Application.ActivityLifecycleCallbacks {
        override fun onActivityCreated(activity: Activity, state: Bundle?) { open += activity }
        override fun onActivityStarted(activity: Activity) = Unit
        override fun onActivityResumed(activity: Activity) = Unit
        override fun onActivityPaused(activity: Activity) = Unit
        override fun onActivityStopped(activity: Activity) = Unit
        override fun onActivitySaveInstanceState(activity: Activity, out: Bundle) = Unit
        override fun onActivityDestroyed(activity: Activity) { open -= activity }
    })

    /** Nur als beendet kennzeichnen: Darauf achten alle Seiten, bevor sie sich nach einer Arbeit im Hintergrund neu zeichnen. */
    override fun after() { for (page in open) ReflectionHelpers.setField(Activity::class.java, page, "mDestroyed", true) }
}
