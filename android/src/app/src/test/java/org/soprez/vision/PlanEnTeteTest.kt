// SPDX-License-Identifier: MIT
package org.soprez.vision

import org.junit.Assert.assertEquals
import org.junit.Test
import org.soprez.vision.DispositionAccueil.PLAN
import org.soprez.vision.DispositionAccueil.TailleWidget

/** 1.124.0 : le plan du lieu, posé en dernier, se voit quand même sans faire défiler l'accueil de la télé. */
class PlanEnTeteTest {
    @Test fun place_du_cote_libre() {
        assertEquals("applis à droite", TailleWidget(4, 0, 0, 0), DispositionAccueil.placePlan(4, 9, TailleWidget(3, 0, 6, 0)))
        assertEquals("applis à gauche", TailleWidget(4, 0, 3, 0), DispositionAccueil.placePlan(4, 9, TailleWidget(3, 0, 0, 0)))
        assertEquals("jamais sur la colonne", TailleWidget(2, 0, 0, 0), DispositionAccueil.placePlan(4, 7, TailleWidget(3, 0, 2, 0)))
        assertEquals("sans colonne", TailleWidget(4, 0, 0, 0), DispositionAccueil.placePlan(4, 6, null))
    }

    @Test fun devant_sauf_si_on_l_a_deplace() {
        assertEquals(listOf(PLAN, "a", "b"), DispositionAccueil.planDevant(listOf("a", "b", PLAN), false))
        assertEquals(listOf("a", PLAN), DispositionAccueil.planDevant(listOf("a", PLAN), true))
        assertEquals(listOf("a"), DispositionAccueil.planDevant(listOf("a"), false))
    }

    /** Quatre tuiles, dont une posée à la main en haut : le plan est en haut, les autres descendent, la colonne ne bouge pas. */
    @Test fun les_autres_tuiles_laissent_la_place() {
        val plan = DispositionAccueil.placePlan(4, 9, TailleWidget(3, 0, 6, 0))
        val cases = GrilleCalcul.placer(listOf(GrilleCalcul.Voulu(plan.pistes, 9, plan.x, plan.y), GrilleCalcul.Voulu(3, 18, 6, 0),
            GrilleCalcul.Voulu(2, 4, 0, 0), GrilleCalcul.Voulu(2, 4), GrilleCalcul.Voulu(2, 4)), 9, -1)
        assertEquals(GrilleCalcul.Case(0, 0, 4, 9), cases[0])
        assertEquals(GrilleCalcul.Case(6, 0, 3, 18), cases[1])
        assertEquals(9, cases[2].y)
        assertEquals(GrilleCalcul.Case(4, 0, 2, 4), cases[3])
    }
}
