/*
 * Datei:        android-agent/src/main/kotlin/de/phytech/rimperio/mdm/Ui.kt
 * Projekt:      RIMPERIO-App
 * Autor:        Phydran6
 * Version:      2027.01.01.22.30.00
 * Beschreibung: Bausteine der Oberfläche: Seite, Karten, Zeilen, Knöpfe – ohne fremde Bibliothek, hell und dunkel.
 */
package de.phytech.rimperio.mdm

import android.app.Activity
import android.content.Context
import android.content.res.ColorStateList
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.graphics.drawable.RippleDrawable
import android.os.Build
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.view.ViewGroup.LayoutParams.MATCH_PARENT
import android.view.ViewGroup.LayoutParams.WRAP_CONTENT
import android.view.Window
import android.view.WindowInsets
import android.widget.Button
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.ProgressBar
import android.widget.ScrollView
import android.widget.Switch
import android.widget.TextView

object Ui {
    fun dp(context: Context, value: Int) = (value * context.resources.displayMetrics.density).toInt()

    fun shape(context: Context, fill: Int, radius: Int, line: Int? = null) = GradientDrawable().apply {
        setColor(fill)
        cornerRadius = dp(context, radius).toFloat()
        if (line != null) setStroke(dp(context, 1), line)
    }

    @Suppress("DEPRECATION")
    fun fullscreen(window: Window) {
        if (Build.VERSION.SDK_INT >= 30) {
            window.setDecorFitsSystemWindows(false)
            window.insetsController?.hide(WindowInsets.Type.systemBars())
            window.insetsController?.systemBarsBehavior = android.view.WindowInsetsController.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
        } else window.decorView.systemUiVisibility = View.SYSTEM_UI_FLAG_FULLSCREEN or View.SYSTEM_UI_FLAG_HIDE_NAVIGATION or
            View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY or View.SYSTEM_UI_FLAG_LAYOUT_STABLE
    }
}

/** Dinge untereinander: Text, Zeilen, Knöpfe. Seite und Karte können dasselbe. */
open class Box(protected val context: Context, val column: LinearLayout) {
    protected fun color(id: Int) = context.getColor(id)

    fun <T : View> add(view: T, top: Int, width: Int = MATCH_PARENT): T {
        column.addView(view, LinearLayout.LayoutParams(width, WRAP_CONTENT).apply { topMargin = if (column.childCount == 0) 0 else Ui.dp(context, top) })
        return view
    }

    fun text(value: String, tone: Int = R.color.soft, size: Float = 15f, top: Int = 6) = add(TextView(context).apply {
        text = value
        textSize = size
        setTextColor(color(tone))
        setLineSpacing(0f, 1.12f)
    }, top)

    fun heading(value: String) = text(value, R.color.ink, 17f, 16).apply { typeface = MEDIUM; isAccessibilityHeading = true }

    /** Beschriftung links, Wert rechts. */
    fun row(label: String, value: String, tone: Int = R.color.ink) = add(LinearLayout(context).apply {
        addView(TextView(context).apply { text = label; textSize = 15f; setTextColor(color(R.color.soft)) }, LinearLayout.LayoutParams(0, WRAP_CONTENT, 1f))
        addView(TextView(context).apply { text = value; textSize = 15f; typeface = MEDIUM; gravity = Gravity.END; setTextColor(color(tone)) },
            LinearLayout.LayoutParams(0, WRAP_CONTENT, 1.4f))
    }, 10)

    /** Aufzählung mit Zeichen davor: „1“, „✓“, „–“. */
    fun point(mark: String, value: String, tone: Int = R.color.accent) = add(LinearLayout(context).apply {
        addView(TextView(context).apply { text = mark; textSize = 15f; typeface = MEDIUM; setTextColor(color(tone)) },
            LinearLayout.LayoutParams(Ui.dp(context, 26), WRAP_CONTENT))
        addView(TextView(context).apply { text = value; textSize = 15f; setTextColor(color(R.color.ink)); setLineSpacing(0f, 1.12f) },
            LinearLayout.LayoutParams(0, WRAP_CONTENT, 1f))
    }, 8)

    fun button(value: String, main: Boolean = true, tone: Int = R.color.accent, work: () -> Unit) = add(press(value, main, tone, work), 14)

    fun busy() = add(ProgressBar(context), 28)

    /** Name und Erklärung links, Schalter rechts. [work] bekommt, was die Person will; gezeichnet wird danach neu. */
    @android.annotation.SuppressLint("UseSwitchCompatOrMaterialCode")
    fun toggle(title: String, below: String, on: Boolean, enabled: Boolean = true, work: (Boolean) -> Unit) = add(LinearLayout(context).apply {
        gravity = Gravity.CENTER_VERTICAL
        val texts = Box(context, LinearLayout(context).apply { orientation = LinearLayout.VERTICAL })
        texts.text(title, R.color.ink, 17f).apply { typeface = MEDIUM; isAccessibilityHeading = true }
        if (below.isNotEmpty()) texts.text(below, size = 14f, top = 2)
        addView(texts.column, LinearLayout.LayoutParams(0, WRAP_CONTENT, 1f).apply { marginEnd = Ui.dp(context, 12) })
        addView(Switch(context).apply {
            isChecked = on
            isEnabled = enabled
            contentDescription = title
            minHeight = Ui.dp(context, 48)
            val marks = arrayOf(intArrayOf(android.R.attr.state_checked), intArrayOf())
            thumbTintList = ColorStateList(marks, intArrayOf(color(R.color.accent), color(R.color.soft)))
            trackTintList = ColorStateList(marks, intArrayOf(color(R.color.accent), color(R.color.soft)))
            setOnCheckedChangeListener { _, wanted -> work(wanted) }
        }, LinearLayout.LayoutParams(WRAP_CONTENT, WRAP_CONTENT))
    }, 0)

