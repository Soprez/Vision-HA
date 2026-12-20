// SPDX-License-Identifier: MIT
package org.soprez.vision

import android.accessibilityservice.AccessibilityService
import android.animation.AnimatorSet
import android.animation.ObjectAnimator
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.PixelFormat
import android.graphics.Rect
import android.graphics.RectF
import android.graphics.drawable.GradientDrawable
import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioTrack
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.view.WindowManager
import android.view.animation.OvershootInterpolator
import android.widget.FrameLayout
import android.widget.TextView
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.lang.ref.WeakReference

/**
 * 1.96.0 (comme l'agent PC 1.97.0) : une petite scène animée jouée par-dessus ce qui est ouvert, sur la télé comme sur le
 * téléphone. Deux origines :
 * - un message envoyé avec une animation (`pc_parental.envoyer`, champ `animation`, intégration 2.5.12.32) : la recette
 *   arrive dans le message (`animation`), une fois par message, au plus une toutes les [ECART_MESSAGES_MS] ;
 * - « trop de bruit » : la mesure du niveau sonore dépasse le seuil ; le bloc `son.animation` du relevé (2.5.12.34) dit si
 *   l'appareil la joue, avec ou sans son, et au plus une par `repos_s` ; sa recette est la planche « colere ».
 *
 * L'image est une planche PNG 32 bits (images × colonnes, cel shading) servie sans compte par Home Assistant et gardée
 * sur l'appareil (l'adresse change avec le dessin). Le son est synthétisé ici (mêmes notes que le PC), aucun fichier.
 *
 * La scène est une fenêtre qui ne prend ni le focus ni le toucher : rien n'est fermé ni mis en pause, la télécommande
 * et le doigt restent sur l'appli. Posée par le service d'accessibilité (TYPE_ACCESSIBILITY_OVERLAY, sans autre
 * permission), sinon par « Afficher par-dessus les autres applis » ; sans l'un ni l'autre, le message reste seul.
 * « Supprimer les animations » d'Android : la première image seule, sans mouvement. La partie pure (recette, découpe,
 * cadence, son) est essayée en JUnit (SceneAnimeeTest).
 */
object SceneAnimee {
    /** Au plus une animation de message par cet écart (comme le PC). */
    const val ECART_MESSAGES_MS = 30_000L
    private const val PREFS = "scenes_animees"
    private val main by lazy { Handler(Looper.getMainLooper()) }
    @Volatile private var service: WeakReference<AccessibilityService>? = null
    private var vueEnCours: View? = null
    private var hoteEnCours: Context? = null

    // ------------------------------------------------------------------ Logique pure

    /** Ce que dit la recette envoyée par Home Assistant (animations.py), bornée comme sur le PC. */
    data class Recette(
        val id: String, val texte: String, val son: String, val dureeS: Double, val image: String, val version: String,
        val images: Int, val colonnes: Int, val ips: Double,
    ) {
        companion object {
            fun lire(o: JSONObject?): Recette? {
                o ?: return null
                val id = o.optString("id").trim()
                val image = o.optString("image").trim()
                if (id.isEmpty() || image.isEmpty() || !id.matches(Regex("[a-z0-9_-]{1,40}"))) return null
                return Recette(
                    id = id, texte = o.optString("texte").take(80), son = o.optString("son", "aucun").ifEmpty { "aucun" },
                    dureeS = o.optDouble("duree", 6.0).let { if (it.isNaN()) 6.0 else it }.coerceIn(3.0, 20.0),
                    image = image, version = o.optString("version").filter { it.isLetterOrDigit() }.take(16).ifEmpty { "0" },
                    images = o.optInt("images", 16).coerceIn(1, 64), colonnes = o.optInt("colonnes", 4).coerceIn(1, 16),
                    ips = o.optDouble("ips", 12.0).let { if (it.isNaN()) 12.0 else it }.coerceIn(1.0, 30.0),
                )
            }
        }

        /** Le nom du fichier gardé sur l'appareil : un nouveau dessin (autre version) donne un autre fichier. */
        val fichier: String get() = "$id-$version.png"
    }

