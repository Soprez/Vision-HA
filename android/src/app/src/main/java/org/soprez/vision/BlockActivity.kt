// SPDX-License-Identifier: MIT
package org.soprez.vision

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.graphics.drawable.GradientDrawable
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.view.Gravity
import android.view.KeyEvent
import android.view.View
import android.view.ViewGroup
import android.view.WindowManager
import android.widget.LinearLayout
import android.widget.TextView

/**
 * Écran plein affiché quand une appli bloquée s'ouvre, ou quand l'appareil
 * est fermé (téléphone comme télé). Aux couleurs du thème choisi sur l'appareil
 * (le même que l'accueil), avec l'œil de Vision. On y lit ce qui est fermé,
 * pourquoi, jusqu'à quand, et on peut demander un déverrouillage, du temps ou
 * l'accès : la demande part chez un gestionnaire, qui répond depuis son
 * téléphone. L'écran se retire tout seul dès que l'accès rouvre.
 */
class BlockActivity : Activity(), ZoneSure.Geree {
    private val h = Handler(Looper.getMainLooper())
    private lateinit var titre: TextView
    private lateinit var pourquoi: TextView
    private lateinit var quand: TextView
    /** Lot 6 (B10) : « Fermé par » ou « Fermée par », et la raison du serveur sous la source. */
    private lateinit var etiquetteFerme: TextView
    private lateinit var detail: TextView
    private lateinit var infos: View
    private lateinit var ligneQuand: View
    private lateinit var taches: TextView
    private lateinit var ligneTaches: View
    /** 1.117.0 : une ligne par tâche, avec « Tâche faite » (Home Assistant 2.5.12.91). */
    private lateinit var zoneTaches: LinearLayout
    private var signatureTaches = ""
    /** Les tâches en cours d'envoi : leur bouton attend la réponse. */
    private val tachesEnvoyees = HashSet<String>()
    /** 1.103.0 : les tuiles choisies sur cet appareil (heure, widgets de Home Assistant), sous la carte. */
    private lateinit var tuiles: GrilleCases
    private var signatureTuiles = ""
    @Volatile private var etatsWidgets: Map<String, WidgetsHa.EtatEntite> = emptyMap()
    @Volatile private var etatsWidgetsA = 0L
    private lateinit var zoneDemande: LinearLayout
    private var demandeEnvoyee = 0L
    /** 1.82.2 (bug de Alex) : la fenêtre « motif » ouverte ; tant qu'elle l'est, l'écran ne se retire pas. */
    private var dialogueDemande: android.app.AlertDialog? = null
    private var degrade: GradientDrawable? = null

    /** Le thème avec lequel l'écran est peint : s'il change (réglage, mode sombre, plage de nuit), on repeint tout. */
    private var signatureTheme = ""

    private val boucle = object : Runnable {
        override fun run() {
            if (!devraitRester()) { accueil(); finish(); return }
            // Lot Accueil (point 4) : thème changé pendant l'affichage → l'écran suit, sauf pendant la saisie d'un motif.
            if (signature(Ui.themeActif(this@BlockActivity)) != signatureTheme && dialogueDemande?.isShowing != true) construire()
            else peindre()
            h.postDelayed(this, 2000)
        }
    }

    private fun signature(t: Theme) = "${t.nom}|${t.fond}|${t.carte}|${t.encre}|${t.or}|${t.sombre}"

    override fun onCreate(b: Bundle?) {
        super.onCreate(b)
        construire()
    }

    /**
     * Lot Accueil (point 4) : l'écran est en singleTask ; un deuxième blocage (une autre appli, une autre raison)
     * arrive ici et non dans onCreate. On prend la nouvelle demande et on reconstruit tout l'écran pour elle.
     */
    override fun onNewIntent(i: Intent?) {
        super.onNewIntent(i)
        if (i == null) return
        val avant = intent.getStringExtra("pkg") ?: ""
        setIntent(i)
        if ((i.getStringExtra("pkg") ?: "") != avant) {
            // La fenêtre de motif ouverte et la demande de temps en cours concernaient l'appli précédente.
            try { dialogueDemande?.dismiss() } catch (_: Exception) {}
            dialogueDemande = null; demandeEnvoyee = 0L
        }
        construire()
    }

