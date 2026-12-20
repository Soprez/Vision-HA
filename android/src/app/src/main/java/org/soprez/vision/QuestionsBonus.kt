// SPDX-License-Identifier: MIT
package org.soprez.vision

import android.content.Context
import org.json.JSONObject

/**
 * Questions bonus (1.99.0, Home Assistant 2.5.12.43, docs/questions.md) : la personne gagne du temps en répondant
 * juste à une série de questions. Home Assistant tire les questions, garde les réponses et corrige ; l'appareil
 * n'affiche que ce qu'on lui envoie (texte de la question, jeton, phrase « retour » déjà dans sa langue).
 */
object QuestionsBonus {
    const val CHEMIN = "/api/pc_parental/questions"

    /** Le bloc `questions` du relevé : null quand Home Assistant n'a rien à proposer à cet appareil. */
    class Bloc(val mode: String, val objectif: Int, val minutes: Int, val reste: Int, val possible: Boolean, val raison: String)

    fun lire(o: JSONObject?): Bloc? {
        if (o == null) return null
        return Bloc(
            mode = o.optString("mode", "immediat"),
            objectif = o.optInt("objectif", 10).coerceAtLeast(1),
            minutes = o.optInt("minutes", 0).coerceAtLeast(0),
            reste = o.optInt("reste", 0).coerceAtLeast(0),
            possible = o.optBoolean("possible", false),
            raison = o.optString("raison", ""),
        )
    }

    /**
     * Le bouton « Gagner du temps avec des questions » se montre-t-il ? Seulement quand Home Assistant dit qu'une
     * série est possible, et quand c'est l'appareil entier qui est fermé : le temps gagné rouvre l'appareil, pas une
     * appli ou une catégorie fermée à part (docs/questions.md).
     */
    fun proposer(bloc: Bloc?, appareilFerme: Boolean): Boolean = bloc != null && bloc.possible && appareilFerme

    /** Dans l'appli (widget Temps) : en mode « immediat », le temps gagné s'ajoute même quand l'appareil est ouvert. */
    fun proposerOuvert(bloc: Bloc?): Boolean = bloc != null && bloc.possible && bloc.mode == "immediat"

    /** Une question de calcul (« 7 × 8 », « 56 ÷ 7 = ? ») : on ouvre le clavier des chiffres. */
    private val calcul = Regex("""^[\s\d+\-−×x*÷/:=?().,]+$""", RegexOption.IGNORE_CASE)
    fun clavierChiffres(question: String): Boolean {
        val t = question.trim()
        return t.isNotEmpty() && t.any { it.isDigit() } && calcul.matches(t)
    }

    /** La question suivante d'une série (`serie.question`), ou null. */
    class Question(val jeton: String, val texte: String)
    class Serie(val bonnes: Int, val erreurs: Int, val objectif: Int, val erreursMax: Int, val question: Question?)

    fun serie(o: JSONObject?): Serie? {
        if (o == null) return null
        val q = o.optJSONObject("question")?.let { Question(it.optString("jeton"), it.optString("texte")) }
            ?.takeIf { it.jeton.isNotEmpty() && it.texte.isNotEmpty() }
        return Serie(o.optInt("bonnes", 0), o.optInt("erreurs", 0), o.optInt("objectif", 10).coerceAtLeast(1),
            o.optInt("erreurs_max", 3).coerceAtLeast(1), q)
    }

    /** Une erreur pour laquelle la question reste posée (on peut réessayer sans relancer la série). */
    fun garderQuestion(erreur: String): Boolean = erreur == "trop_vite"

    /**
     * Un appel au point d'accès ([op] : etat, commencer, repondre). Les refus de Home Assistant (`ok: false`, avec
     * `retour`) reviennent comme une réponse ; seule une panne de réseau lève une exception.
     */
    fun appeler(ctx: Context, op: String, extra: JSONObject.() -> Unit = {}): JSONObject {
        val cfg = Config(ctx)
        val corps = JSONObject().put("id", cfg.id).put("secret", cfg.secret).put("op", op)
            .put("langue", java.util.Locale.getDefault().toLanguageTag())
        corps.extra()
        return try {
            Net.post(ctx, cfg, CHEMIN, corps, 10_000)
        } catch (e: Net.Echec) {
            e.corps?.takeIf { it.length() > 0 } ?: JSONObject().put("ok", false).put("error", e.message ?: "http")
        }
    }
}
