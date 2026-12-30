// SPDX-License-Identifier: MIT
package org.soprez.vision

import android.content.Context
import org.json.JSONArray

/**
 * Les réglages de disposition de l'accueil (l'auteur, 13 octobre), à côté du mode Grille / Pages d'[Accueil] (préférences
 * « lanceur ») :
 * - téléphone : la place de la zone du haut (au-dessus ou en dessous des icônes ; vide, elle ne prend aucune place) ;
 * - téléphone, mode « Liste alphabétique » ([Accueil.MODE_ALPHA]) : côté de l'index (droite par défaut, gauche pour
 *   les gauchers) et favoris épinglés en haut (les applis du dock, option activée par défaut) ;
 * - télé : disposition « Rangées » (celle d'avant, par défaut) ou « Vertical » (les applis en colonne), la place de la
 *   colonne (gauche, centre, droite) et les zones de widgets de part et d'autre : une zone n'existe que si le Décideur
 *   y a mis des widgets ET l'a activée.
 * La partie pure (valeurs permises, zones selon la colonne) est essayée en JUnit (DispositionAccueilTest).
 */
object DispositionAccueil {
    private const val PREFS = "lanceur"

    const val ZONE_DESSUS = "dessus"
    const val ZONE_DESSOUS = "dessous"
    const val INDEX_DROITE = "droite"
    const val INDEX_GAUCHE = "gauche"
    const val TELE_RANGEES = "rangees"
    const val TELE_VERTICAL = "vertical"
    /** 1.124.0 (l'auteur, 29-12 : « on doit pouvoir déplacer un widget de gauche à droite comme on le souhaite ») : une seule
     *  grille sur tout l'écran, la colonne des applis y est une tuile comme les autres. */
    const val TELE_LIBRE = "libre"
    const val COLONNE_GAUCHE = "gauche"
    const val COLONNE_CENTRE = "centre"
    const val COLONNE_DROITE = "droite"
    /** Les zones de widgets possibles autour de la colonne de la télé : gauche, droite (selon la colonne), et (16-10,
     *  l'auteur) une rangée en haut et une rangée en bas, sur toute la largeur. */
    const val ZONE_G = "g"
    const val ZONE_D = "d"
    const val ZONE_H = "h"
    const val ZONE_B = "b"
    val RANGEES = listOf(ZONE_H, ZONE_B)
    /** La grille libre (1.124.0) : une seule « zone », tout l'écran. */
    const val ZONE_L = "l"
    /** Le code de la tuile de la colonne des applis dans la grille libre. */
    const val APPLIS = "applis"
    /** La largeur par défaut de la colonne des applis dans la grille libre, en pistes. */
    const val PISTES_APPLIS = 3

    internal fun p(ctx: Context) = ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
    private fun lire(ctx: Context, cle: String, defaut: String, permis: List<String>): String =
        (p(ctx).getString(cle, defaut) ?: defaut).takeIf { it in permis } ?: defaut
    private fun ecrire(ctx: Context, cle: String, v: String) { p(ctx).edit().putString(cle, v).apply(); Local.toucher() }

    // ------------------------------------------------------------------ téléphone

    fun positionZone(ctx: Context): String = lire(ctx, "zone_position", ZONE_DESSUS, listOf(ZONE_DESSUS, ZONE_DESSOUS))
    fun poserPositionZone(ctx: Context, v: String) = ecrire(ctx, "zone_position", v)

    fun coteIndex(ctx: Context): String = lire(ctx, "alpha_index", INDEX_DROITE, listOf(INDEX_DROITE, INDEX_GAUCHE))
    fun poserCoteIndex(ctx: Context, v: String) = ecrire(ctx, "alpha_index", v)

    fun favorisEnHaut(ctx: Context): Boolean = p(ctx).getBoolean("alpha_favoris", true)
    fun poserFavorisEnHaut(ctx: Context, v: Boolean) { p(ctx).edit().putBoolean("alpha_favoris", v).apply(); Local.toucher() }

    // ------------------------------------------------------------------ télé

