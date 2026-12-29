// SPDX-License-Identifier: MIT
package org.soprez.vision

import android.content.Context
import android.os.Handler
import android.os.Looper
import org.json.JSONArray
import org.json.JSONObject

/**
 * 1.117.0 (Home Assistant 2.5.12.91) : les tâches, lues du relevé. Deux usages : l'écran « Tâches » d'un Décideur
 * ([Etat], clé `taches` de l'espace gestion) et l'écran de blocage ([Verrou], clé `taches_detail` de `ecran_verrou`),
 * où « Tâche faite » coche la tâche ou la propose à un Décideur ([declarer]).
 */
object Taches {
    /** L'action de l'espace gestion, et ses opérations. */
    const val ACTION = "tache"
    const val AJOUTER = "ajouter"
    const val MODIFIER = "modifier"
    const val FAITE = "faite"
    const val SUPPRIMER = "supprimer"
    /** La réponse à « Tâche faite » quand un Décideur doit valider. */
    const val A_VALIDER = "a_valider"
    /** La longueur que Home Assistant garde (taches.MAX_CARACTERES). */
    const val MAX_CARACTERES = 120

    data class Tache(val id: String, val texte: String, val personne: String, val prenom: String,
                     val valider: Boolean, val bloquer: Boolean, val attente: Boolean,
                     val gain: Int = 0, val perte: Int = 0, val effetGain: Int = 0, val effetPerte: Int = 0)
    /** 1.118.0 : une réponse passée d'un Décideur, avec les minutes gagnées (+) ou perdues (−). [quand] en secondes. */
    data class Reponse(val tache: String, val prenom: String, val par: String, val validee: Boolean, val minutes: Int, val quand: Long)
    data class Raccourci(val texte: String, val ouverte: Boolean)
    /** [demandes] : l'appareil d'où vient chaque tâche déclarée faite (il faut le nommer pour refuser). */
    data class Etat(val pret: Boolean, val raccourcis: List<Raccourci>, val personnes: List<Pair<String, String>>,
                    val liste: List<Tache>, val demandes: Map<String, String>, val temps: Boolean = false,
                    val avances: List<Pair<String, Int>> = emptyList(), val historique: List<Reponse> = emptyList())

    /** Une tâche de l'écran de blocage. */
    data class Verrou(val id: String, val texte: String, val attente: Boolean, val bloque: Boolean, val gain: Int = 0, val perte: Int = 0)

    private fun <T> chaque(a: JSONArray?, f: (JSONObject) -> T?): List<T> =
        (0 until (a?.length() ?: 0)).mapNotNull { i -> a!!.optJSONObject(i)?.let(f) }

    /** La réponse de l'espace gestion ; null avec un Home Assistant qui ne connaît pas encore l'écran « Tâches ». */
    fun lire(r: JSONObject?): Etat? {
        val t = r?.optJSONObject("taches") ?: return null
        return Etat(
            t.optBoolean("pret"),
            chaque(t.optJSONArray("raccourcis")) { Raccourci(it.optString("texte"), it.optBoolean("ouverte")) }.filter { it.texte.isNotEmpty() },
            chaque(t.optJSONArray("personnes")) { it.optString("entite") to it.optString("prenom") }.filter { it.first.isNotEmpty() },
            chaque(t.optJSONArray("liste")) {
                Tache(it.optString("id"), it.optString("texte"), it.optString("personne"), it.optString("prenom"),
                    it.optBoolean("valider", true), it.optBoolean("bloquer"), it.optBoolean("attente"),
                    it.optInt("gain"), it.optInt("perte"), it.optInt("effet_gain"), it.optInt("effet_perte"))
            }.filter { it.id.isNotEmpty() },
            chaque(r.optJSONArray("demandes")) { d -> if (d.optString("genre") == ACTION) d.optString("id") to d.optString("pc") else null }.toMap(),
            t.optBoolean("temps"),
            chaque(t.optJSONArray("personnes")) { it.optString("prenom") to it.optInt("avance") }.filter { it.second > 0 },
            chaque(t.optJSONArray("historique")) {
                Reponse(it.optString("tache"), it.optString("prenom"), it.optString("par"), it.optString("etat") == "validee",
                    it.optInt("minutes"), it.optDouble("ts", 0.0).toLong())
            },
        )
    }

    fun lireVerrou(a: JSONArray?): List<Verrou> =
        chaque(a) { Verrou(it.optString("id"), it.optString("texte").trim(), it.optBoolean("attente"), it.optBoolean("bloque"),
            it.optInt("gain"), it.optInt("perte")) }
            .filter { it.id.isNotEmpty() && it.texte.isNotEmpty() }

    /** « +15 min », « −5 min », ou "" pour zéro. */
    fun signe(minutes: Int): String = when { minutes > 0 -> "+$minutes min"; minutes < 0 -> "−${-minutes} min"; else -> "" }

    /** Ce qu'une tâche fait gagner et perdre : « +15 min / −5 min », ou "". */
    fun minutes(gain: Int, perte: Int): String = listOf(signe(gain), signe(-perte)).filter { it.isNotEmpty() }.joinToString(" / ")

    /** Le texte d'un bouton et son effet : « Valider (+15 min) ». */
    fun bouton(texte: String, minutes: Int): String = if (minutes == 0) texte else "$texte (${signe(minutes)})"

    /** « Tâche faite » sur l'écran de blocage : Home Assistant coche la tâche ou prévient les Décideurs.
     *  [apres] reçoit ce qu'il en a fait : [FAITE], [A_VALIDER], ou "" (rien n'est parti). */
    fun declarer(ctx: Context, id: String, apres: (String) -> Unit) {
        val cfg = Config(ctx.applicationContext)
        val principal = Handler(Looper.getMainLooper())
        Thread {
            var etat = ""
            val texte = try {
                val r = Net.post(ctx, cfg, "/api/pc_parental/demande", JSONObject().put("id", cfg.id).put("secret", cfg.secret).put("tache", id))
                if (r.optBoolean("ok")) etat = r.optString("etat").ifEmpty { A_VALIDER }
                r.optString("retour")
            } catch (e: Net.Echec) { e.corps?.optString("retour").orEmpty() } catch (_: Exception) { "" }
            val ok = etat.isNotEmpty()
            principal.post {
                Ui.toast(ctx, texte.ifEmpty { ctx.getString(if (ok) R.string.commun_lot2_c_est_fait else R.string.acces_envoi_impossible) },
                    genre = if (ok) OeilModele.Genre.SUCCES else OeilModele.Genre.ERREUR)
                apres(etat)
            }
        }.start()
    }
}
