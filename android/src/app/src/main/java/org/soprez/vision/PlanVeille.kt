// SPDX-License-Identifier: MIT
package org.soprez.vision

import android.graphics.Canvas
import android.graphics.RectF
import android.os.SystemClock
import java.util.Date

/**
 * Le plan du lieu dans l'écran de veille : un tableau par vue, et l'alerte qui montre la caméra dès qu'une détection
 * arrive. L'alerte ne vit que dans la veille : elle n'allume pas la télé et ne passe devant aucune appli.
 */
internal class PlanVeille(private val v: VeilleView, private val alerteFinie: () -> Unit) {
    private val ctx = v.context
    private val dessin = PlanDessin(ctx, v.normal, v.gras) { v.invalidate() }
    private val photo = PhotoCamera(ctx) { v.invalidate() }
    private val suivi = SuiviDetections()
    private val heure = android.text.format.DateFormat.getTimeFormat(ctx)
    /** Les vues montrées par cette veille (celles que l'appareil n'a pas masquées). */
    private var suivies: Set<String> = emptySet()
    private var ecoute = false
    private var alerteA = 0L
    /** La caméra ouverte par le plan dans la couche vidéo ("" : aucune). */
    private var ouverte = ""

    var alerte: SuiviDetections.Montree? = null; private set

    private val recu: () -> Unit = {
        suivi.recevoir(vues(), SystemClock.uptimeMillis())
        controler(SystemClock.uptimeMillis())
        v.invalidate()
    }

    private fun vues() = FluxPlan.vues.filter { it.id in suivies && PlanLieu.VEILLE in it.ou }

    fun suivre(ids: Set<String>) {
        suivies = ids
        if (ids.isNotEmpty() == ecoute) return
        ecoute = ids.isNotEmpty()
        if (ecoute) { FluxPlan.ajouter(ctx, recu); recu() } else { FluxPlan.retirer(recu); lacher() }
    }

    fun arreter() { suivre(emptySet()); lacher(); dessin.vider() }

    private fun lacher() {
        if (alerte != null) { alerte = null; v.web?.effacer(false) }
        quitter()
    }

    /** L'alerte commence, change ou finit ; à la fin, le tableau d'avant reprend au début ([alerteFinie]). */
    fun controler(maintenant: Long) {
        if (!ecoute) return
        val avant = alerte
        alerte = suivi.montree(maintenant)
        if (alerte != null && avant == null) { alerteA = maintenant; v.web?.effacer(true) }
        if (alerte == null && avant != null) { quitter(); v.web?.effacer(false); alerteFinie() }
    }

    /** Une touche pendant l'alerte la referme. */
    fun fermer(): Boolean {
        if (alerte == null) return false
        suivi.fermer(SystemClock.uptimeMillis())
        // Une autre détection en cours ne prend pas la place : l'utilisateur a demandé à revenir.
        while (suivi.montree(SystemClock.uptimeMillis()) != null) suivi.fermer(SystemClock.uptimeMillis())
        controler(SystemClock.uptimeMillis())
        return true
    }

    /** Le plan n'est plus à l'écran : sa caméra se ferme. */
    fun quitter() {
        if (ouverte.isEmpty()) return
        ouverte = ""; photo.camera = ""
        v.cameras?.garderSeulement(emptySet())
    }

    private fun ouvrir(cam: PlanLieu.Camera?): PlanDessin.Vision? {
        if (cam == null) { quitter(); return null }
        if (cam.id != ouverte) { ouverte = cam.id; photo.camera = cam.id; v.cameras?.garderSeulement(setOf(cam.id)) }
        val direct = v.cameras?.enDirect(cam.id) == true
        photo.enPause = direct
        return PlanDessin.Vision(cam, alerte?.camera?.id == cam.id, direct, photo.bitmap, v.cameras?.format(cam.id))
    }

    private fun couleurs() = PlanDessin.Couleurs(v.fond, v.encre, v.encre2, v.encre3, v.carte, v.carteBord, v.or, v.pourpre)

    fun dessinerAlerte(c: Canvas, w: Float, h: Float, dx: Float, dy: Float, maintenant: Long) {
        val a = alerte ?: return
        val vue = vues().firstOrNull { it.id == a.vue } ?: return
        montrer(c, w, h, dx, dy, v.etape(maintenant - alerteA, 0, 350), 1000, maintenant, vue, a.camera)
    }

    fun dessiner(c: Canvas, w: Float, h: Float, dx: Float, dy: Float, alpha: Float, ecoule: Long, maintenant: Long, id: String) {
        val vue = vues().firstOrNull { it.id == id }
        if (vue == null) {
            quitter()
            // Rien reçu encore, ou la vue vient d'être retirée : l'heure reste à l'écran, avec une phrase.
            val s = ctx.getString(if (FluxPlan.connu) R.string.plan_vide else R.string.accueil_widget_plan)
            v.ecrire(c, s, w / 2, h / 2, h * 0.036f, v.encre2, alpha, align = android.graphics.Paint.Align.CENTER)
            return
        }
        val cam = vue.cameras.takeIf { it.isNotEmpty() }?.let { it[((maintenant / TOUR_MS) % it.size).toInt()] }
        montrer(c, w, h, dx, dy, alpha, ecoule, maintenant, vue, cam, PlanLieu.etape(vue, ecoule))
    }

    private fun montrer(c: Canvas, w: Float, h: Float, dx: Float, dy: Float, alpha: Float, ecoule: Long, maintenant: Long, vue: PlanLieu.Vue, cam: PlanLieu.Camera?, etape: PlanLieu.Etape? = null) {
        if (vue.nom.isNotEmpty()) v.titre(c, vue.nom, w, h, alpha, ecoule)
        val vision = ouvrir(cam)
        val horsLigne = if (FluxPlan.aJour || !FluxPlan.connu) null else heure.format(Date(FluxPlan.recuA))
        val zone = RectF(w * 0.07f, h * 0.22f, w * 0.93f, h * 0.89f)
        val video = dessin.dessiner(c, zone, vue, vision, h * 0.03f, couleurs(), alpha, maintenant, horsLigne, etape)
        val toutes = vues()
        dessin.preparer(vue, if (toutes.size < 2) null else toutes[(toutes.indexOf(vue) + 1) % toutes.size], zone)
        // La vidéo vit dans une couche posée au-dessus : elle suit la lente dérive du dessin.
        if (cam != null && video != null) v.cameras?.montrer(listOf(cam.id to RectF(video.left + dx, video.top + dy, video.right + dx, video.bottom + dy)), alpha, h * 0.015f)
    }

    private companion object { const val TOUR_MS = 20_000L }
}