    // 1.113.0 (l'auteur : « sur l'autre télé, je peux pas redimensionner ni positionner mes widgets ») : la grille
    // (déplacer, redimensionner, colonnes, formes, caméras) n'existe qu'en « Vertical » ; une télé qui n'avait jamais choisi
    // restait en « Rangées ». « Vertical » devient la disposition par défaut ; « Rangées » reste au choix dans les réglages.
    fun disposTele(ctx: Context): String = lire(ctx, "tele_disposition", TELE_VERTICAL, listOf(TELE_RANGEES, TELE_VERTICAL, TELE_LIBRE))
    /** Un choix fait (réglages, essais) : la reprise en grille libre ([passerEnLibre]) ne revient plus dessus. */
    fun poserDisposTele(ctx: Context, v: String) { p(ctx).edit().putBoolean("tele_libre_fait", true).apply(); ecrire(ctx, "tele_disposition", v) }

    /**
     * 1.113.0 : une télé qui n'a jamais choisi sa disposition passe une fois en « Vertical » en gardant ses widgets : ceux de
     * la rangée du haut ([ZoneHaut]) puis ceux posés sur l'accueil (Vision, et Home Assistant à une entité) vont dans la zone
     * de côté, qui est activée. Une zone déjà composée n'est pas touchée.
     */
    fun passerEnVertical(ctx: Context) {
        if (p(ctx).contains("tele_disposition")) return
        val zone = zonesPossibles(colonne(ctx)).first()
        if (widgetsZone(ctx, zone).isEmpty()) {
            val poses = Accueil.disposition(ctx).filter { it.estWidget && !WidgetsAndroid.estAndroid(it.code) }
                .sortedWith(compareBy({ it.row }, { it.col }))
                .mapNotNull { pl ->
                    if (WidgetsHa.estHa(pl.code)) WidgetsHaStock.reglage(ctx, WidgetsHa.id(pl.code))?.entites?.singleOrNull()?.let { ZoneHaut.PREFIXE_HA + it }
                    else pl.cle
                }
            poserWidgetsZone(ctx, zone, versVertical(ZoneHaut.widgets(ctx), poses))
        }
        poserZoneActivee(ctx, zone, true)
        // Pas poserDisposTele : la reprise en grille libre doit suivre.
        ecrire(ctx, "tele_disposition", TELE_VERTICAL)
    }

    /** Pur (essais) : les widgets de la rangée du haut puis ceux de l'accueil, en codes de zone, sans doublon ni inconnu. */
    /**
     * 1.124.0 : une télé en « Vertical » passe une fois en grille libre, sans rien perdre : chaque widget des zones de côté garde
     * sa largeur et sa place, décalée de la place de la colonne ; la colonne des applis devient la tuile [APPLIS] (pleine
     * hauteur, à sa place d'avant) ; les widgets des rangées du haut et du bas se rangent seuls. « Rangées » n'est pas touchée.
     */
    fun passerEnLibre(ctx: Context) {
        if (p(ctx).getBoolean("tele_libre_fait", false)) return
        val e = p(ctx).edit().putBoolean("tele_libre_fait", true)
        if (disposTele(ctx) != TELE_VERTICAL) { e.apply(); return }
        val col = colonne(ctx)
        val pZone = colonnesWidgets(ctx) * 2
        val zones = (zonesPossibles(col) + RANGEES).map { z ->
            Triple(z, if (zoneVisible(widgetsZone(ctx, z), zoneActivee(ctx, z))) widgetsZone(ctx, z) else emptyList(),
                widgetsZone(ctx, z).associateWith { tailleWidget(ctx, z, it) })
        }
        val r = versLibre(col, pZone, zones.map { Triple(it.first, it.second, it.third) }, AffichageApplis.masquee(AffichageApplis.liste(ctx), zones.sumOf { it.second.size }))
        for ((code, t) in r.tailles) e.putString("tele_taille_${ZONE_L}_$code", ecrireTaille(t))
        e.putString("tele_zone_$ZONE_L", JSONArray(r.codes).toString()).putBoolean("tele_zone_${ZONE_L}_active", true)
            .putString("tele_disposition", TELE_LIBRE).apply()
        Local.toucher()
    }

    /** Depuis les réglages : « Vertical » vers grille libre, zones reprises comme à la première fois. */
    fun reprendreEnLibre(ctx: Context) {
        p(ctx).edit().putBoolean("tele_libre_fait", false).putString("tele_disposition", TELE_VERTICAL).apply()
        passerEnLibre(ctx)
    }

