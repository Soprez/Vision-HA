// SPDX-License-Identifier: MIT
package org.soprez.vision

import org.junit.Assert.assertEquals
import org.junit.Test
import org.soprez.vision.DispositionAccueil.TailleWidget

/** 1.122.0 : la grille libre reprend les zones de la disposition « Vertical » sans rien déplacer à l'écran. */
class GrilleLibreTest {
    @Test fun colonneAGauche_zoneDroiteDecalee() {
        val r = DispositionAccueil.versLibre(DispositionAccueil.COLONNE_GAUCHE, 6, listOf(
            Triple(DispositionAccueil.ZONE_D, listOf("horloge", "ha:climate.salon"), mapOf("horloge" to TailleWidget(2, 0, 0, 0), "ha:climate.salon" to TailleWidget(4, 9, 2, 0))),
            Triple(DispositionAccueil.ZONE_H, listOf("meteo"), mapOf("meteo" to null)),
        ), sansColonne = false)
        assertEquals(listOf(DispositionAccueil.APPLIS, "horloge", "ha:climate.salon", "meteo"), r.codes)
        assertEquals(TailleWidget(3, 0, 0, 0), r.tailles[DispositionAccueil.APPLIS])
        assertEquals(TailleWidget(2, 0, 3, 0), r.tailles["horloge"])
        assertEquals(TailleWidget(4, 9, 5, 0), r.tailles["ha:climate.salon"])
        assertEquals(TailleWidget(2, 0), r.tailles["meteo"])
    }

    @Test fun colonneADroite_etAuCentre() {
        val d = DispositionAccueil.versLibre(DispositionAccueil.COLONNE_DROITE, 6, listOf(
            Triple(DispositionAccueil.ZONE_G, listOf("horloge"), mapOf("horloge" to TailleWidget(2, 0, 1, 3)))), sansColonne = false)
        assertEquals(TailleWidget(3, 0, 6, 0), d.tailles[DispositionAccueil.APPLIS])
        assertEquals(TailleWidget(2, 0, 1, 3), d.tailles["horloge"])
        val c = DispositionAccueil.versLibre(DispositionAccueil.COLONNE_CENTRE, 4, listOf(
            Triple(DispositionAccueil.ZONE_G, listOf("a"), mapOf("a" to TailleWidget(2, 0, 0, 0))),
            Triple(DispositionAccueil.ZONE_D, listOf("b"), mapOf("b" to TailleWidget(2, 0, 2, 0)))), sansColonne = false)
        assertEquals(TailleWidget(3, 0, 4, 0), c.tailles[DispositionAccueil.APPLIS])
        assertEquals(TailleWidget(2, 0, 9, 0), c.tailles["b"])
        assertEquals(11, DispositionAccueil.pistesLibre(DispositionAccueil.COLONNE_CENTRE, 2))
        assertEquals(9, DispositionAccueil.pistesLibre(DispositionAccueil.COLONNE_GAUCHE, 3))
    }

    @Test fun sansColonne_pasDeTuileApplis() {
        val r = DispositionAccueil.versLibre(DispositionAccueil.COLONNE_GAUCHE, 6, listOf(
            Triple(DispositionAccueil.ZONE_D, listOf("horloge"), mapOf("horloge" to TailleWidget(2, 0, 1, 0)))), sansColonne = true)
        assertEquals(listOf("horloge"), r.codes)
        assertEquals(TailleWidget(2, 0, 1, 0), r.tailles["horloge"])
    }
}
