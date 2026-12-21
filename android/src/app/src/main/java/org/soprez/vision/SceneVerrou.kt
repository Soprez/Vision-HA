// SPDX-License-Identifier: MIT
package org.soprez.vision

import android.content.Context
import android.graphics.Canvas
import android.graphics.DashPathEffect
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.Path
import android.graphics.PathMeasure
import android.graphics.RadialGradient
import android.graphics.RectF
import android.graphics.Shader
import android.graphics.Typeface
import android.os.SystemClock
import android.view.View
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.sin

/**
 * 1.101.0 : la scène animée de l'écran de blocage, derrière le texte, pour les thèmes jeux, sports et sciences et pour
 * Code (pluie de chiffres). Même décor que sur le PC (1280 x 720, mêmes durées), dessiné au fil du temps sur un Canvas.
 * Léger : au plus [FondLecteur.cadence] images par seconde (moins sur un appareil modeste ou une vieille télé, et moins
 * encore si l'appareil ne suit pas), rien quand la vue est cachée, une image fixe quand les animations sont coupées.
 * Un voile de la couleur du fond passe par-dessus : le texte de l'écran reste net.
 */
class SceneVerrou(ctx: Context, private val th: Theme, private val scene: String, tele: Boolean) : View(ctx) {
    private val profil = ProfilFond(tele, FondLecteurVue.modeste(ctx), android.os.Build.VERSION.SDK_INT <= 28)
    private val vif get() = profil.niveau == 0
    private val p = Paint(Paint.ANTI_ALIAS_FLAG)
    private val chemin = Path()
    private val rect = RectF()
    private val depart = SystemClock.uptimeMillis()
    private val suivante = Runnable { invalidate() }
    private var visible = true
    private var dernier = 0L
    private var programmee = false
    private val or = th.or
    private val tx = th.encre
    private val fond = th.fond
    private val densite = ctx.resources.displayMetrics.density

    // Chemins fixes, préparés une fois (le décor est en coordonnées 1280 x 720).
    private val chemins = HashMap<String, Path>()
    private val mesures = HashMap<String, PathMeasure>()

    private fun cheminDe(cle: String, fabrique: Path.() -> Unit): Path = chemins.getOrPut(cle) { Path().apply(fabrique) }
    private fun mesureDe(cle: String, fabrique: Path.() -> Unit): PathMeasure =
        mesures.getOrPut(cle) { PathMeasure(cheminDe(cle, fabrique), false) }

    @android.annotation.TargetApi(24)
    override fun onVisibilityAggregated(isVisible: Boolean) {
        super.onVisibilityAggregated(isVisible)
        visible = isVisible
        if (isVisible) invalidate()
    }

    override fun onDetachedFromWindow() {
        super.onDetachedFromWindow()
        removeCallbacks(suivante)
    }

    override fun onDraw(c: Canvas) {
        val w = width.toFloat(); val h = height.toFloat()
        if (w <= 0f || h <= 0f) return
        val anime = Anim.actif(context)
        val maintenant = SystemClock.uptimeMillis()
        val t = if (anime) ((maintenant - depart) % 21_600_000L) / 1000f else 4f
        if (programmee && dernier > 0L && profil.noter(maintenant - dernier))
            Journal.i("Vision", "Scène du blocage : profil ${profil.niveau}")
        if (scene == "code") code(c, w, h, t)
        else {
            val e = ScenesVerrou.echelle(w, h)
            c.save()
            c.translate(ScenesVerrou.decalage(w, ScenesVerrou.LARGEUR, e), ScenesVerrou.decalage(h, ScenesVerrou.HAUTEUR, e))
            c.scale(e, e)
            when (scene) {
                "jungle" -> jungle(c, t)
                "cavale" -> cavale(c, t)
                "parcours" -> parcours(c, t)
                "protocole" -> protocole(c, t)
                "tribune" -> tribune(c, t)
                "fairway" -> fairway(c, t)
                "parquet" -> parquet(c, t)
                "tapis" -> tapis(c, t)
                "ardoise" -> ardoise(c, t)
                "quadrille" -> quadrille(c, t)
                "eprouvette" -> eprouvette(c, t)
                "silicium" -> silicium(c, t)
            }
            c.restore()
        }
        // Le voile : la scène reste un décor, le texte passe devant.
        c.drawColor(a(fond, if (th.sombre) 0x60 else 0x50))
        dernier = maintenant
        programmee = anime && visible && isAttachedToWindow
        if (programmee) {
            removeCallbacks(suivante)
            postDelayed(suivante, (1000L / profil.cadence() - (SystemClock.uptimeMillis() - maintenant)).coerceAtLeast(4L))
        }
    }

