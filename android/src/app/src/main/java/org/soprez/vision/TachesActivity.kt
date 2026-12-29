// SPDX-License-Identifier: MIT
package org.soprez.vision

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.view.View
import android.view.ViewGroup
import android.widget.Button
import android.widget.LinearLayout
import android.widget.ScrollView
import org.json.JSONArray
import org.json.JSONObject

/**
 * 1.117.0 (Home Assistant 2.5.12.91) : l'écran « Tâches » d'un Décideur. Les raccourcis des tâches courantes, ce qui
 * attend d'être validé, puis tout ce qui reste à faire ; ajouter, modifier, cocher, supprimer. Les tâches restent celles
 * des listes de Home Assistant : chaque geste y est fait par l'action « tache » de l'espace gestion.
 *
 * Ajouter ne demande que la garde ordinaire ; cocher, valider, modifier ou supprimer peut rouvrir un appareil : empreinte
 * ou code à chaque fois (Octroi).
 */
class TachesActivity : Activity() {
    private lateinit var racine: LinearLayout
    private val cfg by lazy { Config(this) }
    private val principal = Handler(Looper.getMainLooper())
    private var taches: Taches.Etat? = null
    private var erreur = ""
    @Volatile private var chargement = false
    private val tele by lazy { ReglagesTvActivity.estTele(this) }
    private val rafraichir = object : Runnable {
        override fun run() { charger(); principal.postDelayed(this, 20_000) }
    }

    override fun onCreate(b: Bundle?) {
        super.onCreate(b)
        Ui.charger(this)
        if (android.os.Build.VERSION.SDK_INT >= 21) { window.statusBarColor = Ui.FOND; window.navigationBarColor = Ui.FOND }
        val scroll = ScrollView(this).apply { setBackgroundColor(Ui.FOND); isFillViewport = true }
        racine = Ui.colonne(this, Ui.dp(this, 20f))
        Ui.largeurLecture(racine)
        scroll.addView(racine)
        setContentView(scroll)
        donneesEssai?.let { taches = Taches.lire(JSONObject(it)) }
        dessiner()
    }

    override fun onResume() { super.onResume(); Garde.exigerCodeDecideur(this); principal.post(rafraichir) }
    override fun onPause() { super.onPause(); principal.removeCallbacks(rafraichir) }

    // ------------------------------------------------------------ Réseau

    private fun charger() {
        if (donneesEssai != null || chargement) return
        chargement = true
        Thread {
            try { recevoir(ParentsActivity.relire(this, cfg)) }
            catch (e: Net.Echec) { echouer(getString(if (e.code == 403) R.string.geste_echec_droits else R.string.parents_err_reponse)) }
            catch (_: Exception) { echouer(getString(R.string.parents_err_injoignable)) }
            finally { chargement = false }
        }.start()
    }

    private fun recevoir(r: JSONObject, retour: String = "") {
        Modules.memoriser(this, r)
        val lues = Taches.lire(r)
        principal.post {
            val change = lues != taches || erreur.isNotEmpty() || retour.isNotEmpty()
            taches = lues; erreur = ""
            if (retour.isNotEmpty()) Ui.toast(this, retour, genre = OeilModele.Genre.SUCCES)
            // Rien de neuf : l'écran n'est pas redessiné (le focus et le défilement ne bougent pas).
            if (change) dessiner()
        }
    }

    private fun echouer(phrase: String) = principal.post { erreur = phrase; dessiner() }

    /** Un geste sur une tâche : la garde qui convient, l'envoi, puis l'écran redessiné depuis la réponse. */
    private fun agir(geste: JSONObject) {
        Garde.exigerPour(this, ParentsActivity.RAISON, ParentsActivity.CHEMIN, geste) {
            Geste.enCours()
            Thread {
                try {
                    val corps = ParentsActivity.corpsLecture(cfg)
                    for (k in geste.keys()) corps.put(k, geste.get(k))
                    val r = Net.post(this, cfg, ParentsActivity.CHEMIN, corps)
                    recevoir(r, r.optString("retour"))
                } catch (e: Net.Echec) {
                    val phrase = e.corps?.optString("retour").orEmpty().ifEmpty { Geste.messageEchec(e.code) }
                    principal.post { Ui.toast(this, phrase, genre = OeilModele.Genre.ERREUR); Geste.relacher(); charger() }
                } catch (_: Exception) {
                    principal.post { Ui.toast(this, getString(R.string.parents_err_injoignable), genre = OeilModele.Genre.ERREUR); Geste.relacher() }
                }
            }.start()
        }
    }

