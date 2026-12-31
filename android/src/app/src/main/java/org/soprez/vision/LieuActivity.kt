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
import android.widget.Button
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import org.json.JSONObject
import java.util.concurrent.Executors

/**
 * 1.125.0 : le plan du lieu en grand, sur une télé, une tablette ou un téléphone. Le niveau et ses pièces d'un côté, les
 * appareils de la pièce choisie de l'autre (dessous, en portrait) ; les caméras en direct et le mode du lieu à un bouton. Tout
 * tient dans l'écran : ce qui dépasse passe sur une autre page, rien ne défile. La page n'existe que si un administrateur
 * l'a permise pour cet appareil ; c'est Home Assistant qui dit quels gestes sont possibles.
 */
class LieuActivity : Activity() {
    private enum class Panneau { PIECE, CAMERAS, MODE }

    private lateinit var racine: LinearLayout
    private val cfg by lazy { Config(this) }
    private val principal = Handler(Looper.getMainLooper())
    // Un seul fil pour les gestes : ils arrivent chez Home Assistant dans l'ordre des appuis.
    private val gestes = Executors.newSingleThreadExecutor()
    private var page: LieuPage.Page? = null
    private var erreur = ""
    private var niveau = ""
    private var piece = ""
    private var camera = ""
    private var panneau = Panneau.PIECE
    private var pageListe = 0
    private var numeroGeste = 0
    @Volatile private var chargement = false
    private lateinit var plan: LieuNiveau
    private var direct: CadreCamera? = null
    /** Les consignes choisies ici, tant que le thermostat ne les a pas confirmées (20 s au plus) ; et celle qui attend de partir. */
    private val voulues = HashMap<String, Pair<Double, Long>>()
    private var aEnvoyer: String? = null
    private val envoyerConsigne = Runnable {
        val cle = aEnvoyer; aEnvoyer = null
        voulues[cle]?.let { (v, _) -> geste { put("appareil", cle).put("geste", "consigne").put("valeur", v) } }
    }
    private val rafraichir = object : Runnable { override fun run() { charger(); principal.postDelayed(this, RELEVE_MS) } }
    /** Le plan change (une lampe s'allume ailleurs) : la page suit sans attendre son relevé. */
    private val plansRecus: () -> Unit = { if (::plan.isInitialized) { charger(); dessiner() } }

    override fun onCreate(b: Bundle?) {
        super.onCreate(b)
        Ui.charger(this)
        if (Build.VERSION.SDK_INT >= 21) { window.statusBarColor = Ui.FOND; window.navigationBarColor = Ui.FOND }
        niveau = (b ?: intent.extras)?.getString(NIVEAU).orEmpty(); piece = (b ?: intent.extras)?.getString(PIECE).orEmpty()
        plan = LieuNiveau(this) { choisirPiece(it) }
        racine = Ui.colonne(this).apply {
            setBackgroundColor(Ui.FOND)
            val m = resources.displayMetrics
            // À la télé, une marge pour les bords rognés ; ailleurs, juste de l'air.
            if (tele) setPadding(m.widthPixels / 25, m.heightPixels / 25, m.widthPixels / 25, m.heightPixels / 25)
            else Ui.dp(this@LieuActivity, 12f).let { setPadding(it, it, it, it) }
            fitsSystemWindows = false
        }
        setContentView(FrameLayout(this).apply { setBackgroundColor(Ui.FOND); fitsSystemWindows = true; addView(racine) })
        dessiner()
    }

    private val tele by lazy { ReglagesTvActivity.estTele(this) }

    override fun onSaveInstanceState(b: Bundle) { super.onSaveInstanceState(b); b.putString(NIVEAU, niveau); b.putString(PIECE, piece) }

    override fun onResume() { super.onResume(); FluxPlan.ajouter(this, plansRecus); principal.post(rafraichir) }

    override fun onPause() {
        super.onPause()
        FluxPlan.retirer(plansRecus)
        principal.removeCallbacks(rafraichir)
        // Un réglage tout juste choisi part quand même.
        if (aEnvoyer != null) { principal.removeCallbacks(envoyerConsigne); envoyerConsigne.run() }
    }

    override fun onDestroy() { principal.removeCallbacksAndMessages(null); gestes.shutdown(); super.onDestroy() }

    /** Retour : d'abord le plan, puis l'accueil. */
    @Deprecated("Deprecated in Java")
    override fun onBackPressed() {
        if (panneau != Panneau.PIECE) ouvrir(Panneau.PIECE) else @Suppress("DEPRECATION") super.onBackPressed()
    }

