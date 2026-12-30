// SPDX-License-Identifier: MIT
package org.soprez.vision

import org.json.JSONArray
import org.json.JSONObject
import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.min

/**
 * Le plan du lieu (accueil et écran de veille) : ce que Home Assistant envoie pour cet appareil (/api/pc_parental/plan),
 * et les calculs qui n'ont pas besoin d'Android. Rien n'est propre à un lieu : les niveaux, les pièces, les capteurs et
 * les caméras viennent de Home Assistant, l'image du plan est importée par un administrateur (docs/plan-du-lieu.md).
 */
object PlanLieu {
    /** Une pièce ; [x], [y] et [forme] en pour cent de l'image (absents sans image). */
    class Piece(val id: String, val nom: String, val x: Float?, val y: Float?, val forme: List<Pair<Float, Float>>,
                val temperature: Double?, val allumees: Int, val ecrans: Int = 0)
    data class Camera(val id: String, val nom: String)
    /** [depuis] : date ISO en temps universel (l'ordre du texte est l'ordre du temps) ; [resteMs] après la fin. */
    class Detection(val camera: Camera, val actif: Boolean, val depuis: String, val resteMs: Long)
    class Vue(val id: String, val nom: String, val ou: Set<String>, val eteint: String, val allume: String, val ratio: Float,
              val pieces: List<Piece>, val cameras: List<Camera>, val detections: List<Detection>, val pauseMs: Long,
              val aCameras: Boolean, val dureeMs: Long = 30_000) {
        val aImage: Boolean get() = eteint.isNotEmpty() && ratio > 0f
        fun sansDetections() = Vue(id, nom, ou, eteint, allume, ratio, pieces, emptyList(), emptyList(), pauseMs, aCameras, dureeMs)
    }

    /** Les vues d'un widget défilent dans leur ordre, chacune pendant sa durée ; en [pause], celle à l'écran reste. */
    class Defilement {
        private var id = ""
        private var depuis = 0L

        fun courante(vues: List<Vue>): Vue? = vues.firstOrNull { it.id == id } ?: vues.firstOrNull()

        fun apres(vues: List<Vue>): Vue? = if (vues.size < 2) null else vues[(vues.indexOf(courante(vues)) + 1) % vues.size]

        fun passer(vues: List<Vue>, maintenant: Long) { apres(vues)?.let { id = it.id; depuis = maintenant } }

        /** Avance si c'est l'heure ; rend vrai quand la vue change. */
        fun avancer(vues: List<Vue>, maintenant: Long, pause: Boolean): Boolean {
            val v = courante(vues) ?: return false
            if (v.id != id || pause) { id = v.id; depuis = maintenant; return false }
            if (vues.size < 2 || maintenant - depuis < v.dureeMs) return false
            passer(vues, maintenant)
            return true
        }

        fun resteMs(vues: List<Vue>, maintenant: Long): Long =
            if (vues.size < 2) Long.MAX_VALUE else (depuis + (courante(vues)?.dureeMs ?: 0L) - maintenant).coerceAtLeast(0L)

        /** Depuis combien de temps la vue est à l'écran (pour son apparition). */
        fun depuisMs(maintenant: Long): Long = maintenant - depuis
    }

    const val ACCUEIL = "accueil"
    const val VEILLE = "veille"

    // ------------------------------------------------------------------ lecture

    private fun objets(a: JSONArray?): List<JSONObject> = if (a == null) emptyList() else (0 until a.length()).mapNotNull { a.optJSONObject(it) }

    fun lire(j: JSONObject): List<Vue> = objets(j.optJSONArray("vues")).map { v ->
        val images = v.optJSONObject("images")
        val lieux = v.optJSONArray("ou")
        fun camera(o: JSONObject) = Camera(o.optString("id"), o.optString("nom"))
        Vue(
            v.optString("id"), v.optString("nom"), (0 until (lieux?.length() ?: 0)).map { lieux!!.optString(it) }.toSet(),
            images?.optString("eteint").orEmpty(), images?.optString("allume").orEmpty(), images?.optDouble("ratio", 0.0)?.toFloat() ?: 0f,
            objets(v.optJSONArray("pieces")).map { p ->
                val forme = p.optJSONArray("forme")
                Piece(p.optString("id"), p.optString("nom"),
                    if (p.has("x")) p.optDouble("x").toFloat() else null, if (p.has("y")) p.optDouble("y").toFloat() else null,
                    (0 until (forme?.length() ?: 0)).mapNotNull { i -> forme!!.optJSONArray(i)?.let { it.optDouble(0).toFloat() to it.optDouble(1).toFloat() } },
                    p.optDouble("temperature").takeIf { !it.isNaN() }, p.optInt("allumees", 0), p.optInt("ecrans", 0))
            },
            objets(v.optJSONArray("cameras")).map { camera(it) },
            objets(v.optJSONArray("detections")).map { Detection(camera(it), it.optBoolean("actif"), it.optString("depuis"), (it.optDouble("reste", 0.0) * 1000).toLong()) },
            v.optLong("pause", 60) * 1000, v.optString("cameras_mode") != "jamais", v.optLong("duree", 30).coerceAtLeast(5) * 1000,
        )
    }

    // ------------------------------------------------------------------ étiquettes sur l'image

    /** Une étiquette : sa taille, son centre voulu, puis sa place (coin haut gauche). */
    class Boite(val l: Float, val h: Float, val cx: Float, val cy: Float) {
        var x = cx - l / 2; var y = cy - h / 2
    }

    private const val PASSES = 60

