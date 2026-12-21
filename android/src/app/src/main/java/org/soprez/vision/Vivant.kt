// SPDX-License-Identifier: MIT
package org.soprez.vision

import android.animation.ValueAnimator
import android.content.Context
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.Path
import android.os.SystemClock
import android.view.View
import kotlin.math.sin

/**
 * 1.105.0 (l'auteur : « rendre l'accueil plus dynamique, même un peu vivant ») : les petites animations de l'accueil.
 * Toutes s'arrêtent quand les animations sont coupées sur l'appareil ([Anim.actif]) et quand la vue quitte l'écran
 * (aucun animateur ne tourne pour une vue détachée).
 */
object Vivant {
    /** Une pulsation douce et sans fin (échelle 1 ↔ [ampleur]), pour attirer l'œil sur ce qui attend une réponse. */
    fun pulser(v: View, ampleur: Float = 1.08f, dureeMs: Long = 1400L) {
        if (!Anim.actif(v.context)) return
        var a: ValueAnimator? = null
        fun demarrer() {
            if (a != null) return
            a = ValueAnimator.ofFloat(0f, 1f).apply {
                duration = dureeMs; repeatCount = ValueAnimator.INFINITE; repeatMode = ValueAnimator.REVERSE
                addUpdateListener { x -> val f = 1f + (ampleur - 1f) * (x.animatedValue as Float); v.scaleX = f; v.scaleY = f }
                start()
            }
        }
        fun arreter() { a?.cancel(); a = null; v.scaleX = 1f; v.scaleY = 1f }
        v.addOnAttachStateChangeListener(object : View.OnAttachStateChangeListener {
            override fun onViewAttachedToWindow(x: View) = demarrer()
            override fun onViewDetachedFromWindow(x: View) = arreter()
        })
        if (v.isAttachedToWindow) demarrer()
    }

    /** L'arrivée d'une tuile : elle monte un peu et apparaît, [rang] fois [pasMs] après les autres. */
    fun entree(v: View, rang: Int, pasMs: Long = 60L) {
        if (!Anim.actif(v.context)) return
        val dy = v.resources.displayMetrics.density * 18f
        v.alpha = 0f; v.translationY = dy; v.scaleX = 0.97f; v.scaleY = 0.97f
        v.animate().alpha(1f).translationY(0f).scaleX(1f).scaleY(1f).setStartDelay(rang * pasMs).setDuration(520L)
            .setInterpolator(Anim.interpolateurEntree).start()
    }

    /** Des barres qui poussent depuis leur pied (fioul, pluie…), l'une après l'autre. */
    fun pousser(barres: List<View>) {
        barres.forEachIndexed { i, b ->
            if (!Anim.actif(b.context)) return
            b.addOnLayoutChangeListener(object : View.OnLayoutChangeListener {
                override fun onLayoutChange(x: View, l: Int, t: Int, r: Int, bo: Int, ol: Int, ot: Int, oR: Int, ob: Int) {
                    x.removeOnLayoutChangeListener(this)
                    x.pivotY = x.height.toFloat(); x.scaleY = 0f
                    x.animate().scaleY(1f).setStartDelay(200L + i * 70L).setDuration(600L).setInterpolator(Anim.interpolateurEntree).start()
                }
            })
        }
    }
}

/**
 * 1.105.0 : la flamme du chauffage, qui danse quand le brûleur tourne (dessinée, sans image : elle prend la couleur
 * voulue et toute taille). Immobile si les animations sont coupées.
 */
class FlammeVue(ctx: Context, private val couleur: Int, private val coeur: Int) : View(ctx) {
    private val p = Paint(Paint.ANTI_ALIAS_FLAG)
    private val chemin = Path()
    private val vivante = Anim.actif(ctx)

    override fun onDraw(c: Canvas) {
        val w = width.toFloat(); val h = height.toFloat()
        val t = if (vivante) SystemClock.uptimeMillis() / 1000f else 0f
        // Un léger battement : la hauteur et l'inclinaison varient doucement.
        val sx = 1f + 0.05f * sin(t * 7.3f); val sy = 1f + 0.07f * sin(t * 9.1f + 1f); val pen = 0.06f * sin(t * 5.2f)
        c.save()
        c.scale(sx, sy, w / 2f, h)
        c.skew(pen, 0f)
        c.translate(-pen * h * 0.5f, 0f)
        p.color = couleur
        flamme(c, w / 2f, h, w * 0.46f, h * 0.96f)
        p.color = coeur
        flamme(c, w / 2f, h, w * 0.24f, h * 0.52f)
        c.restore()
        if (vivante && isAttachedToWindow) postInvalidateDelayed(40L)
    }

    private fun flamme(c: Canvas, cx: Float, bas: Float, demiL: Float, haut: Float) {
        chemin.reset()
        chemin.moveTo(cx, bas - haut)
        chemin.cubicTo(cx + demiL * 0.4f, bas - haut * 0.62f, cx + demiL * 1.1f, bas - haut * 0.45f, cx + demiL, bas - haut * 0.2f)
        chemin.cubicTo(cx + demiL * 0.95f, bas + haut * 0.02f, cx - demiL * 0.95f, bas + haut * 0.02f, cx - demiL, bas - haut * 0.2f)
        chemin.cubicTo(cx - demiL * 1.05f, bas - haut * 0.42f, cx - demiL * 0.5f, bas - haut * 0.55f, cx, bas - haut)
        chemin.close()
        c.drawPath(chemin, p)
    }

    override fun onAttachedToWindow() { super.onAttachedToWindow(); invalidate() }
}