    // ------------------------------------------------------------------ outils

    private fun a(c: Int, alpha: Int): Int = (alpha.coerceIn(0, 255) shl 24) or (c and 0xFFFFFF)

    private fun plein(c: Int, alpha: Int = 0xFF): Paint {
        p.reset(); p.isAntiAlias = true; p.style = Paint.Style.FILL; p.color = a(c, alpha); return p
    }

    private fun trait(c: Int, alpha: Int, epaisseur: Float, tirets: FloatArray? = null, phase: Float = 0f): Paint {
        p.reset(); p.isAntiAlias = true; p.style = Paint.Style.STROKE; p.strokeWidth = epaisseur
        p.strokeCap = Paint.Cap.ROUND; p.strokeJoin = Paint.Join.ROUND; p.color = a(c, alpha)
        if (tirets != null) p.pathEffect = DashPathEffect(tirets, phase)
        return p
    }

    private fun lueur(c: Canvas, x: Float, y: Float, r: Float, coul: Int, alpha: Int) {
        p.reset(); p.isAntiAlias = true
        p.shader = RadialGradient(x, y, r, intArrayOf(a(coul, alpha), a(coul, 0)), floatArrayOf(0f, 1f), Shader.TileMode.CLAMP)
        c.drawCircle(x, y, r, p)
        p.shader = null
    }

    /** Le point d'un chemin à la part [k] (0..1). */
    private val pos = FloatArray(2)
    private fun surChemin(m: PathMeasure, k: Float): FloatArray { m.getPosTan(m.length * k.coerceIn(0f, 1f), pos, null); return pos }

    private fun texte(c: Canvas, s: String, x: Float, y: Float, taille: Float, coul: Int, alpha: Int) {
        plein(coul, alpha); p.textSize = taille; p.typeface = Typeface.SERIF
        c.drawText(s, x, y + taille, p)
    }

    // ------------------------------------------------------------------ jeux

    private fun jungle(c: Canvas, t: Float) {
        lueur(c, 1000f, 140f, 520f, or, 0x1A)
        val xs = floatArrayOf(90f, 210f, 330f, 950f, 1080f, 1200f)
        for (v in 0 until 6) {
            val long = 300f + (v * 97) % 260
            val angle = ScenesVerrou.vaEtVient(t, -3f - v % 2, 3f + v % 3, 3f + v * 0.3f, v * 0.4f)
            c.save(); c.rotate(angle, xs[v], -10f)
            chemin.reset(); chemin.moveTo(xs[v], 0f)
            chemin.cubicTo(xs[v] + 30f, long * 0.35f, xs[v] - 30f, long * 0.7f, xs[v] + 10f, long)
            c.drawPath(chemin, trait(or, 0x52, 3f))
            for (f in 1 until 5) {
                val y = long * f / 5f; val sens = if (f % 2 == 1) 1f else -1f
                c.save(); c.translate(xs[v] + 6f * sens, y); c.rotate(40f * sens)
                rect.set(-18f, -7f, 18f, 7f); c.drawOval(rect, plein(or, 0x48)); c.restore()
            }
            c.restore()
        }
        if (vif) for (i in 0 until 9) {
            val du = 12f + (i % 4) * 2
            val y = -30f + 790f * ScenesVerrou.cycle(t, du, i * 1.6f)
            val x = ((i * 151) % 1280) + ScenesVerrou.vaEtVient(t, -40f, 40f, 2f + i % 2)
            c.save(); c.translate(x, y); c.rotate(360f * ScenesVerrou.cycle(t, 2.5f + i % 3))
            rect.set(-12f, -5f, 12f, 5f); c.drawOval(rect, plein(or, 0x5A)); c.restore()
        }
        c.drawLine(0f, 712f, 1280f, 712f, trait(or, 0x33, 2f))
        val k = ScenesVerrou.cycle(t, 14f)
        c.save(); c.translate(-160f + 1600f * k, 676f); c.rotate(2620f * k)
        c.drawCircle(0f, 0f, 33f, trait(or, 0x8C, 4f))
        c.drawLine(-33f, 0f, 33f, 0f, trait(or, 0x66, 3f)); c.drawLine(0f, -33f, 0f, 33f, p)
        c.restore()
    }

