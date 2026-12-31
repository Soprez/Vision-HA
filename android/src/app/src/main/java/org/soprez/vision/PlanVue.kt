// SPDX-License-Identifier: MIT
package org.soprez.vision

import android.content.Context
import android.graphics.Canvas
import android.graphics.RectF
import android.os.SystemClock
import android.widget.FrameLayout
import java.util.Date

/**
 * Le widget « Plan du lieu » de l'accueil. Il se tient à jour seul ([FluxPlan]) tant qu'il est à l'écran ; une détection
 * montre la caméra (une photo tout de suite, puis la vidéo), et le plan revient ensuite. Plusieurs vues défilent dans
 * leur ordre, chacune pendant sa durée, d'un coup ou pièce par pièce ; OK ou un toucher passe à la suite, ou ouvre la vue en
 * grand quand un administrateur l'a permis ([MaisonActivity]).
 */
class PlanVue(ctx: Context, private val theme: Theme, private val texte: Float, rayon: Float) : FrameLayout(ctx) {
    private val dessin = PlanDessin(ctx, Polices.moyen(ctx), Polices.gras(ctx)) { invalidate() }
    private val couleurs = theme.run { PlanDessin.Couleurs(fond, encre, encre2, encre3, carte, carteBord, or, pourpre) }
    private val photo = PhotoCamera(ctx) { invalidate() }
    private val direct = CameraDirecte(ctx, rayon * 0.5f)
    private val suivi = SuiviDetections()
    private var vues: List<PlanLieu.Vue> = emptyList()
    private val heure = android.text.format.DateFormat.getTimeFormat(ctx)
    private val recu: () -> Unit = { recevoir() }

    private val battre = object : Runnable {
        override fun run() {
            mettreAJour()
            if (isAttachedToWindow) postDelayed(this, minOf(
                if (photo.camera.isNotEmpty() || vues.any { it.detections.isNotEmpty() }) 500L else 2000L,
                defile.resteMs(vues, SystemClock.uptimeMillis()).coerceAtLeast(100L)))
        }
    }

    init {
        setWillNotDraw(false)
        // À la télé, la sélection, OK et Menu sont ceux de la tuile qui l'entoure : un clic posé ici prendrait la sélection sans la montrer.
        if (ReglagesTvActivity.estTele(ctx)) isFocusable = false
        addView(direct, LayoutParams(0, 0))
        relireVues()
    }

    private fun relireVues() {
        vues = FluxPlan.vues.filter { PlanLieu.ACCUEIL in it.ou }
        val agit = vues.size > 1 || vues.any { it.piloter || it.pieceMs > 0 }
        if (!agit && hasOnClickListeners()) { setOnClickListener(null); isClickable = false }
        if (agit && !hasOnClickListeners()) setOnClickListener {
            val v = vue()
            if (v?.piloter == true) {
                MaisonActivity.ouvrir(context, v.id, etape(v, SystemClock.uptimeMillis())?.let { v.pieces[it.piece].id }.orEmpty())
                return@setOnClickListener
            }
            defile.suivante(vues, SystemClock.uptimeMillis())
            decrire(); invalidate()
            removeCallbacks(battre); post(battre)
        }
        decrire()
    }

    /** OK ouvre la vue à l'écran en grand : à la télé, sans passer par le menu de la tuile. */
    val ouvre: Boolean get() = vue()?.piloter == true

    private fun etape(v: PlanLieu.Vue, maintenant: Long) = PlanLieu.etape(v, defile.depuisMs(maintenant), Anim.actif(context))

    private fun decrire() {
        val v = vue()
        contentDescription = (listOf(context.getString(R.string.accueil_widget_plan)) + listOfNotNull(v?.nom?.takeIf { it.isNotEmpty() }) +
            v?.pieces.orEmpty().map { p -> p.nom + (p.temperature?.let { " " + PlanLieu.temperature(it) } ?: "") }).joinToString(", ")
    }

    private fun vue(id: String? = null): PlanLieu.Vue? = vues.firstOrNull { it.id == id } ?: defile.courante(vues)

    private fun recevoir() {
        val avant = proportion()
        relireVues()
        suivi.recevoir(vues, SystemClock.uptimeMillis())
        if (avant != proportion()) requestLayout()
        removeCallbacks(battre); post(battre)
        invalidate()
    }

    /** La largeur sur la hauteur du widget : la même pour toutes les vues, pour que l'accueil ne bouge pas quand elles défilent. */
    private fun proportion(): Float = vues.minOfOrNull { if (it.aImage) it.ratio else 1.6f } ?: 1.6f

    /** La caméra à montrer maintenant : celle d'une détection, sinon une des caméras toujours visibles, à tour de rôle. */
    private fun camera(maintenant: Long): Triple<PlanLieu.Camera, Boolean, String>? {
        suivi.montree(maintenant)?.let { return Triple(it.camera, true, it.vue) }
        val v = vue() ?: return null
        if (v.cameras.isEmpty()) return null
        return Triple(v.cameras[((maintenant / TOUR_MS) % v.cameras.size).toInt()], false, v.id)
    }

