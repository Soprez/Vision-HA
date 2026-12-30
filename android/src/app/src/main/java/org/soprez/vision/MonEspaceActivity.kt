// SPDX-License-Identifier: MIT
package org.soprez.vision

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.widget.LinearLayout
import android.widget.ScrollView
import org.json.JSONObject
import java.util.concurrent.Executors

/**
 * 1.124.0 : « Mon espace » sur l'appareil de la personne ([MonEspace]). Trois pages au plus : sa pièce (à faire tourner,
 * chauffage, appareils et télécommande), l'école (devoirs, notes) et ce qu'elle a à faire. Ouvert depuis l'accueil de
 * Vision, l'écran de blocage (il reste dessous) ou le message « Il y a du nouveau ».
 */
class MonEspaceActivity : Activity() {
    private enum class Onglet { PIECE, ECOLE, A_FAIRE }

    private lateinit var racine: LinearLayout
    private lateinit var defile: ScrollView
    private val cfg by lazy { Config(this) }
    private val principal = Handler(Looper.getMainLooper())
    // Un seul fil pour les gestes : ils arrivent chez Home Assistant dans l'ordre des appuis.
    private val gestes = Executors.newSingleThreadExecutor()
    private var piece: PieceVue? = null
    private var page: MonEspace.Page? = null
    private var recu = false
    private var erreur = ""
    private var onglet = Onglet.PIECE
    /** L'appareil dont la télécommande est ouverte. */
    private var choisi = ""
    private val envoyees = HashSet<String>()
    @Volatile private var chargement = false
    // Le réglage en cours : plusieurs appuis de suite n'en font qu'un, et il reste affiché le temps que le radiateur réponde.
    private var voulue: Double? = null
    private var voulueA = 0L
    private var numeroGeste = 0
    private var aEnvoyer = false
    private val envoyerConsigne = Runnable { aEnvoyer = false; voulue?.let { v -> geste { put("geste", "consigne").put("valeur", v) } } }
    private val rafraichir = object : Runnable {
        override fun run() { charger(); principal.postDelayed(this, RELEVE_MS) }
    }

    override fun onCreate(b: Bundle?) {
        super.onCreate(b)
        Ui.charger(this)
        if (Build.VERSION.SDK_INT >= 21) { window.statusBarColor = Ui.FOND; window.navigationBarColor = Ui.FOND }
        defile = ScrollView(this).apply { setBackgroundColor(Ui.FOND); isFillViewport = true }
        racine = Ui.colonne(this, Ui.dp(this, 20f))
        Ui.largeurLecture(racine)
        defile.addView(racine)
        setContentView(defile)
        dessiner()
    }

    override fun onResume() { super.onResume(); principal.post(rafraichir) }

    override fun onPause() {
        super.onPause()
        principal.removeCallbacks(rafraichir)
        // Un réglage tout juste choisi part quand même.
        if (aEnvoyer) { principal.removeCallbacks(envoyerConsigne); envoyerConsigne.run() }
    }

    override fun onDestroy() { principal.removeCallbacksAndMessages(null); piece?.arreter(); gestes.shutdown(); super.onDestroy() }

    // ------------------------------------------------------------------ Home Assistant

    private fun corps() = JSONObject().put("id", cfg.id).put("secret", cfg.secret)

    private fun charger() {
        if (chargement) return
        chargement = true
        val n = numeroGeste
        Thread {
            try {
                val lue = MonEspace.lire(Net.post(this, cfg, MonEspace.CHEMIN, corps()))
                principal.post {
                    // Un geste est parti entre-temps : sa réponse est plus fraîche que ce relevé.
                    if (isFinishing || n != numeroGeste) return@post
                    val change = !recu || lue != page || erreur.isNotEmpty()
                    page = lue; recu = true; erreur = ""
                    if (change) dessiner()
                }
            } catch (_: Exception) {
                principal.post { if (!isFinishing) { val phrase = getString(R.string.parents_err_injoignable); if (erreur != phrase) { erreur = phrase; dessiner() } } }
            } finally { chargement = false }
        }.start()
    }

