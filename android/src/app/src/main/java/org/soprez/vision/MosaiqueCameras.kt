// SPDX-License-Identifier: MIT
package org.soprez.vision

import android.content.Context
import android.view.ViewGroup

/**
 * 1.106.0 (l'auteur : « j'ai des caméras horizontales et des caméras verticales, il faut une mosaïque qui prend en charge
 * toutes ces caméras ») : les cases des caméras, chacune à son vrai format (largeur / hauteur de son image), sans rien
 * rogner ni déformer. Deux cases par ligne, à la même hauteur, qui remplissent la largeur ; une case seule sur sa ligne
 * prend la largeur, sans dépasser [hauteurMaxSeule] fois la largeur (centrée).
 */
class MosaiqueCameras(ctx: Context, private val ecart: Int) : ViewGroup(ctx) {
    /** Le format de chaque case (largeur / hauteur), dans l'ordre des enfants ; 16:9 tant qu'il n'est pas connu. */
    val formats = ArrayList<Float>()

    fun format(i: Int): Float = formats.getOrNull(i)?.takeIf { it > 0.1f } ?: (16f / 9f)

    fun poserFormat(i: Int, f: Float) {
        while (formats.size <= i) formats.add(0f)
        if (kotlin.math.abs(formats[i] - f) < 0.01f) return
        formats[i] = f
        requestLayout()
    }

    private var rects = emptyList<IntArray>()

    override fun onMeasure(l: Int, h: Int) {
        val largeur = MeasureSpec.getSize(l)
        val formatsVus = (0 until childCount).map { format(it) }
        rects = Disposition.placer(formatsVus, largeur, ecart)
        // Plus haute que la place donnée : la mosaïque se réduit (même format) et se centre, au lieu de déborder de la tuile.
        val haute = rects.maxOfOrNull { it[1] + it[3] } ?: 0
        val dispo = MeasureSpec.getSize(h)
        if (MeasureSpec.getMode(h) != MeasureSpec.UNSPECIFIED && dispo > 0 && haute > dispo) {
            val w2 = (largeur * dispo.toFloat() / haute).toInt().coerceAtLeast(1)
            val dx = (largeur - w2) / 2
            rects = Disposition.placer(formatsVus, w2, ecart).map { intArrayOf(it[0] + dx, it[1], it[2], it[3]) }
        }
        for (i in 0 until childCount) {
            val r = rects[i]
            getChildAt(i).measure(MeasureSpec.makeMeasureSpec(r[2], MeasureSpec.EXACTLY), MeasureSpec.makeMeasureSpec(r[3], MeasureSpec.EXACTLY))
        }
        setMeasuredDimension(largeur, rects.maxOfOrNull { it[1] + it[3] } ?: 0)
    }

    override fun onLayout(changed: Boolean, g: Int, t: Int, d: Int, b: Int) {
        for (i in 0 until childCount) { val r = rects.getOrNull(i) ?: continue; getChildAt(i).layout(r[0], r[1], r[0] + r[2], r[1] + r[3]) }
    }

    object Disposition {
        const val HAUTEUR_MAX_SEULE = 0.62f

        /** Pur : la place (x, y, largeur, hauteur) de chaque case, par lignes de deux à hauteur égale. */
        fun placer(formats: List<Float>, largeur: Int, ecart: Int): List<IntArray> {
            val sortie = ArrayList<IntArray>()
            var y = 0
            var i = 0
            while (i < formats.size) {
                if (i + 1 < formats.size) {
                    val a = formats[i]; val b = formats[i + 1]
                    val h = ((largeur - ecart) / (a + b)).toInt()
                    val wa = (h * a).toInt()
                    sortie.add(intArrayOf(0, y, wa, h))
                    sortie.add(intArrayOf(wa + ecart, y, largeur - wa - ecart, h))
                    y += h + ecart; i += 2
                } else {
                    val f = formats[i]
                    val h = minOf((largeur / f).toInt(), (largeur * HAUTEUR_MAX_SEULE).toInt())
                    val w = minOf(largeur, (h * f).toInt())
                    sortie.add(intArrayOf((largeur - w) / 2, y, w, h))
                    y += h + ecart; i++
                }
            }
            return sortie
        }
    }

    /** Pur : la case voisine dans une direction (la plus proche dont le centre est de ce côté), ou -1. */
    object Voisin {
        const val GAUCHE = 0; const val DROITE = 1; const val HAUT = 2; const val BAS = 3

        fun trouver(cases: List<IntArray>, depuis: Int, sens: Int): Int {
            val a = cases.getOrNull(depuis) ?: return -1
            val ax = a[0] + a[2] / 2f; val ay = a[1] + a[3] / 2f
            var meilleur = -1; var dist = Float.MAX_VALUE
            cases.forEachIndexed { i, r ->
                if (i == depuis) return@forEachIndexed
                val dx = r[0] + r[2] / 2f - ax; val dy = r[1] + r[3] / 2f - ay
                val ok = when (sens) { GAUCHE -> dx < -1f; DROITE -> dx > 1f; HAUT -> dy < -1f; else -> dy > 1f }
                if (!ok) return@forEachIndexed
                // L'axe de la direction compte, l'écart de côté pèse double (on reste sur sa ligne ou sa colonne).
                val d = if (sens == GAUCHE || sens == DROITE) kotlin.math.abs(dx) + 2 * kotlin.math.abs(dy) else kotlin.math.abs(dy) + 2 * kotlin.math.abs(dx)
                if (d < dist) { dist = d; meilleur = i }
            }
            return meilleur
        }
    }
}
