// SPDX-License-Identifier: MIT
package org.soprez.vision.captures

import android.app.Activity
import android.content.Intent
import android.graphics.Rect
import android.graphics.RectF
import android.view.View
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.ParameterizedRobolectricTestRunner
import org.robolectric.Robolectric
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import org.robolectric.shadows.ShadowLooper
import org.soprez.vision.CoinsVeille
import org.soprez.vision.DeriveVeille
import org.soprez.vision.LanceurActivity
import org.soprez.vision.MessageActivity
import org.soprez.vision.OptionsVeille
import org.soprez.vision.R
import org.soprez.vision.ReglagesTvActivity
import org.soprez.vision.ZoneSure

/**
 * 1.93.06 (l'auteur, photos du salon, « Ajuster l'écran » réglé au ras des bords) : « Ajuster l'écran » dit seulement où sont
 * les bords visibles ; Vision garde TOUJOURS sa marge de confort en plus (48 dp sur les côtés, 27 dp en haut et en bas).
 * Avec le réglage à 0 % et à 5 %, en 720p et en 1080p, rien ne doit être à moins de cette marge du bord réglé :
 * - la veille et ses coins (le logo, dans les quatre coins) ;
 * - l'accueil, les réglages de la télé, un écran sans zone à lui (le message, par le conteneur racine) et un dialogue.
 */
@RunWith(ParameterizedRobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [34])
class ZoneConfortCaptureTest(private val taille: Recette.Taille, private val zone: Int) {
    companion object {
        @JvmStatic
        @ParameterizedRobolectricTestRunner.Parameters(name = "{0}-zone{1}")
        fun parametres(): List<Array<Any>> = Recette.TAILLES.filter { it.tele }.flatMap { t -> listOf(0, 5).map { z -> arrayOf<Any>(t, z) } }
    }

    private val ctx get() = RuntimeEnvironment.getApplication()

    private fun preparer() {
        Recette.poser(taille, 1.0f)
        ZoneSure.poser(ctx, zone, zone)
        org.soprez.vision.Config(ctx).apply { id = "essai_tele"; secret = "s".repeat(32); urlInterne = "http://127.0.0.1:9"; urlExterne = ""; urlActive = "" }
        androidx.test.platform.app.InstrumentationRegistry.getInstrumentation().setInTouchMode(false)
    }

    private fun zoneDe(a: Activity): Rect { val d = a.window.decorView; return Debordements.zoneTele(a, d.width, d.height) }

    private fun verifierEcran(a: Activity, nom: String): List<String> {
        ShadowLooper.idleMainLooper(400, java.util.concurrent.TimeUnit.MILLISECONDS)
        val d = a.window.decorView
        val defauts = ArrayList(Recette.capturer(d, "zone-$nom-zone$zone", taille, 1.0f))
        Debordements.horsZone(d, zoneDe(a), defauts, Rect(0, 0, d.width, d.height))
        return defauts.map { "$nom : $it" }
    }

    @Test fun la_marge_de_confort_est_toujours_gardee() {
        preparer()
        val dm = ctx.resources.displayMetrics
        val z = ZoneSure.zone(ctx)
        assertEquals(dm.widthPixels * zone / 100 + Math.round(ZoneSure.CONFORT_X_DP * dm.density), z.left)
        assertEquals(dm.heightPixels * zone / 100 + Math.round(ZoneSure.CONFORT_Y_DP * dm.density), z.top)
        // Un écran dessiné pour 5 % garde au moins sa fraction, jamais moins que le confort.
        assertTrue(ZoneSure.x(ctx) >= z.left)
        assertTrue(ZoneSure.y(ctx, 0.035f) >= z.top)
    }

