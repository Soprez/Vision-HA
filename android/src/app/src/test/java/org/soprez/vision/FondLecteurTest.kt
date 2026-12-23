// SPDX-License-Identifier: MIT
package org.soprez.vision

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** 1.91.0 : le fond animé de l'accueil — styles, couleurs, légèreté (sans Android). */
class FondLecteurTest {
    @Test fun lesReglagesInconnusRetombentSurLeDefaut() {
        assertEquals(FondLecteur.Style.AURORE, FondLecteur.style("aurore"))
        assertEquals(FondLecteur.Style.AUCUN, FondLecteur.style("aucun"))
        assertEquals(FondLecteur.STYLE_DEFAUT, FondLecteur.style("n'importe quoi"))
        assertEquals(FondLecteur.STYLE_DEFAUT, FondLecteur.style(null as String?))
        // Les clés rangées sur l'appareil ne changent jamais (un réglage survit aux mises à jour).
        assertEquals(listOf("aucun", "ondes", "particules", "aurore", "degrade"), FondLecteur.Style.values().map { it.cle })
        assertEquals(listOf("douce", "moyenne", "vive"), FondLecteur.Intensite.values().map { it.cle })
    }

    @Test fun uneTeleModesteDessineMoinsSouvent() {
        assertEquals(30, FondLecteur.cadence(tele = false, modeste = false))
        assertTrue(FondLecteur.cadence(tele = true, modeste = false) < 30)
        assertTrue(FondLecteur.cadence(tele = true, modeste = true) < FondLecteur.cadence(tele = true, modeste = false))
    }

    @Test fun lesCouleursDuThemeRestentLisibles() {
        for (t in Themes.liste) {
            val c = FondLecteur.couleurs(t.fond, t.halos, t.pourpre, t.sombre)
            assertEquals(4, c.size)
            assertEquals(t.fond, c[0])
            for (x in c.drop(1)) {
                val l = FondLecteur.luminance(x)
                if (t.sombre) assertTrue("${t.nom} : teinte trop claire ($l)", l <= 0.42f + 1e-3f)
                else assertTrue("${t.nom} : teinte trop sombre ($l)", l >= 0.62f - 1e-3f || l >= FondLecteur.luminance(t.fond) - 0.25f)
            }
        }
    }

    @Test fun lOpaciteResteUnVoile() {
        for (i in FondLecteur.Intensite.values()) {
            val o = FondLecteur.opacite(0.6f, i)
            assertTrue(o in 0f..0.85f)
        }
        assertTrue(FondLecteur.opacite(0.3f, FondLecteur.Intensite.DOUCE) < FondLecteur.opacite(0.3f, FondLecteur.Intensite.VIVE))
    }

    @Test fun leBruitEstDeterministeEtBorne() {
        assertEquals(FondLecteur.bruit(0.7f, 12.3f, 2), FondLecteur.bruit(0.7f, 12.3f, 2), 0f)
        for (k in 0 until 200) {
            val b = FondLecteur.bruit(k * 0.37f, k * 1.9f, k % 7)
            assertTrue(b in -1f..1f)
            val h = FondLecteur.hasard(k, k % 5)
            assertTrue(h in 0f..1f)
        }
        assertEquals(FondLecteur.hasard(17, 3), FondLecteur.hasard(17, 3), 0f)
    }

    @Test fun lesCouleursSeMelangentSansAndroid() {
        assertEquals(0xFF7F7F7F.toInt(), FondLecteur.melange(0xFF000000.toInt(), 0xFFFFFFFF.toInt(), 0.5f))
        assertArrayEquals(intArrayOf(0xFF000000.toInt()), intArrayOf(FondLecteur.melange(0xFF000000.toInt(), 0xFFFFFFFF.toInt(), 0f)))
        assertEquals(0xFFFFFFFF.toInt(), FondLecteur.melange(0xFF000000.toInt(), 0xFFFFFFFF.toInt(), 1f))
    }
}