    data class Libre(val codes: List<String>, val tailles: Map<String, TailleWidget>)

    /** Le nombre de pistes de la grille libre : les zones de côté de la colonne, à la même finesse, plus la colonne. */
    fun pistesLibre(colonne: String, colonnes: Int): Int = colonnes * 2 * zonesPossibles(colonne).size + PISTES_APPLIS
    fun pistesLibre(ctx: Context): Int = pistesLibre(colonne(ctx), colonnesWidgets(ctx))

    /**
     * Pur (GrilleLibreTest) : les zones d'avant (zone, widgets montrés, tailles) vers la grille libre. La colonne est à
     * gauche (x 0), au milieu (après la zone de gauche) ou à droite ; [sansColonne] : la liste des applis était masquée.
     */
    fun versLibre(colonne: String, pZone: Int, zones: List<Triple<String, List<String>, Map<String, TailleWidget?>>>, sansColonne: Boolean): Libre {
        val codes = ArrayList<String>(); val tailles = LinkedHashMap<String, TailleWidget>()
        val pc = if (sansColonne) 0 else PISTES_APPLIS
        val departD = when (colonne) { COLONNE_GAUCHE -> pc; COLONNE_DROITE -> 0; else -> pZone + pc }
        val departG = 0
        if (!sansColonne) {
            codes += APPLIS
            tailles[APPLIS] = TailleWidget(PISTES_APPLIS, 0, when (colonne) { COLONNE_GAUCHE -> 0; COLONNE_DROITE -> pZone; else -> pZone }, 0)
        }
        for ((z, w, t) in zones) for (code in w) {
            if (code in codes) continue
            codes += code
            val tz = t[code]
            val decal = when (z) { ZONE_G -> departG; ZONE_D -> departD; else -> -1 }
            tailles[code] = when {
                decal < 0 || tz == null -> TailleWidget(tz?.pistes ?: 2, tz?.rangees ?: 0)
                tz.x < 0 -> TailleWidget(tz.pistes, tz.rangees)
                else -> tz.copy(x = tz.x + decal)
            }
        }
        return Libre(codes, tailles)
    }

    fun versVertical(zoneHaut: List<String>, poses: List<String>): List<String> = nettoyerZone(zoneHaut + poses)

    fun colonne(ctx: Context): String = lire(ctx, "tele_colonne", COLONNE_GAUCHE, listOf(COLONNE_GAUCHE, COLONNE_CENTRE, COLONNE_DROITE))
    fun poserColonne(ctx: Context, v: String) = ecrire(ctx, "tele_colonne", v)

    /** Les zones que laisse la colonne : à sa droite (colonne à gauche), des deux côtés (centre), à sa gauche (droite). */
    fun zonesPossibles(colonne: String): List<String> = when (colonne) {
        COLONNE_GAUCHE -> listOf(ZONE_D)
        COLONNE_DROITE -> listOf(ZONE_G)
        else -> listOf(ZONE_G, ZONE_D)
    }

    /** Toutes les zones que la colonne permet (réglages) : les côtés libres, puis les rangées du haut et du bas. */
    fun zonesTele(colonne: String): List<String> = zonesPossibles(colonne) + RANGEES

    /**
     * Les widgets d'une zone (codes de [ZoneHaut], sans l'accueil d'avant qui occupe toute une bande), et (16-10, l'auteur :
     * « température, consigne, planning… apparaissent dans la liste mais ne sont pas posables ») les widgets que Home
     * Assistant partage avec cet appareil ([ha], codes « ha:<entité> ») — avant, seuls les quatre widgets de Vision.
     */
    fun catalogueZone(ha: List<String> = emptyList()): List<String> = ZoneHaut.catalogue(true).filter { it != ZoneHaut.CLASSIQUE } + ha

    /**
     * Le catalogue d'une zone sur CET appareil : les widgets de la zone du haut, ceux que Home Assistant partage, et
     * (16-10, l'auteur : parité avec le téléphone) les widgets de Vision du téléphone (chauffage, fioul, école, caméra…)
     * permis ici — mêmes filtres que le panneau du téléphone (public, modules, données du lieu). Ceux de Vision viennent avant ceux de Home
     * Assistant : ils se comptent sur les doigts, les entités partagées peuvent dépasser la centaine.
     */
    fun catalogueZone(ctx: Context): List<String> = catalogueZone(widgetsVision(ctx).map { Accueil.PREFIXE_WIDGET + it } + ZoneHaut.partagesHa(ctx))