    @Test fun accueil_reglages_message_et_dialogue_dans_la_zone() {
        preparer()
        val defauts = ArrayList<String>()
        defauts += verifierEcran(Robolectric.buildActivity(LanceurActivity::class.java).setup().visible().get(), "accueil")
        for (section in listOf("parametres", "veille")) {
            val a = Robolectric.buildActivity(ReglagesTvActivity::class.java,
                Intent(ctx, ReglagesTvActivity::class.java).putExtra(ReglagesTvActivity.EXTRA_SECTION, section)).setup().visible().get()
            defauts += verifierEcran(a, "reglages-$section")
            if (section == "veille") {
                // Un dialogue (le coin du logo) : il tient dans la zone, centré.
                a.choisirLogo()
                ShadowLooper.idleMainLooper(300, java.util.concurrent.TimeUnit.MILLISECONDS)
                val dlg = org.robolectric.shadows.ShadowDialog.getLatestDialog()
                val dv = dlg?.window?.decorView
                if (dv == null) defauts += "dialogue : pas ouvert"
                else {
                    val zr = zoneDe(a)
                    if (dv.width > zr.width() || dv.height > zr.height()) defauts += "dialogue : plus grand que la zone (${dv.width}×${dv.height}, zone ${zr.width()}×${zr.height()})"
                    for (t in listOf(R.string.veille_coin_haut_gauche, R.string.veille_coin_cache).map { ctx.getString(it) }) if (!Debordements.texteVisible(dv, t)) defauts += "dialogue : « $t » absent"
                    dlg.dismiss()
                }
            }
        }
        // Un écran qui ne place pas lui-même sa zone : elle lui vient du conteneur racine (VisionApp).
        val m = Robolectric.buildActivity(MessageActivity::class.java,
            Intent(ctx, MessageActivity::class.java).putExtra("titre", "Vision").putExtra("texte", "Le repas est prêt, venez à table")).setup().start().visible().get()
        val contenu = m.findViewById<View>(android.R.id.content)
        val zr = ZoneSure.zone(m)
        if (contenu.paddingLeft < zr.left || contenu.paddingTop < zr.top) defauts += "message : le conteneur racine n'a pas la zone (${contenu.paddingLeft}, ${contenu.paddingTop})"
        defauts += verifierEcran(m, "message")
        assertEquals(defauts.joinToString("\n"), emptyList<String>(), defauts)
    }

    /** Une boîte de la veille (coordonnées du dessin) à l'écran : resserrée autour du centre par « Ajuster l'écran ». */
    private fun aLEcran(b: RectF, w: Float, h: Float, e: Float) =
        RectF(w / 2 + (b.left - w / 2) * e, h / 2 + (b.top - h / 2) * e, w / 2 + (b.right - w / 2) * e, h / 2 + (b.bottom - h / 2) * e)

    @Test fun logo_de_la_veille_dans_la_zone_aux_quatre_coins() {
        preparer()
        val defauts = ArrayList<String>()
        val dm = ctx.resources.displayMetrics
        val w = dm.widthPixels.toFloat(); val h = dm.heightPixels.toFloat()
        val e = ZoneSure.echelle(ctx)
        // La lente dérive anti-marquage (± 3 dp) est tolérée.
        val tol = DeriveVeille.amplitude(dm.density) * e + 1f
        val zr = Debordements.zoneTele(ctx, dm.widthPixels, dm.heightPixels)
        for (coin in OptionsVeille.COINS) {
            val r = aLEcran(RectF().also { CoinsVeille.logo(coin, w, h, it) }, w, h, e)
            if (r.left < zr.left - tol || r.top < zr.top - tol || r.right > zr.right + tol || r.bottom > zr.bottom + tol)
                defauts += "$coin : logo à moins de la marge de confort du bord (${r.toShortString()}, zone ${zr.toShortString()})"
            // Ce qui est posé à droite se range à gauche du logo quand il occupe ce coin.
            val bord = CoinsVeille.bordDroit(coin, coin, w, h, w * 0.92f)
            if (!CoinsVeille.gauche(coin) && bord >= RectF().also { CoinsVeille.logo(coin, w, h, it) }.left) defauts += "$coin : la demande passe sur le logo"
        }
        assertEquals(CoinsVeille.bordDroit(OptionsVeille.BD, OptionsVeille.CACHE, w, h, w * 0.92f), w * 0.92f, 0f)
        assertEquals(defauts.joinToString("\n"), emptyList<String>(), defauts)
    }
}
