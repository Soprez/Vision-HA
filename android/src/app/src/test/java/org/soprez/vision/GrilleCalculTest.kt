// SPDX-License-Identifier: MIT
package org.soprez.vision

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Test

/** 1.105.0 : la grille des zones de widgets de la télé (taille au contenu, placement, déplacer, redimensionner). */
class GrilleCalculTest {
    private fun chevauche(a: GrilleCalcul.Case, b: GrilleCalcul.Case) = a.x < b.x + b.w && b.x < a.x + a.w && a.y < b.bas && b.y < a.bas

    @Test fun hauteur_au_contenu_arrondie_a_la_rangee() {
        // pas 28 (rangée 12 + écart 16) : 212 px de contenu ne tiennent pas en 8 rangées (208 px) : 9 rangées.
        assertEquals(9, GrilleCalcul.rangees(212, 28, 16))
        assertEquals(236, GrilleCalcul.hauteurPx(9, 28, 16))
        assertEquals(8, GrilleCalcul.rangees(208, 28, 16))  // pile poil : aucun pixel en trop
        assertEquals(1, GrilleCalcul.rangees(0, 28, 16))
    }

    @Test fun jamais_sous_le_contenu() {
        assertEquals(9, GrilleCalcul.hauteurGardee(0, 9))
        assertEquals(9, GrilleCalcul.hauteurGardee(4, 9))
        assertEquals(14, GrilleCalcul.hauteurGardee(14, 9))
    }

    @Test fun placement_sans_trou_ni_chevauchement() {
        val c = GrilleCalcul.placer(listOf(4 to 10, 2 to 6, 2 to 5, 2 to 5, 6 to 3), 6)
        assertEquals(GrilleCalcul.Case(0, 0, 4, 10), c[0])
        assertEquals(GrilleCalcul.Case(4, 0, 2, 6), c[1])
        assertEquals(GrilleCalcul.Case(4, 6, 2, 5), c[2])  // sous le voisin de droite, pas en bas de tout
        for (i in c.indices) for (j in c.indices) if (i < j) assertFalse(chevauche(c[i], c[j]))
    }

    @Test fun deplacer_pousse_les_autres_vers_le_bas() {
        val v = listOf(GrilleCalcul.Voulu(2, 4, 0, 0), GrilleCalcul.Voulu(2, 4, 2, 0), GrilleCalcul.Voulu(2, 4, 0, 0))
        // Le troisième est déplacé sur la place du premier : il la prend, le premier descend juste dessous.
        val c = GrilleCalcul.placer(v, 4, 2)
        assertEquals(GrilleCalcul.Case(0, 0, 2, 4), c[2])
        assertEquals(GrilleCalcul.Case(0, 4, 2, 4), c[0])
        assertEquals(GrilleCalcul.Case(2, 0, 2, 4), c[1])
    }

    @Test fun bornes_du_redimensionnement_et_du_deplacement() {
        // Hauteur : pas sous le contenu (5), pas au-delà du bord (30 rangées, widget en rangée 20 -> 10 au plus).
        assertEquals(6 to 10, GrilleCalcul.borner(9, 40, 6, 5, 20, 30))
        assertEquals(1 to 5, GrilleCalcul.borner(0, 2, 6, 5, 20, 30))
        assertEquals(4 to 26, GrilleCalcul.bornerPlace(9, 99, 2, 4, 6, 30))
        assertEquals(0 to 0, GrilleCalcul.bornerPlace(-1, -3, 2, 4, 6, 30))
    }

    @Test fun largeurs_en_pistes() {
        // 3 colonnes = 6 pistes sur 1000 px, écart 16 : une piste fait (1000 - 80) / 6.
        assertEquals(153, GrilleCalcul.largeurPx(1, 1000, 6, 16))
        assertEquals(1000, GrilleCalcul.largeurPx(6, 1000, 6, 16))
        assertEquals(4, GrilleCalcul.largeurDefaut(true, 6))
        assertEquals(4, GrilleCalcul.largeurDefaut(true, 4))
        assertEquals(2, GrilleCalcul.largeurDefaut(false, 6))
    }

    @Test fun taille_enregistree() {
        assertEquals(DispositionAccueil.TailleWidget(4, 11, 0, 7), DispositionAccueil.lireTaille("4,11,0,7"))
        assertEquals(DispositionAccueil.TailleWidget(2, 0), DispositionAccueil.lireTaille("2,0"))
        assertEquals(DispositionAccueil.TailleWidget(2, 0), DispositionAccueil.lireTaille("2,0,-1,-1"))
        assertNull(DispositionAccueil.lireTaille("x,1"))
        assertNull(DispositionAccueil.lireTaille("0,3"))
        assertEquals("4,11,0,7", DispositionAccueil.ecrireTaille(DispositionAccueil.TailleWidget(4, 11, 0, 7)))
    }

    @Test fun demandes_seulement_pour_qui_peut_trancher() {
        assertFalse(Garde.peutTrancherDemandes(setOf("accueil", "messages"), parent = true))
        org.junit.Assert.assertTrue(Garde.peutTrancherDemandes(setOf("approuver"), parent = false))
        org.junit.Assert.assertTrue(Garde.peutTrancherDemandes(setOf("gerer"), parent = false))
        org.junit.Assert.assertTrue(Garde.peutTrancherDemandes(emptySet(), parent = true))
        assertFalse(Garde.peutTrancherDemandes(emptySet(), parent = false))
    }
}