    /** Un widget de Vision du téléphone dans une zone : « widget:<code> » (comme sur la grille du téléphone). */
    fun estWidgetVision(code: String): Boolean = code.startsWith(Accueil.PREFIXE_WIDGET) && Accueil.widget(codeWidgetVision(code)) != null
    fun codeWidgetVision(code: String): String = code.removePrefix(Accueil.PREFIXE_WIDGET)

    /** Les widgets de Vision du téléphone posables ici (sans l'horloge stylisée, déjà au catalogue des zones). */
    fun widgetsVision(ctx: Context): List<String> {
        val actifs = Modules.actifs(ctx)
        val profil = p(ctx).getString("profil", "").orEmpty()
        val donnees = Accueil.disponibles(ctx)
        return widgetsVisionPermis(Accueil.WIDGETS.map { Triple(it.code, it.publics, Modules.widgetVisible(actifs, it.code)) }, profil, donnees)
    }

    /** Pur (essais) : (code, publics, module visible) → les codes permis pour [profil] et les données du lieu [donnees]. */
    fun widgetsVisionPermis(widgets: List<Triple<String, Set<String>, Boolean>>, profil: String, donnees: Set<String>?): List<String> =
        // 1.93.06 : la règle du catalogue commun (CatalogueWidgets), sans l'horloge stylisée (déjà au catalogue des zones).
        widgets.filter { (code, publics, visible) -> code != ZoneHaut.HORLOGE && CatalogueWidgets.permet(code, publics, visible, profil, donnees) }
            .map { it.first }

    /**
     * Ce qu'une zone garde : les widgets de la zone du haut, ceux de Home Assistant (même si le catalogue n'est pas encore
     * là : simplement pas montrés) et ceux de Vision du téléphone connus de cette version.
     */
    fun nettoyerZone(l: List<String>): List<String> = l.filter { it == APPLIS || it in catalogueZone() || ZoneHaut.estHa(it) || estWidgetVision(it) }.distinct()

    fun widgetsZone(ctx: Context, zone: String): List<String> = try {
        JSONArray(p(ctx).getString("tele_zone_$zone", "[]")).let { a -> nettoyerZone((0 until a.length()).map { a.getString(it) }) }
    } catch (_: Exception) { emptyList() }

    /** Le widget « Plan du lieu » dans une zone. */
    const val PLAN = Accueil.PREFIXE_WIDGET + "plan"

    /**
     * Pur (PlanEnTeteTest) : où va un plan qu'on n'a pas déplacé : tout en haut, du côté libre, pour se voir sans faire
     * défiler. [applis] : la colonne des applis quand elle est une tuile de la même grille. Rend sa place et sa largeur.
     */
    fun placePlan(largeur: Int, pistes: Int, applis: TailleWidget?): TailleWidget {
        val x = if (applis != null && applis.x <= 0) applis.pistes.coerceIn(0, pistes - 1) else 0
        val bord = if (applis != null && applis.x > 0) applis.x else pistes
        return TailleWidget(largeur.coerceIn(1, maxOf(1, bord - x)), 0, x, 0)
    }

    /** Pur : le plan pas encore déplacé passe devant les autres tuiles, qui lui laissent la place. */
    fun planDevant(l: List<String>, deplace: Boolean): List<String> = if (deplace || PLAN !in l) l else listOf(PLAN) + (l - PLAN)

    fun poserWidgetsZone(ctx: Context, zone: String, l: List<String>) {
        p(ctx).edit().putString("tele_zone_$zone", JSONArray(nettoyerZone(l)).toString()).apply(); Local.toucher()
    }

    fun zoneActivee(ctx: Context, zone: String): Boolean = p(ctx).getBoolean("tele_zone_${zone}_active", false)

    /**
     * 16-10 (l'auteur, télé du salon) : en disposition « Vertical », chaque appli est sur une carte (fond et bord). Sans fond :
     * le disque et le nom seuls ; au focus, l'anneau d'or reste. Par défaut, comme avant (avec fond).
     */
    fun fondApplis(ctx: Context): Boolean = p(ctx).getBoolean("tele_fond_applis", true)
    fun poserFondApplis(ctx: Context, v: Boolean) { p(ctx).edit().putBoolean("tele_fond_applis", v).apply(); Local.toucher() }