    // ------------------------------------------------------------------ Home Assistant

    private fun corps() = JSONObject().put("id", cfg.id).put("secret", cfg.secret)

    private fun charger() {
        if (chargement) return
        chargement = true
        val n = numeroGeste
        Thread {
            try {
                val lue = LieuPage.lire(Net.post(this, cfg, LieuPage.CHEMIN, corps()))
                // Un geste est parti entre-temps : sa réponse est plus fraîche que ce relevé.
                principal.post { if (!isFinishing && n == numeroGeste) recevoir(lue) }
            } catch (e: Exception) {
                principal.post {
                    if (isFinishing) return@post
                    val ferme = e is Net.Echec && e.code == 404
                    if (ferme) page = null
                    val phrase = getString(if (ferme) R.string.lieu_fermee else R.string.parents_err_injoignable)
                    if (erreur != phrase) { erreur = phrase; dessiner() }
                }
            } finally { chargement = false }
        }.start()
    }

    private fun recevoir(lue: LieuPage.Page) {
        val change = lue != page || erreur.isNotEmpty()
        page = lue; erreur = ""
        if (change) dessiner()
    }

    /** Un geste : Home Assistant l'accepte et rend la page, ou dit pourquoi non. */
    private fun geste(champs: JSONObject.() -> Unit) {
        numeroGeste++
        val envoi = corps().apply(champs)
        if (gestes.isShutdown) return
        gestes.execute {
            var retour = ""
            val r = try { Net.post(this, cfg, LieuPage.CHEMIN_GESTE, envoi) }
                catch (e: Net.Echec) { retour = e.corps?.optString("retour").orEmpty().ifEmpty { getString(R.string.acces_envoi_impossible) }; null }
                catch (_: Exception) { retour = getString(R.string.acces_envoi_impossible); null }
            principal.post {
                if (isFinishing) return@post
                if (r != null) recevoir(LieuPage.lire(r))
                else { voulues.clear(); Ui.toast(this, retour, genre = OeilModele.Genre.ERREUR); dessiner() }
            }
        }
    }

    private fun commander(a: PlanLieu.Appareil, g: String) = geste { put("appareil", a.cle).put("geste", g) }

    private fun consigne(a: PlanLieu.Appareil): Double? {
        val v = voulues[a.cle] ?: return a.consigne
        if (v.first == a.consigne || System.currentTimeMillis() - v.second > 20_000L) { voulues.remove(a.cle); return a.consigne }
        return v.first
    }

    private fun bouger(a: PlanLieu.Appareil, sens: Int) {
        val v = LieuPage.consigne(a, consigne(a), sens) ?: return
        // Un autre thermostat attendait : son réglage part d'abord.
        if (aEnvoyer != null && aEnvoyer != a.cle) { principal.removeCallbacks(envoyerConsigne); envoyerConsigne.run() }
        voulues[a.cle] = v to System.currentTimeMillis(); aEnvoyer = a.cle
        principal.removeCallbacks(envoyerConsigne)
        principal.postDelayed(envoyerConsigne, 700)
        dessiner()
    }

    // ------------------------------------------------------------------ Écran

    private fun choisirPiece(id: String) { piece = id; panneau = Panneau.PIECE; pageListe = 0; dessiner() }

    private fun ouvrir(p: Panneau) { panneau = p; pageListe = 0; dessiner() }

