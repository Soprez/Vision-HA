// SPDX-License-Identifier: MIT
package org.soprez.vision

import android.content.Context
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.RectF
import android.view.View
import android.view.ViewGroup
import kotlin.math.ceil

/**
 * 1.105.0 (l'auteur, accueil de la télé : « la taille des widgets doit être calculée pile poil », « 2 ou 3 colonnes de
 * widgets ») : la partie pure de la grille des zones de widgets de la télé, essayée en JUnit (GrilleCalculTest).
 *
 * La zone est découpée en [pistes] pistes (chaque colonne de widgets en deux : 4 pistes pour 2 colonnes, 6 pour 3) et
 * en rangées d'un [pas] fixe (hauteur d'une rangée + écart). Un widget occupe une largeur en pistes et une hauteur en
 * rangées : la plus petite qui contient son contenu, ou plus si on l'a agrandi. Jamais moins que son contenu.
 */
object GrilleCalcul {
    data class Case(val x: Int, val y: Int, val w: Int, val h: Int) { val bas get() = y + h }

    /** Les rangées qu'il faut pour [contenuPx] (au moins une) : la hauteur du contenu, arrondie à la rangée au-dessus. */
    fun rangees(contenuPx: Int, pas: Int, ecart: Int): Int =
        if (pas <= 0) 1 else maxOf(1, ceil((contenuPx + ecart).toDouble() / pas).toInt())

    /** La hauteur en pixels de [n] rangées (l'écart du bas n'appartient pas au widget). */
    fun hauteurPx(n: Int, pas: Int, ecart: Int): Int = maxOf(0, n * pas - ecart)

    /** La largeur en pixels de [n] pistes dans une zone de [largeur] px découpée en [pistes] pistes séparées de [ecart]. */
    fun largeurPx(n: Int, largeur: Int, pistes: Int, ecart: Int): Int {
        val p = maxOf(1, pistes)
        val piste = (largeur - (p - 1) * ecart).toFloat() / p
        return Math.round(n.coerceIn(1, p) * piste + (n.coerceIn(1, p) - 1) * ecart)
    }

    /** Le bord gauche en pixels de la piste [x]. */
    fun gauchePx(x: Int, largeur: Int, pistes: Int, ecart: Int): Int {
        val p = maxOf(1, pistes)
        val piste = (largeur - (p - 1) * ecart).toFloat() / p
        return Math.round(x * (piste + ecart))
    }

    /** La hauteur gardée : celle que l'on a choisie ([choisie], 0 = au contenu), jamais sous le contenu ([minimum]). */
    fun hauteurGardee(choisie: Int, minimum: Int): Int = maxOf(minimum, choisie, 1)

    /** Ce que veut un widget : sa taille (pistes, rangées) et, s'il a été déplacé, sa place (sinon -1 : il se range seul). */
    data class Voulu(val w: Int, val h: Int, val x: Int = -1, val y: Int = -1) { val place get() = x >= 0 && y >= 0 }

    /** Le placement, sans place choisie : chaque widget va à la première place libre (du haut vers le bas, de gauche à droite). */
    fun placer(tailles: List<Pair<Int, Int>>, pistes: Int): List<Case> = placer(tailles.map { Voulu(it.first, it.second) }, pistes, -1)

    /**
     * Le placement (1.105.0, l'auteur : « je les sélectionne et je les déplace ») : le widget [prioritaire] (celui qu'on
     * déplace ou qu'on agrandit) d'abord, à sa place ; puis ceux qui ont une place, de haut en bas : un widget dont la
     * place est prise descend jusqu'à la première rangée libre (il est poussé, jamais recouvert) ; enfin ceux sans place,
     * à la première place libre. Aucun chevauchement.
     */
    fun placer(voulus: List<Voulu>, pistes: Int, prioritaire: Int): List<Case> {
        val p = maxOf(1, pistes)
        val poses = ArrayList<Case>()
        val res = arrayOfNulls<Case>(voulus.size)
        fun libre(c: Case) = poses.none { o -> c.x < o.x + o.w && o.x < c.x + c.w && c.y < o.bas && o.y < c.bas }
        val ordre = voulus.indices.sortedWith(compareBy<Int>({ if (it == prioritaire) 0 else if (voulus[it].place) 1 else 2 },
            { if (it != prioritaire && voulus[it].place) voulus[it].y else 0 }, { if (it != prioritaire && voulus[it].place) voulus[it].x else 0 }, { it }))
        for (i in ordre) {
            val v = voulus[i]
            val w = v.w.coerceIn(1, p); val h = maxOf(1, v.h)
            var c: Case? = null
            if (v.place) {
                val x = v.x.coerceIn(0, p - w); var y = v.y
                while (!libre(Case(x, y, w, h))) y++
                c = Case(x, y, w, h)
            } else {
                var y = 0
                while (c == null) { for (x in 0..(p - w)) { val e = Case(x, y, w, h); if (libre(e)) { c = e; break } }; y++ }
            }
            val fin = c!!
            poses.add(fin); res[i] = fin
        }
        return res.map { it!! }
    }