    /**
     * Écarte les étiquettes qui se chevauchent (chacune de la moitié du recouvrement, dans le sens le plus court), sans
     * sortir de la zone. Rend faux s'il n'y a pas la place : l'appelant montre alors moins de texte.
     */
    fun ecarter(boites: List<Boite>, gauche: Float, haut: Float, droite: Float, bas: Float, marge: Float): Boolean {
        fun borner(b: Boite) {
            b.x = b.x.coerceAtMost(droite - b.l).coerceAtLeast(gauche)
            b.y = b.y.coerceAtMost(bas - b.h).coerceAtLeast(haut)
        }
        boites.forEach { borner(it) }
        repeat(PASSES) {
            var touche = false
            for (i in boites.indices) for (k in i + 1 until boites.size) {
                val a = boites[i]; val b = boites[k]
                val ex = min(a.x + a.l, b.x + b.l) - maxOf(a.x, b.x) + marge
                val ey = min(a.y + a.h, b.y + b.h) - maxOf(a.y, b.y) + marge
                if (ex <= 0.5f || ey <= 0.5f) continue
                touche = true
                if (ey <= ex) {
                    val s = if (a.cy <= b.cy) -1f else 1f
                    a.y += s * ey / 2; b.y -= s * ey / 2
                } else {
                    val s = if (a.cx <= b.cx) -1f else 1f
                    a.x += s * ex / 2; b.x -= s * ex / 2
                }
                borner(a); borner(b)
            }
            if (!touche) return boites.all { it.l <= droite - gauche && it.h <= bas - haut }
        }
        return false
    }

    // ------------------------------------------------------------------ cartes des pièces (sans image)

    class Grille(val colonnes: Int, val lignes: Int, val parPage: Int, val texte: Float)

    /**
     * La grille de [n] cartes qui donne le plus grand texte : [largeurNom] est la largeur du plus long nom pour un texte de
     * 1 px. Sous [mini], on répartit les cartes sur plusieurs pages plutôt que de couper un nom ou d'écrire trop petit.
     */
    fun grille(n: Int, largeur: Float, hauteur: Float, largeurNom: Float, mini: Float, maxi: Float): Grille {
        var parPage = n.coerceAtLeast(1)
        while (true) {
            var mieux: Grille? = null
            for (col in 1..min(6, parPage)) {
                val lig = ceil(parPage / col.toFloat()).toInt()
                val texte = min(maxi, min(largeur / col / (largeurNom + 2f), hauteur / lig / HAUTEUR_CARTE))
                if (mieux == null || texte > mieux.texte + 0.01f) mieux = Grille(col, lig, parPage, texte)
            }
            if (mieux!!.texte >= mini || parPage == 1) return mieux
            parPage--
        }
    }

    /** La hauteur d'une carte (nom, température, marges), pour un nom écrit à 1. */
    const val HAUTEUR_CARTE = 4.4f

    /** Côte à côte si la zone est assez large pour lire les deux ; sinon la caméra prend toute la place. */
    fun coteACote(largeur: Float, hauteur: Float, texte: Float): Boolean = largeur >= hauteur * 1.3f && largeur >= texte * 34f

    /** « 19,5° » : l'unité est celle de Home Assistant, la même partout, donc pas répétée. */
    fun temperature(v: Double): String = String.format(java.util.Locale.getDefault(), "%.1f°", if (abs(v) < 0.05) 0.0 else v)
}

/**
 * Quelle caméra montrer après une détection. La plus récente l'emporte, celles en cours d'abord ; la caméra reste
 * quelques secondes après la fin (délai réglé dans Home Assistant), puis ne revient pas avant la pause ; une détection
 * qui n'en finit pas rend l'écran au bout de [MAX_MS]. Les instants sont ceux d'une horloge qui ne recule pas.
 */
class SuiviDetections {
    private class Suivi(val d: PlanLieu.Detection, val vue: String, val fin: Long)
    class Montree(val camera: PlanLieu.Camera, val vue: String, val actif: Boolean)

    private var suivis: Map<String, Suivi> = emptyMap()
    private val repos = HashMap<String, Long>()
    private val pauses = HashMap<String, Long>()
    private val epuisees = HashSet<String>()
    private var courante: String? = null
    private var debut = 0L

    fun recevoir(vues: List<PlanLieu.Vue>, maintenant: Long) {
        val nouveau = LinkedHashMap<String, Suivi>()
        for (v in vues) for (d in v.detections) if (d.camera.id !in nouveau) {
            if (d.actif && suivis[d.camera.id]?.d?.actif == false) epuisees.remove(d.camera.id)
            pauses[d.camera.id] = v.pauseMs
            nouveau[d.camera.id] = Suivi(d, v.id, maintenant + d.resteMs)
        }
        epuisees.retainAll(nouveau.keys)
        suivis = nouveau
    }

    private fun finir(maintenant: Long) {
        courante?.let { repos[it] = maintenant + (pauses[it] ?: 0L) }
        courante = null
    }

    fun montree(maintenant: Long): Montree? {
        if (courante != null && maintenant - debut > MAX_MS) { epuisees.add(courante!!); finir(maintenant) }
        val possibles = suivis.filter { (cam, s) ->
            (s.d.actif || maintenant < s.fin) && cam !in epuisees && (cam == courante || maintenant >= (repos[cam] ?: 0L))
        }
        if (courante != null && courante !in possibles) finir(maintenant)
        val choix = possibles.values.maxWithOrNull(compareBy({ it.d.actif }, { it.d.depuis })) ?: return null
        if (choix.d.camera.id != courante) { courante = choix.d.camera.id; debut = maintenant }
        return Montree(choix.d.camera, choix.vue, choix.d.actif)
    }

    /** L'utilisateur passe à autre chose : cette détection ne revient pas. */
    fun fermer(maintenant: Long) { courante?.let { epuisees.add(it) }; finir(maintenant) }

    companion object { const val MAX_MS = 180_000L }
}