    private fun dessiner() {
        val focus = racine.findFocus()?.tag as? String
        (plan.parent as? ViewGroup)?.removeView(plan)
        val camAvant = direct
        (camAvant?.parent as? ViewGroup)?.takeIf { panneau != Panneau.CAMERAS || page == null }?.removeView(camAvant)
        val p = page
        val n = p?.niveaux?.let { l -> l.firstOrNull { it.id == niveau } ?: l.firstOrNull() }
        if (p == null || n == null) {
            racine.removeAllViews(); direct = null
            racine.addView(centre(erreur.ifEmpty { getString(if (p == null) R.string.commun_chargement else R.string.plan_vide) }), poids(1f))
            racine.addView(Ui.boutonSecondaire(this, getString(R.string.qz_fermer)) { finish() }.apply { tag = "fermer" }, pleine())
            racine.findViewWithTag<View>("fermer")?.requestFocus()
            return
        }
        niveau = n.id
        if (n.pieces.none { it.id == piece }) piece = (n.pieces.firstOrNull { x -> x.appareils.any { it.la && it.allume } } ?: n.pieces.firstOrNull())?.id.orEmpty()
        if (panneau == Panneau.CAMERAS && p.cameras.isEmpty() || panneau == Panneau.MODE && p.mode == null) panneau = Panneau.PIECE
        // La vidéo déjà ouverte n'est pas rouverte à chaque relevé : tant que la même caméra est là, l'écran ne bouge pas.
        if (panneau == Panneau.CAMERAS && camAvant != null && camAvant.isAttachedToWindow && camAvant.camera == camera && camAvant.liste == p.cameras) return
        direct = null
        racine.removeAllViews()
        racine.addView(entete(p, n))
        racine.addView(contenu(p, n), poids(1f).apply { topMargin = Ui.dp(this@LieuActivity, 8f) })
        pied(p)?.let { racine.addView(it) }
        // À la télécommande : la sélection revient sur le même bouton après un geste.
        val cible = focus?.let { racine.findViewWithTag<View>(it) } ?: if (tele) racine.findViewWithTag(if (panneau == Panneau.PIECE) "piece:$piece" else "retour") else null
        if (cible != null) racine.post { if (cible.isAttachedToWindow && (racine.findFocus() == null || cible.tag == focus)) cible.requestFocus() }
    }