    private fun mettreAJour() {
        val visible = windowVisibility == VISIBLE && !Veille.ouverte()
        val cam = if (visible) camera(SystemClock.uptimeMillis()) else null
        if (defile.avancer(vues, SystemClock.uptimeMillis(), pause = !visible || cam?.second == true)) {
            decrire(); mettreAJour(); return
        }
        photo.camera = cam?.first?.id.orEmpty()
        direct.camera = photo.camera
        photo.enPause = direct.enDirect()
        // La télé n'a qu'un décodeur vidéo : pendant une détection, il est pour cette caméra.
        if (cam?.second == true) CameraDirecte.prioritaire = direct else if (CameraDirecte.prioritaire === direct) CameraDirecte.prioritaire = null
        invalidate()
    }

    override fun onAttachedToWindow() { super.onAttachedToWindow(); FluxPlan.ajouter(context, recu); recevoir() }

    override fun onDetachedFromWindow() {
        FluxPlan.retirer(recu)
        removeCallbacks(battre)
        photo.camera = ""; direct.camera = ""
        if (CameraDirecte.prioritaire === direct) CameraDirecte.prioritaire = null
        dessin.vider()
        super.onDetachedFromWindow()
    }

    override fun onMeasure(l: Int, h: Int) {
        val large = MeasureSpec.getSize(l)
        val haut = if (MeasureSpec.getMode(h) == MeasureSpec.EXACTLY) MeasureSpec.getSize(h) else {
            // La hauteur naturelle : celle de l'image, ou un 16/10 pour les cartes ; jamais plus haute que large.
            // À la télé, jamais plus des deux tiers de l'écran : la tuile se voit d'un coup d'œil, sans faire défiler.
            val plafond = if (!ReglagesTvActivity.estTele(context)) Int.MAX_VALUE else resources.displayMetrics.heightPixels * 2 / 3
            val voulue = minOf((large / proportion().coerceIn(1f, 2.2f) + texte * 1.6f).toInt(), plafond)
            if (MeasureSpec.getMode(h) == MeasureSpec.AT_MOST) minOf(voulue, MeasureSpec.getSize(h)) else voulue
        }
        setMeasuredDimension(large, haut)
        direct.measure(MeasureSpec.makeMeasureSpec(place.width().toInt(), MeasureSpec.EXACTLY), MeasureSpec.makeMeasureSpec(place.height().toInt(), MeasureSpec.EXACTLY))
    }

    private val place = RectF()
    override fun onLayout(change: Boolean, g: Int, t: Int, d: Int, b: Int) {
        direct.layout(place.left.toInt(), place.top.toInt(), place.left.toInt() + place.width().toInt(), place.top.toInt() + place.height().toInt())
    }

    override fun onDraw(c: Canvas) {
        super.onDraw(c)
        val maintenant = SystemClock.uptimeMillis()
        val m = texte * 0.8f
        val zone = RectF(m, m, width - m, height - m)
        if (zone.width() <= 0 || zone.height() <= 0) return
        val cam = if (photo.camera.isEmpty()) null else camera(maintenant)
        val v = vue(cam?.third)
        val pinceau = pTitre
        if (v == null) {
            val s = context.getString(if (FluxPlan.connu) R.string.plan_vide else R.string.accueil_widget_plan)
            pinceau.textSize = texte; pinceau.color = theme.encre2; pinceau.textAlign = android.graphics.Paint.Align.CENTER
            val l = pinceau.measureText(s); if (l > zone.width()) pinceau.textSize = texte * zone.width() / l
            c.drawText(s, zone.centerX(), zone.centerY(), pinceau)
            return
        }
        if (v.nom.isNotEmpty()) {
            val s = v.nom + if (vues.size > 1) "  ${vues.indexOf(v) + 1} / ${vues.size}" else ""
            pinceau.textSize = texte * 0.85f; pinceau.color = theme.encre2; pinceau.textAlign = android.graphics.Paint.Align.LEFT
            val l = pinceau.measureText(s); if (l > zone.width()) pinceau.textSize *= zone.width() / l
            c.drawText(s, zone.left, zone.top + texte * 0.7f, pinceau)
            zone.top += texte * 1.2f
        }
        // Une vue qui arrive apparaît en douceur ; jamais une caméra, qui doit se voir tout de suite.
        val apparition = if (cam != null || vues.size < 2 || !Anim.actif(context)) 1f else (0.25f + defile.depuisMs(maintenant) / 400f).coerceAtMost(1f)
        if (apparition < 1f) postInvalidateOnAnimation()
        val vision = cam?.let { PlanDessin.Vision(it.first, it.second, direct.enDirect(), photo.bitmap, direct.format()) }
        val horsLigne = if (FluxPlan.aJour || !FluxPlan.connu) null else heure.format(Date(FluxPlan.recuA))
        // La vue d'une détection montre tout son niveau à côté de la caméra.
        val etape = if (cam?.second == true) null else etape(v, maintenant)
        if (etape != null && etape.part < 1f) postInvalidateOnAnimation()
        val video = dessin.dessiner(c, zone, v, vision, texte, couleurs, apparition, maintenant, horsLigne, etape)
        dessin.preparer(v, defile.apres(vues), zone)
        val cible = video ?: VIDE
        if (cible != place) { place.set(cible); post { requestLayout() } }
        // Plusieurs pages de cartes : le tour continue.
        if (!v.aImage) postInvalidateDelayed(1000)
    }

    private val pTitre = android.graphics.Paint(android.graphics.Paint.ANTI_ALIAS_FLAG).apply { typeface = Polices.demiGras(ctx) }

    companion object {
        private val VIDE = RectF()
        private const val TOUR_MS = 20_000L
        /** La vue à l'écran, gardée quand l'accueil se redessine. */
        private val defile = PlanLieu.Defilement()
    }
}
