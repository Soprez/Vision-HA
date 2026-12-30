// SPDX-License-Identifier: MIT
package org.soprez.vision

import org.json.JSONArray
import org.json.JSONObject
import java.text.DateFormat
import java.text.NumberFormat
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Date
import java.util.Locale

/**
 * 1.124.0 (Home Assistant 2.5.12.116) : « Mon espace », comme sur le PC (docs/ecran-par-personne.md) : la pièce de la
 * personne, son chauffage dans une marge, ses appareils, ses tâches, ses devoirs et ses notes.
 *
 * La personne vient de l'appareil, jamais de la requête : l'appli n'envoie qu'une clé d'appareil et un geste, et ne
 * montre que les gestes que Home Assistant accepte en ce moment. Lecture et calculs purs, sans écran (essais JVM).
 */
object MonEspace {
    const val LIEN = "espace"
    const val CHEMIN = "/api/pc_parental/ecran/personne"
    const val CHEMIN_ACTION = "/api/pc_parental/ecran/action"

    data class Chauffage(val mesure: Double?, val consigne: Double?, val prevu: Double?, val pas: Double, val min: Double,
                         val max: Double, val reglable: Boolean, val raison: String, val chauffe: Boolean, val unite: String)

    data class Appareil(val cle: String, val nom: String, val genre: String, val allume: Boolean, val gestes: List<String>,
                        val raison: String, val volume: Int?, val titre: String, val calque: String, val place: Point?) {
        /** Une télé ou une enceinte a sa télécommande ; le reste s'allume et s'éteint. */
        val media: Boolean get() = genre == "tele" || genre == "lecteur"
        val radiateur: Boolean get() = genre == "chauffage"
    }

    data class Point(val x: Float, val y: Float)
    data class Devoir(val date: String, val matiere: String, val texte: String, val fait: Boolean)
    data class Note(val date: String, val matiere: String, val note: String, val classe: String, val sujet: String)
    data class Notes(val liste: List<Note>, val moyenne: Double?)
    data class Vue(val version: String, val images: Int, val tour: Boolean)

    data class Page(val piece: String, val temperature: Double?, val unite: String, val chauffage: Chauffage?,
                    val appareils: List<Appareil>, val allumes: List<String>, val aFaire: List<Taches.Verrou>,
                    val devoirs: List<Devoir>?, val notes: Notes?, val vue: Vue?)

    /** Le tour de la pièce : pour chaque calque, son coin (pixels) et le centre de l'appareil (pour cent), image par image. */
    class Tour(val largeur: Int, val hauteur: Int, val calques: Map<String, List<Point?>>, val places: Map<String, List<Point?>>)

    // ------------------------------------------------------------------ Lecture

    private fun nombre(o: JSONObject, cle: String): Double? = if (o.isNull(cle)) null else o.optDouble(cle).takeIf { !it.isNaN() }
    private fun texte(o: JSONObject, cle: String): String = if (o.isNull(cle)) "" else o.optString(cle).trim()
    private fun <T> chaque(a: JSONArray?, f: (JSONObject) -> T): List<T> =
        if (a == null) emptyList() else (0 until a.length()).mapNotNull { a.optJSONObject(it) }.map(f)
    private fun textes(a: JSONArray?): List<String> =
        if (a == null) emptyList() else (0 until a.length()).map { a.optString(it) }.filter { it.isNotEmpty() }

    /** La page de la personne, ou null si rien n'est réglé pour elle. */
    fun lire(r: JSONObject): Page? {
        val p = r.optJSONObject("personne") ?: return null
        val t = p.optJSONObject("temperature")
        return Page(texte(p, "piece"), t?.let { nombre(it, "valeur") }, t?.let { texte(it, "unite") }.orEmpty(),
            chauffage(p.optJSONObject("chauffage")), appareils(p.optJSONArray("appareils")), textes(p.optJSONArray("allumes")),
            Taches.lireVerrou(p.optJSONArray("a_faire")),
            p.optJSONArray("devoirs")?.let { a -> chaque(a) { Devoir(texte(it, "date"), texte(it, "matiere"), texte(it, "texte"), it.optBoolean("fait")) } },
            p.optJSONObject("notes")?.let { n ->
                Notes(chaque(n.optJSONArray("liste")) { Note(texte(it, "date"), texte(it, "matiere"), texte(it, "note"), texte(it, "classe"), texte(it, "sujet")) },
                    nombre(n, "moyenne"))
            },
            p.optJSONObject("vue")?.let { Vue(texte(it, "version"), it.optInt("images"), it.optBoolean("tour")) }?.takeIf { it.images > 0 && it.version.isNotEmpty() })
    }

    /** Après un geste, Home Assistant rend l'état de la pièce : la page garde le reste. */
    fun apresGeste(page: Page, r: JSONObject): Page =
        if (!r.has("appareils")) page
        else page.copy(chauffage = chauffage(r.optJSONObject("chauffage")), appareils = appareils(r.optJSONArray("appareils")), allumes = textes(r.optJSONArray("allumes")))