    /** 16-10 (retour d'essai) : le cadre des widgets des zones (horloge stylisée…), pour tous ; par défaut, comme avant (avec). */
    fun cadreWidgets(ctx: Context): Boolean = p(ctx).getBoolean("tele_cadre_widgets", true)
    fun poserCadreWidgets(ctx: Context, v: Boolean) { p(ctx).edit().putBoolean("tele_cadre_widgets", v).apply(); Local.toucher() }
    fun poserZoneActivee(ctx: Context, zone: String, v: Boolean) { p(ctx).edit().putBoolean("tele_zone_${zone}_active", v).apply(); Local.toucher() }

    /**
     * 1.105.0 (l'auteur : « on pourrait imaginer avoir 2 ou 3 colonnes de widgets ») : le nombre de colonnes de widgets d'une
     * zone de côté de la télé. Chaque colonne se coupe en deux pistes ([GrilleWidgets]) : un widget fait ½, 1, 1½… colonne.
     */
    /** 1.106.0 (l'auteur : « c'est la taille de la grille qu'il faut pouvoir gérer », tuiles plus petites) : 2, 3, 4 ou 5 colonnes (l'auteur : « 6, c'est énorme »). */
    val CHOIX_COLONNES = listOf(2, 3, 4, 5)
    fun colonnesWidgets(ctx: Context): Int = p(ctx).getInt("tele_colonnes_widgets", 3).takeIf { it in CHOIX_COLONNES } ?: 3
    fun colonnesSuivantes(n: Int): Int = CHOIX_COLONNES[(CHOIX_COLONNES.indexOf(n) + 1) % CHOIX_COLONNES.size]

    /**
     * Change la finesse de la grille ; les tuiles déjà réglées gardent à peu près leur largeur à l'écran (leurs pistes et
     * leur place sont remises à l'échelle de la nouvelle grille).
     */
    fun poserColonnesWidgets(ctx: Context, n: Int) {
        val avant = colonnesWidgets(ctx)
        val apres = n.takeIf { it in CHOIX_COLONNES } ?: 3
        val e = p(ctx).edit().putInt("tele_colonnes_widgets", apres)
        if (avant != apres) for ((k, v) in p(ctx).all) {
            if (!k.startsWith("tele_taille_") || v !is String) continue
            val t = lireTaille(v) ?: continue
            // 1.124.0 : la grille libre a ses propres pistes ; la colonne des applis garde sa largeur.
            if (k == "tele_taille_${ZONE_L}_$APPLIS") continue
            val libre = k.startsWith("tele_taille_${ZONE_L}_")
            val av = if (libre) avant * 2 else avant; val ap = if (libre) apres * 2 else apres
            val max = if (libre) pistesLibre(colonne(ctx), apres) else apres * 2
            val pistes = ((t.pistes * ap + av / 2) / av).coerceIn(1, max)
            val x = if (t.x < 0) -1 else (t.x * ap / av).coerceAtMost(max - pistes)
            e.putString(k, ecrireTaille(t.copy(pistes = pistes, x = x)))
        }
        e.apply(); Local.toucher()
    }

    /** La taille et la place choisies d'un widget de zone (1.105.0). x et y à -1 : il se range seul. */
    data class TailleWidget(val pistes: Int, val rangees: Int, val x: Int = -1, val y: Int = -1)

    /** La taille choisie d'un widget de zone : largeur en pistes, hauteur en rangées (0 = au contenu), place ; null = par défaut. */
    fun tailleWidget(ctx: Context, zone: String, code: String): TailleWidget? = lireTaille(p(ctx).getString("tele_taille_${zone}_$code", null))
    fun poserTailleWidget(ctx: Context, zone: String, code: String, t: TailleWidget) {
        p(ctx).edit().putString("tele_taille_${zone}_$code", ecrireTaille(t)).apply(); Local.toucher()
    }

    /** 1.106.0 : le widget Caméra de la télé montre toutes les caméras en mosaïque (vrai par défaut) ou une seule à la fois. */
    fun camerasMosaique(ctx: Context): Boolean = p(ctx).getBoolean("tele_cameras_mosaique", true)
    fun poserCamerasMosaique(ctx: Context, oui: Boolean) { p(ctx).edit().putBoolean("tele_cameras_mosaique", oui).apply(); Local.toucher() }