    private val villes = HashMap<Int, List<FloatArray>>()
    /** Des immeubles (x, largeur, hauteur) sur [largeur] px, toujours les mêmes pour une [graine]. */
    private fun immeubles(graine: Int, largeur: Float, hMax: Float): List<FloatArray> = villes.getOrPut(graine) {
        val l = ArrayList<FloatArray>(); var x = 0f; var i = 0
        while (x < largeur) {
            val lg = 40f + 70f * ScenesVerrou.hasard(i, graine)
            val ht = hMax * (0.35f + 0.65f * ScenesVerrou.hasard(i, graine + 1))
            l.add(floatArrayOf(x, lg, ht)); x += lg + 4f; i++
        }
        l
    }

    private fun cavale(c: Canvas, t: Float) {
        p.reset(); p.isAntiAlias = true
        p.shader = LinearGradient(0f, 0f, 0f, 720f, a(or, 0), a(or, 0x29), Shader.TileMode.CLAMP)
        c.drawRect(0f, 0f, 1280f, 720f, p); p.shader = null
        // Le soleil, rayé de bandes du fond qui descendent.
        c.save()
        chemin.reset(); chemin.addCircle(680f, 330f, 130f, Path.Direction.CW); c.clipPath(chemin)
        p.reset(); p.isAntiAlias = true
        p.shader = LinearGradient(0f, 200f, 0f, 460f, a(or, 0xE6), a(or, 0x40), Shader.TileMode.CLAMP)
        c.drawRect(550f, 200f, 810f, 460f, p); p.shader = null
        val dec = 34f * ScenesVerrou.cycle(t, 2.2f)
        for (i in 0 until 8) {
            val y = 200f + 130f + i * 34f - 34f + dec
            c.drawRect(550f, y, 810f, y + 3f + i * 1.6f, plein(fond))
        }
        c.restore()
        ville(c, t, 7, 560f, 150f, 60f, th.carte)
        ville(c, t, 3, 600f, 220f, 34f, fond)
        c.drawLine(0f, 690f, 1280f, 690f, trait(or, 0x99, 3f, floatArrayOf(13f, 17f), 30f * ScenesVerrou.cycle(t, 0.6f)))
    }

    /** Une rangée d'immeubles qui défile vers la gauche ; la rangée de devant ([graine] 3) a des fenêtres allumées. */
    private fun ville(c: Canvas, t: Float, graine: Int, base: Float, hMax: Float, duree: Float, coul: Int) {
        val bat = immeubles(graine, 1400f, hMax)
        val largeur = bat.last()[0] + bat.last()[1] + 4f
        val x0 = -largeur * ScenesVerrou.cycle(t, duree)
        for (rep in 0..1) for ((n, b) in bat.withIndex()) {
            val x = x0 + rep * largeur + b[0]
            if (x > 1280f || x + b[1] < 0f) continue
            c.drawRect(x, base - b[2], x + b[1], 720f, plein(coul))
            if (graine == 3 && vif && n % 3 == 0) {
                val al = (0x99 * (0.55f + 0.45f * sin(t * (1.5f + n % 5) + n))).toInt()
                c.drawRect(x + 12f, base - b[2] + 16f, x + 18f, base - b[2] + 24f, plein(or, al))
            }
        }
    }

    private fun parcours(c: Canvas, t: Float) {
        lueur(c, 640f, 780f, 620f, or, 0x3A)
        val dec = -1500f * ScenesVerrou.cycle(t, ScenesVerrou.PARCOURS_DUREE)
        for (i in 0 until 10) {
            val x = i * 300f + 560f + dec; val y = ScenesVerrou.PLATEFORMES[i % 5]
            if (x > 1280f || x + 170f < 0f) continue
            c.drawRect(x, y, x + 170f, y + 22f, plein(or, 0x38))
            c.drawRect(x, y, x + 170f, y + 4f, plein(or, 0x80))
        }
        val y = ScenesVerrou.sautCube(t)
        c.save(); c.translate(670f, y + 15f); c.rotate(450f * ScenesVerrou.cycle(t, ScenesVerrou.PARCOURS_DUREE))
        c.drawRect(-15f, -15f, 15f, 15f, plein(or, 0xF2)); c.restore()
        if (vif) for (i in 0 until 16) {
            val k = ScenesVerrou.cycle(t, 4f, i * 0.25f)
            c.drawRect(((i * 83) % 1280).toFloat(), 720f - 230f * k, ((i * 83) % 1280) + 4f, 724f - 230f * k, plein(or, (0x99 * (1f - k)).toInt()))
        }
    }

