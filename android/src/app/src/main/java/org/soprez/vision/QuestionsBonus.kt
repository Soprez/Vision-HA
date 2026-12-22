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
    class Bloc(val mode: String, val objectif: Int, val minutes: Int, val reste: Int, val possible: Boolean, val raison: String,
               /** Mode « par_bonne » (1.100.0) : l'heure de réouverture visée, en secondes UNIX (0 : inconnue). */
               val reouverture: Long = 0L)

    fun lire(o: JSONObject?): Bloc? {
        if (o == null) return null
        return Bloc(
            mode = o.optString("mode", "immediat"),
            objectif = o.optInt("objectif", 10).coerceAtLeast(1),
            minutes = o.optInt("minutes", 0).coerceAtLeast(0),
            reste = o.optInt("reste", 0).coerceAtLeast(0),
            possible = o.optBoolean("possible", false),
            raison = o.optString("raison", ""),
            reouverture = o.optDouble("reouverture", 0.0).toLong(),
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

    /**
     * La question suivante d'une série (`serie.question`), ou null. 1.100.0 : [choix] (un QCM : on répond par un
     * bouton, pratique à la télécommande), [image] (PNG ou JPEG en base64) et [theme] (« Maths »).
     */
    class Question(val jeton: String, val texte: String, val choix: List<String> = emptyList(), val image: String = "",
                   val theme: String = "", val limite: Int = 0, val lecture: Int = 0, val aide: String = "",
                   val aideImage: String = "")
    /** [objectif] 0 : mode « par_bonne », pas de nombre à atteindre ; [progres] : la ligne de Home Assistant, déjà traduite. */
    class Serie(val bonnes: Int, val erreurs: Int, val objectif: Int, val erreursMax: Int, val question: Question?,
                val progres: String = "")

    /** 1.110.0 : l'aide (une règle, une formule) tant que Home Assistant l'envoie ; 1.112.0 : à droite, illustrée. */
    const val AIDE_MAX = 240

    fun serie(o: JSONObject?): Serie? {
        if (o == null) return null
        val q = o.optJSONObject("question")?.let { j ->
            val choix = j.optJSONArray("choix")?.let { a -> (0 until a.length()).map { a.optString(it) }.filter { it.isNotEmpty() } } ?: emptyList()
            Question(j.optString("jeton"), j.optString("texte"), choix, j.optString("image"), j.optString("theme"),
                j.optInt("limite", 0).coerceIn(0, 300), j.optInt("lecture", 0).coerceIn(0, 60),
                j.optString("aide").trim().take(AIDE_MAX), j.optString("aide_image"))
        }?.takeIf { it.jeton.isNotEmpty() && it.texte.isNotEmpty() }
        return Serie(o.optInt("bonnes", 0), o.optInt("erreurs", 0), o.optInt("objectif", 10).coerceAtLeast(0),
            o.optInt("erreurs_max", 3).coerceAtLeast(1), q, o.optString("progres"))
    }

    /** L'image d'une question, décodée (null si absente ou illisible). */
    fun image(base64: String): android.graphics.Bitmap? {
        if (base64.isEmpty()) return null
        return try {
            val octets = android.util.Base64.decode(base64, android.util.Base64.DEFAULT)
            // Seulement un PNG ou un JPEG (comme Home Assistant le vérifie) : d'autres octets ne sont jamais décodés.
            if (!estImage(octets)) return null
            android.graphics.BitmapFactory.decodeByteArray(octets, 0, octets.size)
        } catch (e: Exception) { null }
    }

    /**
     * 1.108.0 : les secondes qui restent pour répondre, [ecouleMs] après l'affichage de la question. Pendant les
     * [lecture] premières secondes (lire la correction d'avant), le compte à rebours ne part pas.
     */
    fun reste(limite: Int, lecture: Int, ecouleMs: Long): Double {
        if (limite <= 0) return 0.0
        val parti = ecouleMs / 1000.0 - lecture
        return if (parti <= 0) limite.toDouble() else (limite - parti).coerceAtLeast(0.0)
    }

    /** La phrase de correction, suivie de l'explication de la question quand Home Assistant en donne une. */
    fun avecExplication(phrase: String, explication: String?): String {
        val x = explication?.trim().orEmpty()
        return when { x.isEmpty() -> phrase; phrase.isEmpty() -> x; else -> "$phrase\n$x" }
    }

    /** Les premiers octets d'un PNG ou d'un JPEG. */
    fun estImage(o: ByteArray?): Boolean {
        if (o == null) return false
        val png = byteArrayOf(0x89.toByte(), 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A)
        if (o.size >= 8 && (0 until 8).all { o[it] == png[it] }) return true
        return o.size >= 3 && o[0] == 0xFF.toByte() && o[1] == 0xD8.toByte() && o[2] == 0xFF.toByte()
    }

    /** Taille du texte de la question : grand pour un calcul, plus petit pour une phrase longue. */
    fun tailleTexte(texte: String): Float = when {
        texte.length <= 18 -> 34f
        texte.length <= 60 -> 24f
        else -> 20f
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
