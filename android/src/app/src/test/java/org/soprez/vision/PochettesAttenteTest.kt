// SPDX-License-Identifier: MIT
package org.soprez.vision

import android.graphics.Bitmap
import android.graphics.drawable.BitmapDrawable
import android.widget.ImageView
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertSame
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config

/** 1.93.06 (retour d'essai) : la pochette reste jusqu'à l'arrivée de la suivante ; un vrai cache. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class PochettesAttenteTest {
    private val ctx get() = RuntimeEnvironment.getApplication()

    @Test fun cache_borne_en_octets() {
        assertEquals(16 * 1024 * 1024, Pochettes.memoireMax(512L * 1024 * 1024))
        assertEquals(8 * 1024 * 1024, Pochettes.memoireMax(64L * 1024 * 1024))
        assertEquals(2 * 1024 * 1024, Pochettes.memoireMax(4L * 1024 * 1024))
    }

    @Test fun l_ancienne_pochette_reste_jusqu_a_la_suivante() {
        Pochettes.essaiVider(ctx)
        val a = Bitmap.createBitmap(4, 4, Bitmap.Config.ARGB_8888)
        Pochettes.essaiGarder("media_player.tele", "titre-a", a)
        val vue = ImageView(ctx)
        Pochettes.poser(ctx, vue, "media_player.tele", "titre-a")
        assertSame(a, (vue.drawable as BitmapDrawable).bitmap)
        // Titre suivant, pochette pas encore là (Home Assistant injoignable ici) : l'ancienne reste, jamais une case vide.
        Pochettes.poser(ctx, vue, "media_player.tele", "titre-b")
        assertNotNull(vue.drawable)
        assertSame(a, (vue.drawable as BitmapDrawable).bitmap)
        // Une nouvelle vue (écran rebâti) montre aussi la dernière pochette de ce lecteur en attendant.
        val autre = ImageView(ctx)
        Pochettes.poser(ctx, autre, "media_player.tele", "titre-b")
        assertSame(a, (autre.drawable as BitmapDrawable).bitmap)
        // Tout vidé : plus rien.
        Pochettes.essaiVider(ctx)
        val vide = ImageView(ctx)
        Pochettes.poser(ctx, vide, "media_player.tele", "titre-d")
        assertEquals(null, vide.drawable)
    }

    @Test fun lecteur_sans_empreinte_la_case_du_theme() {
        // En pause ou au repos, HA n'envoie pas d'empreinte.
        Pochettes.essaiVider(ctx)
        val vide = ImageView(ctx)
        Pochettes.poser(ctx, vide, "media_player.tele", "")
        assertEquals(null, vide.drawable)
    }
}