    private fun protocole(c: Canvas, t: Float) {
        trait(or, 0x14, 1f)
        var x = 64f; while (x < 1280f) { c.drawLine(x, 0f, x, 720f, p); x += 64f }
        var y = 64f; while (y < 720f) { c.drawLine(0f, y, 1280f, y, p); y += 64f }
        val sy = -90f + 900f * ScenesVerrou.cycle(t, 5.6f)
        p.reset(); p.isAntiAlias = true
        p.shader = LinearGradient(0f, sy, 0f, sy + 80f, a(or, 0), a(or, 0x38), Shader.TileMode.CLAMP)
        c.drawRect(0f, sy, 1280f, sy + 80f, p); p.shader = null
        c.drawLine(0f, sy + 80f, 1280f, sy + 80f, trait(or, 0x99, 2f))
        val cx = 680f; val cy = 330f
        rect.set(cx - 140f, cy - 140f, cx + 140f, cy + 140f)
        val rot = 360f * ScenesVerrou.cycle(t, 15f)
        trait(or, 0x73, 3f)
        for (q in 0 until 4) c.drawArc(rect, rot + q * 90f, 60f, false, p)
        c.save(); c.rotate(-360f * ScenesVerrou.cycle(t, 6f), cx, cy)
        c.drawCircle(cx, cy, 110f, trait(or, 0x4D, 2f, floatArrayOf(3f, 5f))); c.restore()
        trait(or, 0xB3, 2f)
        c.drawLine(cx - 40f, cy, cx - 12f, cy, p); c.drawLine(cx + 12f, cy, cx + 40f, cy, p)
        c.drawLine(cx, cy - 40f, cx, cy - 12f, p); c.drawLine(cx, cy + 12f, cx, cy + 40f, p)
        c.drawCircle(cx, cy, 3f, plein(or, 0xE6))
        c.drawPath(cheminDe("prot_coins") {
            moveTo(120f, 40f); lineTo(40f, 40f); lineTo(40f, 120f); moveTo(1160f, 40f); lineTo(1240f, 40f); lineTo(1240f, 120f)
            moveTo(120f, 680f); lineTo(40f, 680f); lineTo(40f, 600f); moveTo(1160f, 680f); lineTo(1240f, 680f); lineTo(1240f, 600f)
        }, trait(or, 0x80, 3f))
        val al = ScenesVerrou.vaEtVient(t, 1f, 0.25f, 1.1f)
        c.save(); c.translate(cx, cy - 210f); c.rotate(45f)
        c.drawRect(-10f, -10f, 10f, 10f, plein(or, (0x99 * al).toInt())); c.restore()
    }

    // ------------------------------------------------------------------ sports

    private val joueurs = arrayOf(floatArrayOf(300f, 200f), floatArrayOf(480f, 520f), floatArrayOf(700f, 260f),
        floatArrayOf(880f, 480f), floatArrayOf(1060f, 330f), floatArrayOf(560f, 380f))

    private fun tribune(c: Canvas, t: Float) {
        for ((x0, sens) in listOf(120f to 1f, 1160f to -1f)) {
            val ang = ScenesVerrou.vaEtVient(t, 20f * sens, 33f * sens, 6f + (sens + 1f))
            c.save(); c.rotate(ang, x0, -40f)
            p.reset(); p.isAntiAlias = true
            p.shader = LinearGradient(0f, -40f, 0f, 860f, a(tx, 0x29), a(tx, 0), Shader.TileMode.CLAMP)
            chemin.reset(); chemin.moveTo(x0 - 10f, -40f); chemin.lineTo(x0 - 170f, 860f); chemin.lineTo(x0 + 170f, 860f); chemin.lineTo(x0 + 10f, -40f); chemin.close()
            c.drawPath(chemin, p); p.shader = null
            c.restore()
        }
        c.drawPath(cheminDe("terrain") {
            addRect(70f, 50f, 1210f, 670f, Path.Direction.CW); moveTo(640f, 50f); lineTo(640f, 670f)
            moveTo(70f, 210f); lineTo(250f, 210f); lineTo(250f, 510f); lineTo(70f, 510f)
            moveTo(1210f, 210f); lineTo(1030f, 210f); lineTo(1030f, 510f); lineTo(1210f, 510f)
            moveTo(70f, 300f); lineTo(130f, 300f); lineTo(130f, 420f); lineTo(70f, 420f)
            moveTo(1210f, 300f); lineTo(1150f, 300f); lineTo(1150f, 420f); lineTo(1210f, 420f)
            addCircle(640f, 360f, 110f, Path.Direction.CW)
        }, trait(or, 0x4D, 2.5f))
        for ((i, j) in joueurs.withIndex()) {
            c.drawCircle(j[0] + ScenesVerrou.vaEtVient(t, -6f, 6f, 1.6f + i * 0.2f), j[1] + ScenesVerrou.vaEtVient(t, -4f, 4f, 2.1f + i * 0.15f), 9f, plein(or, 0x66))
        }
        val m = mesureDe("passes") { moveTo(joueurs[0][0], joueurs[0][1]); for (k in 1..joueurs.size) lineTo(joueurs[k % joueurs.size][0], joueurs[k % joueurs.size][1]) }
        val b = surChemin(m, ScenesVerrou.cycle(t, 9.6f))
        lueur(c, b[0], b[1], 40f, tx, 0x59)
        c.drawCircle(b[0], b[1], 7f, plein(tx))
    }

