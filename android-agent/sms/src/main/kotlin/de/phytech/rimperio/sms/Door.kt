/*
 * Datei:        android-agent/sms/src/main/kotlin/de/phytech/rimperio/sms/Door.kt
 * Projekt:      RIMPERIO-App
 * Autor:        Phydran6
 * Version:      2026.12.28.20.19.00
 * Beschreibung: Der einzige Zugang zu dieser App: „RIMPERIO Verwaltung“ holt hier die SMS ab und bringt einen gesicherten Stand zurück.
 */
package de.phytech.rimperio.sms

import android.content.ContentProvider
import android.content.ContentValues
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.ParcelFileDescriptor
import de.phytech.rimperio.mdm.Problem

class Door : ContentProvider() {
    override fun onCreate(): Boolean {
        Restore.tidy(context!!)
        return true
    }

    /** Die Gegenstelle ist Addon.kt in der Verwaltungs-App. Ging etwas nicht, steht der Grund unter „problem“. */
    override fun call(method: String, arg: String?, extras: Bundle?): Bundle {
        val context = context!!
        // Android hat geprüft, dass der Name zum Aufrufer gehört. Dieselbe Unterschrift hat nur, wer den Schlüssel des Herstellers hat.
        if (callingPackage != AGENT || context.packageManager.checkSignatures(context.packageName, AGENT) != PackageManager.SIGNATURE_MATCH)
            throw SecurityException("Nur für RIMPERIO Verwaltung")
        return try {
            when (method) {
                "save" -> Bundle().apply { putInt("count", Messages.save(context, ParcelFileDescriptor.AutoCloseOutputStream(file(extras)))) }
                "take" -> Bundle().apply { putInt("count", Restore.take(context, file(extras))) }
                "state" -> Restore.state(context)
                "drop" -> { Restore.drop(context); Restore.state(context) }
                else -> throw Problem("Das kennt diese Fassung von RIMPERIO SMS noch nicht")
            }
        } catch (error: Exception) {
            Bundle().apply {
                putString("problem", when (error) {
                    is Problem -> error.message
                    is SecurityException -> "Am Handy fehlt die Erlaubnis für SMS"
                    else -> "RIMPERIO SMS: ${error.message ?: error.javaClass.simpleName}"
                })
            }
        }
    }

    private fun file(extras: Bundle?): ParcelFileDescriptor = (if (Build.VERSION.SDK_INT >= 33) extras?.getParcelable("file", ParcelFileDescriptor::class.java)
        else @Suppress("DEPRECATION") extras?.getParcelable("file")) ?: throw Problem("Die Datei fehlt")

    // Tabellen gibt es hier keine.
    override fun query(uri: Uri, columns: Array<out String>?, where: String?, values: Array<out String>?, sort: String?) = null
    override fun getType(uri: Uri): String? = null
    override fun insert(uri: Uri, values: ContentValues?): Uri? = null
    override fun delete(uri: Uri, where: String?, values: Array<out String>?) = 0
    override fun update(uri: Uri, values: ContentValues?, where: String?, more: Array<out String>?) = 0

    companion object { const val AGENT = "de.phytech.rimperio.mdm" }
}
