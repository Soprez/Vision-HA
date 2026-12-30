// SPDX-License-Identifier: MIT
package org.soprez.vision

import android.content.Context
import android.webkit.WebView
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config

/** 1.121.0 : « Son de la veille » : silence tant que l'appareil n'a rien choisi, et jamais de son qui part seul. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class SonVeilleTest {
    private val ctx: Context get() = RuntimeEnvironment.getApplication()

    @Test fun silence_par_defaut_puis_le_choix_est_garde() {
        assertFalse(Local.sonVeille(ctx))
        Local.poserSonVeille(ctx, true)
        assertTrue(Local.sonVeille(ctx))
        Local.poserSonVeille(ctx, false)
        assertFalse(Local.sonVeille(ctx))
    }

    @Test fun le_geste_ne_sert_que_si_la_page_ne_peut_pas_etre_muette() {
        assertTrue(SonVeille.gesteRequis(autorise = false, coupure = false))
        assertFalse(SonVeille.gesteRequis(autorise = false, coupure = true))
        assertFalse(SonVeille.gesteRequis(autorise = true, coupure = false))
        assertFalse(SonVeille.gesteRequis(autorise = true, coupure = true))
    }

    @Test fun autoriser_les_sons_libere_la_lecture() {
        val w = WebView(ctx)
        SonVeille.appliquer(w, autorise = true)
        assertFalse(w.settings.mediaPlaybackRequiresUserGesture)
    }
}
