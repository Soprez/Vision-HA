// SPDX-License-Identifier: MIT
package org.soprez.vision

import android.content.Context
import android.view.View
import android.widget.FrameLayout

/**
 * 1.93.06.1 (l'auteur, télé du salon en disposition verticale : la consigne posée sous l'horloge et le chauffage avait ses
 * − et + sous le bord de l'écran au repos) : une zone de widgets de côté qui tient TOUJOURS dans sa hauteur.
 *
 * Son contenu (la colonne des cartes) est mesuré à sa taille naturelle. S'il dépasse la hauteur de la zone, il est réduit
 * d'un seul tenant (même échelle pour toutes les cartes, centré en largeur) : rien n'est coupé, rien ne défile. S'il
 * tient, il reste à sa taille, centré en hauteur, comme avant.
 */
class ZoneAjustee(ctx: Context,
                  /**
                   * 1.106.0 (l'auteur, photo de la télé : « on a de la marge, on peut vraiment élargir » ; « les tuiles doivent être
                   * dans une zone slidable ») : le contenu garde sa taille et DÉFILE en hauteur, en suivant le focus, au lieu
                   * d'être réduit d'un bloc (les tuiles devenaient minuscules dès qu'une caméra était posée).
                   */
                  private val defiler: Boolean = false) : FrameLayout(ctx) {
    /** L'échelle appliquée au contenu (1 : à sa taille). */
    var echelle = 1f
        private set
    /** En défilement : de combien le contenu est remonté (px). */
    private var decalage = 0f
    /** Pour les essais : le décalage visé (px). */
    internal val decalageVise: Float get() = decalage

    init { clipChildren = defiler; clipToPadding = defiler }

    override fun onMeasure(largeurSpec: Int, hauteurSpec: Int) {
        val largeur = MeasureSpec.getSize(largeurSpec)
        val enfant = if (childCount > 0) getChildAt(0) else null
        if (enfant == null) { super.onMeasure(largeurSpec, hauteurSpec); return }
        enfant.measure(MeasureSpec.makeMeasureSpec(largeur, MeasureSpec.EXACTLY), MeasureSpec.makeMeasureSpec(0, MeasureSpec.UNSPECIFIED))
        val hauteur = if (MeasureSpec.getMode(hauteurSpec) == MeasureSpec.UNSPECIFIED) enfant.measuredHeight else MeasureSpec.getSize(hauteurSpec)
        echelle = if (defiler) 1f else facteur(enfant.measuredHeight, hauteur)
        setMeasuredDimension(largeur, hauteur)
    }

    override fun onLayout(change: Boolean, gauche: Int, haut: Int, droite: Int, bas: Int) {
        val enfant = if (childCount > 0) getChildAt(0) else return
        val l = droite - gauche; val h = bas - haut
        enfant.layout(0, 0, l, enfant.measuredHeight)
        enfant.pivotX = l / 2f; enfant.pivotY = 0f
        enfant.scaleX = echelle; enfant.scaleY = echelle
        if (defiler) {
            decalage = decalage.coerceIn(0f, maxOf(0f, (enfant.measuredHeight - h).toFloat()))
            enfant.translationY = if (enfant.measuredHeight <= h) position(enfant.measuredHeight, h, 1f) else -decalage
            return
        }
        enfant.translationY = position(enfant.measuredHeight, h, echelle)
    }

    /** En défilement : le focus qui entre dans une tuile la fait venir à l'écran. */
    override fun requestChildFocus(child: View?, focused: View?) {
        super.requestChildFocus(child, focused)
        if (defiler && focused != null) montrer(focused)
    }

    /** En défilement : fait défiler doucement pour que [v] (dans le contenu) soit entièrement visible, avec une marge. */
    fun montrer(v: View) {
        val enfant = if (childCount > 0) getChildAt(0) else return
        if (!defiler || height <= 0 || enfant.measuredHeight <= height) return
        // 1.126.0 (télé du salon) : un focus dans une liste qui défile elle-même (la colonne des applis) montre la liste
        // entière, pas la ligne : la liste fait venir sa ligne ; avant, une appli du bas faisait défiler toute la page.
        var cible = v; var y: View? = v.parent as? View
        while (y != null && y !== enfant) { if (y is android.widget.ScrollView) cible = y; y = y.parent as? View }
        var haut = 0; var x: View? = cible
        while (x != null && x !== enfant) { haut += x.top; x = x.parent as? View }
        if (x == null) return
        val marge = height * 0.06f
        val bas = haut + minOf(cible.height, height)
        var d = decalage
        if (haut - d < marge) d = haut - marge
        if (bas - d > height - marge) d = bas - (height - marge)
        d = d.coerceIn(0f, (enfant.measuredHeight - height).toFloat())
        if (d == decalage) return
        decalage = d
        enfant.animate().translationY(-d).setDuration(Anim.duree(260, Anim.actif(context))).setInterpolator(Anim.interpolateurEntree).start()
    }

    companion object {
        /** Pur : l'échelle qui fait tenir [contenu] px dans [dispo] px (jamais d'agrandissement). */
        fun facteur(contenu: Int, dispo: Int): Float =
            if (contenu <= 0 || dispo <= 0 || contenu <= dispo) 1f else dispo.toFloat() / contenu

        /** Pur : le haut du contenu réduit, centré dans la zone. */
        fun position(contenu: Int, dispo: Int, echelle: Float): Float = ((dispo - contenu * echelle) / 2f).coerceAtLeast(0f)
    }
}
