// SPDX-License-Identifier: MIT
package org.soprez.vision

import android.animation.ValueAnimator
import android.content.Context
import android.graphics.Canvas
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.Path
import android.graphics.Shader
import android.view.View

/**
 * 1.106.0 (l'auteur : « je peux toujours pas choisir le type de graphique ») : la forme des widgets Vision de l'accueil
 * télé, choisie au menu de la tuile (Forme). Une préférence par widget, « forme_<code> » ; la première forme de la liste
 * est celle par défaut, donc un widget sans choix garde son allure d'avant.
 */
object FormesVision {
    const val BARRES = "barres"
    const val COURBE = "courbe"

    /** Les formes possibles pour le widget [code] (une seule = pas de choix). */
    fun formes(code: String): List<String> = when (code) {
        "fioul" -> listOf(BARRES, COURBE)
        else -> emptyList()
    }

    fun forme(ctx: Context, code: String): String {
        val l = formes(code)
        val f = DispositionAccueil.p(ctx).getString("forme_$code", null)
        return if (f != null && f in l) f else l.firstOrNull() ?: ""
    }

    fun poser(ctx: Context, code: String, f: String) { DispositionAccueil.p(ctx).edit().putString("forme_$code", f).apply(); Local.toucher() }

    fun nom(ctx: Context, f: String): String = when (f) {
        BARRES -> ctx.getString(R.string.accueil_forme_vision_barres)
        COURBE -> ctx.getString(R.string.accueil_forme_vision_courbe)
        else -> f
    }
}

/** Une petite courbe (ligne, aire en dégradé, point sur la dernière valeur), qui se trace à l'arrivée si les animations sont permises. */
class CourbeMini(ctx: Context, private val valeurs: List<Float>, private val couleur: Int, private val couleurAire: Int) : View(ctx) {
    private val trait = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE; strokeWidth = resources.displayMetrics.density * 2f; color = couleur; strokeJoin = Paint.Join.ROUND; strokeCap = Paint.Cap.ROUND }
    private val aire = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.FILL }
    private val point = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = couleur }
    private var progres = if (Anim.actif(ctx)) 0f else 1f

    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        if (progres < 1f) ValueAnimator.ofFloat(0f, 1f).apply { duration = 900L; addUpdateListener { progres = it.animatedValue as Float; invalidate() }; start() }
    }

    override fun onDraw(c: Canvas) {
        if (valeurs.isEmpty() || width == 0) return
        val d = resources.displayMetrics.density
        val marge = 4f * d
        val max = (valeurs.maxOrNull() ?: 1f).coerceAtLeast(0.001f)
        val min = minOf(0f, valeurs.minOrNull() ?: 0f)
        val h = height - 2 * marge
        fun x(i: Int) = if (valeurs.size == 1) width / 2f else marge + (width - 2 * marge) * i / (valeurs.size - 1)
        fun y(v: Float) = marge + h - h * (v - min) / (max - min)
        val ligne = Path(); val fond = Path()
        valeurs.forEachIndexed { i, v -> if (i == 0) { ligne.moveTo(x(i), y(v)); fond.moveTo(x(i), height.toFloat()); fond.lineTo(x(i), y(v)) } else { ligne.lineTo(x(i), y(v)); fond.lineTo(x(i), y(v)) } }
        fond.lineTo(x(valeurs.size - 1), height.toFloat()); fond.close()
        c.save()
        c.clipRect(0f, 0f, width * progres + marge, height.toFloat())
        aire.shader = LinearGradient(0f, 0f, 0f, height.toFloat(), (couleurAire and 0x00FFFFFF) or 0x66000000, couleurAire and 0x00FFFFFF, Shader.TileMode.CLAMP)
        c.drawPath(fond, aire)
        c.drawPath(ligne, trait)
        c.restore()
        if (progres >= 1f) c.drawCircle(x(valeurs.size - 1), y(valeurs.last()), 3.5f * d, point)
    }
}