    /** Un geste : Home Assistant l'accepte ou dit pourquoi non, et rend l'état de la pièce dans les deux cas. */
    private fun geste(champs: JSONObject.() -> Unit) {
        numeroGeste++
        val envoi = corps().apply(champs)
        if (gestes.isShutdown) return
        gestes.execute {
            var retour = ""
            val r: JSONObject? = try { Net.post(this, cfg, MonEspace.CHEMIN_ACTION, envoi) }
                catch (e: Net.Echec) { retour = e.corps?.optString("retour").orEmpty().ifEmpty { getString(R.string.acces_envoi_impossible) }; e.corps }
                catch (_: Exception) { retour = getString(R.string.acces_envoi_impossible); null }
            principal.post {
                if (isFinishing) return@post
                if (retour.isNotEmpty()) { voulue = null; Ui.toast(this, retour, genre = OeilModele.Genre.ERREUR) }
                page?.let { p -> if (r != null) page = MonEspace.apresGeste(p, r) }
                dessiner()
            }
        }
    }

    private fun commander(a: MonEspace.Appareil, g: String) = geste { put("appareil", a.cle).put("geste", g) }

    // ------------------------------------------------------------------ Écran

    private fun dessiner() {
        val p = page
        val focus = racine.focusedChild?.findFocus()?.contentDescription
        racine.removeAllViews()
        racine.addView(Ui.marque(this))
        racine.addView(Ui.marge(this, Ui.titre(this, getString(R.string.monespace_titre)), bas = 14f))
        if (erreur.isNotEmpty()) racine.addView(note(erreur, Ui.ROUGE))
        if (p == null) {
            if (recu) racine.addView(note(getString(R.string.monespace_rien))) else if (erreur.isEmpty()) racine.addView(note(getString(R.string.commun_chargement)))
        } else {
            val la = onglets(p)
            if (onglet !in la) onglet = la.first()
            if (la.size > 1) racine.addView(barre(la))
            when (onglet) {
                Onglet.PIECE -> pagePiece(p)
                Onglet.ECOLE -> pageEcole(p)
                Onglet.A_FAIRE -> pageAFaire(p)
            }
        }
        racine.addView(Ui.marge(this, pleine(Ui.boutonSecondaire(this, getString(R.string.qz_fermer)) { finish() }), haut = 8f, bas = 24f))
        // À la télécommande : le focus revient sur le même bouton après un geste.
        if (!focus.isNullOrEmpty()) parDescription(racine, focus)?.requestFocus()
    }

    private fun parDescription(v: View, d: CharSequence): View? {
        if (v.isFocusable && v.contentDescription?.toString() == d.toString()) return v
        if (v is ViewGroup) for (i in 0 until v.childCount) parDescription(v.getChildAt(i), d)?.let { return it }
        return null
    }

    private fun onglets(p: MonEspace.Page): List<Onglet> = listOfNotNull(Onglet.PIECE,
        Onglet.ECOLE.takeIf { p.devoirs != null || p.notes != null }, Onglet.A_FAIRE.takeIf { p.aFaire.isNotEmpty() })

    private fun barre(la: List<Onglet>): View = Ui.rangeeBoutons(this).apply {
        la.forEachIndexed { k, o ->
            val nom = getString(when (o) { Onglet.PIECE -> R.string.monespace_piece; Onglet.ECOLE -> R.string.monespace_ecole; Onglet.A_FAIRE -> R.string.monespace_a_faire })
            val action = { onglet = o; dessiner(); defile.scrollTo(0, 0) }
            val b = if (o == onglet) Ui.boutonPrimaire(this@MonEspaceActivity, nom, action) else Ui.boutonSecondaire(this@MonEspaceActivity, nom, action)
            b.contentDescription = nom
            b.isSelected = o == onglet
            // Trois onglets côte à côte, même en grands caractères sur un petit téléphone.
            b.setPadding(Ui.dp(this@MonEspaceActivity, 6f), b.paddingTop, Ui.dp(this@MonEspaceActivity, 6f), b.paddingBottom)
            addView(Ui.marge(this@MonEspaceActivity, Ui.poids(b), gauche = if (k == 0) 0f else 8f))
        }
        layoutParams = LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply { bottomMargin = Ui.dp(this@MonEspaceActivity, 14f) }
    }