    // ------------------------------------------------------------ Écran

    private fun dessiner() {
        racine.removeAllViews()
        racine.addView(Ui.marque(this))
        racine.addView(Ui.marge(this, Ui.titre(this, getString(R.string.taches_titre)), bas = 14f))
        if (erreur.isNotEmpty()) racine.addView(Ui.carte(this, Ui.CARTE_HAUTE).apply { addView(Ui.texte(this@TachesActivity, erreur, 14f, Ui.ROUGE)) })
        val t = taches
        if (t == null) {
            if (erreur.isEmpty()) racine.addView(note(getString(R.string.commun_chargement)))
            premierFocus(); return
        }
        if (!t.pret && t.liste.isEmpty()) {
            racine.addView(note(getString(R.string.taches_pas_de_liste)))
            premierFocus(); return
        }
        racine.addView(large(bouton(Ui.boutonPrimaire(this, getString(R.string.taches_ajouter)) { editer(null) })))
        // Un raccourci déjà dans la liste est grisé : pas de doublon.
        if (t.raccourcis.isNotEmpty()) {
            racine.addView(Ui.section(this, getString(R.string.taches_raccourcis)))
            for (r in t.raccourcis) racine.addView(large(bouton(Ui.boutonSecondaire(this, if (r.ouverte) "✓ " + r.texte else "+ " + r.texte) {
                agir(JSONObject().put("action", Taches.ACTION).put("op", Taches.AJOUTER).put("texte", r.texte))
            }.apply { if (r.ouverte) { isEnabled = false; alpha = 0.45f } }), haut = 6f))
        }
        val (attente, reste) = t.liste.partition { it.attente }
        if (attente.isNotEmpty()) {
            racine.addView(Ui.section(this, getString(R.string.taches_a_valider)))
            attente.forEach { racine.addView(carte(it)) }
        }
        racine.addView(Ui.section(this, if (reste.isEmpty()) getString(R.string.taches_titre)
            else resources.getQuantityString(R.plurals.taches_a_faire, reste.size, reste.size)))
        if (reste.isEmpty()) racine.addView(note(getString(R.string.taches_aucune)))
        reste.forEach { racine.addView(carte(it)) }
        // 1.118.0 : ce que chacun a en réserve, puis les dernières réponses.
        if (t.avances.isNotEmpty()) {
            racine.addView(Ui.section(this, getString(R.string.taches_reserve)))
            racine.addView(Ui.carte(this).apply {
                t.avances.forEach { (prenom, m) -> addView(Ui.texte(this@TachesActivity, "$prenom · $m min", 14f, Ui.TEXTE)) }
            })
        }
        if (t.historique.isNotEmpty()) {
            racine.addView(Ui.section(this, getString(R.string.taches_historique)))
            racine.addView(Ui.carte(this).apply { t.historique.forEachIndexed { i, r -> addView(Ui.marge(this@TachesActivity, reponse(r), haut = if (i == 0) 0f else 10f)) } })
        }
        racine.addView(Ui.espace(this, 24f))
        premierFocus()
    }

    private fun reponse(r: Taches.Reponse): View = Ui.colonne(this, 0).apply {
        val ctx = this@TachesActivity
        addView(Ui.texte(ctx, listOf(r.tache, Taches.signe(r.minutes)).filter { it.isNotEmpty() }.joinToString(" · "), 14f, Ui.TEXTE, gras = true))
        val quand = android.text.format.DateUtils.formatDateTime(ctx, r.quand * 1000,
            android.text.format.DateUtils.FORMAT_SHOW_DATE or android.text.format.DateUtils.FORMAT_SHOW_TIME or android.text.format.DateUtils.FORMAT_ABBREV_ALL)
        val qui = getString(if (r.validee) R.string.taches_h_validee else R.string.taches_h_refusee, r.par)
        addView(Ui.texte(ctx, listOf(r.prenom, qui, quand).filter { it.isNotEmpty() }.joinToString(" · "), 12f, Ui.TEXTE_2))
    }