    /**
     * 1.106.0 : les caméras montrées par le widget caméra de la télé. Tant que rien n'est choisi, tout est montré sauf
     * les « caméras » dont l'identifiant ou le nom parle de radar (le radar de pluie n'est pas une caméra).
     */
    fun cameraAffichee(ctx: Context, id: String, nom: String): Boolean {
        val choix = p(ctx).getStringSet("tele_cameras_cachees", null)
        if (choix != null) return id !in choix
        return !(id.contains("radar", true) || nom.contains("radar", true))
    }
    fun poserCamerasCachees(ctx: Context, ids: Set<String>) { p(ctx).edit().putStringSet("tele_cameras_cachees", HashSet(ids)).apply(); Local.toucher() }
    fun signatureCamerasCachees(ctx: Context): String = p(ctx).getStringSet("tele_cameras_cachees", null)?.sorted()?.joinToString(",") ?: "-"

    /** 1.106.0 (l'auteur : « je dois pouvoir personnaliser la taille des textes ») : la taille du texte d'un widget de la télé. */
    val TAILLES_TEXTE = listOf(0.8f, 1f, 1.25f, 1.5f)
    fun tailleTexte(ctx: Context, code: String): Float = p(ctx).getFloat("texte_widget_$code", 1f).takeIf { it in TAILLES_TEXTE } ?: 1f
    fun poserTailleTexte(ctx: Context, code: String, f: Float) { p(ctx).edit().putFloat("texte_widget_$code", f).apply(); Local.toucher() }

    /** 1.106.0 (l'auteur : « rajoute le bouton mode boost pour le chauffage ») : l'interrupteur Home Assistant du boost, choisi sur l'appareil. */
    fun boostChauffage(ctx: Context): String = p(ctx).getString("chauffage_boost_entite", "") ?: ""
    fun poserBoostChauffage(ctx: Context, entite: String) { p(ctx).edit().putString("chauffage_boost_entite", entite).apply(); Local.toucher() }

    /** Vrai la première fois qu'on la demande pour [cle] (une correction faite une seule fois), puis toujours faux. */
    fun premiereFois(ctx: Context, cle: String): Boolean {
        val k = "fait_$cle"
        if (p(ctx).getBoolean(k, false)) return false
        p(ctx).edit().putBoolean(k, true).apply()
        return true
    }

    fun ecrireTaille(t: TailleWidget): String = "${t.pistes},${t.rangees},${t.x},${t.y}"

    /** « 4,11,0,7 » : 4 pistes, 11 rangées, piste 0, rangée 7 ; « 4,11 » : sans place ; tout autre texte : null. */
    fun lireTaille(t: String?): TailleWidget? {
        val m = t?.split(",")?.map { it.trim().toIntOrNull() ?: return null } ?: return null
        if (m.size != 2 && m.size != 4) return null
        if (m[0] < 1 || m[1] < 0) return null
        return if (m.size == 4 && m[2] >= 0 && m[3] >= 0) TailleWidget(m[0], m[1], m[2], m[3]) else TailleWidget(m[0], m[1])
    }

    /** Une zone se montre seulement si elle a des widgets ET si le Décideur l'a activée. */
    fun zoneVisible(widgets: List<String>, activee: Boolean): Boolean = activee && widgets.isNotEmpty()

    /** L'empreinte de ces réglages (le lanceur se rebâtit quand elle change). */
    fun empreinte(ctx: Context): String = listOf(positionZone(ctx), coteIndex(ctx), favorisEnHaut(ctx), disposTele(ctx), colonne(ctx),
        widgetsZone(ctx, ZONE_G), zoneActivee(ctx, ZONE_G), widgetsZone(ctx, ZONE_D), zoneActivee(ctx, ZONE_D),
        widgetsZone(ctx, ZONE_H), zoneActivee(ctx, ZONE_H), widgetsZone(ctx, ZONE_B), zoneActivee(ctx, ZONE_B),
        widgetsZone(ctx, ZONE_L),
        fondApplis(ctx), cadreWidgets(ctx), ZoneHaut.widgets(ctx), colonnesWidgets(ctx),
        // 17-10 (point 12) : la zone sûre réglée (« Ajuster l'écran ») rebâtit l'accueil.
        ZoneSure.pourcentX(ctx), ZoneSure.pourcentY(ctx)).joinToString("|")
}

