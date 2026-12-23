// SPDX-License-Identifier: MIT
package org.soprez.vision

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.drawable.BitmapDrawable
import android.graphics.drawable.Drawable
import android.graphics.drawable.LayerDrawable
import android.os.Handler
import android.os.Looper
import android.widget.ImageView
import org.json.JSONObject
import java.util.concurrent.ConcurrentHashMap

/**
 * 1.81.0 (point 14 bis) : les pochettes des lecteurs (widget d'un lecteur de Home Assistant), lues par Vision dans Home
 * Assistant (/api/pc_parental/party/pochette) avec l'identifiant de l'appareil : jamais l'adresse de l'image ni
 * son jeton. Une empreinte (`pochette`, dans les attributs) dit quand le morceau change ; on garde les dernières.
 *
 * 1.90.2 (essai de l'auteur : « carré gris après Suivant, la pochette arrive une minute
 * après ») : juste après un changement de titre, Home Assistant n'a parfois pas encore l'image (réponse vide ou
 * délai). Avant, cette absence était retenue pour de bon ; maintenant on réessaie vite ([ATTENTES_MS]) et l'image se
 * pose d'elle-même. Les pochettes sont aussi gardées sur disque ([CachePochettes]).
 *
 * 1.93.06 (retour d'essai) :
 * - **la pochette reste jusqu'à l'arrivée de la suivante** : jamais de case vide entre deux titres. En attendant, la
 *   dernière pochette montrée pour ce lecteur ;
 * - **fondu de 200 ms, ease-out** (courbe d'entrée de Vision) de l'ancienne vers la nouvelle ; immédiat si les
 *   animations sont supprimées ;
 * - **un vrai cache** : en mémoire, borné en octets (et plus en nombre d'images) ; sur disque, gardé d'un
 *   lancement à l'autre (borné, les plus anciennes partent d'abord).
 */
object Pochettes {
    private val main by lazy { Handler(Looper.getMainLooper()) }
    /** En mémoire : au plus 1/8 de la mémoire de l'appli, et jamais plus de 16 Mo (une télé a souvent 2 Go en tout). */
    private val cache = object : android.util.LruCache<String, Bitmap>(memoireMax(Runtime.getRuntime().maxMemory())) {
        override fun sizeOf(key: String, value: Bitmap) = value.byteCount
    }
    /** La dernière pochette posée pour chaque lecteur : elle reste à l'écran jusqu'à l'arrivée de la suivante. */
    private val derniere = ConcurrentHashMap<String, Bitmap>()

    /** La taille du cache en mémoire (octets) pour une appli qui a droit à [maxOctets]. Pur. */
    fun memoireMax(maxOctets: Long): Int = minOf(maxOctets / 8, 16L * 1024 * 1024).coerceAtLeast(2L * 1024 * 1024).toInt()

    /** La durée du fondu entre deux pochettes. */
    const val FONDU_MS = 200L
    private val enCours = ConcurrentHashMap.newKeySet<String>()
    /** Les essais ratés d'une pochette : (nombre, heure du prochain essai). */
    private val essais = ConcurrentHashMap<String, Pair<Int, Long>>()
    /** Délais des nouveaux essais après une réponse vide ou un échec (puis on attend un nouveau titre). */
    val ATTENTES_MS = longArrayOf(800, 1_500, 3_000, 6_000, 12_000, 25_000)

    fun garde(entite: String, empreinte: String): Bitmap? = cache.get("$entite|$empreinte")

    /** Pure : le délai avant le n-ième nouvel essai (n à partir de 1), ou null s'il n'y en a plus. */
    fun attente(n: Int): Long? = ATTENTES_MS.getOrNull(n - 1)

