// SPDX-License-Identifier: MIT
package org.soprez.vision

import android.content.Context
import android.graphics.RectF
import android.widget.FrameLayout

/**
 * 1.106.0 (l'auteur : « les caméras, il faut les voir en direct ») : la vidéo d'une caméra dans une tuile de l'accueil
 * de la télé. Le lecteur est celui de l'écran de veille ([CamerasCouche] : flux HLS donné par Home Assistant, sans
 * identifiants de caméra) ; tant que la première image n'est pas là, la tuile montre l'image du moment posée dessous.
 * Le flux ne tourne que si la tuile se voit : il se ferme quand une appli passe devant, quand l'écran de veille s'ouvre
 * ou quand la tuile quitte l'écran, et se rouvre au retour.
 */
class CameraDirecte(ctx: Context, rayon: Float) : FrameLayout(ctx) {
    companion object {
        /** 1.120.0 : la tuile qui montre une détection garde pour elle le seul décodeur de la télé ; les autres rendent le leur. */
        var prioritaire: CameraDirecte? = null
    }

    private val couche = CamerasCouche(ctx).apply { this.rayon = rayon }
    private var ouvert = false

    /** La caméra montrée (entité Home Assistant) ; en changer ferme l'ancien flux. */
    var camera: String = ""
        set(v) {
            if (field == v) return
            field = v
            couche.garderSeulement(emptySet())
            poser()
        }

    init { addView(couche, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT)) }

    /** Vrai une fois la vidéo affichée (l'image du dessous n'est plus utile). */
    /** Le format (largeur / hauteur) de la vidéo, une fois connu. */
    fun format(): Float? = if (camera.isEmpty()) null else couche.format(camera)

    fun enDirect(): Boolean = camera.isNotEmpty() && couche.enDirect(camera)

    // Le lecteur ne rend la vidéo visible qu'une fois la première image reçue : on la repose toutes les demi-secondes.
    private val suivre = object : Runnable {
        override fun run() {
            val voir = isAttachedToWindow && windowVisibility == VISIBLE && !Veille.ouverte() && (prioritaire == null || prioritaire === this@CameraDirecte)
            if (voir != ouvert) { ouvert = voir; if (!voir) couche.cacher() }
            poser()
            if (isAttachedToWindow) postDelayed(this, 500)
        }
    }

    private fun poser() {
        if (!ouvert || camera.isEmpty() || width == 0 || height == 0) return
        couche.montrer(listOf(camera to RectF(0f, 0f, width.toFloat(), height.toFloat())), 1f)
    }

    override fun onAttachedToWindow() { super.onAttachedToWindow(); removeCallbacks(suivre); post(suivre) }

    /** Vrai pendant un [deplacer] : le flux reste ouvert (pas de nouvelle connexion). */
    private var deplacement = false

    /**
     * 1.106.0 (l'auteur : « la vue en direct met beaucoup de temps » en plein écran) : passe la vidéo dans un autre parent
     * (la tuile ↔ le plein écran) sans fermer le flux déjà ouvert.
     */
    fun deplacer(vers: android.view.ViewGroup, index: Int, lp: android.view.ViewGroup.LayoutParams) {
        deplacement = true
        try { (parent as? android.view.ViewGroup)?.removeView(this); vers.addView(this, index, lp) } finally { deplacement = false }
    }

    override fun onDetachedFromWindow() {
        if (deplacement) { removeCallbacks(suivre); super.onDetachedFromWindow(); return }
        removeCallbacks(suivre)
        ouvert = false
        couche.cacher()
        super.onDetachedFromWindow()
    }

    override fun onWindowVisibilityChanged(visibility: Int) {
        super.onWindowVisibilityChanged(visibility)
        if (visibility != VISIBLE && ouvert) { ouvert = false; couche.cacher() }
    }

    override fun onSizeChanged(w: Int, h: Int, ow: Int, oh: Int) { super.onSizeChanged(w, h, ow, oh); poser() }
}