    private fun fairway(c: Canvas, t: Float) {
        for (n in 0..2) {
            val onde = 1280f / (2 + n)
            val dec = -1280f * ScenesVerrou.cycle(t, 90f - n * 25f)
            chemin.reset(); chemin.moveTo(0f, 720f)
            var x = 0f
            while (x <= 1300f) {
                val xx = x - dec
                chemin.lineTo(x, 560f + n * 50f + 30f * sin(2f * PI.toFloat() * xx / onde + n)); x += 20f
            }
            chemin.lineTo(1300f, 720f); chemin.close()
            c.drawPath(chemin, plein(or, 0x12 + n * 0x0F))
        }
        val fx = 720f; val fy = 610f
        c.drawLine(fx, fy, fx, 300f, trait(or, 0xCC, 4f))
        c.save(); c.translate(fx, 330f)
        c.rotate(ScenesVerrou.vaEtVient(t, -4f, 5f, 1.3f)); c.scale(1f, ScenesVerrou.vaEtVient(t, 1f, 0.78f, 0.9f))
        chemin.reset(); chemin.moveTo(0f, -30f); chemin.lineTo(100f, 2f); chemin.lineTo(0f, 30f); chemin.close()
        c.drawPath(chemin, plein(or, 0xBF)); c.restore()
        rect.set(fx - 34f, fy - 5f, fx + 34f, fy + 13f); c.drawOval(rect, plein(or, 0x80))
        val courbe = cheminDe("golf") { moveTo(400f, 610f); quadTo(550f, -150f, 700f, 600f) }
        c.drawPath(courbe, trait(or, 0x4D, 2.5f, floatArrayOf(4f, 5f)))
        val k = ScenesVerrou.cycle(t, 4.5f) * 4.5f / 3.6f
        if (k <= 1f) {
            val b = surChemin(mesureDe("golf") { moveTo(400f, 610f); quadTo(550f, -150f, 700f, 600f) }, k)
            lueur(c, b[0], b[1], 12f, tx, 0x66)
            c.drawCircle(b[0], b[1], 9f, plein(0xFFFFFF))
            c.drawCircle(b[0], b[1], 9f, trait(or, 0x80, 1.5f))
        }
    }

    private fun parquet(c: Canvas, t: Float) {
        trait(tx, 0x0F, 1f)
        var y = 0f; while (y < 720f) { c.drawLine(0f, y, 1280f, y, p); y += 36f }
        c.drawRect(60f, 270f, 290f, 450f, plein(or, 0x1F)); c.drawRect(990f, 270f, 1220f, 450f, p)
        c.drawPath(cheminDe("terrain_basket") {
            addRect(60f, 60f, 1220f, 660f, Path.Direction.CW); moveTo(640f, 60f); lineTo(640f, 660f)
            addCircle(640f, 360f, 90f, Path.Direction.CW)
            moveTo(60f, 270f); lineTo(290f, 270f); lineTo(290f, 450f); lineTo(60f, 450f)
            moveTo(1220f, 270f); lineTo(990f, 270f); lineTo(990f, 450f); lineTo(1220f, 450f)
            addArc(RectF(-200f, 100f, 320f, 620f), -90f, 180f)
            addArc(RectF(960f, 100f, 1480f, 620f), 90f, 180f)
        }, trait(or, 0x61, 3f))
        val k = ScenesVerrou.cycle(t, 3.2f) * 3.2f
        if (k <= 2.8f) {
            val b = surChemin(mesureDe("dribble") { moveTo(480f, 600f); lineTo(600f, 500f); lineTo(720f, 600f); lineTo(650f, 440f); lineTo(720f, 360f) }, k / 2.8f)
            val ecr = ScenesVerrou.vaEtVient(t, 1f, 1.28f, 0.2f)
            c.save(); c.translate(b[0], b[1]); c.scale(ecr, ecr)
            c.drawCircle(0f, 0f, 24f, plein(or)); c.drawCircle(0f, 0f, 24f, trait(0x000000, 0x59, 2f))
            c.drawLine(-24f, 0f, 24f, 0f, p); c.drawLine(0f, -24f, 0f, 24f, p)
            c.restore()
        } else {
            val u = (k - 2.8f) / 0.4f
            c.drawCircle(720f, 360f, 30f * (0.6f + 2f * u), trait(or, (0xB3 * (1f - u)).toInt(), 4f))
        }
    }