    /** Pose la pochette dans l'image (tout de suite si elle est gardée, sinon dès qu'elle arrive) ; vide sans empreinte. */
    fun poser(ctx: Context, vue: ImageView, entite: String, empreinte: String) {
        val cle = "$entite|$empreinte"
        if (vue.tag == cle && vue.drawable != null && garde(entite, empreinte) != null) return  // déjà posée
        vue.tag = cle
        if (empreinte.isEmpty()) { vue.setImageDrawable(null); return }
        garde(entite, empreinte)?.let { montrer(vue, entite, it); return }
        // En attendant : la pochette d'avant (jamais une case vide).
        derniere[entite]?.let { if ((vue.drawable as? BitmapDrawable)?.bitmap !== it) vue.setImageBitmap(it) }
        val e = essais[cle]
        if (e != null && System.currentTimeMillis() < e.second) return  // un nouvel essai est déjà prévu
        if (!enCours.add(cle)) return
        val app = ctx.applicationContext
        Thread {
            val bmp = charger(app, entite, cle)
            enCours.remove(cle)
            if (bmp != null) {
                essais.remove(cle)
                main.post { if (vue.tag == cle) montrer(vue, entite, bmp) }
                return@Thread
            }
            // Pas encore d'image (titre qui vient de changer) ou échec : nouvel essai bientôt, si la vue montre encore ce titre.
            val n = (essais[cle]?.first ?: 0) + 1
            // 1.93.06 (essai 9.7 de la TCL) : une pochette qui n'arrive pas se lit dans le journal.
            Journal.i("VisionPochette", "pochette de $entite pas encore là (essai $n${if (attente(n) == null) ", abandon jusqu'au titre suivant" else ""})")
            val delai = attente(n) ?: return@Thread
            essais[cle] = n to (System.currentTimeMillis() + delai)
            main.postDelayed({ if (vue.tag == cle) poser(app, vue, entite, empreinte) }, delai)
        }.also { it.isDaemon = true }.start()
    }

    /** Pose [bmp] : un fondu depuis ce que la vue montre (l'ancienne pochette), sauf si c'est la même ou rien. */
    private fun montrer(vue: ImageView, entite: String, bmp: Bitmap) {
        derniere[entite] = bmp
        val avant: Drawable? = vue.drawable
        if (avant == null || (avant as? BitmapDrawable)?.bitmap === bmp || !Anim.actif(vue.context) || !vue.isAttachedToWindow) {
            vue.setImageBitmap(bmp); return
        }
        val bas = (avant as? LayerDrawable)?.let { it.getDrawable(it.numberOfLayers - 1) } ?: avant
        val haut = BitmapDrawable(vue.resources, bmp).apply { alpha = 0 }
        vue.setImageDrawable(LayerDrawable(arrayOf(bas, haut)))
        android.animation.ValueAnimator.ofInt(0, 255).apply {
            duration = FONDU_MS
            interpolator = Anim.interpolateurEntree
            addUpdateListener { haut.alpha = it.animatedValue as Int; vue.invalidate() }
            addListener(object : android.animation.AnimatorListenerAdapter() {
                override fun onAnimationEnd(a: android.animation.Animator) { if ((vue.drawable as? LayerDrawable)?.getDrawable(1) === haut) vue.setImageBitmap(bmp) }
            })
            start()
        }
    }

    private fun charger(app: Context, entite: String, cle: String): Bitmap? {
        CachePochettes.lire(app, cle)?.let { o -> decoder(o)?.let { b -> cache.put(cle, b); return b } }
        val octets = try {
            val cfg = Config(app)
            Net.postBytes(app, cfg, "/api/pc_parental/party/pochette",
                JSONObject().put("id", cfg.id).put("secret", cfg.secret).put("entite", entite), 10_000)
        } catch (_: Exception) { null }
        if (octets == null || octets.isEmpty()) return null
        val bmp = decoder(octets) ?: return null
        cache.put(cle, bmp)
        CachePochettes.ecrire(app, cle, octets)
        return bmp
    }

    private fun decoder(o: ByteArray): Bitmap? = try { BitmapFactory.decodeByteArray(o, 0, o.size) } catch (_: Exception) { null }

    /** Essais : une pochette gardée en mémoire, comme si elle venait d'arriver. */
    internal fun essaiGarder(entite: String, empreinte: String, b: Bitmap) { cache.put("$entite|$empreinte", b) }

    /** Essais : repartir de rien, mémoire et disque. */
    internal fun essaiVider(ctx: Context) { cache.evictAll(); derniere.clear(); essais.clear(); CachePochettes.essaiVider(ctx) }
}
