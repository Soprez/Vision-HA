// SPDX-License-Identifier: MIT
package org.soprez.vision

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapShader
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF
import android.graphics.Shader
import android.graphics.Typeface
import kotlin.math.cos
import kotlin.math.min
import kotlin.math.sin

/**
 * Le dessin du plan du lieu, le même sur l'accueil et l'écran de veille : l'image du niveau (les pièces allumées y sont
 * éclairées) avec une étiquette par pièce, ou une carte par pièce quand aucune image n'est importée ; et la caméra
 * à côté, ou par-dessus si la place manque. Tout suit le thème de l'appareil.
 */
class PlanDessin(private val ctx: Context, private val normal: Typeface, private val gras: Typeface, pret: () -> Unit) {
    class Couleurs(val fond: Int, val encre: Int, val encre2: Int, val encre3: Int, val carte: Int, val bord: Int, val lumiere: Int, val alerte: Int)

    /** La caméra à montrer : [detection] = elle est là parce qu'il se passe quelque chose ; [direct] = sa vidéo joue. */
    class Vision(val camera: PlanLieu.Camera, val detection: Boolean, val direct: Boolean, val photo: Bitmap?, val format: Float?)

    private val images = ImagesPlan(ctx, pret)
    private val pTexte = Paint(Paint.ANTI_ALIAS_FLAG)
    private val pForme = Paint(Paint.ANTI_ALIAS_FLAG)
    private val pImage = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)
    private val chemin = Path()
    private val matrice = Matrix()

    fun vider() = images.vider()

    /** Charge la vue [apres] pendant que [vue] est à l'écran, à la même place : elle apparaît d'un coup, sans trou. */
    fun preparer(vue: PlanLieu.Vue, apres: PlanLieu.Vue?, zone: RectF) {
        images.garder(setOfNotNull(vue.id, apres?.id))
        if (apres == null || !apres.aImage) return
        val l = if (apres.pieceMs > 0) largeurTour(zone) else min(zone.width(), zone.height() * apres.ratio).toInt()
        images.image(apres, ImagesPlan.ETEINT, l)
        if (apres.pieces.any { it.allumees > 0 && it.forme.size >= 3 }) images.image(apres, ImagesPlan.ALLUME, l)
    }

    /** Pièce par pièce, l'image est agrandie : elle est décodée plus fine, la même pour toutes les pièces. */
    private fun largeurTour(zone: RectF): Int = min(1600f, zone.width() * 1.2f).toInt()

    // ------------------------------------------------------------------ ensemble

    /**
     * Dessine [vue] dans [zone] ; [texte] est la taille du texte courant, en pixels. Rend le rectangle de la vidéo
     * (l'appelant y pose le lecteur), ou null sans caméra. [horsLigneDe] : l'heure des valeurs quand Home Assistant
     * ne répond plus.
     */
    fun dessiner(c: Canvas, zone: RectF, vue: PlanLieu.Vue, vision: Vision?, texte: Float, k: Couleurs, alpha: Float, maintenant: Long, horsLigneDe: String?,
                 etape: PlanLieu.Etape? = null): RectF? {
        var plan = RectF(zone)
        var video: RectF? = null
        if (vision != null) {
            if (PlanLieu.coteACote(zone.width(), zone.height(), texte)) {
                val milieu = zone.left + zone.width() * 0.44f
                video = dessinerCamera(c, RectF(milieu + texte * 0.6f, zone.top, zone.right, zone.bottom), vision, texte, k, alpha)
                plan = RectF(zone.left, zone.top, milieu, zone.bottom)
            } else {
                // Le plan est caché, mais son image se prépare : elle doit être là si Home Assistant se coupe maintenant.
                if (vue.aImage) images.image(vue, ImagesPlan.ETEINT, min(zone.width(), zone.height() * vue.ratio).toInt())
                return dessinerCamera(c, zone, vision, texte, k, alpha)
            }
        }
        if (horsLigneDe != null) {
            val lignes = listOfNotNull(ctx.getString(R.string.plan_valeurs_de, horsLigneDe), if (vue.aCameras) ctx.getString(R.string.plan_cameras_indisponibles) else null)
            // Sur une ligne si elle tient, sinon une par ligne ; jamais coupé.
            val une = lignes.joinToString(" · ")
            val tailleLigne = texte * 0.8f
            val textes = if (mesurer(une, tailleLigne, normal) <= plan.width()) listOf(une) else lignes
            for (l in textes.asReversed()) {
                ecrire(c, l, plan.centerX(), plan.bottom - tailleLigne * 0.35f, ajuster(l, tailleLigne, normal, plan.width()), k.encre2, alpha, normal, Paint.Align.CENTER)
                plan.bottom -= tailleLigne * 1.35f
            }
        } else lignesDuLieu(c, plan, vue, texte, k, alpha)
        val grise = horsLigneDe != null
        // Coupé avant d'avoir reçu l'image : des cartes, plutôt que des étiquettes posées sur du vide.
        val image = vue.aImage && (!grise || images.image(vue, ImagesPlan.ETEINT, min(plan.width(), plan.height() * vue.ratio).toInt()) != null)
        if (etape != null) dessinerPiece(c, plan, vue, etape, image, texte, k, alpha, grise, largeurTour(zone))
        else if (image) dessinerImage(c, plan, vue, texte, k, alpha, grise) else dessinerCartes(c, plan, vue, texte, k, alpha, grise, maintenant)
        return video
    }

    // ------------------------------------------------------------------ image du niveau

    private fun dessinerImage(c: Canvas, zone: RectF, vue: PlanLieu.Vue, texte: Float, k: Couleurs, alpha: Float, grise: Boolean) {
        var l = zone.width(); var h = l / vue.ratio
        if (h > zone.height()) { h = zone.height(); l = h * vue.ratio }
        if (l < 1f || h < 1f) return
        val r = RectF(zone.centerX() - l / 2, zone.centerY() - h / 2, zone.centerX() + l / 2, zone.centerY() + h / 2)
        dessinerFond(c, r, vue, k, alpha, grise, l.toInt(), null)
        dessinerEtiquettes(c, zone, r, vue, texte, k, alpha, grise)
    }

    /** Tout le niveau, sans étiquettes, dans [r] (à la proportion de l'image), le contour de [choisie] souligné ; pour [MaisonActivity]. */
    fun dessinerNiveau(c: Canvas, r: RectF, vue: PlanLieu.Vue, k: Couleurs, choisie: String) {
        images.garder(setOf(vue.id))
        dessinerFond(c, r, vue, k, 1f, false, r.width().toInt(), vue.pieces.firstOrNull { it.id == choisie })
        vue.reseau?.let { b -> if (b.x != null && b.y != null) box(c, r.left + b.x / 100f * r.width(), r.top + b.y / 100f * r.height(), r.height() * 0.035f, b, k, 1f) }
    }

    private fun tracer(p: PlanLieu.Piece, r: RectF) {
        p.forme.forEachIndexed { i, (x, y) ->
            val px = r.left + x / 100f * r.width(); val py = r.top + y / 100f * r.height()
            if (i == 0) chemin.moveTo(px, py) else chemin.lineTo(px, py)
        }
        chemin.close()
    }

    /** L'image du niveau dans [r], ses pièces allumées éclairées ; [largeur] : la finesse demandée ; [contour] : la pièce soulignée. */
    private fun dessinerFond(c: Canvas, r: RectF, vue: PlanLieu.Vue, k: Couleurs, alpha: Float, grise: Boolean, largeur: Int, contour: PlanLieu.Piece?) {
        val l = r.width(); val h = r.height()
        val eteinte = images.image(vue, ImagesPlan.ETEINT, largeur)
        if (eteinte != null) {
            pImage.shader = null; pImage.alpha = (alpha * 255).toInt()
            c.drawBitmap(eteinte, null, r, pImage)
        }
        val allumees = vue.pieces.filter { it.allumees > 0 && it.forme.size >= 3 }
        val allumee = if (allumees.isEmpty() || grise) null else images.image(vue, ImagesPlan.ALLUME, largeur)
        if (eteinte != null && allumees.isNotEmpty() && !grise) {
            chemin.reset()
            for (p in allumees) tracer(p, r)
            if (allumee != null) {
                // L'image allumée, seulement dans le contour des pièces allumées (bords lissés, contrairement à une découpe).
                val s = BitmapShader(allumee, Shader.TileMode.CLAMP, Shader.TileMode.CLAMP)
                matrice.setScale(l / allumee.width, h / allumee.height); matrice.postTranslate(r.left, r.top)
                s.setLocalMatrix(matrice)
                pImage.shader = s; pImage.alpha = (alpha * 255).toInt()
                c.drawPath(chemin, pImage)
                pImage.shader = null
            } else {
                pForme.style = Paint.Style.FILL; pForme.color = AMBRE; pForme.alpha = (alpha * 0x55).toInt()
                c.drawPath(chemin, pForme)
            }
        }
        if (contour != null && contour.forme.size >= 3) {
            chemin.reset(); tracer(contour, r)
            pForme.style = Paint.Style.STROKE; pForme.strokeWidth = min(l, h) * 0.006f; pForme.color = k.lumiere; pForme.alpha = (alpha * 255).toInt()
            c.drawPath(chemin, pForme)
            pForme.style = Paint.Style.FILL
        }
    }

    // ------------------------------------------------------------------ le mode du lieu et la box internet

    /** En bas du plan, sur une ou deux lignes ; la zone [plan] rétrécit d'autant. Un petit widget garde sa place pour les pièces. */
    private fun lignesDuLieu(c: Canvas, plan: RectF, vue: PlanLieu.Vue, texte: Float, k: Couleurs, alpha: Float) {
        val phrases = PhrasesLieu.de(ctx, vue.mode, vue.reseau)
        if (phrases.isEmpty()) return
        val t = texte * 0.8f; val entre = mesurer(" · ", t, normal)
        val lignes = ArrayList<MutableList<Pair<String, Boolean>>>()
        var large = 0f
        for (p in phrases) {
            val l = mesurer(p.first, t, normal)
            if (lignes.isEmpty() || large + entre + l > plan.width()) { lignes.add(mutableListOf(p)); large = l } else { lignes.last().add(p); large += entre + l }
        }
        val place = (plan.height() * 0.3f / (t * 1.35f)).toInt()
        // Trop petit pour tout dire : un problème passe devant le reste.
        val montrees = if (lignes.size <= place) lignes else (phrases.filter { it.second } + phrases.filter { !it.second }).take(place).map { listOf(it) }
        for (ligne in montrees.asReversed()) {
            val total = ligne.sumOf { mesurer(it.first, t, normal).toDouble() }.toFloat() + entre * (ligne.size - 1)
            var x = plan.centerX() - min(total, plan.width()) / 2
            ligne.forEachIndexed { i, (s, alerte) ->
                if (i > 0) { ecrire(c, " · ", x, plan.bottom - t * 0.35f, t, k.encre3, alpha, normal); x += entre }
                ecrire(c, s, x, plan.bottom - t * 0.35f, ajuster(s, t, normal, plan.width()), if (alerte) k.alerte else k.encre2, alpha, if (alerte) gras else normal)
                x += mesurer(s, t, normal)
            }
            plan.bottom -= t * 1.35f
        }
    }

    /** La box à sa place sur le plan : ses ondes, barrées si le Wi-Fi est éteint, à la couleur d'alerte si internet est coupé. */
    private fun box(c: Canvas, x: Float, y: Float, r: Float, b: PlanLieu.Reseau, k: Couleurs, alpha: Float) {
        val mal = "etat" in b.suivi && b.connecte != true
        val couleur = if (mal) k.alerte else k.lumiere
        fondArrondi(c, RectF(x - r, y - r, x + r, y + r), r * 0.45f, Palette.melanger(k.fond, k.carte or OPAQUE, 0.8f), couleur, alpha, r * 0.08f)
        pForme.color = couleur; pForme.alpha = (alpha * 255).toInt(); pForme.style = Paint.Style.FILL
        val bas = y + r * 0.45f
        c.drawCircle(x, bas, r * 0.13f, pForme)
        pForme.style = Paint.Style.STROKE; pForme.strokeWidth = r * 0.14f
        for (a in listOf(0.42f, 0.78f)) c.drawArc(RectF(x - r * a, bas - r * a, x + r * a, bas + r * a), 225f, 90f, false, pForme)
        if (b.wifi == false) c.drawLine(x - r * 0.55f, y - r * 0.5f, x + r * 0.55f, y + r * 0.6f, pForme)
        pForme.style = Paint.Style.FILL
    }

    // ------------------------------------------------------------------ pièce par pièce

    private val decoupe = Path()

    /** Une pièce en grand : son morceau de plan, puis son nom, sa température et ce qui y est allumé ou éteint. */
    private fun dessinerPiece(c: Canvas, zone: RectF, vue: PlanLieu.Vue, e: PlanLieu.Etape, image: Boolean, texte: Float, k: Couleurs, alpha: Float, grise: Boolean, largeur: Int) {
        val p = vue.pieces[e.piece]
        val large = zone.width() >= zone.height() * 1.25f && zone.width() >= texte * 24f
        val fiche = RectF(zone)
        if (image && (large || zone.height() >= texte * 15f)) {
            val i = RectF(zone)
            if (large) { i.right = zone.left + zone.width() * 0.58f; fiche.left = i.right + texte * 1.2f }
            else { i.bottom = zone.top + zone.height() * 0.52f; fiche.top = i.bottom + texte * 0.6f }
            val aspect = i.width() / i.height()
            val avant = if (e.avant < 0) PlanLieu.cadreEntier(vue.ratio, aspect) else PlanLieu.cadre(vue.pieces[e.avant], vue.ratio, aspect)
            val m = avant.vers(PlanLieu.cadre(p, vue.ratio, aspect), e.part)
            val echelle = i.height() / m.h
            val r = RectF(i.left - m.x * echelle, i.top - m.y * echelle, 0f, 0f).apply { right = left + vue.ratio * echelle; bottom = top + echelle }
            c.save()
            decoupe.reset(); decoupe.addRoundRect(i, texte * 0.7f, texte * 0.7f, Path.Direction.CW)
            c.clipPath(decoupe)
            dessinerFond(c, r, vue, k, alpha, grise, largeur, p)
            vue.reseau?.let { b -> if (b.x != null && b.y != null && !grise) box(c, r.left + b.x / 100f * r.width(), r.top + b.y / 100f * r.height(), texte * 0.8f, b, k, alpha) }
            c.restore()
        } else if (fiche.width() > texte * 26f) fiche.inset((fiche.width() - texte * 26f) / 2, 0f)
        // Le texte change au milieu du passage, en fondu : l'ancien ne se mêle pas au nouveau.
        val moitie = e.avant >= 0 && e.part < 0.5f
        dessinerFiche(c, fiche, if (moitie) vue.pieces[e.avant] else p, texte, k, alpha * if (e.avant < 0) 1f else kotlin.math.abs(e.part - 0.5f) * 2, grise)
    }

    private fun dessinerFiche(c: Canvas, zone: RectF, p: PlanLieu.Piece, texte: Float, k: Couleurs, alpha: Float, grise: Boolean) {
        val valeur = p.temperature?.let { PlanLieu.temperature(it) }.orEmpty()
        val hl = texte * 1.65f; val entete = texte * 2.3f
        // Ce qui est allumé d'abord : c'est ce qu'on cherche des yeux.
        val tous = p.appareils.sortedByDescending { it.la && it.allume }
        val place = ((zone.height() - entete) / hl).toInt().coerceAtLeast(0)
        val montres = if (tous.size <= place) tous else tous.take((place - 1).coerceAtLeast(0))
        val lignes = montres.size + if (montres.size < tous.size && place > 0) 1 else 0
        var y = zone.top + (zone.height() - entete - lignes * hl).coerceAtLeast(0f) / 2 + texte * 1.45f
        val lValeur = if (valeur.isEmpty()) 0f else mesurer(valeur, texte * 1.5f, gras) + texte * 0.6f
        ecrire(c, p.nom, zone.left, y, ajuster(p.nom, texte * 1.5f, gras, zone.width() - lValeur), k.encre, alpha, gras)
        ecrire(c, valeur, zone.right, y, texte * 1.5f, if (grise) k.encre3 else k.lumiere, alpha, gras, Paint.Align.RIGHT)
        y += entete - texte * 0.35f
        for (a in montres) {
            val actif = a.la && a.allume && !grise
            val etat = etat(ctx, a)
            val lEtat = mesurer(etat, texte * 0.85f, normal)
            pForme.color = if (actif) k.lumiere else k.encre3; pForme.alpha = (alpha * 255).toInt()
            pForme.style = if (actif) Paint.Style.FILL else Paint.Style.STROKE; pForme.strokeWidth = texte * 0.1f
            c.drawCircle(zone.left + texte * 0.35f, y - texte * 0.33f, texte * 0.28f, pForme)
            pForme.style = Paint.Style.FILL
            ecrire(c, a.nom, zone.left + texte, y, ajuster(a.nom, texte, normal, zone.width() - lEtat - texte * 1.6f), if (actif) k.encre else k.encre2, alpha, normal)
            ecrire(c, etat, zone.right, y, texte * 0.85f, if (actif) k.encre else k.encre2, alpha, if (actif) gras else normal, Paint.Align.RIGHT)
            y += hl
        }
        if (lignes > montres.size) ecrire(c, "+ ${tous.size - montres.size}", zone.left + texte, y, texte * 0.85f, k.encre2, alpha, normal)
    }

    private class Etiquette(val p: PlanLieu.Piece, val nom: String, val valeur: String, val boite: PlanLieu.Boite, val taille: Float, val lampe: Boolean, val ecran: Boolean)
    /** La place de la box, écartée comme une étiquette ; son débit descendant est écrit à côté. */
    private class EtiquetteBox(val boite: PlanLieu.Boite, val taille: Float, val debit: String)
    private var etiquetteBox: EtiquetteBox? = null
    private var etiquettes: List<Etiquette> = emptyList()
    private var etiquettesPour: List<Any> = emptyList()

    private fun placer(zone: RectF, r: RectF, vue: PlanLieu.Vue, texte: Float, grise: Boolean): List<Etiquette> {
        val placees = vue.pieces.filter { it.x != null && it.y != null }
        val b = vue.reseau?.takeIf { it.x != null && it.y != null && !grise }
        // Du plus complet au plus sobre : nom et valeur, puis plus petit, puis la valeur seule.
        for ((echelle, avecNom) in listOf(1f to true, 0.85f to true, 0.85f to false)) {
            val l = placees.mapNotNull { p ->
                val valeur = p.temperature?.let { PlanLieu.temperature(it) }.orEmpty()
                val nom = if (avecNom) p.nom else ""
                if (nom.isEmpty() && valeur.isEmpty()) return@mapNotNull null
                // La largeur pour un texte de 1 px, mesurée en grand (une mesure à 1 px serait arrondie).
                fun unite(lampe: Float) = maxOf(mesurer(nom, 85f, normal) / 100f, mesurer(valeur, 100f, gras) / 100f + (if (valeur.isEmpty()) 0f else lampe)) +
                    (if (valeur.isEmpty()) lampe else 0f) + 0.9f
                // Une pièce étroite a une étiquette plus petite, pour ne pas mordre sur sa voisine ; jamais illisible.
                val place = if (p.forme.size >= 3) (p.forme.maxOf { it.first } - p.forme.minOf { it.first }) / 100f * r.width() else Float.MAX_VALUE
                // Le soleil s'en va d'abord s'il ne tient pas : la pièce est déjà dessinée allumée.
                val lampe = p.allumees > 0 && !grise && unite(1.1f) * texte * 0.8f <= place
                val dejaPris = if (lampe) 1.1f else 0f
                val ecran = p.ecrans > 0 && !grise && unite(dejaPris + 1.1f) * texte * 0.8f <= place
                val unite = unite(dejaPris + if (ecran) 1.1f else 0f)
                val t = texte * min(echelle, place / (unite * texte)).coerceAtLeast(0.8f)
                val large = unite * t
                val haut = (if (nom.isEmpty()) 0f else t * 1.05f) + (if (valeur.isEmpty()) 0f else t * 1.15f) + t * 0.45f
                Etiquette(p, nom, valeur, PlanLieu.Boite(large, haut, r.left + p.x!! / 100f * r.width(), r.top + p.y!! / 100f * r.height()), t, lampe, ecran)
            }
            etiquetteBox = b?.let {
                val t = texte * echelle * 0.85f
                val debit = if (it.connecte == false || it.descendant == null) "" else PhrasesLieu.debits(ctx, it.copy(montant = null), false)
                val lDebit = if (debit.isEmpty()) 0f else mesurer(debit, t, gras) + t * 0.6f
                EtiquetteBox(PlanLieu.Boite(t * 1.8f + lDebit, t * 1.8f, r.left + it.x!! / 100f * r.width(), r.top + it.y!! / 100f * r.height()), t, debit)
            }
            if (PlanLieu.ecarter(l.map { it.boite } + listOfNotNull(etiquetteBox?.boite), zone.left, zone.top, zone.right, zone.bottom, texte * 0.15f) || !avecNom) return l
        }
        return emptyList()
    }

    private fun dessinerEtiquettes(c: Canvas, zone: RectF, r: RectF, vue: PlanLieu.Vue, texte: Float, k: Couleurs, alpha: Float, grise: Boolean) {
        val pour = listOf<Any>(vue, zone.left, zone.top, zone.right, zone.bottom, texte, grise)
        if (pour != etiquettesPour) { etiquettes = placer(zone, r, vue, texte, grise); etiquettesPour = pour }
        val b0 = vue.reseau
        etiquetteBox?.takeIf { b0 != null }?.let { e ->
            val t = e.taille; val b = e.boite
            fondArrondi(c, RectF(b.x, b.y, b.x + b.l, b.y + b.h), t * 0.55f, Palette.melanger(k.fond, k.carte or OPAQUE, 0.8f), k.bord, alpha * 0.92f)
            box(c, b.x + t * 0.9f, b.y + t * 0.9f, t * 0.9f, b0!!, k, alpha)
            ecrire(c, e.debit, b.x + t * 2f, b.y + t * 1.25f, t, k.encre, alpha, gras)
        }
        for (e in etiquettes) {
            val t = e.taille; val b = e.boite
            val rect = RectF(b.x, b.y, b.x + b.l, b.y + b.h)
            fondArrondi(c, rect, t * 0.55f, Palette.melanger(k.fond, k.carte or OPAQUE, 0.8f), k.bord, alpha * 0.92f)
            var y = rect.top + t * 0.2f
            val x = rect.left + t * 0.45f
            if (e.nom.isNotEmpty()) { y += t * 0.85f; ecrire(c, e.nom, x, y, t * 0.85f, k.encre2, alpha, normal); y += t * 0.2f }
            if (e.valeur.isNotEmpty()) { y += t * 0.92f; ecrire(c, e.valeur, x, y, t, if (grise) k.encre3 else k.encre, alpha, gras) }
            val yIcone = if (e.valeur.isEmpty()) rect.centerY() else y - t * 0.35f
            if (e.lampe) ampoule(c, rect.right - t * 0.85f, yIcone, t * 0.26f, k, alpha)
            if (e.ecran) ecran(c, rect.right - t * if (e.lampe) 1.95f else 0.85f, yIcone, t * 0.36f, k, alpha)
        }
    }

    // ------------------------------------------------------------------ cartes des pièces

    private fun dessinerCartes(c: Canvas, zone: RectF, vue: PlanLieu.Vue, texte: Float, k: Couleurs, alpha: Float, grise: Boolean, maintenant: Long) {
        val n = vue.pieces.size
        if (n == 0) {
            val s = ctx.getString(R.string.plan_vide)
            ecrire(c, s, zone.centerX(), zone.centerY(), ajuster(s, texte, normal, zone.width()), k.encre2, alpha, normal, Paint.Align.CENTER)
            return
        }
        val nomMax = vue.pieces.maxOf { mesurer(it.nom, 100f, normal) } / 100f
        val g = PlanLieu.grille(n, zone.width(), zone.height() - texte, nomMax, texte * 0.7f, texte * 1.7f)
        val pages = (n + g.parPage - 1) / g.parPage
        val page = if (pages > 1) ((maintenant / PAGE_MS) % pages).toInt() else 0
        val bas = if (pages > 1) zone.bottom - texte else zone.bottom
        val t = g.texte
        val ecart = t * 0.4f
        val lc = (zone.width() - ecart * (g.colonnes - 1)) / g.colonnes
        // Des cartes à la taille de leur texte, pas étirées sur toute la hauteur ; l'ensemble est centré.
        val hc = min((bas - zone.top - ecart * (g.lignes - 1)) / g.lignes, t * 5.2f)
        val visibles = vue.pieces.drop(page * g.parPage).take(g.parPage)
        val lignes = (visibles.size + g.colonnes - 1) / g.colonnes
        val haut = zone.top + (bas - zone.top - lignes * hc - (lignes - 1) * ecart) / 2
        visibles.forEachIndexed { i, p ->
            val x = zone.left + (i % g.colonnes) * (lc + ecart); val y = haut + (i / g.colonnes) * (hc + ecart)
            val rect = RectF(x, y, x + lc, y + hc)
            val allumee = p.allumees > 0 && !grise
            fondArrondi(c, rect, t * 0.7f, if (allumee) Palette.melanger(k.carte or OPAQUE, AMBRE, 0.18f) else k.carte, if (allumee) k.lumiere else k.bord, alpha)
            val ecran = p.ecrans > 0 && !grise
            val valeur = p.temperature?.let { PlanLieu.temperature(it) }
            val m = t * 0.8f
            val taille = ajuster(p.nom, t, normal, lc - 2 * m - if (valeur == null) t * 1.2f * ((if (allumee) 1 else 0) + (if (ecran) 1 else 0)) else 0f)
            if (valeur == null) ecrire(c, p.nom, rect.left + m, rect.centerY() + taille * 0.35f, taille, k.encre, alpha, normal)
            else {
                val bloc = t * 0.95f + t * 1.7f
                val y0 = rect.centerY() - bloc / 2
                ecrire(c, p.nom, rect.left + m, y0 + t * 0.8f, taille, k.encre2, alpha, normal)
                ecrire(c, valeur, rect.left + m, y0 + t * 2.4f, t * 1.5f, if (grise) k.encre3 else k.encre, alpha, gras)
            }
            val yIcone = if (valeur == null) rect.centerY() else rect.centerY() + t * 0.6f
            if (allumee) ampoule(c, rect.right - m - t * 0.2f, yIcone, t * 0.36f, k, alpha)
            if (ecran) ecran(c, rect.right - m - t * if (allumee) 1.4f else 0.3f, yIcone, t * 0.45f, k, alpha)
        }
        if (pages > 1) ecrire(c, "${page + 1} / $pages", zone.centerX(), zone.bottom - texte * 0.15f, texte * 0.7f, k.encre2, alpha, normal, Paint.Align.CENTER)
    }

    // ------------------------------------------------------------------ caméra

    private fun dessinerCamera(c: Canvas, zone: RectF, v: Vision, texte: Float, k: Couleurs, alpha: Float): RectF {
        val bandeau = texte * 1.9f
        val ratio = v.format ?: v.photo?.takeIf { it.height > 0 }?.let { it.width.toFloat() / it.height } ?: (16f / 9f)
        val pad = texte * 0.25f
        var l = zone.width() - 2 * pad; var h = l / ratio
        val hMax = zone.height() - bandeau - pad
        if (h > hMax) { h = hMax; l = h * ratio }
        val cadre = RectF(zone.centerX() - l / 2 - pad, zone.centerY() - (h + bandeau + pad) / 2, zone.centerX() + l / 2 + pad, zone.centerY() + (h + bandeau + pad) / 2)
        val video = RectF(cadre.left + pad, cadre.top + pad, cadre.right - pad, cadre.top + pad + h)
        fondArrondi(c, cadre, texte * 0.7f, k.carte or OPAQUE, if (v.detection) k.alerte else k.bord, alpha, if (v.detection) texte * 0.12f else 1f)
        pForme.style = Paint.Style.FILL; pForme.color = Color.BLACK; pForme.alpha = (alpha * 0xE0).toInt()
        c.drawRoundRect(video, texte * 0.5f, texte * 0.5f, pForme)
        if (!v.direct && v.photo != null) {
            val s = BitmapShader(v.photo, Shader.TileMode.CLAMP, Shader.TileMode.CLAMP)
            matrice.setScale(video.width() / v.photo.width, video.height() / v.photo.height); matrice.postTranslate(video.left, video.top)
            s.setLocalMatrix(matrice)
            pImage.shader = s; pImage.alpha = (alpha * 255).toInt()
            c.drawRoundRect(video, texte * 0.5f, texte * 0.5f, pImage)
            pImage.shader = null
        }
        // Le bandeau : ce qui se passe et où, puis si l'on voit la vidéo ou une photo.
        val base = cadre.bottom - bandeau / 2 + texte * 0.35f
        val etat = if (v.direct) ctx.getString(R.string.veilleview_direct) else if (v.photo != null) ctx.getString(R.string.veilleview_instantane) else ""
        val nom = if (v.detection) ctx.getString(R.string.plan_detection, v.camera.nom) else v.camera.nom
        val dispo = cadre.width() - texte * 1.4f
        val lNom = mesurer(nom, texte, gras); val lEtat = if (etat.isEmpty()) 0f else mesurer(etat, texte * 0.8f, normal) + texte
        val montrerEtat = lNom + lEtat <= dispo
        ecrire(c, nom, cadre.left + texte * 0.7f, base, ajuster(nom, texte, gras, dispo), if (v.detection) k.alerte else k.encre, alpha, gras)
        if (montrerEtat && etat.isNotEmpty()) ecrire(c, etat, cadre.right - texte * 0.7f, base, texte * 0.8f, k.encre2, alpha, normal, Paint.Align.RIGHT)
        return video
    }

    // ------------------------------------------------------------------ outils

    private fun mesurer(s: String, taille: Float, police: Typeface): Float { pTexte.typeface = police; pTexte.textSize = taille; return pTexte.measureText(s) }

    /** La taille qui fait tenir [s] dans [large] : le texte rapetisse, il n'est jamais coupé. */
    private fun ajuster(s: String, taille: Float, police: Typeface, large: Float): Float {
        val l = mesurer(s, taille, police)
        return if (l <= large || l <= 0f) taille else taille * large / l
    }

    private fun ecrire(c: Canvas, s: String, x: Float, y: Float, taille: Float, couleur: Int, alpha: Float, police: Typeface, align: Paint.Align = Paint.Align.LEFT) {
        if (s.isEmpty()) return
        pTexte.typeface = police; pTexte.textSize = taille; pTexte.color = couleur; pTexte.alpha = (alpha * Color.alpha(couleur)).toInt(); pTexte.textAlign = align
        c.drawText(s, x, y, pTexte)
        pTexte.textAlign = Paint.Align.LEFT
    }

    private fun fondArrondi(c: Canvas, r: RectF, rayon: Float, fond: Int, bord: Int, alpha: Float, trait: Float = 1f) {
        pForme.style = Paint.Style.FILL; pForme.color = fond; pForme.alpha = (alpha * Color.alpha(fond)).toInt()
        c.drawRoundRect(r, rayon, rayon, pForme)
        pForme.style = Paint.Style.STROKE; pForme.strokeWidth = trait.coerceAtLeast(1f); pForme.color = bord; pForme.alpha = (alpha * Color.alpha(bord)).toInt()
        c.drawRoundRect(r, rayon, rayon, pForme)
        pForme.style = Paint.Style.FILL
    }

    /** Une lampe allumée : un disque et ses rayons (la forme se lit sans la couleur). */
    private fun ampoule(c: Canvas, x: Float, y: Float, r: Float, k: Couleurs, alpha: Float) {
        pForme.color = k.lumiere; pForme.alpha = (alpha * 255).toInt(); pForme.style = Paint.Style.FILL
        c.drawCircle(x, y, r * 0.62f, pForme)
        pForme.style = Paint.Style.STROKE; pForme.strokeWidth = r * 0.24f
        for (i in 0 until 8) {
            val a = i * Math.PI / 4
            c.drawLine(x + (cos(a) * r * 0.95f).toFloat(), y + (sin(a) * r * 0.95f).toFloat(), x + (cos(a) * r * 1.4f).toFloat(), y + (sin(a) * r * 1.4f).toFloat(), pForme)
        }
        pForme.style = Paint.Style.FILL
    }

    /** Un écran allumé (télé, PC) : son cadre rempli et son pied. */
    private fun ecran(c: Canvas, x: Float, y: Float, r: Float, k: Couleurs, alpha: Float) {
        pForme.color = k.lumiere; pForme.alpha = (alpha * 255).toInt(); pForme.style = Paint.Style.FILL
        c.drawRoundRect(RectF(x - r, y - r * 0.8f, x + r, y + r * 0.45f), r * 0.2f, r * 0.2f, pForme)
        c.drawRect(x - r * 0.5f, y + r * 0.62f, x + r * 0.5f, y + r * 0.82f, pForme)
    }

    companion object {
        private const val OPAQUE = 0xFF000000.toInt()
        private const val AMBRE = 0xFFFFC25C.toInt()
        private const val PAGE_MS = 8000L

        /** « Allumé », « Fermé », « 19,0° → 20,0° » : ce qu'un appareil dit de lui en deux mots. */
        fun etat(ctx: Context, a: PlanLieu.Appareil): String = when {
            !a.la -> ctx.getString(R.string.plan_indisponible)
            a.genre == "chauffage" && (a.mesure != null || a.consigne != null) ->
                listOfNotNull(a.mesure, a.consigne).joinToString(" → ") { PlanLieu.temperature(it) }
            a.genre == "volet" || a.genre == "contact" -> ctx.getString(if (a.allume) R.string.plan_ouvert else R.string.plan_ferme)
            else -> ctx.getString(if (a.allume) R.string.monespace_allume else R.string.monespace_eteint)
        }
    }
}