    private fun carte(t: Taches.Tache): View {
        val c = Ui.carte(this, Ui.CARTE_HAUTE)
        c.addView(Ui.texte(this, t.texte, 17f, Ui.TEXTE, gras = true))
        val details = listOfNotNull(
            if (t.personne.isEmpty()) getString(R.string.taches_pour_tous) else getString(R.string.taches_pour, t.prenom),
            if (t.valider && !t.attente) getString(R.string.taches_a_valider) else null,
            if (t.bloquer) getString(R.string.taches_bloque) else null,
            Taches.minutes(t.gain, t.perte).ifEmpty { null },
        ).joinToString(" · ")
        c.addView(Ui.marge(this, Ui.texte(this, details, 13f, Ui.TEXTE_2), haut = 4f))
        if (t.attente) c.addView(Ui.marge(this, Ui.texte(this, getString(R.string.taches_en_attente), 13f, Ui.OR, gras = true), haut = 4f))
        val r = Ui.rangeeBoutons(this)
        r.addView(Ui.poids(bouton(Ui.boutonPrimaire(this, Taches.bouton(getString(if (t.attente) R.string.taches_valider else R.string.taches_faite), t.effetGain)) {
            agir(JSONObject().put("action", Taches.ACTION).put("op", Taches.FAITE).put("tache", t.id))
        })))
        val refus = if (t.attente) taches?.demandes?.get(t.id) else null
        r.addView(Ui.marge(this, Ui.poids(bouton(
            if (refus != null) Ui.boutonDanger(this, Taches.bouton(getString(R.string.parents_refuser), -t.effetPerte)) {
                agir(JSONObject().put("action", "acces").put("pc", refus).put("demande", t.id).put("decision", "non"))
            } else Ui.boutonSecondaire(this, getString(R.string.taches_modifier)) { editer(t) })), gauche = 8f))
        c.addView(Ui.marge(this, r, haut = 12f))
        return c
    }

