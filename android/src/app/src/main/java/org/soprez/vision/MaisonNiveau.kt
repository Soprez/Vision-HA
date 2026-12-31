// SPDX-License-Identifier: MIT
package org.soprez.vision

import android.content.Context
import android.graphics.Canvas
import android.graphics.RectF
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.widget.Button

/**
 * Un niveau en grand : son image, et une étiquette par pièce que l'on touche ou que l'on choisit à la télécommande. Sans
 * image, ou quand les étiquettes n'y tiennent pas, les pièces se rangent en grille, sur plusieurs pages s'il le faut.
 */
class MaisonNiveau(ctx: Context, private val choisir: (String) -> Unit) : ViewGroup(ctx) {
    private val theme = Ui.themeActif(ctx)
    private val couleurs = theme.run { PlanDessin.Couleurs(fond, encre, encre2, encre3, carte, carteBord, or, pourpre) }
    private val dessin = PlanDessin(ctx, Polices.moyen(ctx), Polices.gras(ctx)) { invalidate() }
    private var niveau: MaisonPage.Niveau? = null
    private var vue: PlanLieu.Vue? = null
    private var choisie = ""
    private var page = 0
    private val image = RectF()
    private val places = HashMap<View, PlanLieu.Boite>()
    private val suite = Ui.boutonSecondaire(ctx, "") { page++; requestLayout() }.apply { tag = "pieces:suite" }

    init { setWillNotDraw(false) }

    fun poser(n: MaisonPage.Niveau, v: PlanLieu.Vue?, piece: String) {
        if (n.id != niveau?.id) page = 0
        val change = n != niveau || piece != choisie || childCount == 0
        niveau = n; vue = v; choisie = piece
        if (change) {
            removeAllViews(); places.clear()
            for (p in n.pieces) addView(bouton(p))
            addView(suite)
            requestLayout()
        }
        invalidate()
    }

    private fun bouton(p: MaisonPage.Piece): Button {
        val t = p.nom + (p.temperature?.let { "\n" + PlanLieu.temperature(it) } ?: "")
        val b = if (p.id == choisie) Ui.boutonPrimaire(context, t) { choisir(p.id) } else Ui.boutonSecondaire(context, t) { choisir(p.id) }
        b.tag = "piece:" + p.id
        b.isSelected = p.id == choisie
        b.contentDescription = listOfNotNull(p.nom, p.temperature?.let { PlanLieu.temperature(it) },
            if (p.allumee) context.getString(R.string.monespace_allume) else null).joinToString(", ")
        if (p.id != choisie) b.background = Ui.fondInteractif(context, if (p.allumee) Palette.melanger(Ui.CARTE_HAUTE, Ui.OR, 0.3f) else Ui.CARTE_HAUTE,
            Palette.melanger(Ui.CARTE_HAUTE, Ui.TEXTE, 0.15f), Ui.dp(context, 14f).toFloat(), bord = if (p.allumee) Ui.OR else Palette.melanger(Ui.CARTE_HAUTE, Ui.TEXTE, 0.28f))
        else b.background = Ui.fondInteractif(context, Ui.OR, Palette.melanger(Ui.OR, Ui.TEXTE, 0.15f), Ui.dp(context, 14f).toFloat(), Ui.TEXTE)
        b.setLineSpacing(0f, 1f)
        return b
    }

    private val pieces: List<Button> get() = (0 until childCount).map { getChildAt(it) }.filter { it !== suite }.map { it as Button }

    private fun tailler(sp: Float, b: Button, mini: Float) {
        b.textSize = sp
        val m = Ui.dp(context, 8f); val v = Ui.dp(context, 4f)
        b.setPadding(m, v, m, v)
        b.minHeight = Ui.dp(context, mini); b.minimumHeight = b.minHeight
    }

    override fun onMeasure(ls: Int, hs: Int) {
        val l = MeasureSpec.getSize(ls); val h = MeasureSpec.getSize(hs)
        setMeasuredDimension(l, h)
        places.clear(); image.setEmpty()
        val n = niveau ?: return
        if (l <= 0 || h <= 0 || n.pieces.isEmpty()) { suite.visibility = GONE; return }
        if (!surImage(n, l, h)) grille(l, h)
        for (i in 0 until childCount) {
            val c = getChildAt(i); val b = places[c]
            c.visibility = if (b == null) GONE else VISIBLE
            if (b != null) c.measure(MeasureSpec.makeMeasureSpec(b.l.toInt(), MeasureSpec.EXACTLY), MeasureSpec.makeMeasureSpec(b.h.toInt(), MeasureSpec.EXACTLY))
        }
    }