    private fun pagePiece(p: MonEspace.Page) {
        val c = p.chauffage
        p.vue?.let { v ->
            val vuePiece = piece ?: PieceVue(this) { toucher(it) }.also { piece = it; it.auTour = { dessiner() } }
            (vuePiece.parent as? ViewGroup)?.removeView(vuePiece)
            racine.addView(vuePiece, LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply { gravity = Gravity.CENTER_HORIZONTAL })
            vuePiece.poser(v, p.appareils, p.allumes, consigneAffichee(c)?.let { MonEspace.degres(it, c!!.unite) }.orEmpty())
            racine.addView(Ui.marge(this, pleine(Ui.texte(this, if (vuePiece.tourne) getString(R.string.monespace_tourner) else "", 13f, Ui.TEXTE_2, centre = true)), haut = 6f, bas = 10f))
        }
        val autres = p.appareils.filter { !it.radiateur }
        // La télécommande ouverte passe juste sous la pièce : pas besoin de la chercher.
        autres.firstOrNull { it.cle == choisi && it.media }?.let { racine.addView(telecommande(it)) }
        if (c != null) racine.addView(chauffage(c))
        else p.temperature?.let { racine.addView(note(getString(R.string.monespace_mesure, MonEspace.degres(it, p.unite)))) }
        val liste = autres.filter { !(it.cle == choisi && it.media) }
        if (liste.isNotEmpty()) {
            racine.addView(Ui.section(this, getString(R.string.monespace_appareils)))
            liste.forEach { racine.addView(ligneAppareil(it)) }
        }
        if (p.vue == null && c == null && p.temperature == null && autres.isEmpty()) racine.addView(note(getString(R.string.monespace_aucun_appareil)))
    }

    /** Un appui sur le plan : la télé ouvre sa télécommande, une lampe ou une prise s'allume ou s'éteint. */
    private fun toucher(a: MonEspace.Appareil) {
        when {
            a.radiateur -> racine.findViewWithTag<View>(TAG_CHAUFFAGE)?.let { defile.smoothScrollTo(0, it.top) }
            a.media -> { choisi = a.cle; dessiner() }
            a.gestes.isEmpty() -> Ui.toast(this, a.raison)
            else -> commander(a, if (a.allume) "eteindre" else "allumer")
        }
    }

    // -------------------------------------------------- Chauffage

    /** Ce que la personne vient de choisir, tant que le radiateur ne l'a pas confirmé (20 s au plus) ; sinon sa consigne. */
    private fun consigneAffichee(c: MonEspace.Chauffage?): Double? {
        if (voulue != null && (voulue == c?.consigne || System.currentTimeMillis() - voulueA > 20_000L)) voulue = null
        return voulue ?: c?.consigne
    }

    private fun chauffage(c: MonEspace.Chauffage): View = Ui.carte(this, Ui.CARTE_HAUTE).apply {
        val ctx = this@MonEspaceActivity
        tag = TAG_CHAUFFAGE
        val v = consigneAffichee(c)
        addView(Ui.texte(ctx, getString(R.string.monespace_chauffage), 17f, Ui.TEXTE, gras = true))
        c.mesure?.let { addView(Ui.marge(ctx, Ui.texte(ctx, getString(R.string.monespace_mesure, MonEspace.degres(it, c.unite)), 14f, Ui.TEXTE_2), haut = 4f)) }
        val r = Ui.rangee(ctx).apply { gravity = Gravity.CENTER }
        fun bouton(signe: String, dit: Int, sens: Int) = Ui.boutonSecondaire(ctx, signe) { bouger(sens) }.apply {
            textSize = 24f; contentDescription = getString(dit)
            val suivante = MonEspace.consigne(c, v, sens)
            isEnabled = suivante != null && suivante != v
            alpha = if (isEnabled) 1f else 0.4f
            layoutParams = LinearLayout.LayoutParams(Ui.dp(ctx, 64f), Ui.dp(ctx, 56f))
        }
        r.addView(bouton("−", R.string.monespace_moins_chaud, -1))
        r.addView(Ui.poids(Ui.texte(ctx, v?.let { MonEspace.degres(it, c.unite) } ?: "–", 32f, Ui.OR, gras = true, centre = true)))
        r.addView(bouton("+", R.string.monespace_plus_chaud, 1))
        addView(r, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply { topMargin = Ui.dp(ctx, 12f) })
        val aide = if (c.reglable && c.prevu != null) getString(R.string.monespace_prevu, MonEspace.degres(c.prevu, c.unite), MonEspace.degres(c.min, c.unite), MonEspace.degres(c.max, c.unite)) +
            "\n" + getString(R.string.monespace_tient) else c.raison
        if (aide.isNotEmpty()) addView(Ui.marge(ctx, Ui.texte(ctx, aide, 13f, Ui.TEXTE_2), haut = 10f))
    }

    private fun bouger(sens: Int) {
        val c = page?.chauffage ?: return
        voulue = MonEspace.consigne(c, consigneAffichee(c), sens) ?: return
        voulueA = System.currentTimeMillis()
        aEnvoyer = true
        principal.removeCallbacks(envoyerConsigne)
        principal.postDelayed(envoyerConsigne, 700)
        dessiner()
    }