    /** Tout l'écran, aux couleurs du thème de l'appareil du moment, pour la demande en cours ([getIntent]). */
    private fun construire() {
        Ui.charger(this)
        signatureTheme = signature(Ui.themeActif(this))
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        if (android.os.Build.VERSION.SDK_INT >= 21) {
            window.statusBarColor = Ui.FOND; window.navigationBarColor = Ui.FOND
        }

        // Le fond du thème de l'appareil, à peine teinté de son accent en haut (plus de bleu nuit fixe). Il habille toute
        // la fenêtre, bandeaux des barres système compris (sinon une ligne de rupture sous l'heure et sous les gestes).
        degrade = GradientDrawable(GradientDrawable.Orientation.TOP_BOTTOM,
            intArrayOf(Palette.melanger(Ui.FOND, Ui.OR, 0.10f), Ui.FOND))
        window.setBackgroundDrawable(degrade)
        val tele = ReglagesTvActivity.estTele(this)
        val m = Marges.calculer(resources.displayMetrics.widthPixels, resources.displayMetrics.heightPixels,
            resources.displayMetrics.density, tele, ZoneSure.pourcentX(this), ZoneSure.pourcentY(this))
        val fond = Ui.colonne(this).apply {
            gravity = Gravity.CENTER
            setPadding(m.cote, m.haut, m.cote, m.bas)
        }
        // L'œil de Vision, le logo officiel tel quel (sans teinte ni rond de couleur derrière) ; plus petit sur télé,
        // où la hauteur utile (zone sûre comprise) est comptée.
        val d = Ui.dp(this, if (tele) 56f else 96f)
        val oeil = android.widget.ImageView(this).apply {
            setImageResource(R.drawable.ic_vision)
            contentDescription = "Vision"
        }
        titre = Ui.texte(this, "", 26f, Ui.TEXTE, gras = true, centre = !tele)
        if (tele) {
            // Télé : l'œil à côté du titre, pour que tout tienne dans la zone sûre sans défiler (taille 100 %).
            val tete = LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER }
            tete.addView(oeil, LinearLayout.LayoutParams(d, d).apply { rightMargin = Ui.dp(this@BlockActivity, 18f) })
            tete.addView(titre, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f).apply { gravity = Gravity.CENTER_VERTICAL })
            fond.addView(tete, LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply { gravity = Gravity.CENTER_HORIZONTAL })
        } else {
            fond.addView(oeil, LinearLayout.LayoutParams(d, d).apply { gravity = Gravity.CENTER; bottomMargin = Ui.dp(this@BlockActivity, 22f) })
            fond.addView(titre)
        }

        // Pourquoi, et jusqu'à quand : une carte du thème, textes en encre pleine (lisibles partout).
        // Lot 6 (B10 / APP-33) : « Fermé par : {raison} », puis « Jusqu'à : {heure} » ; la carte se lit d'une traite.
        val infos = Ui.carte(this, Ui.CARTE).apply { gravity = Gravity.CENTER_HORIZONTAL; isFocusable = false }
        this.infos = infos
        if (android.os.Build.VERSION.SDK_INT >= 28) infos.isScreenReaderFocusable = true
        // 15-10 (recette : « Jusqu'à » coupé, selon l'heure de réouverture) : chaque ligne prend toute la largeur de la
        // carte et ses textes aussi, centrés ; en largeur « au plus juste », l'intitulé pouvait être mesuré trop étroit.
        fun pleine(v: View, haut: Float = 0f): View = v.apply {
            layoutParams = LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT)
                .apply { topMargin = Ui.dp(this@BlockActivity, haut) }
        }
        fun ligne(etiquette: TextView, valeur: TextView, sous: TextView? = null): View = Ui.colonne(this).apply {
            gravity = Gravity.CENTER_HORIZONTAL
            addView(pleine(etiquette))
            addView(pleine(valeur, 2f))
            if (sous != null) addView(pleine(sous, 4f))
            layoutParams = LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT)
        }
        fun etiquette(s: String) = Ui.texte(this, s, 13f, Ui.TEXTE_2, gras = true, centre = true)
        etiquetteFerme = etiquette(getString(R.string.lot6_ferme_par_appareil))
        pourquoi = Ui.texte(this, "", 17f, Ui.TEXTE, gras = true, centre = true)
        detail = Ui.texte(this, "", 15f, Ui.TEXTE, centre = true)
        quand = Ui.texte(this, "", 17f, Ui.TEXTE, centre = true)
        infos.addView(ligne(etiquetteFerme, pourquoi, detail))
        ligneQuand = ligne(etiquette(getString(R.string.lot6_jusqua)), quand)
        infos.addView(Ui.marge(this, ligneQuand, haut = 12f))
        // 1.98.0 : « À faire », les tâches de la maison (Home Assistant 2.5.12.42), en lecture seule.
        taches = Ui.texte(this, "", 16f, Ui.TEXTE, centre = true)
        ligneTaches = ligne(etiquette(getString(R.string.verrou_taches)), taches)
        infos.addView(Ui.marge(this, ligneTaches, haut = 12f))
        zoneTaches = Ui.colonne(this)
        signatureTaches = ""
        infos.addView(pleine(zoneTaches, 4f))
        fond.addView(Ui.marge(this, infos, haut = 18f).apply {
            (layoutParams as LinearLayout.LayoutParams).width = ViewGroup.LayoutParams.MATCH_PARENT
        })
        tuiles = GrilleCases(this, caseMinDp = 120f, caseMaxDp = 200f)
        signatureTuiles = ""
        fond.addView(Ui.marge(this, tuiles, haut = 6f).apply {
            (layoutParams as LinearLayout.LayoutParams).width = ViewGroup.LayoutParams.MATCH_PARENT
        })

        zoneDemande = Ui.colonne(this).apply { gravity = Gravity.CENTER }
        // 1.87.0 (recette visuelle) : toute la largeur de la carte. En largeur « au plus juste », la zone prenait celle
        // de son premier bouton : à 360 dp, « Demander du temps » était rogné et la rangée 15 min / 30 min / 1 h coupée.
        fond.addView(Ui.marge(this, zoneDemande, haut = 16f).apply {
            (layoutParams as LinearLayout.LayoutParams).width = ViewGroup.LayoutParams.MATCH_PARENT
        })
        construireDemande()

        // Appareil fermé ou non, on peut toujours appeler, écrire, régler son réveil, ouvrir Pronote.
        val permises = if (ReglagesTvActivity.estTele(this)) emptyList() else Etat.toujoursPermises(this)
        if (permises.isNotEmpty()) {
            fond.addView(Ui.marge(this, Ui.texte(this, getString(R.string.block_toujours_accessibles), 13f, Ui.TEXTE_2, gras = true, centre = true), haut = 30f))
            // Lot Accueil (point 4) : une grille qui revient à la ligne (plus une rangée qui sortait de l'écran
            // en grands caractères ou sur un écran étroit) ; les noms passent à la ligne, jamais coupés.
            val rang = GrilleCases(this, caseMinDp = 76f, caseMaxDp = 112f)
            for (a in permises.take(6)) {
                val cell = LinearLayout(this).apply {
                    orientation = LinearLayout.VERTICAL; gravity = Gravity.CENTER_HORIZONTAL
                    setPadding(Ui.dp(this@BlockActivity, 10f), Ui.dp(this@BlockActivity, 8f), Ui.dp(this@BlockActivity, 10f), Ui.dp(this@BlockActivity, 4f))
                    isClickable = true; isFocusable = true; contentDescription = a.nom
                    setOnClickListener { try { packageManager.getLaunchIntentForPackage(a.pkg)?.let { startActivity(it) } } catch (_: Exception) {} }
                }
                Ui.anneauFocus(cell, Ui.themeActif(this), 16f)
                val t = Ui.dp(this, 50f)
                cell.addView(android.widget.ImageView(this).apply { setImageDrawable(Accueil.icone(this@BlockActivity, a.pkg)) }, LinearLayout.LayoutParams(t, t))
                cell.addView(Ui.marge(this, Ui.texte(this, a.nom, 12f, Ui.TEXTE, centre = true), haut = 5f).apply {
                    (layoutParams as LinearLayout.LayoutParams).width = ViewGroup.LayoutParams.MATCH_PARENT
                })
                rang.addView(cell)
            }
            fond.addView(Ui.marge(this, rang, haut = 8f).apply {
                (layoutParams as LinearLayout.LayoutParams).width = ViewGroup.LayoutParams.MATCH_PARENT
            })
        }

        // Centré quand tout tient ; sinon (paysage, grands caractères) on fait défiler au lieu de couper. Sur télé, le
        // défilement reste dans la zone sûre (5 % de chaque côté, que certains téléviseurs rognent) : la marge
        // est portée par le cadre qui défile, qui coupe à ce bord-là et non au bord de l'écran.
        val defile = DefileZoneSure(this).apply {
            isFillViewport = true; background = null
            setPadding(m.zoneCote, m.zoneHaut, m.zoneCote, m.zoneHaut); clipToPadding = true
            addView(fond)
        }
        // 1.101.0 : un thème à scène (jeux, sports, sciences, Code) anime le décor derrière le texte, comme sur le PC.
        val th = Ui.themeActif(this)
        val scene = ScenesVerrou.sceneDe(th.nom)
        val racine: View = if (scene == null) defile else android.widget.FrameLayout(this).apply {
            addView(SceneVerrou(this@BlockActivity, th, scene, tele), android.widget.FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT))
            addView(defile, android.widget.FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT))
        }
        setContentView(racine, ViewGroup.LayoutParams(
            ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT))
        peindre()
    }

    /** Les durées à demander (Durees.DEMANDE, les mêmes partout) ; après l'envoi, on attend la réponse d'un Décideur. */
    /** Quand l'attente avant de redemander se termine (ms) : l'écran se rebâtit alors, le bouton redevient actif. */
    private var attenteVue = 0L

    /** Un bouton de demande grisé, avec « Tu pourras redemander dans X min » dessous (dit aussi aux lecteurs d'écran). */
    private fun boutonEnAttente(libelle: String, fin: Long) {
        val texte = Acces.attenteTexte(this, fin)
        val b = Ui.boutonEnAttente(this, libelle, fin)
        zoneDemande.addView(Ui.marge(this, b, haut = 10f), LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))
        zoneDemande.addView(Ui.marge(this, Ui.texte(this, texte, 13f, Ui.TEXTE_2, centre = true), haut = 6f), LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply { topMargin = Ui.dp(this@BlockActivity, 6f) })
        attenteVue = fin
    }

    private fun construireDemande() {
        zoneDemande.removeAllViews()
        attenteVue = 0L
        construireQuestions()
        construireEspace()
        construireDeverrouillage()
        // Module « demandes » coupé dans Home Assistant : ni accès ni temps à demander d'ici.
        if (!Modules.actif(this, Modules.DEMANDES)) return
        val pkg = intent.getStringExtra("pkg") ?: ""
        if (!Etat.verrouilleEffectif() && pkg.isNotEmpty()) {
            // Appli fermée (pas la session) : on demande l'accès à cette appli.
            val lib = Usage.libelle(this, pkg)
            val refuse = Acces.refuseJusqua("apps", pkg)
            if (refuse > 0) {
                // Un parent vient de dire non : pas de nouvelle demande avant l'heure dite.
                val c = Ui.carte(this, Ui.CARTE); c.gravity = Gravity.CENTER
                c.addView(Ui.texte(this, getString(R.string.block_demande_refusee), 15f, Ui.OR, gras = true, centre = true))
                c.addView(Ui.marge(this, Ui.texte(this, getString(R.string.block_redemander_a, Etat.heure(refuse)), 13f, Ui.TEXTE_2, centre = true), haut = 6f))
                zoneDemande.addView(c)
            } else if (Acces.redemandeJusqua("apps", pkg) > 0 || (Acces.delaiRedemandeMin == 0 && Acces.dejaDemande("apps", pkg))) {
                if (Acces.dejaDemande("apps", pkg)) {
                    val c = Ui.carte(this, Ui.CARTE); c.gravity = Gravity.CENTER
                    c.addView(Ui.texte(this, getString(R.string.block_demande_envoyee), 15f, Ui.OR, gras = true, centre = true))
                    c.addView(Ui.marge(this, Ui.texte(this, getString(R.string.block_prevenu_reponse, Vocabulaire.decideur(this)), 13f, Ui.TEXTE_2, centre = true), haut = 6f))
                    zoneDemande.addView(c)
                }
                // 1.94 : le bouton reste là, grisé, tant que l'attente dure (Home Assistant la refuserait de toute façon).
                Acces.redemandeJusqua("apps", pkg).takeIf { it > 0 }?.let { boutonEnAttente(getString(R.string.acces_demander_acces, lib), it) }
            } else {
                val btn = Ui.boutonPrimaire(this, getString(R.string.acces_demander_acces, lib)) {
                    dialogueDemande = Acces.dialogue(this, "apps", pkg, lib) { construireDemande() }
                }
                btn.isFocusableInTouchMode = false
                // Recette lot 1 : toute la largeur, hauteur libre (un nom de paquet long passe sur plusieurs lignes, jamais rogné).
                zoneDemande.addView(btn, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT)); btn.requestFocus()
            }
            return
        }
        val attenteTemps = Acces.redemandeTempsJusqua()
        if (demandeEnvoyee > 0 && (attenteTemps > 0 || Acces.delaiRedemandeMin == 0)) {
            val c = Ui.carte(this, Ui.CARTE)
            c.gravity = Gravity.CENTER
            c.addView(Ui.texte(this, getString(R.string.block_demande_envoyee), 15f, Ui.OR, gras = true, centre = true))
            c.addView(Ui.marge(this, Ui.texte(this,
                getString(R.string.block_ouvrira_seul, Vocabulaire.decideur(this)),
                13f, Ui.TEXTE_2, centre = true), haut = 6f))
            zoneDemande.addView(c)
            if (attenteTemps == 0L) return
        }
        zoneDemande.addView(Ui.texte(this, getString(R.string.block_demander_du_temps), 15f, Ui.TEXTE, gras = true, centre = true))
        val r = Ui.rangeeBoutons(this).apply { gravity = Gravity.CENTER }
        var premier: View? = null
        Durees.DEMANDE.zip(Durees.libelles(Durees.DEMANDE)).forEachIndexed { k, (min, lbl) ->
            val btn = Ui.boutonSecondaire(this, lbl) { demander(min) }
            btn.isFocusableInTouchMode = false
            // 1.94 : grisés tant que l'attente dure ; la phrase dessous dit quand on pourra redemander.
            if (attenteTemps > 0) { btn.isEnabled = false; btn.alpha = 0.45f; btn.contentDescription = listOf(lbl, Acces.attenteTexte(this, attenteTemps)).joinToString(" — ") }
            r.addView(Ui.marge(this, btn, haut = 10f, gauche = if (k == 0) 0f else 10f))
            if (premier == null && attenteTemps == 0L) premier = btn
        }
        zoneDemande.addView(r)
        if (attenteTemps > 0) { zoneDemande.addView(Ui.texte(this, Acces.attenteTexte(this, attenteTemps), 13f, Ui.TEXTE_2, centre = true), LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply { topMargin = Ui.dp(this@BlockActivity, 6f) }); attenteVue = attenteTemps }
        premier?.requestFocus()
    }

    /** 1.99.0 : le bouton des questions bonus est-il affiché (pour reconstruire la zone quand le relevé change d'avis) ? */
    private var questionsVues = false
    private var espaceVu = false

    private fun questionsProposees(): Boolean =
        Config(this).inscrit && QuestionsBonus.proposer(Etat.questions, Etat.verrouilleEffectif() && (intent.getStringExtra("pkg") ?: "").isEmpty())

    /**
     * Questions bonus (1.99.0, Home Assistant 2.5.12.43) : « Gagner du temps avec des questions », quand le relevé dit
     * qu'une série est possible et que c'est l'appareil entier qui est fermé. Une série gagnée rouvre l'appareil.
     */
    private fun construireQuestions() {
        questionsVues = questionsProposees()
        if (!questionsVues) return
        val b = Ui.boutonPrimaire(this, getString(R.string.qz_bouton)) { QuestionsActivity.ouvrir(this) }
        b.isFocusableInTouchMode = false
        zoneDemande.addView(b, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))
        Etat.questions?.let { q ->
            val regle = if (q.mode == "par_bonne") getString(R.string.qz_regle_par_bonne, q.minutes) else getString(R.string.qz_regle, q.objectif, q.minutes)
            if (q.minutes > 0) zoneDemande.addView(Ui.texte(this, regle, 13f, Ui.TEXTE_2, centre = true),
                LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply {
                    topMargin = Ui.dp(this@BlockActivity, 6f); bottomMargin = Ui.dp(this@BlockActivity, 14f) })
        }
        b.requestFocus()
    }

    /** 1.124.0 : « Mon espace » reste ouvert quand l'appareil entier est fermé : pièce, chauffage, devoirs, tâches. */
    private fun construireEspace() {
        espaceVu = espacePropose()
        if (!espaceVu) return
        val b = Ui.boutonSecondaire(this, getString(R.string.monespace_titre)) { MonEspaceActivity.ouvrir(this) }
        b.isFocusableInTouchMode = false
        zoneDemande.addView(Ui.marge(this, b, bas = 14f))
    }

    private fun espacePropose() = Etat.verrouilleEffectif() && MonEspaceActivity.propose(this)

    /** Déverrouillage à distance (1.68.0) : un parent approuve, l'appareil s'ouvre pour cette action. */
    private fun construireDeverrouillage() {
        if (!Config(this).inscrit || !Modules.actif(this, Modules.DEVERROUILLAGE)) return
        val pkg = intent.getStringExtra("pkg") ?: ""
        val raison = intent.getStringExtra("raison") ?: ""
        val action = when {
            raison.startsWith(RAISON_REGLAGE) -> "reglages"
            !Etat.verrouilleEffectif() && pkg.isNotEmpty() && Deverrouillage.connue("app:$pkg") -> "app:$pkg"
            else -> "parent"
        }
        val b = Ui.boutonSecondaire(this, getString(R.string.manifeste_demander_deverrouillage)) { DeverrouillageActivity.ouvrir(this, action) }
        b.isFocusableInTouchMode = false
        zoneDemande.addView(Ui.marge(this, b, bas = 14f))
    }

    private fun demander(minutes: Int) {
        if (Acces.redemandeTempsJusqua() > 0) return  // l'attente n'est pas finie (les boutons sont grisés ; Home Assistant la ferait aussi respecter)
        Config(this).demandeTemps = minutes
        Acces.marquerTemps()
        AgentService.demarrer(this)
        demandeEnvoyee = System.currentTimeMillis()
        construireDemande()
    }

    // VisionApp pose le fond uni du thème sur la fenêtre au démarrage de l'écran : le dégradé reprend sa place juste après.
    override fun onStart() {
        super.onStart()
        degrade?.let { window.setBackgroundDrawable(it) }
    }

    override fun onResume() {
        super.onResume()
        h.removeCallbacks(boucle)
        h.post(boucle)
    }

    override fun onPause() {
        super.onPause()
        h.removeCallbacks(boucle)
    }

    private fun peindre() {
        val pkg = intent.getStringExtra("pkg") ?: ""
        val raison = intent.getStringExtra("raison") ?: ""
        val t = TextesBlocage.de(
            verrouille = Etat.verrouilleEffectif(),
            message = Etat.message,
            reglageProtege = raison.startsWith(RAISON_REGLAGE),
            appli = if (pkg.isEmpty()) "" else Usage.libelle(this, pkg),
            motif = if (pkg.isEmpty()) "" else Etat.raisonDe(pkg),
            codeMotif = if (pkg.isEmpty()) "" else Etat.codeRaisonDe(pkg),
            // 1.95.0 : l'heure du bloc `ecran_verrou` (dérogation comprise), sinon le prochain changement du planning.
            reouverture = (Etat.reouvertureVerrou.takeIf { pkg.isEmpty() && it > System.currentTimeMillis() } ?: Etat.prochainChangement)
                // 1.117.0 : fermé par une tâche, l'appareil s'ouvre quand elle est faite, pas à l'heure du planning.
                .takeIf { it > System.currentTimeMillis() && !(pkg.isEmpty() && Etat.verrouTache) }?.let { TextesBlocage.heure(it) } ?: "",
            raisonPassee = if (raison.startsWith(RAISON_REGLAGE)) "" else raison,
            motifVerrou = Etat.motifVerrou,
            tache = Etat.verrouTache,
        )
        titre.text = Ui.coupable(t.titre)
        etiquetteFerme.text = t.etiquette()
        pourquoi.text = t.fermePar
        detail.text = t.detail
        detail.visibility = if (t.detail.isEmpty()) View.GONE else View.VISIBLE
        quand.text = t.quand
        // Lecture vocale : une seule phrase pour la carte (« Fermé par : le planning, jusqu'à 21:30 »), puis le détail.
        infos.contentDescription = listOf(t.resume(), t.detail, if (t.quand.isNotEmpty() && !t.resume().contains(t.quand)) t.quand else "")
            .filter { it.isNotEmpty() }.joinToString(" ")
        ligneQuand.visibility = if (t.quand.isEmpty()) View.GONE else View.VISIBLE
        val ecranEntier = pkg.isEmpty() && Etat.verrouilleEffectif()
        // 1.103.0 : la carte « À faire » et les tuiles suivent le choix fait sur cet appareil (Réglages).
        val choixCaches = WidgetsVerrou.caches(this)
        // 1.117.0 : une tâche qui ferme l'appareil se montre toujours, même carte masquée : c'est elle qui l'ouvre.
        val montrer = ecranEntier && (WidgetsVerrou.TACHES !in choixCaches || Etat.verrouTache)
        val detail = if (montrer) Etat.tachesDetail else emptyList()
        val aFaire = if (montrer) Etat.tachesVerrou else emptyList()
        peindreTuiles(if (ecranEntier) WidgetsVerrou.trier(WidgetsVerrou.possibles(this), choixCaches, WidgetsVerrou.ordre(this)) else emptyList())
        taches.text = if (detail.isEmpty()) aFaire.joinToString("\n") { "• $it" } else ""
        taches.visibility = if (detail.isEmpty()) View.VISIBLE else View.GONE
        ligneTaches.visibility = if (aFaire.isEmpty() && detail.isEmpty()) View.GONE else View.VISIBLE
        peindreTaches(detail)
        // 1.99.0 : le relevé ouvre ou ferme la possibilité de questions bonus : la zone des demandes suit.
        if ((questionsProposees() != questionsVues || espacePropose() != espaceVu) && dialogueDemande?.isShowing != true) construireDemande()
        // 1.94 : l'attente avant de redemander est finie : le bouton redevient actif.
        if (attenteVue > 0 && System.currentTimeMillis() >= attenteVue) { attenteVue = 0; construireDemande() }
        // Une demande restée sans réponse : au bout de dix minutes, on laisse redemander.
        if (demandeEnvoyee > 0 && System.currentTimeMillis() - demandeEnvoyee > 10 * 60_000L) {
            demandeEnvoyee = 0; construireDemande()
        }
    }

    /** 1.117.0 : chaque tâche et son bouton « Tâche faite », ou « En attente de validation » une fois déclarée. */
    private fun peindreTaches(liste: List<Taches.Verrou>) {
        val sig = liste.joinToString("|") { "${it.id}=${it.texte}=${it.attente}=${it.gain}=${it.perte}=${it.id in tachesEnvoyees}" } + "|" + signatureTheme
        if (sig == signatureTaches) return
        signatureTaches = sig
        val focus = zoneTaches.focusedChild != null
        zoneTaches.removeAllViews()
        zoneTaches.visibility = if (liste.isEmpty()) View.GONE else View.VISIBLE
        fun pleine(v: View, haut: Float) = zoneTaches.addView(v, LinearLayout.LayoutParams(
            ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply { topMargin = Ui.dp(this@BlockActivity, haut) })
        for (t in liste) {
            pleine(Ui.texte(this, t.texte, 16f, Ui.TEXTE, gras = t.bloque, centre = true), 10f)
            Taches.minutes(t.gain, t.perte).takeIf { it.isNotEmpty() }?.let { pleine(Ui.texte(this, it, 13f, Ui.OR, centre = true), 2f) }
            if (t.attente) { pleine(Ui.texte(this, getString(R.string.taches_verrou_attente), 13f, Ui.OR, centre = true), 2f); continue }
            val envoi = t.id in tachesEnvoyees
            val b = Ui.boutonSecondaire(this, if (envoi) Geste.EN_COURS else getString(R.string.taches_verrou_faite)) { tacheFaite(t.id) }
            b.isFocusableInTouchMode = false
            b.isEnabled = !envoi
            b.contentDescription = getString(R.string.taches_verrou_faite) + ", " + t.texte
            pleine(b, 6f)
        }
        // À la télécommande : le focus était sur une tâche, il y reste.
        if (focus) zoneTaches.getFocusables(View.FOCUS_FORWARD).firstOrNull { it is android.widget.Button && it.isEnabled }?.requestFocus()
    }

    private fun tacheFaite(id: String) {
        if (!tachesEnvoyees.add(id)) return
        peindre()
        Taches.declarer(this, id) { etat ->
            tachesEnvoyees.remove(id)
            // Montré tout de suite, sans attendre le prochain relevé.
            if (etat == Taches.A_VALIDER) Etat.tachesDetail = Etat.tachesDetail.map { if (it.id == id) it.copy(attente = true) else it }
            else if (etat.isNotEmpty()) Etat.tachesDetail = Etat.tachesDetail.filter { it.id != id }
            if (etat.isNotEmpty()) AgentService.demarrer(this)
            if (!isFinishing) peindre()
        }
    }

    /** 1.103.0 : (re)pose les tuiles [ids] ; les valeurs de Home Assistant sont relues toutes les minutes, hors du fil principal. */
    private fun peindreTuiles(ids: List<String>) {
        val ha = ids.filter { it != WidgetsVerrou.HORLOGE }
        val maintenant = System.currentTimeMillis()
        if (ha.isNotEmpty() && maintenant - etatsWidgetsA > 60_000L) {
            etatsWidgetsA = maintenant
            val ctx = applicationContext
            Thread {
                try { etatsWidgets = WidgetsHaStock.etats(ctx, ha) } catch (_: Exception) { /* hors ligne : valeurs du catalogue */ }
            }.start()
        }
        val catalogue = WidgetsHaStock.catalogue(this)
        val cartes = ids.mapNotNull { id ->
            if (id == WidgetsVerrou.HORLOGE) {
                val d = java.util.Date()
                Triple(id, java.text.DateFormat.getTimeInstance(java.text.DateFormat.SHORT).format(d),
                    java.text.SimpleDateFormat(android.text.format.DateFormat.getBestDateTimePattern(java.util.Locale.getDefault(), "EEEEdMMMM"), java.util.Locale.getDefault()).format(d))
            } else {
                val e = catalogue[id] ?: return@mapNotNull null
                val etat = etatsWidgets[id]?.etat ?: e.etat
                Triple(id, WidgetsHa.valeurAffichee(etat, e.unite, e.domaine, e.deviceClass), e.nom)
            }
        }
        val sig = cartes.joinToString("|") { "${it.first}=${it.second}=${it.third}" } + "|" + signatureTheme
        if (sig == signatureTuiles) return
        signatureTuiles = sig
        tuiles.removeAllViews()
        tuiles.visibility = if (cartes.isEmpty()) View.GONE else View.VISIBLE
        for ((_, valeur, nom) in cartes) {
            val c = Ui.carte(this, Ui.CARTE).apply {
                gravity = Gravity.CENTER_HORIZONTAL
                val p = Ui.dp(this@BlockActivity, 12f); setPadding(p, p, p, p)
                contentDescription = nom + ", " + valeur
            }
            c.addView(Ui.texte(this, valeur, 20f, Ui.TEXTE, gras = true, centre = true), LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))
            c.addView(Ui.texte(this, nom, 13f, Ui.TEXTE_2, centre = true), LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply { topMargin = Ui.dp(this@BlockActivity, 2f) })
            tuiles.addView(c)
        }
    }

    /** L'écran reste tant que l'appareil est fermé, ou tant que l'appli visée reste au premier plan. */
    private fun devraitRester(): Boolean {
        if (Config(this).modeParent) return false
        // « Réglage protégé » : sans le module « protections », plus rien à garder fermé.
        if ((intent.getStringExtra("raison") ?: "").startsWith(RAISON_REGLAGE) && !Modules.actif(this, Modules.PROTECTIONS)) return false
        if (Etat.verrouilleEffectif()) return true
        val pkg = intent.getStringExtra("pkg") ?: return false
        if (Etat.doitBloquer(this, pkg) == null) return false
        // 1.82.2 (bug de Alex : le motif se fermait pendant la saisie) : la fenêtre de demande ouverte, le clavier
        // ou Vision elle-même au premier plan ne veulent pas dire que l'enfant a quitté l'appli.
        if (dialogueDemande?.isShowing == true) return true
        val dernier = Usage.dernierPaquet
        return dernier == pkg || dernier == packageName || Usage.estClavier(this, dernier)
    }

    private fun accueil() {
        try {
            startActivity(Intent(Intent.ACTION_MAIN).apply {
                addCategory(Intent.CATEGORY_HOME)
                flags = Intent.FLAG_ACTIVITY_NEW_TASK
            })
        } catch (_: Exception) {}
    }

    // On ne quitte pas l'écran avec Retour ; Accueil est géré par le système.
    override fun onKeyDown(code: Int, e: KeyEvent?): Boolean =
        if (code == KeyEvent.KEYCODE_BACK) true else super.onKeyDown(code, e)

    @Deprecated("Deprecated in Java")
    override fun onBackPressed() { /* ignoré */ }

    companion object {
        /**
         * Marqueur interne (jamais affiché : TextesBlocage écrit le titre) d'un réglage protégé par la protection
         * des réglages. Valeur française historique gardée telle quelle : d'autres fichiers la passent aussi.
         */
        const val RAISON_REGLAGE = "Réglage protégé par Vision"

        @Volatile private var dernierAffichage = 0L

        fun afficher(ctx: Context, raison: String, pkg: String) {
            val maintenant = System.currentTimeMillis()
            if (maintenant - dernierAffichage < 700) return
            dernierAffichage = maintenant
            try {
                ctx.startActivity(Intent(ctx, BlockActivity::class.java).apply {
                    flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or
                        Intent.FLAG_ACTIVITY_SINGLE_TOP
                    putExtra("raison", raison)
                    putExtra("pkg", pkg)
                })
            } catch (_: Exception) {}
        }
    }
}

