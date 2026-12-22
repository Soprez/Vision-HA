// SPDX-License-Identifier: MIT
package org.soprez.vision

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.text.InputType
import android.view.Gravity
import android.view.KeyEvent
import android.view.ViewGroup
import android.view.inputmethod.EditorInfo
import android.widget.EditText
import android.widget.LinearLayout
import android.widget.TextView
import org.json.JSONObject

/**
 * « Gagner du temps avec des questions » (1.99.0, docs/questions.md) : une série de questions posées par Home
 * Assistant (tables de multiplication pour commencer). La réponse attendue n'arrive jamais ici avant la correction ;
 * l'écran montre la question, prend la réponse, dit juste ou faux, puis le résultat de la série. Une série gagnée
 * relance le relevé tout de suite : l'appareil rouvre sans attendre.
 */
class QuestionsActivity : Activity() {
    companion object {
        /** 1.112.0 : à partir de cette largeur (dp), la leçon passe à droite de la question. */
        const val LARGE_DP = 720
        fun ouvrir(ctx: Context) {
            ctx.startActivity(Intent(ctx, QuestionsActivity::class.java)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP))
        }
    }

    private val principal = Handler(Looper.getMainLooper())
    private lateinit var racine: LinearLayout
    private var fini = false
    private var envoi = false
    private var question: QuestionsBonus.Question? = null
    private var champ: EditText? = null
    private var retour: TextView? = null
    // 1.108.0 (demande de l'auteur) : le temps limité de la question (« limite » de Home Assistant, 30 à 10 s).
    private var chronoTour = 0
    // 1.112.0 : sur un écran large, la question va dans une colonne à gauche de la leçon.
    private var cible: LinearLayout? = null

    override fun onCreate(b: Bundle?) {
        super.onCreate(b)
        Ui.charger(this)
        if (Build.VERSION.SDK_INT >= 21) { window.statusBarColor = Ui.FOND; window.navigationBarColor = Ui.FOND }
        racine = Ui.colonne(this, Ui.dp(this, 24f)).apply { gravity = Gravity.CENTER_HORIZONTAL; setBackgroundColor(Ui.FOND) }
        setContentView(android.widget.ScrollView(this).apply { setBackgroundColor(Ui.FOND); isFillViewport = true; addView(racine) })
        charger()
    }

    override fun onDestroy() { fini = true; principal.removeCallbacksAndMessages(null); super.onDestroy() }

    // ------------------------------------------------------------------ Écrans

    private fun entete(sous: String) {
        racine.removeAllViews()
        cible = null
        racine.gravity = Gravity.CENTER_HORIZONTAL
        val d = Ui.dp(this, if (ReglagesTvActivity.estTele(this)) 48f else 72f)
        racine.addView(android.widget.ImageView(this).apply { setImageResource(R.drawable.ic_vision); contentDescription = "Vision" },
            LinearLayout.LayoutParams(d, d).apply { gravity = Gravity.CENTER; bottomMargin = Ui.dp(this@QuestionsActivity, 14f) })
        racine.addView(Ui.texte(this, getString(R.string.qz_titre), 24f, Ui.TEXTE, gras = true, centre = true))
        if (sous.isNotEmpty()) racine.addView(Ui.marge(this, Ui.texte(this, sous, 15f, Ui.TEXTE_2, centre = true), haut = 8f))
    }

    private fun pleine(v: android.view.View, haut: Float) {
        (cible ?: racine).addView(Ui.marge(this, v, haut = haut), LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT)
            .apply { topMargin = Ui.dp(this@QuestionsActivity, haut) })
    }

    /** Un message (refus, panne, fin de série) et de quoi repartir : Fermer, et Réessayer si [reessayer]. */
    private fun message(texte: String, couleur: Int = Ui.TEXTE, reessayer: (() -> Unit)? = null) {
        entete("")
        pleine(Ui.texte(this, texte, 17f, couleur, gras = true, centre = true), 20f)
        if (reessayer != null) pleine(Ui.boutonPrimaire(this, getString(R.string.qz_reessayer)) { reessayer() }.also { it.requestFocus() }, 22f)
        pleine(Ui.boutonSecondaire(this, getString(R.string.qz_fermer)) { finish() }.also { if (reessayer == null) it.requestFocus() }, 12f)
    }

    /** En arrière-plan : [op] chez Home Assistant, puis [suite] sur le fil principal (une panne : message + Réessayer). */
    private fun appel(op: String, extra: JSONObject.() -> Unit = {}, encore: () -> Unit, suite: (JSONObject) -> Unit) {
        Thread {
            val r = try { Result.success(QuestionsBonus.appeler(this, op, extra)) } catch (e: Exception) { Result.failure(e) }
            runOnUiThread {
                if (fini) return@runOnUiThread
                envoi = false
                r.onSuccess(suite).onFailure { message(getString(R.string.qz_injoignable), Ui.TEXTE, encore) }
            }
        }.start()
    }

    private fun charger() {
        entete(getString(R.string.qz_chargement))
        appel("etat", encore = { charger() }) { r ->
            val texte = r.optString("retour")
            when {
                !r.optBoolean("ok", false) || !r.optBoolean("actif", false) ->
                    message(texte.ifEmpty { getString(R.string.qz_injoignable) }, reessayer = if (texte.isEmpty()) ({ charger() }) else null)
                // Une série commencée (sur cet appareil ou un autre) : on la reprend directement.
                r.optJSONObject("serie")?.let { QuestionsBonus.serie(it)?.question } != null -> commencer()
                !r.optBoolean("possible", false) -> message(texte)
                else -> accueil(texte)
            }
        }
    }

    /** La règle (« 10 bonnes réponses = 10 minutes », phrase de Home Assistant) et Commencer. */
    private fun accueil(invite: String) {
        entete("")
        pleine(Ui.texte(this, invite, 17f, Ui.TEXTE, centre = true), 18f)
        pleine(Ui.boutonPrimaire(this, getString(R.string.qz_commencer)) { commencer() }.also { it.requestFocus() }, 22f)
        pleine(Ui.boutonSecondaire(this, getString(R.string.qz_fermer)) { finish() }, 12f)
    }

    private fun commencer() {
        if (envoi) return
        envoi = true
        entete(getString(R.string.qz_chargement))
        appel("commencer", encore = { commencer() }) { r ->
            val s = QuestionsBonus.serie(r.optJSONObject("serie"))
            if (!r.optBoolean("ok", false) || s?.question == null) message(r.optString("retour").ifEmpty { getString(R.string.qz_injoignable) })
            else poser(s, "", Ui.TEXTE)
        }
    }

    /** La question, la progression, le champ de réponse ; [note] : le corrigé de la question d'avant. */
    private fun poser(s: QuestionsBonus.Serie, note: String, couleurNote: Int) {
        val q = s.question ?: return
        question = q
        entete(s.progres.ifEmpty { getString(R.string.qz_progression, s.bonnes, s.objectif, s.erreurs, s.erreursMax) })
        chrono(q)
        val lecon = lecon(q)
        if (lecon != null && resources.configuration.screenWidthDp >= LARGE_DP) {
            // 1.112.0 (demande de l'auteur) : la leçon à droite de la question (télé, tablette, téléphone couché).
            val gauche = Ui.colonne(this, 0)
            val rangee = LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL; gravity = Gravity.TOP }
            rangee.addView(gauche, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
            rangee.addView(lecon, LinearLayout.LayoutParams(Ui.dp(this, 320f), ViewGroup.LayoutParams.WRAP_CONTENT)
                .apply { marginStart = Ui.dp(this@QuestionsActivity, 24f); topMargin = Ui.dp(this@QuestionsActivity, 18f) })
            racine.addView(rangee, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))
            cible = gauche
        }
        if (q.theme.isNotEmpty()) pleine(Ui.texte(this, q.theme, 14f, Ui.TEXTE_3, centre = true), 18f)
        pleine(Ui.texte(this, q.texte, QuestionsBonus.tailleTexte(q.texte), Ui.TEXTE, gras = true, centre = true).apply { contentDescription = q.texte }, if (q.theme.isNotEmpty()) 6f else 26f)
        // Écran étroit (téléphone debout) : la leçon sous l'énoncé, faute de place à droite.
        if (lecon != null && cible == null) pleine(lecon, 12f)
        QuestionsBonus.image(q.image)?.let { bmp ->
            // Une figure (manuel) : sur fond clair, à la largeur de l'écran, au plus 40 % de sa hauteur.
            val haut = (resources.displayMetrics.heightPixels * 0.4f).toInt()
            pleine(android.widget.ImageView(this).apply {
                setImageBitmap(bmp); adjustViewBounds = true; maxHeight = haut
                scaleType = android.widget.ImageView.ScaleType.FIT_CENTER
                setBackgroundColor(0xFFFAF8F2.toInt()); val p = Ui.dp(this@QuestionsActivity, 6f); setPadding(p, p, p, p)
                contentDescription = q.texte
            }, 16f)
        }
        if (q.choix.isNotEmpty()) {
            // QCM : un bouton par choix, que la télécommande parcourt avec les flèches.
            champ = null
            var premier: android.view.View? = null
            q.choix.forEach { c ->
                val b = Ui.boutonSecondaire(this, c) { choisir(c) }
                if (premier == null) premier = b
                pleine(b, 10f)
            }
            val r = Ui.texte(this, note, 16f, couleurNote, gras = true, centre = true)
            retour = r
            pleine(r, 16f)
            pleine(Ui.boutonSecondaire(this, getString(R.string.qz_fermer)) { finish() }, 26f)
            premier?.requestFocus()
            return
        }
        val chiffres = QuestionsBonus.clavierChiffres(q.texte)
        val c = EditText(this).also { ClavierTele.brancher(it) }.apply {
            hint = getString(R.string.qz_reponse)
            setTextColor(Ui.TEXTE); setHintTextColor(Ui.TEXTE_3); textSize = 24f; gravity = Gravity.CENTER
            background = Ui.fondChamp(this@QuestionsActivity, Ui.FOND, Ui.TEXTE, Ui.LIGNE)
            val p = Ui.dp(this@QuestionsActivity, 14f); setPadding(p, p, p, p)
            inputType = if (chiffres) InputType.TYPE_CLASS_NUMBER or InputType.TYPE_NUMBER_FLAG_SIGNED or InputType.TYPE_NUMBER_FLAG_DECIMAL
                else InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS
            imeOptions = EditorInfo.IME_ACTION_DONE
            setOnEditorActionListener { _, action, e ->
                if (action == EditorInfo.IME_ACTION_DONE || (e?.keyCode == KeyEvent.KEYCODE_ENTER && e.action == KeyEvent.ACTION_DOWN)) { valider(); true } else false
            }
        }
        champ = c
        pleine(c, 22f)
        pleine(Ui.boutonPrimaire(this, getString(R.string.qz_valider)) { valider() }, 12f)
        val r = Ui.texte(this, note, 16f, couleurNote, gras = true, centre = true)
        retour = r
        pleine(r, 16f)
        pleine(Ui.boutonSecondaire(this, getString(R.string.qz_fermer)) { finish() }, 26f)
        c.requestFocus()
        if (!ReglagesTvActivity.estTele(this)) principal.postDelayed({
            if (!fini) (getSystemService(Context.INPUT_METHOD_SERVICE) as? android.view.inputmethod.InputMethodManager)?.showSoftInput(c, 0)
        }, 200)
    }

    /** La leçon (règle, formule, illustration) : jamais la réponse ; null si Home Assistant n'en envoie pas. */
    private fun lecon(q: QuestionsBonus.Question): android.view.View? {
        if (q.aide.isEmpty()) return null
        val p = Ui.dp(this, 14f)
        return Ui.colonne(this, 0).apply {
            tag = "lecon"
            setPadding(p, p, p, p)
            background = android.graphics.drawable.GradientDrawable().apply {
                cornerRadius = Ui.dp(this@QuestionsActivity, 12f).toFloat(); setStroke(Ui.dp(this@QuestionsActivity, 1f), Ui.LIGNE)
            }
            addView(Ui.texte(this@QuestionsActivity, "\uD83D\uDCA1 " + q.aide, 16f, Ui.TEXTE_2).apply { contentDescription = q.aide })
            QuestionsBonus.image(q.aideImage)?.let { bmp ->
                addView(android.widget.ImageView(this@QuestionsActivity).apply {
                    setImageBitmap(bmp); adjustViewBounds = true; maxHeight = Ui.dp(this@QuestionsActivity, 180f); scaleType = android.widget.ImageView.ScaleType.FIT_CENTER
                    setBackgroundColor(0xFFFAF8F2.toInt()); importantForAccessibility = android.view.View.IMPORTANT_FOR_ACCESSIBILITY_NO
                }, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT)
                    .apply { topMargin = Ui.dp(this@QuestionsActivity, 12f) })
            }
        }
    }

    /** Le compte à rebours : une barre et les secondes ; à zéro, la question part vide (comptée fausse par Home Assistant). */
    private fun chrono(q: QuestionsBonus.Question) {
        val tour = ++chronoTour
        if (q.limite <= 0) return
        val barre = android.widget.ProgressBar(this, null, android.R.attr.progressBarStyleHorizontal).apply {
            max = 1000; progress = 1000; isIndeterminate = false
            if (Build.VERSION.SDK_INT >= 21) progressTintList = android.content.res.ColorStateList.valueOf(Ui.OR)
        }
        val secondes = Ui.texte(this, "${q.limite} s", 18f, Ui.TEXTE_2, gras = true, centre = true)
        pleine(barre, 14f)
        pleine(secondes, 4f)
        val depart = android.os.SystemClock.elapsedRealtime()
        val tic = object : Runnable {
            override fun run() {
                if (fini || tour != chronoTour || question !== q || envoi) return
                val reste = QuestionsBonus.reste(q.limite, q.lecture, android.os.SystemClock.elapsedRealtime() - depart)
                val rouge = reste <= 5
                barre.progress = (1000 * reste / q.limite).toInt()
                if (Build.VERSION.SDK_INT >= 21) barre.progressTintList = android.content.res.ColorStateList.valueOf(if (rouge) Ui.ROUGE else Ui.OR)
                secondes.text = "${kotlin.math.ceil(reste).toInt()} s"
                secondes.setTextColor(if (rouge) Ui.ROUGE else Ui.TEXTE_2)
                if (reste <= 0) {
                    envoi = true
                    appel("repondre", extra = { put("jeton", q.jeton); put("reponse", "") }, encore = { envoi = false; principal.post(this) }) { r -> corrige(r) }
                    return
                }
                principal.postDelayed(this, 200)
            }
        }
        principal.post(tic)
    }

    private fun choisir(choix: String) {
        val q = question ?: return
        if (envoi) return
        envoi = true
        retour?.apply { text = getString(R.string.qz_verification); setTextColor(Ui.TEXTE_2) }
        appel("repondre", extra = { put("jeton", q.jeton); put("reponse", choix) }, encore = { choisir(choix) }) { r -> corrige(r) }
    }

    private fun valider() {
        val q = question ?: return
        val texte = champ?.text?.toString()?.trim() ?: ""
        if (texte.isEmpty() || envoi) return
        envoi = true
        retour?.apply { text = getString(R.string.qz_verification); setTextColor(Ui.TEXTE_2) }
        appel("repondre", extra = { put("jeton", q.jeton); put("reponse", texte) }, encore = { valider() }) { r -> corrige(r) }
    }

    private fun corrige(r: JSONObject) {
        val texte = r.optString("retour")
        if (!r.optBoolean("ok", false)) {
            val erreur = r.optString("error")
            when {
                // Trop rapide : la question reste posée, on la redonne telle quelle.
                QuestionsBonus.garderQuestion(erreur) -> retour?.apply { text = texte.ifEmpty { getString(R.string.qz_trop_vite) }; setTextColor(Ui.OR) }
                // Question périmée (autre appareil, Home Assistant redémarré) : on reprend la série.
                erreur == "jeton" -> commencer()
                else -> message(texte.ifEmpty { getString(R.string.qz_injoignable) })
            }
            return
        }
        val juste = r.optBoolean("juste", false)
        val attendu = r.optString("attendu")
        val note = when {
            juste -> getString(R.string.qz_juste)
            r.optBoolean("expiree", false) && attendu.isNotEmpty() -> getString(R.string.qz_expiree, attendu)
            attendu.isNotEmpty() -> getString(R.string.qz_faux, attendu)
            else -> getString(R.string.qz_faux_simple)
        }
        val couleur = if (juste) Ui.VERT else Ui.ROUGE
        when (r.optString("fin")) {
            "gagne" -> {
                // Le temps est donné : le relevé part tout de suite, l'écran de blocage se retire de lui-même.
                AgentService.demarrer(this)
                val minutes = r.optInt("minutes", 0)
                message(texte.ifEmpty { getString(R.string.qz_gagne, minutes) }, Ui.VERT)
            }
            "perdu" -> message(listOf(note, texte).filter { it.isNotEmpty() }.joinToString("\n\n"), Ui.TEXTE)
            else -> {
                val s = QuestionsBonus.serie(r.optJSONObject("serie"))
                if (s?.question == null) { commencer(); return }
                // Mode « par_bonne » : une bonne réponse avance la réouverture ; la phrase de Home Assistant le dit.
                // 1.102.0 (retour de l'auteur) : la correction dit pourquoi (« explication » de la question, si elle existe).
                // 1.108.0 : temps écoulé, la phrase de Home Assistant (« Temps écoulé : la réponse était… ») remplace « Faux ».
                val base = if ((juste || r.optBoolean("hors_temps", false)) && texte.isNotEmpty()) texte else note
                poser(s, QuestionsBonus.avecExplication(base, r.optString("explication")), couleur)
            }
        }
    }
}