    /** L'adresse complète de la planche : l'image est un chemin de Home Assistant (`/api/pc_parental/animation/…`). */
    fun url(base: String, image: String): String? = when {
        image.startsWith("https://") || image.startsWith("http://") -> image
        image.startsWith("/") && base.isNotEmpty() -> base.trimEnd('/') + image
        else -> null
    }

    /** Une case de la planche : coin haut gauche et côté, en pixels. */
    data class Case(val x: Int, val y: Int, val cote: Int)

    /** Les cases de la planche dans l'ordre de lecture, sans déborder de l'image. */
    fun cases(largeur: Int, hauteur: Int, images: Int, colonnes: Int): List<Case> {
        if (largeur <= 0 || hauteur <= 0 || colonnes <= 0) return emptyList()
        val cote = largeur / colonnes
        if (cote <= 0) return emptyList()
        val l = ArrayList<Case>()
        for (k in 0 until images) {
            val x = (k % colonnes) * cote; val y = (k / colonnes) * cote
            if (x + cote > largeur || y + cote > hauteur) break
            l += Case(x, y, cote)
        }
        return l
    }

    /** L'image à montrer après [ecouleMs], en boucle à [ips] images par seconde ; la première seule si rien ne bouge. */
    fun image(ecouleMs: Long, ips: Double, nombre: Int, bouge: Boolean): Int =
        if (!bouge || nombre <= 1) 0 else ((ecouleMs.coerceAtLeast(0L) * ips / 1000.0).toLong() % nombre).toInt()

    /** La clé d'un message (pour ne jouer son animation qu'une fois) : son uid, sinon son numéro. */
    fun cle(m: JSONObject): String = m.optString("uid").ifEmpty { m.optInt("id", 0).takeIf { it > 0 }?.let { "id:$it" } ?: "" }

    /** Le volume du son d'un message : 0 si le message ou l'appareil est en silencieux (comme le PC), 40 sinon. */
    fun volumeMessage(sonMessage: String, sonAppareil: String): Int =
        if (sonAppareil == MessagesV2.SON_SILENCIEUX || sonMessage.contains("silent", true) || sonMessage.contains("silencieux", true)) 0 else 40

    /**
     * Le son, synthétisé en PCM 16 bits mono à [TAUX] Hz (mêmes notes que l'agent PC) : fanfare, cloche, carillon, pouf,
     * sifflet, tictac. Null pour « aucun », un nom inconnu ou un volume nul.
     */
    const val TAUX = 22050

    fun synthese(nom: String, volume: Int): ShortArray? {
        if (volume <= 0) return null
        // Une note : fréquence de départ, d'arrivée, début (s), durée (s), bruit ?, décroissance.
        data class Note(val f0: Double, val f1: Double, val debut: Double, val duree: Double, val bruit: Boolean, val decroit: Double)
        val notes: List<Note> = when (nom) {
            "fanfare" -> listOf(Note(523.0, 523.0, 0.0, 0.14, false, 3.0), Note(659.0, 659.0, 0.15, 0.14, false, 3.0),
                Note(784.0, 784.0, 0.3, 0.14, false, 3.0), Note(1047.0, 1047.0, 0.45, 0.5, false, 4.0))
            "cloche" -> listOf(Note(880.0, 880.0, 0.0, 1.2, false, 4.0), Note(1320.0, 1320.0, 0.0, 0.8, false, 6.0))
            "carillon" -> listOf(Note(1568.0, 1568.0, 0.0, 0.5, false, 6.0), Note(1319.0, 1319.0, 0.2, 0.5, false, 6.0),
                Note(1047.0, 1047.0, 0.4, 0.8, false, 5.0))
            "pouf" -> listOf(Note(0.0, 0.0, 0.0, 0.4, true, 6.0))
            "sifflet" -> listOf(Note(900.0, 2200.0, 0.0, 1.0, false, 0.0), Note(0.0, 0.0, 1.0, 0.4, true, 6.0))
            "tictac" -> (0 until 6).map { k -> val f = if (k % 2 == 1) 1200.0 else 1800.0; Note(f, f, 0.3 * k, 0.03, false, 60.0) }
            else -> return null
        }
        val fin = notes.maxOf { it.debut + it.duree }
        val total = (TAUX * fin).toInt() + 1
        val mix = DoubleArray(total)
        val alea = java.util.Random(7)
        for (n in notes) {
            val deb = (TAUX * n.debut).toInt(); val len = (TAUX * n.duree).toInt()
            var phase = 0.0; var bas = 0.0
            var i = 0
            while (i < len && deb + i < total) {
                val t = i.toDouble() / TAUX; val u = i.toDouble() / len
                val env = minOf(1.0, t / 0.01) * Math.exp(-n.decroit * t) * minOf(1.0, (1.0 - u) / 0.1)
                val v = if (n.bruit) { bas += 0.22 * ((alea.nextDouble() * 2 - 1) - bas); 2.2 * bas }
                else { phase += 2 * Math.PI * (n.f0 + (n.f1 - n.f0) * u) / TAUX; Math.sin(phase) }
                mix[deb + i] += env * v
                i++
            }
        }
        val a = (volume.coerceIn(0, 100) / 100.0) * 0.6
        return ShortArray(total) { k -> (mix[k] * a).coerceIn(-1.0, 1.0).times(32000).toInt().toShort() }
    }