/**
 * Lot Accueil (point 4) : le calcul de la grille « Toujours accessibles » (logique pure, testée).
 */
object GrilleAcces {
    /**
     * Le nombre de colonnes pour [n] cases d'au moins [caseMin] px dans [dispo] px : autant que la place le permet
     * (au moins une, au plus [n]), puis réparties pour que les rangées soient équilibrées (6 cases sur 4 de large :
     * 3 + 3 plutôt que 4 + 2). 0 s'il n'y a rien à placer.
     */
    fun colonnes(n: Int, dispo: Int, caseMin: Int): Int {
        if (n <= 0) return 0
        val tiennent = (dispo / caseMin.coerceAtLeast(1)).coerceIn(1, n)
        val rangees = (n + tiennent - 1) / tiennent
        return (n + rangees - 1) / rangees
    }

    /** Le nombre de rangées pour [n] cases sur [colonnes] colonnes. */
    fun rangees(n: Int, colonnes: Int): Int = if (n <= 0 || colonnes <= 0) 0 else (n + colonnes - 1) / colonnes
}

/**
 * Une grille centrée de cases de même largeur, qui revient à la ligne selon la place. Une case n'est jamais plus
 * étroite que le plus long mot de son libellé (les noms passent à la ligne entre deux mots, jamais au milieu).
 */
