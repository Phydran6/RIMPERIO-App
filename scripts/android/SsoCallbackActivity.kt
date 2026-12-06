// ---------------------------------------------------------------------------
// Datei:        scripts/android/SsoCallbackActivity.kt  (Vorlage)
// Projekt:      RIMPERIO-App
// Autor:        Phydran6
// Version:      2026.12.06.12.00.00
//
// Beschreibung: Rückweg der Microsoft-Anmeldung (de.phytech.rimperio://sso).
//               scripts/setup_platforms.sh kopiert diese Vorlage neben die
//               MainActivity und trägt sie statt der CallbackActivity von
//               flutter_web_auth_2 ins Manifest ein.
//
//               * Wartet flutter_web_auth_2 noch auf die Antwort, bekommt es
//                 sie wie gewohnt.
//               * Wartet niemand mehr (App war im Hintergrund, Android hat
//                 sie beendet, die Anmeldung lief über die Authenticator-App
//                 und der Vorgang galt schon als abgebrochen …), geht die
//                 Adresse an die MainActivity und von dort an die App, die die
//                 Anmeldung mit dem gemerkten Prüfwert zu Ende bringt.
//               * In beiden Fällen holt sie die App nach vorn und schließt
//                 dabei den Browser-Tab (CLEAR_TOP in der App-Aufgabe).
// ---------------------------------------------------------------------------
package __PACKAGE__

import android.app.Activity
import android.content.Intent
import android.os.Bundle
import com.linusu.flutter_web_auth_2.FlutterWebAuth2Plugin

class SsoCallbackActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val url = intent?.data
        var delivered = false
        if (url != null && url.scheme != null) {
            val waiting = FlutterWebAuth2Plugin.callbacks.remove(url.scheme!!)
            if (waiting != null) {
                try {
                    waiting.success(url.toString())
                    delivered = true
                } catch (_: Exception) {
                    // Antwort schon vergeben → über die MainActivity weiter.
                }
            }
        }
        val open = Intent(this, MainActivity::class.java)
            .setAction(MainActivity.ACTION_SSO)
            .addFlags(
                Intent.FLAG_ACTIVITY_NEW_TASK or
                    Intent.FLAG_ACTIVITY_CLEAR_TOP or
                    Intent.FLAG_ACTIVITY_SINGLE_TOP
            )
        if (!delivered && url != null) open.data = url
        try {
            startActivity(open)
        } catch (_: Exception) {
        }
        finish()
    }
}
