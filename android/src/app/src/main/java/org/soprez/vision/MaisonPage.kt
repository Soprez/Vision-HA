// SPDX-License-Identifier: MIT
package org.soprez.vision

import org.json.JSONObject

/**
 * 1.125.0 (Home Assistant 2.5.12.124) : ce que Home Assistant envoie pour la page en grand ([MaisonActivity]) : les niveaux
 * que cet appareil peut commander, leurs pièces et leurs appareils, les caméras, le mode du lieu et la box internet.
 * Lecture et calculs, sans écran.
 */
object MaisonPage {
    const val CHEMIN = "/api/pc_parental/plan/maison"
    const val CHEMIN_GESTE = "/api/pc_parental/plan/geste"
    const val PAS = 0.5

    data class Piece(val id: String, val nom: String, val temperature: Double?, val appareils: List<PlanLieu.Appareil>) {
        val allumee: Boolean get() = appareils.any { it.la && it.allume && it.genre == "lampe" }
    }
    data class Niveau(val id: String, val nom: String, val pieces: List<Piece>, val cameras: List<PlanLieu.Camera>)
    data class Mode(val nom: String, val options: List<String>, val choisi: String)
    data class Page(val niveaux: List<Niveau>, val mode: Mode?, val reseau: PlanLieu.Reseau?) {
        val cameras: List<PlanLieu.Camera> get() = niveaux.flatMap { it.cameras }.distinctBy { it.id }
    }

    fun lire(j: JSONObject): Page = Page(
        PlanLieu.objets(j.optJSONArray("niveaux")).map { n ->
            Niveau(n.optString("id"), n.optString("nom"),
                PlanLieu.objets(n.optJSONArray("pieces")).map { p ->
                    Piece(p.optString("id"), p.optString("nom"), if (p.isNull("temperature")) null else p.optDouble("temperature").takeIf { !it.isNaN() },
                        PlanLieu.appareils(p.optJSONArray("appareils")))
                },
                PlanLieu.objets(n.optJSONArray("cameras")).map { PlanLieu.Camera(it.optString("id"), it.optString("nom")) })
        },
        j.optJSONObject("mode")?.let { m ->
            val o = m.optJSONArray("options")
            Mode(m.optString("nom"), (0 until (o?.length() ?: 0)).map { o!!.optString(it) }, m.optString("choisi"))
        },
        PlanLieu.reseau(j.optJSONObject("reseau")))

    /** La consigne après un appui sur − ou +, dans les limites du thermostat. */
    fun consigne(a: PlanLieu.Appareil, de: Double?, sens: Int): Double? =
        (de ?: a.consigne ?: a.mesure)?.let { (it + sens * PAS).coerceIn(a.min ?: 5.0, maxOf(a.max ?: 30.0, a.min ?: 5.0)) }

    /** L'élément d'à côté ; la fin touche le début. */
    fun <T> voisin(l: List<T>, i: Int, sens: Int): T? = if (l.isEmpty()) null else l[Math.floorMod(i + sens, l.size)]

    /** Les lignes qui tiennent dans [place], page par page ; quand il en faut plusieurs, [pied] est la hauteur de leur bouton. */
    fun pages(hauteurs: List<Int>, place: Int, pied: Int): List<IntRange> {
        if (hauteurs.sum() <= place || hauteurs.isEmpty()) return listOf(hauteurs.indices)
        val l = ArrayList<IntRange>(); var debut = 0; var h = 0
        hauteurs.forEachIndexed { i, x ->
            if (i > debut && h + x > place - pied) { l.add(debut until i); debut = i; h = 0 }
            h += x
        }
        l.add(debut..hauteurs.lastIndex)
        return l
    }
}