    private fun tapis(c: Canvas, t: Float) {
        c.drawCircle(640f, 360f, 330f, plein(or, 0x2E))
        c.drawCircle(640f, 360f, 290f, plein(fond))
        for (i in 0 until 4) {
            val k = ScenesVerrou.cycle(t, 2.86f, i * 0.72f)
            c.drawCircle(640f, 360f, 300f * (0.13f + 0.87f * k), trait(or, (0x80 * (1f - k)).toInt(), 3f))
        }
        c.save(); c.rotate(360f * ScenesVerrou.cycle(t, 42f), 640f, 360f)
        c.drawCircle(640f, 360f, 350f, trait(tx, 0x40, 2f, floatArrayOf(9f, 11f))); c.restore()
        c.drawCircle(640f, 360f, 34f * ScenesVerrou.vaEtVient(t, 1f, 1.1f, 1f), plein(or, 0xCC))
        trait(tx, 0x80, 5f); c.drawLine(590f, 360f, 615f, 360f, p); c.drawLine(665f, 360f, 690f, 360f, p)
    }

    // ------------------------------------------------------------------ sciences

    private fun ardoise(c: Canvas, t: Float) {
        lueur(c, 400f, 300f, 600f, tx, 0x0D)
        trait(tx, 0x59, 2.5f)
        c.drawLine(100f, 620f, 1200f, 620f, p); c.drawLine(140f, 670f, 140f, 70f, p)
        var x = 240f; while (x < 1200f) { c.drawLine(x, 614f, x, 626f, p); x += 100f }
        c.save(); c.clipRect(140f, 0f, 1200f, 720f)
        val dec = -530f * ScenesVerrou.cycle(t, 3.5f)
        chemin.reset(); chemin.moveTo(140f + dec, 360f)
        x = 150f; while (x <= 1730f) { chemin.lineTo(x + dec, 360f - 90f * sin((x - 140f) / 530f * 2f * PI.toFloat())); x += 10f }
        c.drawPath(chemin, trait(or, 0x73, 3f, floatArrayOf(3.3f, 4f)))
        c.restore()
        val m = mesureDe("parabole") { moveTo(260f, 140f); quadTo(640f, 1080f, 1020f, 140f) }
        val k = (ScenesVerrou.cycle(t, 7f) * 7f / 4f).coerceAtMost(1f)
        chemin.reset(); m.getSegment(0f, m.length * k, chemin, true)
        c.drawPath(chemin, trait(or, 0xE6, 3.5f))
        val b = surChemin(m, k)
        lueur(c, b[0], b[1], 36f, or, 0x80)
        c.drawCircle(b[0], b[1], 7f, plein(or))
        texte(c, "f(x) = x²", 560f, 96f, 30f, tx, 0x59)
        texte(c, "sin x", 700f, 226f, 30f, tx, 0x59)
    }

    private val points = arrayOf(floatArrayOf(470f, 600f), floatArrayOf(530f, 530f), floatArrayOf(590f, 560f),
        floatArrayOf(650f, 420f), floatArrayOf(710f, 450f), floatArrayOf(770f, 300f), floatArrayOf(820f, 330f))

