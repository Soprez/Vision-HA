// SPDX-License-Identifier: MIT
package org.soprez.vision

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** 1.95.0 : le compte à rebours « Fermeture dans » paraît au délai choisi sur l'appareil, jamais pendant un blocage. */
class CompteurFermetureTest {
    private val t0 = 1_000_000_000L

    @Test fun parait_au_delai_choisi() {
        assertTrue(CompteurFermeture.aMontrer(t0 + 10 * 60_000L, t0, 10, verrouille = false))
        assertFalse(CompteurFermeture.aMontrer(t0 + 10 * 60_000L + 1, t0, 10, verrouille = false))
        assertTrue(CompteurFermeture.aMontrer(t0 + 59 * 60_000L, t0, 60, verrouille = false))
        assertTrue(CompteurFermeture.aMontrer(t0 + 30_000L, t0, 1, verrouille = false))
    }

    @Test fun rien_sans_fermeture_ni_pendant_un_blocage() {
        assertFalse(CompteurFermeture.aMontrer(0L, t0, 10, verrouille = false))
        assertFalse(CompteurFermeture.aMontrer(t0, t0, 10, verrouille = false))
        assertFalse(CompteurFermeture.aMontrer(t0 - 1, t0, 10, verrouille = false))
        assertFalse(CompteurFermeture.aMontrer(t0 + 60_000L, t0, 10, verrouille = true))
        assertFalse(CompteurFermeture.aMontrer(t0 + 60_000L, t0, 0, verrouille = false))
    }

    @Test fun decompte_en_minutes_et_secondes() {
        assertEquals("10:00", CompteurFermeture.decompte(10 * 60_000L))
        assertEquals("9:05", CompteurFermeture.decompte(9 * 60_000L + 4_200L))
        assertEquals("0:01", CompteurFermeture.decompte(1L))
        assertEquals("0:00", CompteurFermeture.decompte(-5L))
        assertEquals("60:00", CompteurFermeture.decompte(60 * 60_000L))
    }

    @Test fun le_defaut_est_parmi_les_choix() {
        assertTrue(CompteurFermeture.DEFAUT_MIN in CompteurFermeture.CHOIX_MIN)
        assertTrue(CompteurFermeture.CHOIX_MIN.all { it in 1..60 })
    }
}