    // -------------------------------------------------- Appareils

    private fun etat(a: MonEspace.Appareil): String = a.raison.ifEmpty {
        listOfNotNull(getString(if (a.allume) R.string.monespace_allume else R.string.monespace_eteint), a.titre.takeIf { it.isNotEmpty() },
            a.volume?.let { getString(R.string.monespace_volume, it) }).joinToString(" · ")
    }

    private fun ligneAppareil(a: MonEspace.Appareil): View = Ui.carte(this, Ui.CARTE_HAUTE).apply {
        val ctx = this@MonEspaceActivity
        addView(Ui.texte(ctx, a.nom, 16f, Ui.TEXTE, gras = true))
        addView(Ui.marge(ctx, Ui.texte(ctx, etat(a), 13f, Ui.TEXTE_2), haut = 2f))
        if (a.gestes.isEmpty()) return@apply
        val libelle = getString(when { a.media -> R.string.monespace_commande; a.allume -> R.string.monespace_g_eteindre; else -> R.string.monespace_g_allumer })
        addView(Ui.marge(ctx, pleine(Ui.boutonSecondaire(ctx, libelle) { if (a.media) defile.smoothScrollTo(0, 0); toucher(a) }.apply { contentDescription = "$libelle, ${a.nom}" }), haut = 10f))
    }

    private fun telecommande(a: MonEspace.Appareil): View = Ui.carte(this, Ui.CARTE_HAUTE).apply {
        val ctx = this@MonEspaceActivity
        addView(Ui.texte(ctx, a.nom, 17f, Ui.TEXTE, gras = true))
        addView(Ui.marge(ctx, Ui.texte(ctx, etat(a), 13f, Ui.TEXTE_2), haut = 2f, bas = 6f))
        for (rangee in MonEspace.rangees(a.gestes)) {
            val croix = rangee.any { it in FLECHES || it == "ok" }
            val r = if (croix) Ui.rangee(ctx).apply { gravity = Gravity.CENTER } else Ui.rangeeBoutons(ctx)
            rangee.forEachIndexed { k, g ->
                val dit = getString(LIBELLES.getValue(g))
                val b = (if (g == "ok") Ui.boutonPrimaire(ctx, dit) { commander(a, g) } else Ui.boutonSecondaire(ctx, FLECHES[g] ?: dit) { commander(a, g) })
                    .apply { contentDescription = dit }
                if (croix) r.addView(b, LinearLayout.LayoutParams(Ui.dp(ctx, 72f), Ui.dp(ctx, 52f)).apply { if (k > 0) leftMargin = Ui.dp(ctx, 8f) })
                else r.addView(Ui.marge(ctx, Ui.poids(b), gauche = if (k == 0) 0f else 8f))
            }
            addView(r, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply { topMargin = Ui.dp(ctx, 8f) })
        }
    }

    // -------------------------------------------------- École et tâches

    private fun pageEcole(p: MonEspace.Page) {
        p.devoirs?.let { l ->
            racine.addView(Ui.section(this, getString(R.string.monespace_devoirs)))
            if (l.isEmpty()) racine.addView(note(getString(R.string.monespace_devoirs_vide)))
            l.groupBy { it.date }.forEach { (date, duJour) ->
                racine.addView(Ui.carte(this, Ui.CARTE_HAUTE).apply {
                    val ctx = this@MonEspaceActivity
                    addView(Ui.texte(ctx, when (MonEspace.dansJours(date)) { 0 -> getString(R.string.monespace_aujourdhui); 1 -> getString(R.string.monespace_demain); else -> MonEspace.dateLongue(date) }, 14f, Ui.OR, gras = true))
                    duJour.forEach { d ->
                        addView(Ui.marge(ctx, Ui.texte(ctx, d.matiere + if (d.fait) " · " + getString(R.string.monespace_fait) else "", 15f, if (d.fait) Ui.TEXTE_2 else Ui.TEXTE, gras = true), haut = 10f))
                        if (d.texte.isNotEmpty()) addView(Ui.marge(ctx, Ui.texte(ctx, d.texte, 14f, Ui.TEXTE_2), haut = 2f))
                    }
                })
            }
        }
        p.notes?.let { n ->
            racine.addView(Ui.section(this, getString(R.string.monespace_notes)))
            racine.addView(Ui.carte(this, Ui.CARTE_HAUTE).apply {
                val ctx = this@MonEspaceActivity
                n.moyenne?.let { addView(Ui.texte(ctx, getString(R.string.monespace_moyenne, java.text.NumberFormat.getNumberInstance().format(it)), 16f, Ui.OR, gras = true)) }
                if (n.liste.isEmpty()) addView(Ui.texte(ctx, getString(R.string.monespace_notes_vide), 14f, Ui.TEXTE_2))
                n.liste.forEach { x ->
                    val r = Ui.rangee(ctx)
                    r.addView(Ui.poids(Ui.texte(ctx, x.matiere, 15f, Ui.TEXTE, gras = true)))
                    r.addView(Ui.marge(ctx, Ui.texte(ctx, x.note, 16f, Ui.TEXTE, gras = true), gauche = 12f))
                    addView(r, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply { topMargin = Ui.dp(ctx, 10f) })
                    val detail = listOfNotNull(MonEspace.dateCourte(x.date), x.sujet.takeIf { it.isNotEmpty() },
                        x.classe.takeIf { it.isNotEmpty() }?.let { getString(R.string.monespace_classe, it) }).joinToString(" · ")
                    addView(Ui.marge(ctx, Ui.texte(ctx, detail, 13f, Ui.TEXTE_2), haut = 2f))
                }
            })
        }
    }

