// SPDX-License-Identifier: MIT
package org.soprez.vision

import android.accessibilityservice.AccessibilityService
import android.content.Context
import android.graphics.PixelFormat
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.view.WindowManager
import android.widget.LinearLayout
import android.widget.TextView

/**
 * 1.95.0 (comme l'agent PC 1.96.0) : « Fermeture dans 9:42 » en bas de l'écran, par-dessus toutes les applis, avant une
 * fermeture annoncée par Home Assistant (`fermeture_prevue`, 2.5.12.33, sinon `preavis`). Le compteur paraît au délai
 * choisi sur l'appareil ([Local.preavisCompteur], 10 min par défaut), jamais imposé par Home Assistant ; rien pendant un
 * blocage, ni module « Préavis » coupé.
 *
 * Posé par le service d'accessibilité (TYPE_ACCESSIBILITY_OVERLAY, sans autre permission), comme le bandeau du
 * déverrouillage ; il ne prend ni le focus ni le toucher (la télécommande et le doigt restent sur l'appli). Sans le
 * service, les notifications du préavis (X, 5 et 1 min) restent seules. La partie pure ([aMontrer], [decompte]) est
 * essayée en JUnit (CompteurFermetureTest).
 */
object CompteurFermeture {
    const val DEFAUT_MIN = 10
    /** Les délais proposés dans les réglages de l'appareil. */
    val CHOIX_MIN = listOf(1, 2, 5, 10, 15, 20, 30, 45, 60)

    private const val PAS_VISIBLE_MS = 1_000L
    private const val PAS_CACHE_MS = 15_000L
    private val main by lazy { Handler(Looper.getMainLooper()) }
    @Volatile private var service: java.lang.ref.WeakReference<AccessibilityService>? = null
    private var vue: LinearLayout? = null
    private var texte: TextView? = null
    private var signatureTheme = ""

    /** Pur : faut-il montrer le compteur ? (fermeture annoncée, pas encore passée, dans le délai choisi, appareil ouvert). */
    fun aMontrer(finMs: Long, maintenantMs: Long, preavisMin: Int, verrouille: Boolean): Boolean =
        !verrouille && preavisMin > 0 && finMs > maintenantMs && finMs - maintenantMs <= preavisMin * 60_000L

    /** Pur : le temps restant en « m:ss » (« 9:05 », « 0:42 »), arrondi à la seconde supérieure. */
    fun decompte(resteMs: Long): String {
        val s = ((resteMs.coerceAtLeast(0L) + 999L) / 1000L)
        return "%d:%02d".format(java.util.Locale.ROOT, s / 60, s % 60)
    }

    private val tic = object : Runnable {
        override fun run() {
            val s = service?.get() ?: return
            val visible = mettreAJour(s)
            main.postDelayed(this, if (visible) PAS_VISIBLE_MS else PAS_CACHE_MS)
        }
    }

    fun connecter(s: AccessibilityService) {
        service = java.lang.ref.WeakReference(s)
        main.removeCallbacks(tic); main.post(tic)
    }

    /** Tout de suite (délai changé, relevé reçu) : sans attendre le prochain pas. */
    fun maintenant() { main.post { main.removeCallbacks(tic); tic.run() } }

    fun retirer(s: Context) {
        main.removeCallbacks(tic)
        enlever(s)
    }

    private fun enlever(s: Context) {
        vue?.let { v -> try { (s.getSystemService(Context.WINDOW_SERVICE) as WindowManager).removeView(v) } catch (_: Exception) {} }
        vue = null; texte = null
    }

    private fun dp(ctx: Context, v: Float): Int = TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, v, ctx.resources.displayMetrics).toInt()

    /** Rend vrai si le compteur est affiché. */
    private fun mettreAJour(s: AccessibilityService): Boolean {
        val maintenant = System.currentTimeMillis()
        val fin = Etat.fermeturePrevue
        val montrer = Config(s).inscrit && Modules.actif(s, Modules.PREAVIS) &&
            aMontrer(fin, maintenant, Local.preavisCompteur(s), Etat.verrouilleEffectif())
        val th = Ui.themeActif(s)
        val sig = "${th.nom}|${th.carte}|${th.encre}|${th.pourpre}"
        if (!montrer || sig != signatureTheme) enlever(s)
        if (!montrer) return false
        val t = s.getString(R.string.compteur_fermeture, decompte(fin - maintenant))
        texte?.let { it.text = t; vue?.contentDescription = t; return true }
        signatureTheme = sig
        val wm = s.getSystemService(Context.WINDOW_SERVICE) as WindowManager
        val pastille = LinearLayout(s).apply {
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(s, 16f), dp(s, 8f), dp(s, 16f), dp(s, 8f))
            background = GradientDrawable().apply {
                cornerRadius = dp(s, 22f).toFloat()
                setColor((th.carte and 0x00FFFFFF) or 0xEE000000.toInt())
                setStroke(dp(s, 1.5f), th.pourpre)
            }
            contentDescription = t
            importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_YES
        }
        val txt = TextView(s).apply {
            text = t; setTextColor(th.encre); textSize = 15f
            typeface = Polices.demiGras(s)
            // Les chiffres ne dansent pas d'une seconde à l'autre.
            fontFeatureSettings = "tnum"
        }
        pastille.addView(txt)
        val tele = ReglagesTvActivity.estTele(s)
        val lp = WindowManager.LayoutParams(WindowManager.LayoutParams.WRAP_CONTENT, WindowManager.LayoutParams.WRAP_CONTENT,
            WindowManager.LayoutParams.TYPE_ACCESSIBILITY_OVERLAY,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE or WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN,
            PixelFormat.TRANSLUCENT).apply {
            // En bas à droite, comme sur le PC ; au-dessus de la barre de navigation d'un téléphone.
            gravity = Gravity.BOTTOM or Gravity.END
            x = dp(s, if (tele) 48f else 16f); y = dp(s, if (tele) 36f else 72f)
            title = "Vision : fermeture dans"
            if (Build.VERSION.SDK_INT >= 28) layoutInDisplayCutoutMode = WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
        }
        try { wm.addView(pastille, lp); vue = pastille; texte = txt } catch (_: Exception) { vue = null; texte = null; return false }
        return true
    }
}