    private fun surImage(n: MaisonPage.Niveau, l: Int, h: Int): Boolean {
        val v = vue?.takeIf { it.aImage } ?: return false
        val lieux = v.pieces.filter { it.x != null && it.y != null }.associateBy { it.id }
        // Une pièce sans place sur l'image doit rester accessible : la grille les montre toutes.
        if (n.pieces.any { it.id !in lieux }) return false
        val li = minOf(l.toFloat(), h * v.ratio); val hi = li / v.ratio
        val r = RectF((l - li) / 2, (h - hi) / 2, (l + li) / 2, (h + hi) / 2)
        val libre = MeasureSpec.makeMeasureSpec(0, MeasureSpec.UNSPECIFIED)
        for (sp in listOf(14f, 12.5f, 11f, 10f)) {
            val boites = n.pieces.zip(pieces).map { (p, b) ->
                tailler(sp, b, 34f); b.measure(libre, libre)
                val lieu = lieux.getValue(p.id)
                b to PlanLieu.Boite(b.measuredWidth.toFloat() + 1, b.measuredHeight.toFloat(), r.left + lieu.x!! / 100 * li, r.top + lieu.y!! / 100 * hi)
            }
            if (PlanLieu.ecarter(boites.map { it.second }, 0f, 0f, l.toFloat(), h.toFloat(), Ui.dp(context, 4f).toFloat())) {
                places.putAll(boites); image.set(r)
                return true
            }
        }
        return false
    }

    private fun grille(l: Int, h: Int) {
        val e = Ui.dp(context, 8f); val libre = MeasureSpec.makeMeasureSpec(0, MeasureSpec.UNSPECIFIED)
        val tous = pieces
        tous.forEach { tailler(14f, it, Ui.CIBLE_MIN); it.measure(libre, libre) }
        // Le plus long nom peut passer sur deux lignes : la moitié de sa largeur suffit.
        val large = maxOf(tous.maxOf { it.measuredWidth } * 0.62f, Ui.dp(context, 96f).toFloat()).coerceAtMost(l.toFloat())
        val col = ((l + e) / (large + e)).toInt().coerceIn(1, 6)
        val lc = (l - e * (col - 1)) / col
        val hc = tous.maxOf { it.measure(MeasureSpec.makeMeasureSpec(lc, MeasureSpec.EXACTLY), libre); it.measuredHeight }
        val lignes = ((h + e) / (hc + e)).coerceAtLeast(1)
        val parPage = if (tous.size <= col * lignes) tous.size else (col * lignes - 1).coerceAtLeast(1)
        val pages = (tous.size + parPage - 1) / parPage
        page %= pages
        val vus: List<View> = tous.drop(page * parPage).take(parPage) + if (pages > 1) listOf(suite) else emptyList()
        if (pages > 1) { suite.text = "${page + 1} / $pages  ▶"; suite.contentDescription = context.getString(R.string.maison_page_suivante) }
        val haut = (h - ((vus.size + col - 1) / col) * (hc + e) + e).coerceAtLeast(0) / 2f
        vus.forEachIndexed { i, v ->
            places[v] = PlanLieu.Boite(lc.toFloat(), hc.toFloat(), 0f, 0f).apply { x = (i % col) * (lc + e).toFloat(); y = haut + (i / col) * (hc + e) }
        }
    }

    override fun onLayout(change: Boolean, g: Int, t: Int, d: Int, b: Int) {
        for ((v, p) in places) v.layout(p.x.toInt(), p.y.toInt(), p.x.toInt() + p.l.toInt(), p.y.toInt() + p.h.toInt())
    }

    override fun onDraw(c: Canvas) {
        super.onDraw(c)
        val v = vue ?: return
        if (!image.isEmpty) dessin.dessinerNiveau(c, image, v, couleurs, choisie)
    }

    /** Un doigt n'importe où dans la pièce la choisit, pas seulement sur son étiquette. */
    @android.annotation.SuppressLint("ClickableViewAccessibility")
    override fun onTouchEvent(e: MotionEvent): Boolean {
        val v = vue
        if (v == null || image.isEmpty) return super.onTouchEvent(e)
        if (e.action == MotionEvent.ACTION_UP) {
            val x = (e.x - image.left) / image.width() * 100; val y = (e.y - image.top) / image.height() * 100
            v.pieces.firstOrNull { PlanLieu.contient(it, x, y) }?.let { choisir(it.id) }
        }
        return true
    }

    override fun onDetachedFromWindow() { dessin.vider(); super.onDetachedFromWindow() }
}
