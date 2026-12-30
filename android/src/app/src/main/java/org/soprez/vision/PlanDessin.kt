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
        val l = min(zone.width(), zone.height() * apres.ratio).toInt()
        images.image(apres, ImagesPlan.ETEINT, l)
        if (apres.pieces.any { it.allumees > 0 && it.forme.size >= 3 }) images.image(apres, ImagesPlan.ALLUME, l)
    }

    // ------------------------------------------------------------------ ensemble

    /**
     * Dessine [vue] dans [zone] ; [texte] est la taille du texte courant, en pixels. Rend le rectangle de la vidéo
     * (l'appelant y pose le lecteur), ou null sans caméra. [horsLigneDe] : l'heure des valeurs quand Home Assistant
     * ne répond plus.
     */
    fun dessiner(c: Canvas, zone: RectF, vue: PlanLieu.Vue, vision: Vision?, texte: Float, k: Couleurs, alpha: Float, maintenant: Long, horsLigneDe: String?): RectF? {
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
        }
        val grise = horsLigneDe != null
        // Coupé avant d'avoir reçu l'image : des cartes, plutôt que des étiquettes posées sur du vide.
        val image = vue.aImage && (!grise || images.image(vue, ImagesPlan.ETEINT, min(plan.width(), plan.height() * vue.ratio).toInt()) != null)
        if (image) dessinerImage(c, plan, vue, texte, k, alpha, grise) else dessinerCartes(c, plan, vue, texte, k, alpha, grise, maintenant)
        return video
    }

    // ------------------------------------------------------------------ image du niveau

    private fun dessinerImage(c: Canvas, zone: RectF, vue: PlanLieu.Vue, texte: Float, k: Couleurs, alpha: Float, grise: Boolean) {
        var l = zone.width(); var h = l / vue.ratio
        if (h > zone.height()) { h = zone.height(); l = h * vue.ratio }
        if (l < 1f || h < 1f) return
        val r = RectF(zone.centerX() - l / 2, zone.centerY() - h / 2, zone.centerX() + l / 2, zone.centerY() + h / 2)
        val eteinte = images.image(vue, ImagesPlan.ETEINT, l.toInt())
        if (eteinte != null) {
            pImage.shader = null; pImage.alpha = (alpha * 255).toInt()
            c.drawBitmap(eteinte, null, r, pImage)
        }
        val allumees = vue.pieces.filter { it.allumees > 0 && it.forme.size >= 3 }
        val allumee = if (allumees.isEmpty() || grise) null else images.image(vue, ImagesPlan.ALLUME, l.toInt())
        if (eteinte != null && allumees.isNotEmpty() && !grise) {
            chemin.reset()
            for (p in allumees) {
                p.forme.forEachIndexed { i, (x, y) ->
                    val px = r.left + x / 100f * l; val py = r.top + y / 100f * h
                    if (i == 0) chemin.moveTo(px, py) else chemin.lineTo(px, py)
                }
                chemin.close()
            }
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
        dessinerEtiquettes(c, zone, r, vue, texte, k, alpha, grise)
    }

    private class Etiquette(val p: PlanLieu.Piece, val nom: String, val valeur: String, val boite: PlanLieu.Boite, val taille: Float, val lampe: Boolean, val ecran: Boolean)
    private var etiquettes: List<Etiquette> = emptyList()
    private var etiquettesPour: List<Any> = emptyList()

    private fun placer(zone: RectF, r: RectF, vue: PlanLieu.Vue, texte: Float, grise: Boolean): List<Etiquette> {
        val placees = vue.pieces.filter { it.x != null && it.y != null }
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
            if (PlanLieu.ecarter(l.map { it.boite }, zone.left, zone.top, zone.right, zone.bottom, texte * 0.15f) || !avecNom) return l
        }
        return emptyList()
    }

    private fun dessinerEtiquettes(c: Canvas, zone: RectF, r: RectF, vue: PlanLieu.Vue, texte: Float, k: Couleurs, alpha: Float, grise: Boolean) {
        val pour = listOf<Any>(vue, zone.left, zone.top, zone.right, zone.bottom, texte, grise)
        if (pour != etiquettesPour) { etiquettes = placer(zone, r, vue, texte, grise); etiquettesPour = pour }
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

    private companion object {
        const val OPAQUE = 0xFF000000.toInt()
        const val AMBRE = 0xFFFFC25C.toInt()
        const val PAGE_MS = 8000L
    }
}