    private fun entete(p: LieuPage.Page, n: LieuPage.Niveau): View {
        val portrait = !paysage()
        val rang = p.niveaux.indexOf(n)
        val titre = if (panneau == Panneau.CAMERAS) p.cameras.firstOrNull { it.id == camera } ?: p.cameras.first().also { camera = it.id } else null
        val choix = Ui.rangee(this).apply {
            val seul = if (titre != null) p.cameras.size < 2 else p.niveaux.size < 2
            fun aller(sens: Int) {
                if (titre != null) camera = LieuPage.voisin(p.cameras, p.cameras.indexOf(titre), sens)!!.id
                else { niveau = LieuPage.voisin(p.niveaux, rang, sens)!!.id; piece = ""; panneau = Panneau.PIECE; pageListe = 0 }
                dessiner()
            }
            if (!seul) addView(carre("◀", R.string.monespace_g_precedent, "avant") { aller(-1) })
            addView(Ui.texte(this@LieuActivity, titre?.nom ?: n.nom, 18f, Ui.TEXTE, gras = true, centre = true).also { Ui.surDeuxLignes(it, 18f, 11f) },
                LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f).apply { leftMargin = Ui.dp(this@LieuActivity, 6f); rightMargin = leftMargin })
            if (!seul) addView(carre("▶", R.string.monespace_g_suivant, "apres") { aller(1) })
        }
        val actions = ArrayList<View>()
        if (panneau != Panneau.PIECE) actions.add(bouton(getString(R.string.lieu_plan), "retour") { ouvrir(Panneau.PIECE) })
        if (p.cameras.isNotEmpty() && panneau != Panneau.CAMERAS) actions.add(bouton(getString(R.string.lieu_cameras), "cameras") {
            // Les caméras du niveau d'abord.
            camera = (n.cameras.firstOrNull() ?: p.cameras.first()).id; ouvrir(Panneau.CAMERAS)
        })
        p.mode?.takeIf { panneau != Panneau.MODE }?.let { m -> actions.add(bouton(m.choisi, "mode") { ouvrir(Panneau.MODE) }.apply { contentDescription = m.nom + ", " + m.choisi }) }
        val fermer = carre("✕", R.string.qz_fermer, "fermer") { finish() }
        val barre = Ui.rangee(this)
        actions.forEachIndexed { i, v ->
            // En portrait la largeur est imposée : le texte s'y ajuste. En paysage, c'est le bouton qui suit le texte.
            if (portrait) Ui.surUneLigne(v as Button, 14f, 9f) else (v as Button).minHeight = Ui.dp(this, 48f)
            barre.addView(v, if (portrait) LinearLayout.LayoutParams(0, Ui.dp(this, 48f), 1f).apply { if (i > 0) leftMargin = Ui.dp(this@LieuActivity, 8f) }
                else LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply { leftMargin = Ui.dp(this@LieuActivity, 8f) })
        }
        return if (portrait) Ui.colonne(this).apply {
            addView(Ui.rangee(this@LieuActivity).apply { addView(Ui.poids(choix)); addView(marge(fermer)) }, pleine())
            if (actions.isNotEmpty()) addView(barre, pleine().apply { topMargin = Ui.dp(this@LieuActivity, 8f) })
        } else Ui.rangee(this).apply { addView(Ui.poids(choix)); addView(barre); addView(marge(fermer)) }
    }

    private fun paysage() = resources.configuration.let { it.screenWidthDp > it.screenHeightDp }

    private fun contenu(p: LieuPage.Page, n: LieuPage.Niveau): View {
        if (panneau == Panneau.CAMERAS) return CadreCamera(this, p.cameras, camera).also { direct = it }
        val x = n.pieces.firstOrNull { it.id == piece }
        val liste = when {
            panneau == Panneau.MODE -> Liste(p.mode!!.nom, "", p.mode.options.map { option(it, p.mode.choisi) })
            x == null -> Liste(getString(R.string.plan_vide), "", emptyList())
            else -> Liste(x.nom, x.temperature?.let { PlanLieu.temperature(it) }.orEmpty(), x.appareils.map { ligne(it) }.ifEmpty { listOf(Ui.texte(this, getString(R.string.monespace_aucun_appareil), 15f, Ui.TEXTE_2)) })
        }
        plan.poser(n, FluxPlan.vues.firstOrNull { it.id == n.id }, if (panneau == Panneau.MODE) "" else piece)
        val large = paysage()
        return LinearLayout(this).apply {
            orientation = if (large) LinearLayout.HORIZONTAL else LinearLayout.VERTICAL
            fun part(w: Float) = if (large) LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.MATCH_PARENT, w) else LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 0, w)
            addView(plan, part(if (large) 1.25f else 1f))
            addView(liste, part(if (large) 1f else 1.15f).apply { val m = Ui.dp(this@LieuActivity, 12f); if (large) leftMargin = m else topMargin = m })
        }
    }

    private fun pied(p: LieuPage.Page): View? {
        val phrases = if (erreur.isNotEmpty()) listOf(erreur to true) else PhrasesLieu.de(this, "", p.reseau)
        if (phrases.isEmpty()) return null
        val s = android.text.SpannableStringBuilder()
        for ((t, alerte) in phrases) {
            if (s.isNotEmpty()) s.append(" · ")
            val d = s.length; s.append(t.replace(' ', '\u00A0'))  // une phrase ne se coupe pas en deux
            if (alerte) s.setSpan(android.text.style.ForegroundColorSpan(Ui.ROUGE), d, s.length, android.text.Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
        }
        return Ui.marge(this, Ui.texte(this, s, 13f, Ui.TEXTE_2, centre = true).also { it.layoutParams = pleine() }, haut = 6f)
    }

    // ------------------------------------------------------------------ Lignes

    private fun option(nom: String, choisi: String): View {
        val action = { if (nom != choisi) geste { put("geste", "mode").put("option", nom) } }
        val b = if (nom == choisi) Ui.boutonPrimaire(this, "✓  $nom", action) else Ui.boutonSecondaire(this, nom, action)
        return b.apply { tag = "mode:$nom"; isSelected = nom == choisi; contentDescription = nom }
    }

    /** Un appareil : son nom et son état ; un appui sur la ligne l'allume ou l'éteint, ses autres réglages sont à droite. */
    private fun ligne(a: PlanLieu.Appareil): View {
        val ctx = this
        val bascule = "allumer" in a.gestes && "eteindre" in a.gestes
        val actif = a.la && a.allume
        val r = Ui.rangee(this).apply {
            val m = Ui.dp(ctx, 12f)
            setPadding(m, Ui.dp(ctx, 6f), Ui.dp(ctx, 8f), Ui.dp(ctx, 6f))
            minimumHeight = Ui.dp(ctx, 56f)
            val normal = if (actif) Palette.melanger(Ui.CARTE_HAUTE, Ui.OR, 0.18f) else Ui.CARTE_HAUTE
            background = Ui.fondInteractif(ctx, normal, Palette.melanger(normal, Ui.TEXTE, 0.12f), Ui.dp(ctx, 16f).toFloat(), bord = if (actif) Ui.OR else Ui.LIGNE)
        }
        val point = Ui.dp(this, 14f)
        r.addView(View(this).apply { background = Ui.fond(if (actif) Ui.OR else 0, point / 2f, Ui.dp(ctx, 2f), if (actif) Ui.OR else Ui.TEXTE_3) },
            LinearLayout.LayoutParams(point, point).apply { rightMargin = Ui.dp(ctx, 12f) })
        val consigne = "consigne" in a.gestes
        val etat = if (consigne && a.la) a.mesure?.let { getString(R.string.monespace_mesure, PlanLieu.temperature(it)) }.orEmpty() else PlanDessin.etat(this, a)
        r.addView(Ui.colonne(this).apply {
            addView(Ui.texte(ctx, a.nom, 15f, Ui.TEXTE, gras = true).also { it.setLineSpacing(0f, 1f); Ui.surDeuxLignes(it, 15f, 11f) }, pleine())
            if (etat.isNotEmpty()) addView(Ui.texte(ctx, etat, 13f, if (actif) Ui.TEXTE else Ui.TEXTE_2).also { it.setLineSpacing(0f, 1f) }, pleine())
        }, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
        r.contentDescription = a.nom + ", " + etat
        fun petit(signe: String, dit: Int, g: String, action: () -> Unit) = r.addView(marge(carre(signe, dit, "geste:${a.cle}:$g", action).apply { contentDescription = getString(dit) + ", " + a.nom }))
        if (consigne) {
            petit("−", R.string.monespace_moins_chaud, "moins") { bouger(a, -1) }
            consigne(a)?.let { v -> r.addView(marge(Ui.texte(this, PlanLieu.temperature(v), 17f, Ui.OR, gras = true, centre = true).apply { minWidth = Ui.dp(ctx, 52f) })) }
            petit("+", R.string.monespace_plus_chaud, "plus") { bouger(a, 1) }
        }
        if ("ouvrir" in a.gestes) petit("▲", R.string.lieu_ouvrir, "ouvrir") { commander(a, "ouvrir") }
        if ("fermer" in a.gestes) petit("▼", R.string.lieu_fermer, "fermer") { commander(a, "fermer") }
        if ("moins" in a.gestes) petit("−", R.string.monespace_g_moins, "moins") { commander(a, "moins") }
        if ("plus" in a.gestes) petit("+", R.string.monespace_g_plus, "plus") { commander(a, "plus") }
        if (bascule) {
            r.isFocusable = true; r.isClickable = true; r.tag = "geste:${a.cle}:bascule"
            r.contentDescription = r.contentDescription.toString() + ", " + getString(if (a.allume) R.string.monespace_g_eteindre else R.string.monespace_g_allumer)
            r.setOnClickListener { commander(a, if (a.allume) "eteindre" else "allumer") }
        }
        return r
    }

    // ------------------------------------------------------------------ Outils

    private fun poids(p: Float) = LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 0, p)
    private fun pleine() = LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT)
    private fun marge(v: View): View = Ui.marge(this, v, gauche = 6f)
    private fun centre(t: String): View = Ui.texte(this, t, 17f, Ui.TEXTE_2, centre = true)
    private fun bouton(t: String, repere: String, action: () -> Unit): Button = Ui.boutonSecondaire(this, t, action).apply { tag = repere; contentDescription = t }

    private fun carre(signe: String, dit: Int, repere: String, action: () -> Unit): Button = Ui.boutonSecondaire(this, signe, action).apply {
        tag = repere; contentDescription = getString(dit); setPadding(0, 0, 0, 0)
        setTextSize(android.util.TypedValue.COMPLEX_UNIT_DIP, 18f)
        layoutParams = LinearLayout.LayoutParams(Ui.dp(this@LieuActivity, 48f), Ui.dp(this@LieuActivity, 48f))
    }

    /** Un titre et des lignes ; celles qui ne tiennent pas dans la hauteur passent sur une autre page. */
    private inner class Liste(titre: String, valeur: String, private val lignes: List<View>) : ViewGroup(this@LieuActivity) {
        private val tete = Ui.rangee(this@LieuActivity).apply {
            addView(Ui.texte(this@LieuActivity, titre, 20f, Ui.TEXTE, gras = true).also { Ui.surDeuxLignes(it, 20f, 13f) }, LinearLayout.LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f))
            if (valeur.isNotEmpty()) addView(marge(Ui.texte(this@LieuActivity, valeur, 20f, Ui.OR, gras = true)))
        }
        private val suite = Ui.boutonSecondaire(this@LieuActivity, "") { pageListe++; requestLayout() }
            .apply { tag = "liste:suite"; contentDescription = getString(R.string.lieu_page_suivante) }
        private val ecart = Ui.dp(this@LieuActivity, 8f)
        private var visibles: List<View> = emptyList()

        init { addView(tete); lignes.forEach { addView(it) }; addView(suite) }

        override fun onMeasure(ls: Int, hs: Int) {
            val l = MeasureSpec.getSize(ls); val h = MeasureSpec.getSize(hs)
            setMeasuredDimension(l, h)
            val large = MeasureSpec.makeMeasureSpec(l, MeasureSpec.EXACTLY); val libre = MeasureSpec.makeMeasureSpec(0, MeasureSpec.UNSPECIFIED)
            for (i in 0 until childCount) getChildAt(i).measure(large, libre)
            val pages = LieuPage.pages(lignes.map { it.measuredHeight + ecart }, h - tete.measuredHeight, suite.measuredHeight + ecart)
            pageListe %= pages.size
            visibles = pages[pageListe].map { lignes[it] }
            if (pages.size > 1) { suite.text = "${pageListe + 1} / ${pages.size}  ▶"; suite.measure(large, libre) }
            lignes.forEach { it.visibility = if (it in visibles) VISIBLE else GONE }
            suite.visibility = if (pages.size > 1) VISIBLE else GONE
        }

        override fun onLayout(change: Boolean, g: Int, t: Int, d: Int, b: Int) {
            tete.layout(0, 0, width, tete.measuredHeight)
            var y = tete.measuredHeight + ecart
            for (v in visibles + listOfNotNull(suite.takeIf { it.visibility == VISIBLE })) { v.layout(0, y, width, y + v.measuredHeight); y += v.measuredHeight + ecart }
        }
    }

    /** Une caméra en direct, à sa proportion, aussi grande que l'écran le permet ; une photo d'abord, le temps que la vidéo s'ouvre. */
    class CadreCamera(ctx: Context, val liste: List<PlanLieu.Camera>, val camera: String) : FrameLayout(ctx) {
        private val image = ImageView(ctx).apply { scaleType = ImageView.ScaleType.FIT_CENTER }
        private val attente = Ui.texte(ctx, ctx.getString(R.string.commun_chargement), 15f, Ui.TEXTE_2, centre = true)
        private val video = CameraDirecte(ctx, Ui.dp(ctx, 12f).toFloat())
        private val photo = PhotoCamera(ctx) { montrer() }
        private var ratio = 16f / 9f
        private val suivre = object : Runnable {
            override fun run() { photo.enPause = video.enDirect(); regler(video.format()); if (isAttachedToWindow) postDelayed(this, 500) }
        }

        init {
            addView(attente, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
            addView(image); addView(video)
            contentDescription = liste.firstOrNull { it.id == camera }?.nom
        }

        private fun regler(r: Float?) { if (r != null && r > 0.2f && kotlin.math.abs(r - ratio) > 0.01f) { ratio = r; requestLayout() } }

        private fun montrer() {
            val b = photo.bitmap ?: return
            image.setImageBitmap(b); attente.visibility = GONE
            if (video.format() == null && b.height > 0) regler(b.width.toFloat() / b.height)
        }

        override fun onAttachedToWindow() {
            super.onAttachedToWindow()
            CameraDirecte.prioritaire = video
            photo.camera = camera; video.camera = camera
            post(suivre)
        }

        /** Une autre appli passe devant : plus de photos demandées ; la vidéo se ferme d'elle-même ([CameraDirecte]). */
        override fun onWindowVisibilityChanged(v: Int) { super.onWindowVisibilityChanged(v); if (isAttachedToWindow) photo.camera = if (v == VISIBLE) camera else "" }

        override fun onDetachedFromWindow() {
            removeCallbacks(suivre)
            photo.camera = ""; video.camera = ""
            if (CameraDirecte.prioritaire === video) CameraDirecte.prioritaire = null
            super.onDetachedFromWindow()
        }

        override fun onMeasure(ls: Int, hs: Int) {
            val l = MeasureSpec.getSize(ls); val h = MeasureSpec.getSize(hs)
            val li = minOf(l.toFloat(), h * ratio).toInt()
            for (v in listOf(image, video)) (v.layoutParams as LayoutParams).apply { width = li; height = (li / ratio).toInt(); gravity = Gravity.CENTER }
            super.onMeasure(MeasureSpec.makeMeasureSpec(l, MeasureSpec.EXACTLY), MeasureSpec.makeMeasureSpec(h, MeasureSpec.EXACTLY))
        }
    }

    companion object {
        private const val RELEVE_MS = 10_000L
        const val NIVEAU = "niveau"
        const val PIECE = "piece"

        fun ouvrir(ctx: Context, niveau: String, piece: String) =
            ctx.startActivity(Intent(ctx, LieuActivity::class.java).putExtra(NIVEAU, niveau).putExtra(PIECE, piece)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP))
    }
}