    private fun chauffage(c: JSONObject?): Chauffage? {
        c ?: return null
        val min = nombre(c, "min"); val max = nombre(c, "max")
        return Chauffage(nombre(c, "mesure"), nombre(c, "consigne"), nombre(c, "prevu"), nombre(c, "pas")?.takeIf { it > 0 } ?: 0.5,
            min ?: 0.0, max ?: 0.0, c.optBoolean("reglable") && min != null && max != null, texte(c, "raison"), c.optBoolean("chauffe"), texte(c, "unite"))
    }

    private fun appareils(a: JSONArray?): List<Appareil> = chaque(a) {
        val x = nombre(it, "x"); val y = nombre(it, "y")
        Appareil(texte(it, "cle"), texte(it, "nom"), texte(it, "genre"), it.optBoolean("allume"), textes(it.optJSONArray("gestes")),
            texte(it, "raison"), nombre(it, "volume")?.toInt(), texte(it, "titre"), texte(it, "calque"),
            if (x != null && y != null) Point(x.toFloat(), y.toFloat()) else null)
    }.filter { it.cle.isNotEmpty() && it.nom.isNotEmpty() }

    /** vue.json, vérifié : une ligne par image dans chaque liste. Null : la vue reste sur sa première image. */
    fun lireTour(texte: String, images: Int): Tour? = try {
        val o = JSONObject(texte)
        val t = o.getJSONArray("taille")
        fun listes(nom: String): Map<String, List<Point?>> {
            val s = o.optJSONObject(nom) ?: return emptyMap()
            return s.keys().asSequence().associateWith { k ->
                val a = s.getJSONArray(k)
                require(a.length() == images)
                (0 until images).map { i -> a.optJSONArray(i)?.let { Point(it.getDouble(0).toFloat(), it.getDouble(1).toFloat()) } }
            }
        }
        Tour(t.getInt(0), t.getInt(1), listes("calques"), listes("places")).takeIf { it.largeur > 0 && it.hauteur > 0 }
    } catch (_: Exception) { null }

    // ------------------------------------------------------------------ Calculs

    /** L'image après [pas] crans : la pièce fait le tour, la dernière image touche la première. */
    fun boucle(i: Int, n: Int): Int = if (n <= 0) 0 else ((i % n) + n) % n

    /** La consigne après un appui sur − ou +, dans la marge. Null : rien à régler. */
    fun consigne(c: Chauffage, de: Double?, sens: Int): Double? {
        if (!c.reglable) return null
        val depart = de ?: c.prevu ?: return null
        return (depart + sens * c.pas).coerceIn(c.min, c.max)
    }

    /** Où montrer un appareil sur l'image [i] : sa place du tour, sinon celle de la première image. Null : pas visible. */
    fun place(a: Appareil, tour: Tour?, i: Int): Point? {
        tour?.places?.get(a.calque)?.let { return it.getOrNull(i) }
        return if (i == 0) a.place else null
    }

    /** La télécommande en rangées, avec les seuls gestes que l'appareil accepte en ce moment. */
    fun rangees(gestes: List<String>): List<List<String>> =
        listOf(listOf("allumer", "eteindre"), listOf("haut"), listOf("gauche", "ok", "droite"), listOf("bas"), listOf("retour", "accueil"),
            listOf("precedent", "lecture", "suivant"), listOf("moins", "muet", "plus"))
            .map { r -> r.filter { it in gestes } }.filter { it.isNotEmpty() }

    /** L'ordre du téléchargement : un angle sur quatre d'abord, la pièce tourne déjà pendant que le reste arrive. */
    fun ordre(n: Int): List<Int> = (0 until n).let { l -> l.filter { it % 4 == 0 } + l.filter { it % 4 == 2 } + l.filter { it % 2 == 1 } }

    fun degres(n: Double, unite: String): String =
        NumberFormat.getNumberInstance(Locale.getDefault()).apply { minimumFractionDigits = 1; maximumFractionDigits = 1 }.format(n) + "\u00A0" + unite.ifEmpty { "°C" }

    /** Combien de jours d'ici le jour [iso] (AAAA-MM-JJ) : 0 aujourd'hui, 1 demain. Null : illisible. */
    fun dansJours(iso: String, maintenant: Long = System.currentTimeMillis()): Int? {
        val jour = jour(iso) ?: return null
        val minuit = Calendar.getInstance().apply {
            timeInMillis = maintenant; set(Calendar.HOUR_OF_DAY, 0); set(Calendar.MINUTE, 0); set(Calendar.SECOND, 0); set(Calendar.MILLISECOND, 0)
        }.timeInMillis
        return Math.round((jour.time - minuit) / 86_400_000.0).toInt()
    }

    private fun jour(iso: String): Date? = try { SimpleDateFormat("yyyy-MM-dd", Locale.US).apply { isLenient = false }.parse(iso) } catch (_: Exception) { null }

    fun dateLongue(iso: String): String = jour(iso)?.let {
        SimpleDateFormat(android.text.format.DateFormat.getBestDateTimePattern(Locale.getDefault(), "EEEEdMMMM"), Locale.getDefault()).format(it)
    } ?: iso

    fun dateCourte(iso: String): String = jour(iso)?.let { DateFormat.getDateInstance(DateFormat.SHORT).format(it) } ?: iso
}
