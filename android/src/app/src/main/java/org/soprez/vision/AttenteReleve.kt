package org.soprez.vision

import android.content.Context
import org.json.JSONObject

/**
 * 1.97.0 (Home Assistant 2.5.12.41) : réveil du relevé. Entre deux relevés (20 s), l'appli attend ses messages sur
 * `/api/pc_parental/attendre` : Home Assistant garde la requête ouverte sans rien calculer et répond dès qu'un message
 * est mis dans la file de cet appareil. Le relevé part alors tout de suite, au lieu d'attendre jusqu'à 20 s.
 *
 * Un fil à part, jamais celui du relevé : une attente ouverte ne retarde rien. Sans le bloc `attente` dans le relevé
 * (Home Assistant d'avant), ou après une erreur, l'appli se contente du relevé, en réessayant de plus en plus tard.
 */
object AttenteReleve {
    private const val DELAI_S = 25
    @Volatile private var fil: Thread? = null

    /** Le numéro de réveil suivant, après une réponse : null au premier appel ou après une erreur. */
    fun suivant(r: JSONObject): Long? = if (r.has("v")) r.optLong("v") else null

    /** Attente avant de réessayer après n erreurs de suite : 5, 10, 20… s, jamais plus de 5 min. */
    fun repli(echecs: Int): Long = if (echecs <= 0) 0L else minOf(300_000L, 5_000L shl minOf(6, echecs - 1))

    @Synchronized
    fun demarrer(ctx: Context, reveil: () -> Unit) {
        if (fil?.isAlive == true) return
        val app = ctx.applicationContext
        fil = Thread({ boucle(app, reveil) }, "vision-attente").apply { isDaemon = true; start() }
    }

    @Synchronized
    fun arreter() {
        fil?.interrupt()
        fil = null
    }

    private fun boucle(ctx: Context, reveil: () -> Unit) {
        var v: Long? = null
        var echecs = 0
        while (!Thread.currentThread().isInterrupted) {
            try {
                val cfg = Config(ctx)
                if (!Etat.attente || !cfg.inscrit) { v = null; Thread.sleep(5_000); continue }
                val corps = JSONObject().put("id", cfg.id).put("secret", cfg.secret).put("delai", DELAI_S)
                v?.let { corps.put("v", it) }
                val r = Net.post(ctx, cfg, "/api/pc_parental/attendre", corps, delaiMs = (DELAI_S + 15) * 1000)
                echecs = 0
                v = suivant(r)
                if (r.optBoolean("nouveau")) reveil()
            } catch (_: InterruptedException) {
                return
            } catch (_: Exception) {
                v = null
                echecs++
                try { Thread.sleep(repli(echecs)) } catch (_: InterruptedException) { return }
            }
        }
    }
}