    fun press(value: String, main: Boolean, tone: Int = R.color.accent, work: () -> Unit) = Button(context).apply {
        text = value
        textSize = 16f
        isAllCaps = false
        typeface = MEDIUM
        stateListAnimator = null
        minHeight = Ui.dp(context, 50)
        minimumHeight = minHeight
        val side = Ui.dp(context, 16)
        val high = Ui.dp(context, 10)
        val shape = if (main) Ui.shape(context, color(tone), 14) else Ui.shape(context, color(R.color.card), 14, color(R.color.line))
        background = RippleDrawable(ColorStateList.valueOf(color(R.color.line)), shape, null)
        setPadding(side, high, side, high)
        setTextColor(color(if (main) R.color.on_accent else tone))
        setOnClickListener { work() }
    }

    companion object { val MEDIUM: Typeface = Typeface.create("sans-serif-medium", Typeface.NORMAL) }
}

/** Eine Bildschirmseite: Kopf mit Logo und Titel, darunter Karten. In jeder Schriftgröße lesbar, auf Tablets nicht überbreit. */
@Suppress("DEPRECATION")
class Page(activity: Activity, name: String = "") : Box(activity, LinearLayout(activity).apply { orientation = LinearLayout.VERTICAL }) {
    init {
        val space = Ui.dp(activity, 20)
        val scroll = ScrollView(activity).apply { addView(column); isFillViewport = true; clipToPadding = false; setBackgroundColor(color(R.color.page)); setPadding(space, space, space, space) }
        scroll.setOnApplyWindowInsetsListener { view, insets ->
            val spare = ((view.resources.displayMetrics.widthPixels - Ui.dp(activity, 600)) / 2).coerceAtLeast(space)
            view.setPadding(insets.systemWindowInsetLeft + spare, insets.systemWindowInsetTop + space,
                insets.systemWindowInsetRight + spare, insets.systemWindowInsetBottom + space)
            insets
        }
        // Dieselbe Seite noch einmal ([name]), etwa nach einem Abgleich: An der Stelle bleiben, an der die Person gerade liest.
        val before = activity.findViewById<ViewGroup>(android.R.id.content)?.getChildAt(0)
        val place = if (name.isNotEmpty() && before?.tag == name) before.scrollY else 0
        scroll.tag = name
        if (place > 0) scroll.addOnLayoutChangeListener(object : View.OnLayoutChangeListener {
            override fun onLayoutChange(view: View, left: Int, top: Int, right: Int, bottom: Int, wasLeft: Int, wasTop: Int, wasRight: Int, wasBottom: Int) {
                view.removeOnLayoutChangeListener(this)
                view.scrollTo(0, place)
            }
        })
        activity.setContentView(scroll)
    }

    fun head(title: String, below: String = "") = add(LinearLayout(context).apply {
        gravity = Gravity.CENTER_VERTICAL
        val size = Ui.dp(context, 64)
        addView(ImageView(context).apply {
            setImageResource(R.drawable.logo)
        }, LinearLayout.LayoutParams(size, size).apply { marginEnd = Ui.dp(context, 14) })
        val texts = Box(context, LinearLayout(context).apply { orientation = LinearLayout.VERTICAL })
        texts.text(title, R.color.ink, 22f).apply { typeface = MEDIUM; isAccessibilityHeading = true }
        if (below.isNotEmpty()) texts.text(below, top = 2)
        addView(texts.column, LinearLayout.LayoutParams(0, WRAP_CONTENT, 1f))
    }, 0)

    /** [tone]: Farbe des Rands, z. B. für Fehler. */
    fun card(tone: Int = R.color.line, fill: Box.() -> Unit): LinearLayout {
        val inner = LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
            val space = Ui.dp(context, 18)
            setPadding(space, space, space, space)
            background = Ui.shape(context, color(R.color.card), 18, color(tone))
        }
        Box(context, inner).fill()
        return add(inner, 16)
    }

    /** Name und Fassung der App (Semantic Versioning, agent.properties) – am Fuß jeder Hauptseite, auch vor der Anmeldung. */
    fun version(): TextView {
        val info = context.packageManager.getPackageInfo(context.packageName, 0)
        return text("${info.applicationInfo?.loadLabel(context.packageManager)} · Version ${info.versionName}${if (BuildInfo.beta(info.versionName.orEmpty())) " · Beta" else ""}", size = 13f, top = 20).apply { gravity = Gravity.CENTER }
    }
}