    private fun quadrille(c: Canvas, t: Float) {
        trait(or, 0x1A, 1f)
        var x = 40f; while (x < 1280f) { c.drawLine(x, 0f, x, 720f, p); x += 40f }
        var y = 40f; while (y < 720f) { c.drawLine(0f, y, 1280f, y, p); y += 40f }
        c.drawLine(120f, 0f, 120f, 720f, trait(0xD63031, 0x73, 2f))
        c.drawPath(cheminDe("aire") { moveTo(470f, 640f); for (q in points) lineTo(q[0], q[1]); lineTo(820f, 640f); close() }, plein(or, 0x1A))
        c.drawLine(450f, 640f, 840f, 640f, trait(or, 0x59, 2f))
        val m = mesureDe("courbe") { moveTo(points[0][0], points[0][1]); for (q in points.drop(1)) lineTo(q[0], q[1]) }
        val k = (ScenesVerrou.cycle(t, 6f) * 6f / 4f).coerceAtMost(1f)
        chemin.reset(); m.getSegment(0f, m.length * k, chemin, true)
        c.drawPath(chemin, trait(or, 0xD9, 3.5f))
        for (q in points) c.drawCircle(q[0], q[1], 6f, plein(or))
        val formules = listOf(Triple("π ≈ 3,14", 480f, 150f), Triple("a² + b² = c²", 560f, 210f), Triple("∑", 720f, 140f), Triple("√2", 790f, 230f))
        for ((i, f) in formules.withIndex()) texte(c, f.first, f.second, f.third + ScenesVerrou.vaEtVient(t, -14f, 14f, 3f + i * 0.6f), 28f, or, 0x4D)
    }

    private fun eprouvette(c: Canvas, t: Float) {
        val fx = 680f
        val fiole = cheminDe("fiole") {
            moveTo(fx - 26f, 250f); lineTo(fx - 26f, 380f); lineTo(fx - 120f, 590f); quadTo(fx - 128f, 630f, fx - 92f, 630f)
            lineTo(fx + 92f, 630f); quadTo(fx + 128f, 630f, fx + 120f, 590f); lineTo(fx + 26f, 380f); lineTo(fx + 26f, 250f); close()
        }
        c.save(); c.clipPath(fiole)
        val dec = -160f * ScenesVerrou.cycle(t, 1.8f)
        chemin.reset(); chemin.moveTo(fx - 200f, 720f)
        var x = 0f; while (x <= 640f) { chemin.lineTo(fx - 200f + x + dec, 520f + 8f * sin(x / 160f * 2f * PI.toFloat())); x += 10f }
        chemin.lineTo(fx + 440f + dec, 720f); chemin.close()
        c.drawPath(chemin, plein(or, 0x4D))
        for (i in 0 until 10) {
            val k = ScenesVerrou.cycle(t, 2.5f, i * 0.25f)
            c.drawCircle(fx - 70f + (i * 37) % 140, 620f - 130f * k, 4f + (i % 3) * 2f, trait(or, (0xB3 * (1f - k)).toInt(), 2f))
        }
        c.restore()
        c.drawPath(fiole, trait(or, 0x80, 3f))
        c.drawLine(fx - 40f, 250f, fx + 40f, 250f, p)
        if (vif) for (i in 0 until 8) {
            val k = ScenesVerrou.cycle(t, 3.4f, i * 0.42f)
            c.drawCircle(fx + (i % 3 - 1) * 12f + ScenesVerrou.vaEtVient(t, -18f, 18f, 1.2f + i * 0.1f), 240f - 190f * k, 3f + i % 4, trait(or, (0x80 * (1f - k)).toInt(), 1.5f))
        }
        c.save(); c.rotate(360f * ScenesVerrou.cycle(t, 60f), 1050f, 170f); c.translate(920f, 60f)
        c.drawPath(cheminDe("molecule") {
            for (h in arrayOf(floatArrayOf(80f, 90f), floatArrayOf(167f, 90f), floatArrayOf(123f, 165f))) {
                for (j in 0..6) {
                    val an = PI / 6 + j * PI / 3
                    val px = h[0] + 50f * cos(an).toFloat(); val py = h[1] + 50f * sin(an).toFloat()
                    if (j == 0) moveTo(px, py) else lineTo(px, py)
                }
            }
        }, trait(or, 0x8C, 3f))
        for (at in arrayOf(floatArrayOf(80f, 40f), floatArrayOf(217f, 65f), floatArrayOf(37f, 115f), floatArrayOf(167f, 140f))) {
            c.drawCircle(at[0], at[1], 7f, plein(or, (0xFF * ScenesVerrou.vaEtVient(t, 1f, 0.35f, 1.4f, at[0] / 100f)).toInt()))
        }
        c.restore()
    }

