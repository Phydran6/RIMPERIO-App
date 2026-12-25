/*
 * Datei:        android-agent/src/main/kotlin/de/phytech/rimperio/mdm/Kiosk.kt
 * Projekt:      RIMPERIO-App
 * Autor:        Phydran6
 * Version:      2026.12.25.15.00.00
 * Beschreibung: Kiosk und Verloren-Modus: Das Gerät zeigt nur noch, was die Verwaltung erlaubt.
 */
package de.phytech.rimperio.mdm

import android.annotation.SuppressLint
import android.app.Activity
import android.app.AlertDialog
import android.app.admin.DevicePolicyManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.graphics.Color
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.os.UserManager
import android.text.InputType
import android.view.Gravity
import android.view.View
import android.view.ViewGroup.LayoutParams.MATCH_PARENT
import android.view.ViewGroup.LayoutParams.WRAP_CONTENT
import android.view.WindowManager
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.EditText
import android.widget.FrameLayout
import android.widget.GridLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextClock
import android.widget.TextView
import org.json.JSONObject

/** Setzt fest, welche Activity der Startbildschirm ist und welche Apps davor laufen dürfen. */
object Kiosk {
    private val FEATURES = mapOf(
        "home" to DevicePolicyManager.LOCK_TASK_FEATURE_HOME, "overview" to DevicePolicyManager.LOCK_TASK_FEATURE_OVERVIEW,
        "notifications" to DevicePolicyManager.LOCK_TASK_FEATURE_NOTIFICATIONS, "status" to DevicePolicyManager.LOCK_TASK_FEATURE_SYSTEM_INFO,
        "power" to DevicePolicyManager.LOCK_TASK_FEATURE_GLOBAL_ACTIONS, "keyguard" to DevicePolicyManager.LOCK_TASK_FEATURE_KEYGUARD)

    fun features(names: List<String>): Int {
        var out = names.fold(0) { all, name -> all or (FEATURES[name] ?: 0) }
        // Android verlangt für diese beiden die Home-Taste dazu.
        if ("overview" in names || "notifications" in names) out = out or DevicePolicyManager.LOCK_TASK_FEATURE_HOME
        return out
    }

    fun config(store: Store): JSONObject? = store.policy.optJSONObject("kiosk")
    fun paused(store: Store): Boolean = store.json("kiosk_pause").optString("config").let { it.isNotEmpty() && it == config(store)?.toString() }

    fun enter(context: Context, values: JSONObject) {
        val store = Store(context)
        if (store.lost.optBoolean("on") || paused(store)) return
        val apps = values.optJSONArray("apps").strings()
        pin(context, KioskActivity::class.java, apps, features(values.optJSONArray("features").strings()))
    }

    /** Gemeinsam für Kiosk und Verloren-Modus. */
    fun pin(context: Context, screen: Class<out Activity>, apps: List<String>, features: Int) {
        val dpm = context.getSystemService(DevicePolicyManager::class.java)
        val admin = Admin.component(context)
        val target = ComponentName(context, screen)
        dpm.setLockTaskPackages(admin, (apps + context.packageName).distinct().toTypedArray())
        dpm.setLockTaskFeatures(admin, features)
        context.packageManager.setComponentEnabledSetting(target, PackageManager.COMPONENT_ENABLED_STATE_ENABLED, PackageManager.DONT_KILL_APP)
        dpm.clearPackagePersistentPreferredActivities(admin, context.packageName)
        dpm.addPersistentPreferredActivity(admin, IntentFilter(Intent.ACTION_MAIN).apply {
            addCategory(Intent.CATEGORY_HOME)
            addCategory(Intent.CATEGORY_DEFAULT)
        }, target)
        context.startActivity(Intent(context, screen).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP))
    }

    fun leave(context: Context) {
        if (Store(context).lost.optBoolean("on")) return
        unpin(context, KioskActivity::class.java)
    }

    fun unpin(context: Context, screen: Class<out Activity>) {
        val dpm = context.getSystemService(DevicePolicyManager::class.java)
        val admin = Admin.component(context)
        dpm.clearPackagePersistentPreferredActivities(admin, context.packageName)
        dpm.setLockTaskPackages(admin, emptyArray())        // beendet einen laufenden Kiosk sofort
        context.packageManager.setComponentEnabledSetting(ComponentName(context, screen),
            PackageManager.COMPONENT_ENABLED_STATE_DISABLED, PackageManager.DONT_KILL_APP)
        context.startActivity(Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    }

    /** Nach einem Neustart: Die Pause durch den Code endet, der Kiosk kommt zurück. */
    fun resume(context: Context) {
        val store = Store(context)
        store.putJson("kiosk_pause", JSONObject())
        if (store.lost.optBoolean("on")) Lost.show(context)
        else config(store)?.let { values -> runCatching { enter(context, values) }.onFailure { store.log("Kiosk: ${it.message}") } }
    }

    fun pause(context: Context) {
        val store = Store(context)
        store.putJson("kiosk_pause", JSONObject().put("config", config(store).toString()))
        store.log("Kiosk mit dem Code verlassen")
        leave(context)
    }
}

