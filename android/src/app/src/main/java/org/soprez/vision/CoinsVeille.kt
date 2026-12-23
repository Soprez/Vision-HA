// SPDX-License-Identifier: MIT
package org.soprez.vision

import android.graphics.RectF

/**
 * Les coins de la veille, en fractions de l'écran (w × h) et dans la zone sûre (5 %) : la place du logo (l'œil et
 * « Vision », [OptionsVeille.logo]) et ce qui se décale pour lui (la demande en bas à droite, la petite horloge en haut à
 * droite). Pur (essais). 1.114.0 : le bandeau du lecteur et le QR des invités sont partis avec la musique de Vision.
 */
object CoinsVeille {
    const val MARGE = 0.05f

    fun gauche(coin: String) = coin == OptionsVeille.HG || coin == OptionsVeille.BG
    fun haut(coin: String) = coin == OptionsVeille.HG || coin == OptionsVeille.HD

    /** Demi-hauteur de la place du logo (l'œil fait ± 1,7 % de la hauteur, « Vision » descend à + 1,5 %). */
    const val DEMI_LOGO = 0.02f

    /**
     * Le centre de l'œil, DANS la marge ; en bas à gauche par défaut, ailleurs en miroir.
     * 1.93.06 (photo de l'auteur, réglé au ras des bords : « Vision » à moitié coupé par le bas) : l'œil était posé à 95 %
     * de la hauteur, donc à moitié dans la marge, et la veille agrandie à 110 % le sortait de l'écran.
     */
    fun oeil(coin: String, w: Float, h: Float): Pair<Float, Float> {
        val dx = w * MARGE + h * 0.03f
        return (if (gauche(coin)) dx else w - dx) to (if (haut(coin)) h * (MARGE + DEMI_LOGO) else h * (1 - MARGE - DEMI_LOGO))
    }

    /** La place du logo : l'œil et « Vision » à côté, vers l'intérieur de l'écran. */
    fun logo(coin: String, w: Float, h: Float, sortie: RectF) {
        val (cx, cy) = oeil(coin, w, h)
        val demiL = h * 0.03f; val texte = h * 0.13f
        if (gauche(coin)) sortie.set(cx - demiL, cy - h * DEMI_LOGO, cx + demiL + texte, cy + h * DEMI_LOGO)
        else sortie.set(cx - demiL - texte, cy - h * DEMI_LOGO, cx + demiL, cy + h * DEMI_LOGO)
    }

    /** Ce qui occupe [coin] (rectangle à éviter) : le logo, ou null si rien. */
    fun occupant(coin: String, logo: String, w: Float, h: Float): RectF? =
        if (coin == logo) RectF().also { logo(coin, w, h, it) } else null

    /** Le bord droit d'un élément posé à droite (demande en bas, petite horloge en haut), décalé s'il y a un occupant. */
    fun bordDroit(coin: String, logo: String, w: Float, h: Float, defaut: Float): Float =
        occupant(coin, logo, w, h)?.let { minOf(defaut, it.left - w * 0.015f) } ?: defaut
}