    /** Déplacer à la télécommande : la place reste dans la grille ([pistes] de large, [maxBas] rangées de haut). */
    fun bornerPlace(x: Int, y: Int, w: Int, h: Int, pistes: Int, maxBas: Int): Pair<Int, Int> =
        x.coerceIn(0, maxOf(0, pistes - w)) to y.coerceIn(0, maxOf(0, maxBas - h))

    /** La hauteur totale (en rangées) d'un placement. */
    fun rangeesTotales(cases: List<Case>): Int = cases.maxOfOrNull { it.bas } ?: 0

    /**
     * Redimensionner à la télécommande : la largeur va de 1 à [pistes] ; la hauteur ne descend pas sous le contenu
     * ([minimum]) et ne dépasse pas le bord de la zone ([maxBas] rangées, mesuré depuis la rangée [y] du widget).
     */
    fun borner(w: Int, h: Int, pistes: Int, minimum: Int, y: Int, maxBas: Int): Pair<Int, Int> {
        val largeur = w.coerceIn(1, maxOf(1, pistes))
        val plafond = maxOf(minimum, maxBas - y)
        return largeur to h.coerceIn(minimum, plafond)
    }

    /** La largeur par défaut (en pistes) d'un widget : une colonne, deux pour l'horloge, le lecteur et les messages. */
    fun largeurDefaut(large: Boolean, pistes: Int): Int = (if (large) 4 else 2).coerceIn(1, maxOf(1, pistes))
}

/**
 * La grille d'une zone de widgets de la télé (1.105.0). Chaque enfant porte un [Lp] : sa largeur en pistes et sa hauteur
 * choisie en rangées (0 = au contenu). La mesure donne d'abord à l'enfant sa largeur, hauteur libre, pour connaître son
 * contenu ; sa hauteur est ce contenu arrondi à la rangée (ou plus, s'il a été agrandi), puis il est mesuré à cette taille
 * exacte : aucun widget ne garde de bande vide sous son contenu.
 */