    /** Ajouter ([t] vide) ou modifier : le texte, pour qui, et les deux cases. */
    private fun editer(t: Taches.Tache?) {
        val col = Ui.colonne(this, Ui.dp(this, 20f))
        val quoi = Ui.champ(this, getString(R.string.taches_quoi), t?.texte.orEmpty()).apply {
            inputType = android.text.InputType.TYPE_CLASS_TEXT or android.text.InputType.TYPE_TEXT_FLAG_CAP_SENTENCES
            filters = arrayOf(android.text.InputFilter.LengthFilter(Taches.MAX_CARACTERES))
        }
        col.addView(quoi)
        var personne = t?.personne.orEmpty()
        val valider = Ui.caseACocher(this, getString(R.string.taches_case_valider, Vocabulaire.decideur(this)), t?.valider ?: true)
        val gain = SelecteurPas(this, 0, MINUTES_MAX, t?.gain ?: 0, pas = 5, format = { "$it min" })
        val perte = SelecteurPas(this, 0, MINUTES_MAX, t?.perte ?: 0, pas = 5, format = { "$it min" })
        val bloquer = Ui.caseACocher(this, getString(R.string.taches_case_bloquer), t?.bloquer ?: false)
        val aideBloquer = Ui.texte(this, "", 12f, Ui.TEXTE_2)
        // Une tâche de toute la maison ne bloque jamais : la case attend une personne.
        fun suivre() {
            bloquer.isEnabled = personne.isNotEmpty()
            bloquer.alpha = if (bloquer.isEnabled) 1f else 0.45f
            if (personne.isEmpty()) bloquer.isChecked = false
            aideBloquer.text = getString(if (personne.isEmpty()) R.string.taches_aide_bloquer_personne else R.string.taches_aide_bloquer)
        }
        val personnes = taches?.personnes.orEmpty()
        val options = listOf(ChoixAdaptatif.Option(TOUS, getString(R.string.taches_pour_tous))) +
            personnes.map { ChoixAdaptatif.Option(it.first, it.second) }
        if (options.size > 1) {
            col.addView(Ui.marge(this, Ui.texte(this, getString(R.string.taches_pour_qui), 13f, Ui.TEXTE_2, gras = true), haut = 14f))
            col.addView(Ui.marge(this, Ui.choix(this, getString(R.string.taches_pour_qui), options, personne.ifEmpty { TOUS }) {
                personne = if (it == TOUS) "" else it; suivre()
            }, haut = 6f))
        }
        col.addView(Ui.marge(this, valider, haut = 14f))
        col.addView(Ui.texte(this, getString(R.string.taches_aide_valider), 12f, Ui.TEXTE_2))
        // 1.118.0 : les minutes, seulement si quelqu'un valide (personne ne s'en donne à soi-même) et si le module est là.
        if (taches?.temps == true) {
            val minutes = Ui.colonne(this, 0)
            for ((titre, choix) in listOf(R.string.taches_minutes_validee to gain, R.string.taches_minutes_refusee to perte)) {
                minutes.addView(Ui.marge(this, Ui.texte(this, getString(titre), 13f, Ui.TEXTE_2, gras = true), haut = 10f))
                minutes.addView(Ui.marge(this, choix, haut = 4f))
            }
            minutes.addView(Ui.marge(this, Ui.texte(this, getString(R.string.taches_aide_minutes), 12f, Ui.TEXTE_2), haut = 4f))
            fun montrer() { minutes.visibility = if (valider.isChecked) View.VISIBLE else View.GONE }
            valider.setOnCheckedChangeListener { _, _ -> montrer() }
            montrer()
            col.addView(minutes)
        }
        col.addView(Ui.marge(this, bloquer, haut = 8f))
        col.addView(aideBloquer)
        suivre()
        val d = Ui.dialogue(this)
            .setTitle(getString(if (t == null) R.string.taches_ajouter else R.string.taches_modifier_titre))
            .setView(ScrollView(this).apply { addView(col) })
            .setPositiveButton(getString(R.string.taches_enregistrer)) { _, _ ->
                val texte = quoi.text.toString().trim()
                if (texte.isNotEmpty()) agir(JSONObject().put("action", Taches.ACTION).put("op", if (t == null) Taches.AJOUTER else Taches.MODIFIER)
                    .put("texte", texte).put("personne", personne).put("valider", valider.isChecked).put("bloquer", bloquer.isChecked)
                    .put("gain", gain.value).put("perte", perte.value)
                    .apply { if (t != null) put("tache", t.id) })
            }
            .setNegativeButton(getString(R.string.commun_annuler), null)
        if (t != null) d.setNeutralButton(getString(R.string.taches_supprimer)) { _, _ -> supprimer(t) }
        d.show()
    }

    private fun supprimer(t: Taches.Tache) {
        Ui.dialogue(this).setTitle(getString(R.string.taches_supprimer_sur)).setMessage(t.texte)
            .setPositiveButton(getString(R.string.taches_supprimer)) { _, _ ->
                agir(JSONObject().put("action", Taches.ACTION).put("op", Taches.SUPPRIMER).put("tache", t.id))
            }
            .setNegativeButton(getString(R.string.commun_annuler), null).show()
    }

    private fun note(t: String): View = Ui.carte(this).apply { addView(Ui.texte(this@TachesActivity, t, 14f, Ui.TEXTE_2)) }

    private fun large(v: View, haut: Float = 0f): View = v.apply {
        layoutParams = LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT)
            .apply { topMargin = Ui.dp(this@TachesActivity, haut) }
    }

    /** À la télécommande : l'anneau de focus de Vision sur chaque bouton. */
    private fun bouton(b: Button): Button {
        if (tele) Ui.anneauFocus(b, Ui.themeActif(this), 999f, agrandir = false)
        return b
    }

    private fun premierFocus() {
        if (tele) racine.post { if (currentFocus?.isAttachedToWindow != true) racine.focusSearch(View.FOCUS_DOWN)?.requestFocus() }
    }

    companion object {
        /** La clé de « Toute la maison » dans le choix de la personne. */
        private const val TOUS = "tous"
        /** Le plus de minutes pour une tâche (taches_gestion.MINUTES_MAX). */
        private const val MINUTES_MAX = 120
        /** Essais : une réponse /parent toute faite ; non nulle, rien n'est lu sur le réseau. */
        @Volatile @JvmStatic var donneesEssai: String? = null

        fun ouvrir(ctx: Context) = ctx.startActivity(Intent(ctx, TachesActivity::class.java))
    }
}
