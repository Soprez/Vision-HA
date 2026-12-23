// SPDX-License-Identifier: MIT
package org.soprez.vision

import android.app.Application
import androidx.test.core.app.ApplicationProvider
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/** 1.115.0 : la tuile « Music Assistant » n'existe plus ; déjà posée sur un accueil, elle s'en va toute seule (téléphone et télé). */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class WidgetRetireTest {
    private val ctx = ApplicationProvider.getApplicationContext<Application>()

    @Test fun la_tuile_deja_posee_quitte_l_accueil() {
        assertNull(Accueil.widget("ma"))
        Accueil.ecrireDisposition(ctx, listOf(Accueil.Place(Accueil.PREFIXE_WIDGET + "ma", 1, 3, 2, 1), Accueil.Place(Accueil.PREFIXE_WIDGET + "horloge", 0, 0, 4, 2)))
        assertEquals(listOf(Accueil.PREFIXE_WIDGET + "horloge"), Accueil.synchroniser(ctx, "parent").filter { it.estWidget }.map { it.cle })
        assertEquals(emptyList<String>(), DispositionAccueil.nettoyerZone(listOf(Accueil.PREFIXE_WIDGET + "ma")))
    }
}