class GrilleWidgets(ctx: Context, var pistes: Int, val pas: Int, val ecart: Int) : ViewGroup(ctx) {
    class Lp(var pistesW: Int, var rangeesH: Int = 0, var x: Int = -1, var y: Int = -1) : ViewGroup.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT) {
        /** La hauteur du contenu, en rangées (mesurée). */
        var minimum = 1
        /** La hauteur naturelle du contenu, en rangées (mesurée). */
        var naturel = 1
        /**
         * 1.106.0 (l'auteur : « le widget caméra doit pouvoir être plus petit aussi ») : le contenu sait se réduire (images),
         * on peut donc descendre sous sa hauteur naturelle, jusqu'à [MINIMUM_COMPRESSIBLE] rangées.
         */
        var compressible = false
        /** La place du widget après placement. */
        var case = GrilleCalcul.Case(0, 0, 1, 1)
    }

    /** Le widget qu'on déplace ou qu'on redimensionne : un cadre d'or et ses poignées sont dessinés par-dessus ; il est placé en premier. */
    var enRedim: View? = null
        set(v) { field = v; setWillNotDraw(false); requestLayout(); invalidate() }
    /** Vrai pour un déplacement (cadre seul), faux pour un redimensionnement (cadre et poignées). */
    var deplacement = false

    private val crayon = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE; color = 0xFFF5C542.toInt() }
    private val poignee = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.FILL; color = 0xFFF5C542.toInt() }

    init { clipChildren = false; clipToPadding = false }

    override fun generateDefaultLayoutParams(): ViewGroup.LayoutParams = Lp(2)
    override fun checkLayoutParams(p: ViewGroup.LayoutParams?): Boolean = p is Lp
    override fun generateLayoutParams(p: ViewGroup.LayoutParams?): ViewGroup.LayoutParams = Lp((p as? Lp)?.pistesW ?: 2)

    fun lp(v: View): Lp? = v.layoutParams as? Lp

    companion object { const val MINIMUM_COMPRESSIBLE = 3 }

    override fun onMeasure(largeurSpec: Int, hauteurSpec: Int) {
        val largeur = MeasureSpec.getSize(largeurSpec) - paddingLeft - paddingRight
        val voulus = ArrayList<GrilleCalcul.Voulu>()
        val enfants = (0 until childCount).map { getChildAt(it) }.filter { it.visibility != GONE }
        for (c in enfants) {
            val l = lp(c) ?: continue
            val cw = GrilleCalcul.largeurPx(l.pistesW, largeur, pistes, ecart)
            c.measure(MeasureSpec.makeMeasureSpec(cw, MeasureSpec.EXACTLY), MeasureSpec.makeMeasureSpec(0, MeasureSpec.UNSPECIFIED))
            l.naturel = GrilleCalcul.rangees(c.measuredHeight, pas, ecart)
            l.minimum = if (l.compressible) minOf(l.naturel, MINIMUM_COMPRESSIBLE) else l.naturel
            val h = if (l.rangeesH <= 0) l.naturel else GrilleCalcul.hauteurGardee(l.rangeesH, l.minimum)
            voulus.add(GrilleCalcul.Voulu(l.pistesW.coerceIn(1, pistes), h, l.x, l.y))
        }
        val cases = GrilleCalcul.placer(voulus, pistes, enRedim?.let { enfants.indexOf(it) } ?: -1)
        enfants.forEachIndexed { i, c ->
            val l = lp(c) ?: return@forEachIndexed
            l.case = cases[i]
            c.measure(MeasureSpec.makeMeasureSpec(GrilleCalcul.largeurPx(l.case.w, largeur, pistes, ecart), MeasureSpec.EXACTLY),
                MeasureSpec.makeMeasureSpec(GrilleCalcul.hauteurPx(l.case.h, pas, ecart), MeasureSpec.EXACTLY))
        }
        val h = GrilleCalcul.hauteurPx(GrilleCalcul.rangeesTotales(cases), pas, ecart) + paddingTop + paddingBottom
        setMeasuredDimension(MeasureSpec.getSize(largeurSpec), resolveSize(h, hauteurSpec))
    }

    override fun onLayout(changed: Boolean, l: Int, t: Int, r: Int, b: Int) {
        val largeur = r - l - paddingLeft - paddingRight
        for (i in 0 until childCount) {
            val c = getChildAt(i); if (c.visibility == GONE) continue
            val p = lp(c) ?: continue
            val x = paddingLeft + GrilleCalcul.gauchePx(p.case.x, largeur, pistes, ecart)
            val y = paddingTop + p.case.y * pas
            c.layout(x, y, x + c.measuredWidth, y + c.measuredHeight)
        }
    }

    override fun dispatchDraw(canvas: Canvas) {
        super.dispatchDraw(canvas)
        val v = enRedim ?: return
        if (v.parent !== this) return
        val e = ecart / 3f
        crayon.strokeWidth = maxOf(3f, ecart / 5f)
        val r = RectF(v.left - e, v.top - e, v.right + e, v.bottom + e)
        canvas.drawRoundRect(r, ecart * 1.4f, ecart * 1.4f, crayon)
        if (deplacement) return
        val rp = maxOf(7f, ecart / 2.2f)
        canvas.drawCircle(r.right, r.bottom, rp, poignee)
        canvas.drawCircle(r.centerX(), r.bottom, rp, poignee)
        canvas.drawCircle(r.right, r.centerY(), rp, poignee)
    }
}