// ---------------------------------------------------------------------- réglages à l'écran

/** Le nom d'une disposition du téléphone, pour les réglages. */
fun DispositionAccueil.nomMode(ctx: Context, mode: String): String = ctx.getString(when (mode) {
    Accueil.MODE_PAGES -> R.string.reglagestv_pages
    Accueil.MODE_ALPHA -> R.string.lanceur_liste_alpha
    else -> R.string.reglagestv_grille
})

/** Le choix de la disposition du téléphone : Grille, Pages ou Liste alphabétique. */
fun DispositionAccueil.choisirDispositionTelephone(a: android.app.Activity, apres: () -> Unit) {
    val modes = listOf(Accueil.MODE_DEFILEMENT, Accueil.MODE_PAGES, Accueil.MODE_ALPHA)
    Ui.dialogue(a).setTitle(a.getString(R.string.reglagestv_disposition))
        .setSingleChoiceItems(modes.map { nomMode(a, it) }.toTypedArray(), modes.indexOf(Accueil.mode(a)).coerceAtLeast(0)) { d, i ->
            d.dismiss(); Accueil.poserMode(a, modes[i]); Local.toucher(); apres()
        }.show()
}

fun DispositionAccueil.nomZone(ctx: Context, z: String): String = ctx.getString(when (z) {
    DispositionAccueil.ZONE_G -> R.string.lanceur_zone_gauche
    DispositionAccueil.ZONE_H -> R.string.lanceur_zone_haut
    DispositionAccueil.ZONE_B -> R.string.lanceur_zone_bas
    DispositionAccueil.ZONE_L -> R.string.lanceur_libre_nom
    else -> R.string.lanceur_zone_droite
})

/** « Horloge stylisée, Météo · activée », « Vide », « Météo · désactivée ». */
fun DispositionAccueil.resumeZone(ctx: Context, z: String): String {
    val w = widgetsZone(ctx, z)
    if (w.isEmpty()) return ctx.getString(R.string.zonehaut_mode_vide)
    return w.joinToString(", ") { ZoneHaut.nom(ctx, it) } + " · " +
        ctx.getString(if (zoneActivee(ctx, z)) R.string.lanceur_zone_activee else R.string.lanceur_zone_desactivee)
}

/**
 * Une zone de widgets de la télé : choisir et ordonner ses widgets, l'activer ou la désactiver.
 * 16-10 (retour d'essai) :
 * - plus de code des Décideurs : on ne pose ici que des widgets de Vision ou ceux que Home Assistant a déjà partagés
 *   avec cet appareil (décidé dans le panneau) — rien à protéger de plus, le code n'était qu'une gêne ;
 * - une zone vide s'ouvre directement sur le choix de ses widgets (avant : « Activer cette zone » sur une zone vide
 *   n'affichait rien — il n'y avait rien à choisir) ; des widgets posés allument la zone.
 */
fun DispositionAccueil.personnaliserZone(a: android.app.Activity, z: String, apres: () -> Unit) {
    val composer = {
        // 1.124.0 : dans la grille libre, la colonne des applis se coche comme un widget (décochée, elle disparaît).
        ZoneHaut.composerListe(a, nomZone(a, z), widgetsZone(a, z), (if (z == ZONE_L) listOf(APPLIS) else emptyList()) + catalogueZone(a)) { l ->
            poserWidgetsZone(a, z, l)
            if (l.isNotEmpty() && !zoneActivee(a, z)) poserZoneActivee(a, z, true)
            apres()
        }
    }
    if (widgetsZone(a, z).isEmpty()) { composer(); return }
    val active = zoneActivee(a, z)
    val choix = arrayOf(a.getString(R.string.lanceur_zone_widgets),
        a.getString(if (active) R.string.lanceur_zone_desactiver else R.string.lanceur_zone_activer))
    Ui.dialogue(a).setTitle(nomZone(a, z)).setItems(choix) { _, k ->
        if (k == 0) composer() else { poserZoneActivee(a, z, !active); apres() }
    }.setNegativeButton(a.getString(R.string.commun_lot2_annuler), null).show()
}