    // ------------------------------------------------------------------ Les origines

    fun connecter(s: AccessibilityService) { service = WeakReference(s) }

    fun deconnecter(s: AccessibilityService) {
        if (service?.get() === s) service = null
        main.post { if (hoteEnCours === s) enlever() }
    }

    /** Les messages du relevé (`notify`) : joue l'animation jointe à un message nouveau. */
    fun depuisMessages(ctx: Context, a: JSONArray?) {
        a ?: return
        if (!Modules.actif(ctx, Modules.MESSAGES)) return
        for (i in 0 until a.length()) {
            val m = a.optJSONObject(i) ?: continue
            val recette = Recette.lire(m.optJSONObject("animation")) ?: continue
            val cle = cle(m)
            if (cle.isEmpty() || dejaJoue(ctx, cle)) continue
            val p = prefs(ctx)
            val maintenant = System.currentTimeMillis()
            // 1.96.1 : une animation seule (type « animation ») est le message lui-même : jamais sautée, toujours en bas
            // à droite (pas de carte à éviter).
            val seule = m.optString("type") == "animation"
            if (!seule && maintenant - p.getLong("message_a", 0L) < ECART_MESSAGES_MS) continue
            p.edit().putLong("message_a", maintenant).apply()
            val volume = volumeMessage(m.optString("sound"), MessagesV2.sonAppareil(ctx))
            val coin = if (!seule && m.optString("position").contains("droite")) Gravity.START else Gravity.END
            jouer(ctx, recette, volume, coin)
        }
    }

    /** « Trop de bruit » : un dépassement vient d'être constaté par la mesure ; [bloc] est `son.animation` du relevé. */
    fun depuisBruit(ctx: Context, bloc: JSONObject?) {
        bloc ?: return
        if (!bloc.optBoolean("actif") || !Modules.actif(ctx, Modules.SON)) return
        val recette = Recette.lire(bloc.optJSONObject("recette")) ?: return
        val repos = bloc.optInt("repos_s", 60).coerceIn(10, 600) * 1000L
        val p = prefs(ctx)
        val maintenant = System.currentTimeMillis()
        if (maintenant - p.getLong("bruit_a", 0L) < repos) return
        p.edit().putLong("bruit_a", maintenant).apply()
        val volume = if (bloc.optBoolean("son", true)) bloc.optInt("volume", 40).coerceIn(0, 100) else 0
        jouer(ctx, recette, volume, Gravity.END)
    }

    private fun prefs(ctx: Context) = ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    @Synchronized private fun dejaJoue(ctx: Context, cle: String): Boolean {
        val vus = (prefs(ctx).getString("vus", "") ?: "").split(',').filter { it.isNotEmpty() }
        if (cle in vus) return true
        prefs(ctx).edit().putString("vus", (vus.takeLast(99) + cle).joinToString(",")).apply()
        return false
    }

    // ------------------------------------------------------------------ La planche

    /** Télécharge la planche une fois (hors du fil principal), puis joue la scène. */
    fun jouer(ctx: Context, r: Recette, volume: Int, coin: Int) {
        val app = ctx.applicationContext
        Thread {
            val bmp = planche(app, r) ?: return@Thread
            val son = try { synthese(r.son, volume) } catch (_: Exception) { null }
            main.post { montrer(app, r, bmp, son, coin) }
        }.start()
    }