private class GrilleCases(ctx: Context, private val caseMinDp: Float, private val caseMaxDp: Float) : ViewGroup(ctx) {
    private var colonnes = 1
    private var largeurCase = 0
    private val hauteurs = ArrayList<Int>()
    private val ecart = Ui.dp(ctx, 6f)

    private fun visibles(): List<View> = (0 until childCount).map { getChildAt(it) }.filter { it.visibility != View.GONE }

    /** La largeur du plus long mot des textes de [v], avec les marges intérieures de [v] et du texte. */
    private fun motLePlusLong(v: View): Int {
        if (v is TextView) {
            val mot = v.text.split(Regex("\\s+")).maxOfOrNull { v.paint.measureText(it) } ?: 0f
            return kotlin.math.ceil(mot).toInt() + v.totalPaddingLeft + v.totalPaddingRight + 2
        }
        if (v is ViewGroup) return (0 until v.childCount).maxOfOrNull { motLePlusLong(v.getChildAt(it)) }?.let { it + v.paddingLeft + v.paddingRight } ?: 0
        return 0
    }

    override fun onMeasure(largeurSpec: Int, hauteurSpec: Int) {
        val cases = visibles()
        val mode = MeasureSpec.getMode(largeurSpec)
        val dispo = if (mode == MeasureSpec.UNSPECIFIED) Int.MAX_VALUE / 4 else MeasureSpec.getSize(largeurSpec) - paddingLeft - paddingRight
        val min = maxOf(Ui.dp(context, caseMinDp), cases.maxOfOrNull { motLePlusLong(it) } ?: 0)
        colonnes = GrilleAcces.colonnes(cases.size, dispo, min).coerceAtLeast(1)
        largeurCase = minOf(dispo / colonnes, maxOf(min, Ui.dp(context, caseMaxDp))).coerceAtLeast(0)
        hauteurs.clear()
        val libre = MeasureSpec.makeMeasureSpec(0, MeasureSpec.UNSPECIFIED)
        for (rang in cases.chunked(colonnes)) {
            var h = 0
            for (c in rang) { c.measure(MeasureSpec.makeMeasureSpec(largeurCase, MeasureSpec.EXACTLY), libre); h = maxOf(h, c.measuredHeight) }
            hauteurs.add(h)
        }
        val hauteur = hauteurs.sum() + ecart * (hauteurs.size - 1).coerceAtLeast(0) + paddingTop + paddingBottom
        setMeasuredDimension(resolveSize(colonnes * largeurCase + paddingLeft + paddingRight, largeurSpec), resolveSize(hauteur, hauteurSpec))
    }

    override fun onLayout(changed: Boolean, l: Int, t: Int, r: Int, b: Int) {
        val interieur = r - l - paddingLeft - paddingRight
        var y = paddingTop
        visibles().chunked(colonnes).forEachIndexed { k, rang ->
            var x = paddingLeft + ((interieur - rang.size * largeurCase) / 2).coerceAtLeast(0)
            for (c in rang) { c.layout(x, y, x + c.measuredWidth, y + c.measuredHeight); x += largeurCase }
            y += (hauteurs.getOrNull(k) ?: 0) + ecart
        }
    }
}

/**
 * Un cadre qui défile dans une zone sûre (sa marge intérieure) : quand le focus descend sur un bouton, le défilement
 * l'amène entier à l'intérieur de la marge, et non contre le bord de l'écran où la marge le couperait.
 */
private class DefileZoneSure(ctx: android.content.Context) : android.widget.ScrollView(ctx) {
    override fun computeScrollDeltaToGetChildRectOnScreen(rect: android.graphics.Rect): Int {
        val elargi = android.graphics.Rect(rect)
        elargi.top -= paddingTop; elargi.bottom += paddingBottom
        return super.computeScrollDeltaToGetChildRectOnScreen(elargi)
    }
}