    private fun pageAFaire(p: MonEspace.Page) {
        for (t in p.aFaire) racine.addView(Ui.carte(this, Ui.CARTE_HAUTE).apply {
            val ctx = this@MonEspaceActivity
            addView(Ui.texte(ctx, t.texte, 16f, Ui.TEXTE, gras = true))
            Taches.minutes(t.gain, t.perte).takeIf { it.isNotEmpty() }?.let { addView(Ui.marge(ctx, Ui.texte(ctx, it, 13f, Ui.OR), haut = 2f)) }
            if (t.attente) { addView(Ui.marge(ctx, Ui.texte(ctx, getString(R.string.taches_verrou_attente), 13f, Ui.OR), haut = 6f)); return@apply }
            val dit = getString(R.string.taches_verrou_faite)
            addView(Ui.marge(ctx, pleine(Ui.boutonSecondaire(ctx, if (t.id in envoyees) Geste.EN_COURS else dit) { tacheFaite(t.id) }.apply {
                isEnabled = t.id !in envoyees; contentDescription = "$dit, ${t.texte}"
            }), haut = 10f))
        })
    }

    private fun tacheFaite(id: String) {
        if (!envoyees.add(id)) return
        dessiner()
        Taches.declarer(this, id) { etat ->
            envoyees.remove(id)
            if (isFinishing) return@declarer
            page = page?.let { p -> p.copy(aFaire = when (etat) { "" -> p.aFaire; Taches.A_VALIDER -> p.aFaire.map { if (it.id == id) it.copy(attente = true) else it }; else -> p.aFaire.filter { it.id != id } }) }
            dessiner()
        }
    }

    // -------------------------------------------------- Pièces communes

    private fun pleine(v: View): View = v.apply { layoutParams = LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT) }

    private fun note(t: String, couleur: Int = Ui.TEXTE_2): View = Ui.carte(this).apply { addView(Ui.texte(this@MonEspaceActivity, t, 14f, couleur)) }

    companion object {
        private const val RELEVE_MS = 15_000L
        const val TAG_CHAUFFAGE = "monespace_chauffage"
        private val FLECHES = mapOf("haut" to "▲", "bas" to "▼", "gauche" to "◀", "droite" to "▶")
        private val LIBELLES = mapOf("allumer" to R.string.monespace_g_allumer, "eteindre" to R.string.monespace_g_eteindre,
            "haut" to R.string.monespace_g_haut, "bas" to R.string.monespace_g_bas, "gauche" to R.string.monespace_g_gauche, "droite" to R.string.monespace_g_droite,
            "ok" to R.string.monespace_g_ok, "retour" to R.string.monespace_g_retour, "accueil" to R.string.monespace_g_accueil,
            "plus" to R.string.monespace_g_plus, "moins" to R.string.monespace_g_moins, "muet" to R.string.monespace_g_muet,
            "lecture" to R.string.monespace_g_lecture, "precedent" to R.string.monespace_g_precedent, "suivant" to R.string.monespace_g_suivant)

        /** Cet appareil a un espace : il est inscrit, à une seule personne, et Home Assistant l'annonce au relevé. */
        fun propose(ctx: Context): Boolean = Etat.espace && Config(ctx).let { it.inscrit && !it.modeParent }

        fun intention(ctx: Context): Intent =
            Intent(ctx, MonEspaceActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)

        fun ouvrir(ctx: Context) = ctx.startActivity(intention(ctx))
    }
}