    private val pistes = arrayOf(
        floatArrayOf(0f, 140f, 220f, 140f, 300f, 220f, 520f, 220f), floatArrayOf(0f, 600f, 160f, 600f, 260f, 500f, 440f, 500f),
        floatArrayOf(1280f, 110f, 1080f, 110f, 1000f, 190f, 860f, 190f), floatArrayOf(1280f, 600f, 1120f, 600f, 1040f, 680f, 800f, 680f),
        floatArrayOf(300f, 0f, 300f, 80f, 380f, 160f, 380f, 330f), floatArrayOf(980f, 720f, 980f, 640f, 900f, 560f, 760f, 560f),
        floatArrayOf(1280f, 330f, 1200f, 330f), floatArrayOf(0f, 400f, 90f, 400f, 140f, 350f))

    private fun silicium(c: Canvas, t: Float) {
        trait(or, 0x47, 3f)
        for ((i, d) in pistes.withIndex()) c.drawPath(cheminDe("piste$i") { moveTo(d[0], d[1]); var j = 2; while (j < d.size) { lineTo(d[j], d[j + 1]); j += 2 } }, p)
        for (d in pistes) {
            val ex = d[d.size - 2]; val ey = d[d.size - 1]
            c.drawCircle(ex, ey, 8f, plein(or, 0x80)); c.drawCircle(ex, ey, 3f, plein(fond))
        }
        for ((i, d) in pistes.withIndex()) {
            val m = mesureDe("piste$i") { moveTo(d[0], d[1]); var j = 2; while (j < d.size) { lineTo(d[j], d[j + 1]); j += 2 } }
            val b = surChemin(m, ScenesVerrou.cycle(t, 3f + (i % 3) * 1.1f, i * 0.45f))
            lueur(c, b[0], b[1], 30f, or, 0x8C)
            c.drawCircle(b[0], b[1], 3.5f, plein(0xFFFFFF))
        }
        val cx = 560f; val cy = 230f
        lueur(c, cx + 75f, cy + 75f, 110f, or, 0x33)
        c.drawRect(cx, cy, cx + 150f, cy + 150f, plein(or, 0x24))
        c.drawRect(cx, cy, cx + 150f, cy + 150f, trait(or, 0x8C, 3f))
        for (i in 0 until 6) {
            val x = cx + 15f + i * 24f
            trait(or, (0xE6 * ScenesVerrou.vaEtVient(t, 1f, 0.35f, 0.8f, i * 0.3f)).toInt(), 3f)
            c.drawLine(x, cy, x, cy - 22f, p); c.drawLine(x, cy + 150f, x, cy + 172f, p)
        }
    }

    // ------------------------------------------------------------------ Code : la pluie de chiffres

    private fun code(c: Canvas, w: Float, h: Float, t: Float) {
        val plans = if (vif) intArrayOf(0, 1) else intArrayOf(1)
        p.reset(); p.isAntiAlias = true; p.typeface = Typeface.MONOSPACE; p.textAlign = Paint.Align.CENTER
        for (plan in plans) {
            val pas = ScenesVerrou.pasColonnes(densite, plan, vif)
            val taille = pas * 0.72f
            val ligne = taille * 1.1f
            val alpha = if (plan == 0) 0x55 else 0xA0
            val lent = if (plan == 0) 1.6f else 1f
            p.textSize = taille
            var col = 0
            var x = pas / 2f
            while (x < w) {
                val g = plan * 1000 + col
                val n = 10 + (ScenesVerrou.hasard(g, 1) * 14).toInt()
                val du = (5f + 6f * ScenesVerrou.hasard(g, 2)) * lent
                val haut = n * ligne
                val k = ScenesVerrou.cycle(t, du, -du * ScenesVerrou.hasard(g, 3))
                val yTete = -haut + (h + haut + 20f) * k
                // Les chiffres changent : chaque ligne tire un nouveau chiffre à son propre rythme.
                for (i in 0 until n) {
                    val y = yTete + i * ligne
                    if (y < -ligne || y > h + ligne) continue
                    val part = (i + 1f) / n
                    val tete = i == n - 1
                    p.color = if (tete) a(tx, alpha) else a(or, (alpha * part * part).toInt())
                    val tirage = (t * (2f + 6f * ScenesVerrou.hasard(g, i + 7))).toInt()
                    c.drawText(ScenesVerrou.chiffre(g * 131 + i * 17 + tirage).toString(), x, y, p)
                }
                x += pas; col++
            }
        }
    }
}
