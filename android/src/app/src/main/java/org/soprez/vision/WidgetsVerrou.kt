// SPDX-License-Identifier: MIT
package org.soprez.vision

import android.content.Context

/**
 * 1.103.0 : les widgets de l'écran de blocage, choisis par l'utilisateur de CET appareil, comme son thème (même règle que
 * l'agent PC 1.107.0, réglages `wCaches` / `wOrdre` de veille.json). Home Assistant fournit les entités permises
 * (/widgets/entites) ; l'appareil décide lesquelles montrer et dans quel ordre, jamais Home Assistant.
 *
 * Identifiants : [HORLOGE] (l'heure et la date), [TACHES] (la carte « À faire ») et l'entity_id de chaque widget de
 * Home Assistant.
 */
object WidgetsVerrou {
    const val HORLOGE = "horloge"
    const val TACHES = "taches"
    /** Tuiles montrées au plus, heure comprise (comme sur le PC). */
    const val MAX = 5

    /**
     * Pur : les tuiles à montrer parmi [ids] (dans l'ordre reçu) : sans les masquées, rangées selon [ordre] (les
     * inconnues gardent leur place, après celles qui sont rangées), [max] au plus.
     */
    fun trier(ids: List<String>, caches: Set<String>, ordre: List<String>, max: Int = MAX): List<String> =
        ids.filter { it !in caches }
            .mapIndexed { i, id -> id to ordre.indexOf(id).let { k -> if (k >= 0) k else 1000 + i } }
            .sortedBy { it.second }
            .map { it.first }
            .take(max)

    /** Pur : [ids] rangés selon [ordre], pour la liste des réglages (les masqués y restent). */
    fun ranger(ids: List<String>, ordre: List<String>): List<String> = trier(ids, emptySet(), ordre, Int.MAX_VALUE)

    /** Pur : le nouvel ordre après avoir monté [id] d'un cran dans [liste] (déjà rangée). */
    fun monter(liste: List<String>, id: String): List<String> {
        val i = liste.indexOf(id)
        if (i <= 0) return liste
        return liste.toMutableList().apply { this[i] = this[i - 1]; this[i - 1] = id }
    }

    /** Les tuiles possibles ici : l'heure, puis les widgets de Home Assistant permis sur cet appareil. */
    fun possibles(ctx: Context): List<String> = listOf(HORLOGE) + WidgetsHaServeur.catalogue(ctx).keys

    // ------------------------------------------------------------------ réglages de l'appareil

    private fun p(ctx: Context) = ctx.getSharedPreferences("local", Context.MODE_PRIVATE)
    private fun liste(s: String?): List<String> = s.orEmpty().split('\n').filter { it.isNotBlank() }

    fun caches(ctx: Context): Set<String> = liste(p(ctx).getString("widgets_verrou_caches", null)).toSet()
    fun ordre(ctx: Context): List<String> = liste(p(ctx).getString("widgets_verrou_ordre", null))

    fun poserCache(ctx: Context, id: String, cache: Boolean) {
        val c = caches(ctx).toMutableSet().apply { if (cache) add(id) else remove(id) }
        p(ctx).edit().putString("widgets_verrou_caches", c.sorted().joinToString("\n")).apply(); Local.toucher()
    }

    fun poserOrdre(ctx: Context, ordre: List<String>) {
        p(ctx).edit().putString("widgets_verrou_ordre", ordre.joinToString("\n")).apply(); Local.toucher()
    }
}