object Lost {
    fun enter(context: Context, message: String, phone: String) {
        val store = Store(context)
        store.lost = JSONObject().put("on", true).put("message", message).put("phone", phone)
        val dpm = context.getSystemService(DevicePolicyManager::class.java)
        for (name in Policy.LOST) runCatching { dpm.addUserRestriction(Admin.component(context), name) }
        show(context)
    }

    fun show(context: Context) = Kiosk.pin(context, LostActivity::class.java, emptyList(), DevicePolicyManager.LOCK_TASK_FEATURE_NONE)

    fun leave(context: Context) {
        val store = Store(context)
        store.lost = JSONObject()
        val dpm = context.getSystemService(DevicePolicyManager::class.java)
        val keep = store.policy.optJSONArray("restrictions").strings()
        for (name in Policy.LOST) if (name !in keep) runCatching { dpm.clearUserRestriction(Admin.component(context), name) }
        Kiosk.unpin(context, LostActivity::class.java)
        Kiosk.config(store)?.let { Kiosk.enter(context, it) }
    }
}

/** Gemeinsam: Vollbild, angeheftet, Bildschirm an. */
abstract class PinnedActivity : Activity() {
    protected abstract fun active(store: Store): Boolean

    override fun onResume() {
        super.onResume()
        if (!active(Store(this))) return finish()
        val dpm = getSystemService(DevicePolicyManager::class.java)
        if (dpm.isLockTaskPermitted(packageName)) runCatching { startLockTask() }
        Ui.fullscreen(window)
    }

    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        // Zurück führt hier nirgendwo hin. Ab Android 16 kommt die Geste nur noch auf diesem Weg an.
        if (Build.VERSION.SDK_INT >= 33)
            onBackInvokedDispatcher.registerOnBackInvokedCallback(android.window.OnBackInvokedDispatcher.PRIORITY_DEFAULT) { }
    }

    @android.annotation.SuppressLint("GestureBackNavigation")       // bis Android 12; danach siehe onCreate
    @Deprecated("Ersetzt durch OnBackInvokedDispatcher")
    override fun onBackPressed() = Unit
}

class KioskActivity : PinnedActivity() {
    private val handler = Handler(Looper.getMainLooper())
    private var shown = ""
    private var started = false
    private var web: WebView? = null
    private var taps = 0
    private var last = 0L