/** Le mode du lieu et la box internet, en quelques mots : les mêmes sur l'accueil, en veille et dans la page en grand. */
object PhrasesLieu {
    /** Les phrases du lieu, chacune avec « il y a un problème » : le mode, la connexion et ses débits, le Wi-Fi. */
    fun de(ctx: Context, mode: String, b: PlanLieu.Reseau?): List<Pair<String, Boolean>> {
        val l = ArrayList<Pair<String, Boolean>>()
        if (mode.isNotEmpty()) l.add(mode to false)
        if (b == null) return l
        if ("etat" in b.suivi) l.add(ctx.getString(when (b.connecte) { true -> R.string.plan_internet_connecte; false -> R.string.plan_internet_coupe; null -> R.string.plan_box_muette }) to (b.connecte != true))
        if (b.connecte != false) debits(ctx, b, true).takeIf { it.isNotEmpty() }?.let { l.add(it to false) }
        if (b.wifi != null) l.add(ctx.getString(if (b.wifi) R.string.plan_wifi_allume else R.string.plan_wifi_eteint) to !b.wifi)
        return l
    }

    fun debits(ctx: Context, b: PlanLieu.Reseau, unite: Boolean): String = listOfNotNull(b.descendant?.let { "↓" to it }, b.montant?.let { "↑" to it }).joinToString("  ") { (sens, v) ->
        val (n, g) = PlanLieu.debit(v)
        "$sens\u00A0$n" + if (unite || g) "\u00A0" + ctx.getString(if (g) R.string.plan_gigabits else R.string.plan_megabits) else ""
    }
}