    private fun planche(ctx: Context, r: Recette): Bitmap? {
        val dossier = File(ctx.filesDir, "animations").apply { mkdirs() }
        val f = File(dossier, r.fichier)
        if (!f.exists()) {
            val cfg = Config(ctx)
            val bases = cfg.adresses()
            var octets: ByteArray? = null
            for (b in bases) { val u = url(b, r.image) ?: continue; octets = Net.getBytes(ctx, u, 20_000); if (octets != null) break }
            val donnees = octets ?: return null
            if (donnees.size < 8) return null
            // Les anciennes versions de cette animation ne servent plus.
            dossier.listFiles()?.filter { it.name.startsWith(r.id + "-") && it.name != r.fichier }?.forEach { it.delete() }
            try {
                val tmp = File(dossier, r.fichier + ".tmp")
                tmp.writeBytes(donnees)
                if (!tmp.renameTo(f)) return BitmapFactory.decodeByteArray(donnees, 0, donnees.size)
            } catch (_: Exception) { return BitmapFactory.decodeByteArray(donnees, 0, donnees.size) }
        }
        return try { BitmapFactory.decodeFile(f.path) } catch (_: Throwable) { null }
    }

    // ------------------------------------------------------------------ L'affichage

    private fun dp(ctx: Context, v: Float): Int = TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, v, ctx.resources.displayMetrics).toInt()

    /** La planche jouée image par image ; rien n'est recalculé que l'index de l'image. */
    private class VuePlanche(ctx: Context, val bmp: Bitmap, cases: List<Case>, val ips: Double, val bouge: Boolean) : View(ctx) {
        private val cases = cases.map { Rect(it.x, it.y, it.x + it.cote, it.y + it.cote) }
        private val pinceau = Paint(Paint.FILTER_BITMAP_FLAG or Paint.ANTI_ALIAS_FLAG)
        private val dest = RectF()
        private var debut = 0L
        override fun onDraw(c: Canvas) {
            if (debut == 0L) debut = android.os.SystemClock.uptimeMillis()
            val k = image(android.os.SystemClock.uptimeMillis() - debut, ips, cases.size, bouge)
            dest.set(0f, 0f, width.toFloat(), height.toFloat())
            c.drawBitmap(bmp, cases[k], dest, pinceau)
            if (bouge && cases.size > 1) postInvalidateDelayed((1000.0 / ips).toLong().coerceAtLeast(16L))
        }
    }

    private fun montrer(ctx: Context, r: Recette, bmp: Bitmap, son: ShortArray?, coin: Int) {
        enlever()
        val cases = cases(bmp.width, bmp.height, r.images, r.colonnes)
        if (cases.isEmpty()) return
        val s = service?.get()
        val hote: Context
        val type: Int
        when {
            s != null -> { hote = s; type = WindowManager.LayoutParams.TYPE_ACCESSIBILITY_OVERLAY }
            Build.VERSION.SDK_INT < 23 || android.provider.Settings.canDrawOverlays(ctx) -> {
                hote = ctx
                type = if (Build.VERSION.SDK_INT >= 26) WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY else @Suppress("DEPRECATION") WindowManager.LayoutParams.TYPE_PHONE
            }
            else -> return
        }
        val tele = ReglagesTvActivity.estTele(ctx)
        val bouge = Anim.actif(ctx)
        val cote = dp(hote, if (tele) 200f else 150f)
        val gauche = coin == Gravity.START
        val scene = FrameLayout(hote).apply {
            clipChildren = false; clipToPadding = false
            importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
        }
        val dessin = VuePlanche(hote, bmp, cases, r.ips, bouge)
        scene.addView(dessin, FrameLayout.LayoutParams(cote, cote, Gravity.BOTTOM or (if (gauche) Gravity.START else Gravity.END)).apply {
            topMargin = dp(hote, 40f)
        })
        var bulle: TextView? = null
        if (r.texte.isNotEmpty()) {
            bulle = TextView(hote).apply {
                text = r.texte; textSize = if (tele) 18f else 15f
                setTextColor(0xFF1D2233.toInt()); typeface = Polices.demiGras(hote)
                maxWidth = dp(hote, if (tele) 220f else 170f)
                setPadding(dp(hote, 14f), dp(hote, 8f), dp(hote, 14f), dp(hote, 8f))
                background = GradientDrawable().apply { cornerRadius = dp(hote, 16f).toFloat(); setColor(0xFFFFFFFF.toInt()) }
                elevation = dp(hote, 6f).toFloat()
                alpha = if (bouge) 0f else 1f
            }
            scene.addView(bulle, FrameLayout.LayoutParams(FrameLayout.LayoutParams.WRAP_CONTENT, FrameLayout.LayoutParams.WRAP_CONTENT,
                Gravity.TOP or (if (gauche) Gravity.END else Gravity.START)).apply {
                if (gauche) leftMargin = cote - dp(hote, 24f) else rightMargin = cote - dp(hote, 24f)
            })
        }
        val wm = hote.getSystemService(Context.WINDOW_SERVICE) as WindowManager
        val lp = WindowManager.LayoutParams(cote + dp(hote, if (tele) 200f else 150f), cote + dp(hote, 48f), type,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE or
                WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN or WindowManager.LayoutParams.FLAG_HARDWARE_ACCELERATED,
            PixelFormat.TRANSLUCENT).apply {
            gravity = Gravity.BOTTOM or coin
            x = dp(hote, if (tele) 40f else 12f); y = dp(hote, if (tele) 32f else 96f)
            title = "Vision : animation"
            if (Build.VERSION.SDK_INT >= 28) layoutInDisplayCutoutMode = WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
        }
        try { wm.addView(scene, lp) } catch (_: Exception) { return }
        vueEnCours = scene; hoteEnCours = hote
        val dureeMs = (r.dureeS * 1000).toLong()
        if (bouge) {
            // Entrée : monte du bas et grossit avec un petit rebond ; la bulle apparaît. Sortie : s'efface et redescend.
            scene.pivotX = if (gauche) cote * 0.5f else lp.width - cote * 0.5f
            scene.pivotY = lp.height.toFloat()
            scene.scaleX = 0.6f; scene.scaleY = 0.6f; scene.translationY = lp.height.toFloat()
            scene.animate().scaleX(1f).scaleY(1f).translationY(0f).setDuration(600).setInterpolator(OvershootInterpolator(1.2f)).start()
            bulle?.animate()?.alpha(1f)?.setStartDelay(450)?.setDuration(300)?.start()
            main.postDelayed({
                if (vueEnCours === scene) AnimatorSet().apply {
                    playTogether(ObjectAnimator.ofFloat(scene, View.ALPHA, 1f, 0f), ObjectAnimator.ofFloat(scene, View.TRANSLATION_Y, 0f, dp(hote, 30f).toFloat()))
                    duration = 600; start()
                }
            }, (dureeMs - 600).coerceAtLeast(0))
        }
        main.postDelayed({ if (vueEnCours === scene) enlever() }, dureeMs)
        if (son != null) jouerSon(son)
    }

    private fun enlever() {
        val v = vueEnCours ?: return
        val h = hoteEnCours
        vueEnCours = null; hoteEnCours = null
        try { (h?.getSystemService(Context.WINDOW_SERVICE) as? WindowManager)?.removeView(v) } catch (_: Exception) {}
    }

    private fun jouerSon(pcm: ShortArray) {
        if (Build.VERSION.SDK_INT < 23) return  // AudioTrack.Builder : Android 6 et plus ; avant, la scène reste muette.
        Thread {
            try {
                val octets = pcm.size * 2
                val piste = AudioTrack.Builder()
                    .setAudioAttributes(AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_ASSISTANCE_SONIFICATION)
                        .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION).build())
                    .setAudioFormat(AudioFormat.Builder().setEncoding(AudioFormat.ENCODING_PCM_16BIT).setSampleRate(TAUX)
                        .setChannelMask(AudioFormat.CHANNEL_OUT_MONO).build())
                    .setBufferSizeInBytes(octets).setTransferMode(AudioTrack.MODE_STATIC).build()
                piste.write(pcm, 0, pcm.size)
                piste.play()
                Thread.sleep(pcm.size * 1000L / TAUX + 200)
                piste.release()
            } catch (_: Throwable) {}
        }.start()
    }
}