    override fun active(store: Store) = Kiosk.config(store) != null && !Kiosk.paused(store) && !store.lost.optBoolean("on")

    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        started = state?.getBoolean("started") ?: false
    }

    override fun onSaveInstanceState(out: Bundle) {
        super.onSaveInstanceState(out)
        out.putBoolean("started", started)
    }

    override fun onResume() {
        super.onResume()
        if (isFinishing) return
        val config = Kiosk.config(Store(this)) ?: return
        if (config.optBoolean("screen_on")) window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        else window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        val mark = config.toString() + config.optJSONArray("apps").strings().map { Apps.installed(this, it) }
        if (mark != shown) {
            shown = mark
            build(config)
        }
        val first = config.optJSONArray("apps").strings().firstOrNull()
        if (config.optBoolean("auto_start") && config.optString("url").isEmpty() && !started && first != null) {
            started = true
            open(first)
        }
    }

    override fun onDestroy() {
        handler.removeCallbacksAndMessages(null)
        web?.destroy()
        super.onDestroy()
    }

    private fun build(config: JSONObject) {
        handler.removeCallbacksAndMessages(null)
        web?.destroy()
        web = null
        val root = FrameLayout(this).apply { setBackgroundColor(Color.BLACK) }
        val clock = TextClock(this).apply {
            format24Hour = "HH:mm"
            format12Hour = "HH:mm"
            setTextColor(Color.WHITE)
            setOnClickListener { tap(config) }
        }
        val url = config.optString("url")
        if (url.isNotEmpty()) {
            root.addView(page(url, config.optInt("reload")), FrameLayout.LayoutParams(MATCH_PARENT, MATCH_PARENT))
            clock.textSize = 14f
            clock.alpha = 0.35f
            val space = Ui.dp(this, 12)
            clock.setPadding(space, space, space, space)
            root.addView(clock, FrameLayout.LayoutParams(WRAP_CONTENT, WRAP_CONTENT, Gravity.TOP or Gravity.END))
        } else {
            val column = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL; gravity = Gravity.CENTER_HORIZONTAL }
            clock.textSize = 56f
            clock.gravity = Gravity.CENTER
            clock.setPadding(0, Ui.dp(this, 48), 0, Ui.dp(this, 32))
            column.addView(clock, LinearLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT))
            column.addView(grid(config.optJSONArray("apps").strings()), LinearLayout.LayoutParams(WRAP_CONTENT, WRAP_CONTENT))
            root.addView(ScrollView(this).apply { addView(column) }, FrameLayout.LayoutParams(MATCH_PARENT, MATCH_PARENT))
        }
        setContentView(root)
    }

    private fun grid(apps: List<String>): View {
        val width = resources.displayMetrics.widthPixels
        val cell = Ui.dp(this, 112)
        val grid = GridLayout(this).apply { columnCount = (width / cell).coerceIn(1, 8) }
        for (name in apps) {
            val info = Apps.info(this, name)?.applicationInfo ?: continue
            val item = LinearLayout(this).apply {
                orientation = LinearLayout.VERTICAL
                gravity = Gravity.CENTER
                setPadding(0, Ui.dp(context, 12), 0, Ui.dp(context, 12))
                contentDescription = info.loadLabel(packageManager)
                setOnClickListener { open(name) }
            }
            item.addView(ImageView(this).apply { setImageDrawable(info.loadIcon(packageManager)) }, LinearLayout.LayoutParams(Ui.dp(this, 60), Ui.dp(this, 60)))
            item.addView(TextView(this).apply { text = info.loadLabel(packageManager); setTextColor(Color.WHITE); gravity = Gravity.CENTER; maxLines = 2 })
            grid.addView(item, GridLayout.LayoutParams().apply { this.width = cell })
        }
        return grid
    }

    private fun open(name: String) {
        val intent = packageManager.getLaunchIntentForPackage(name) ?: return
        runCatching { startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)) }.onFailure { Store(this).log("$name startet nicht: ${it.message}") }
    }

    @SuppressLint("SetJavaScriptEnabled")
    private fun page(url: String, minutes: Int): WebView = WebView(this).also { view ->
        web = view
        view.settings.javaScriptEnabled = true
        view.settings.domStorageEnabled = true
        view.settings.allowFileAccess = false
        view.settings.allowContentAccess = false
        view.settings.mediaPlaybackRequiresUserGesture = false
        view.webViewClient = object : WebViewClient() {
            override fun onReceivedError(page: WebView, request: WebResourceRequest, error: WebResourceError) {
                if (!request.isForMainFrame) return
                page.loadData("<body style='background:#000;color:#999;font:20px sans-serif;display:grid;place-items:center;height:90vh'>" +
                    "Keine Verbindung. Neuer Versuch gleich.</body>", "text/html; charset=utf-8", null)
                handler.postDelayed({ page.loadUrl(url) }, 15_000)
            }

            /** Abgestürzter Seitenprozess: neu aufbauen statt die ganze App zu beenden. */
            override fun onRenderProcessGone(page: WebView, detail: android.webkit.RenderProcessGoneDetail): Boolean {
                shown = ""
                handler.post { recreate() }
                return true
            }
        }
        view.loadUrl(url)
        if (minutes > 0) {
            val again = object : Runnable {
                override fun run() {
                    view.loadUrl(url)
                    handler.postDelayed(this, minutes * 60_000L)
                }
            }
            handler.postDelayed(again, minutes * 60_000L)
        }
    }

    private fun tap(config: JSONObject) {
        val now = SystemClock.elapsedRealtime()
        taps = if (now - last < 700) taps + 1 else 1
        last = now
        val code = config.optString("exit_code")
        if (taps < 7 || code.isEmpty()) return
        taps = 0
        val input = EditText(this).apply { inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_PASSWORD }
        AlertDialog.Builder(this).setTitle("Kiosk verlassen").setMessage("Code der Verwaltung").setView(input)
            .setNegativeButton("Abbrechen", null)
            .setPositiveButton("Verlassen") { _, _ ->
                // Falsch geraten? Der Dialog kommt erst nach sieben neuen Tipps wieder.
                if (java.security.MessageDigest.isEqual(input.text.toString().toByteArray(), code.toByteArray())) {
                    runCatching { stopLockTask() }
                    Kiosk.pause(this)
                    finish()
                }
            }.show()
    }
}

class LostActivity : PinnedActivity() {
    override fun active(store: Store) = store.lost.optBoolean("on")

    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        setShowWhenLocked(true)
    }

    override fun onResume() {
        super.onResume()
        if (isFinishing) return
        val store = Store(this)
        val column = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER
            setBackgroundColor(Color.rgb(16, 18, 24))
            val space = Ui.dp(context, 32)
            setPadding(space, space, space, space)
        }
        fun line(value: String, size: Float, color: Int = Color.WHITE) {
            if (value.isNotEmpty()) column.addView(TextView(this).apply { text = value; textSize = size; setTextColor(color); gravity = Gravity.CENTER
                setPadding(0, Ui.dp(context, 10), 0, Ui.dp(context, 10)) })
        }
        line("Dieses Gerät wurde verloren", 26f)
        line(store.lost.optString("message"), 20f)
        line(store.lost.optString("phone"), 30f)
        line(store.org, 16f, Color.LTGRAY)
        setContentView(column)
    }
}
