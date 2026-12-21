// SPDX-License-Identifier: MIT
package org.soprez.vision

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** 1.106.0 : la forme d'un widget Home Assistant choisie à la télécommande. */
class FormesWidgetTest {
    private fun capteur(etat: String = "19.6") =
        WidgetsHa.Entite("sensor.salon_temperature", "Salon", "sensor", "", "°C", "temperature", etat, emptyMap(), emptyList(), emptyList())

    @Test fun un_capteur_numerique_a_indicateur_jauge_courbe_et_barres() {
        val f = WidgetsHa.formes(capteur())
        assertEquals(WidgetsHa.Forme(WidgetsHa.TUILE), f.first())
        assertTrue(WidgetsHa.Forme(WidgetsHa.JAUGE) in f)
        assertTrue(WidgetsHa.Forme(WidgetsHa.GRAPHIQUE, "ligne", "24h") in f)
        assertTrue(WidgetsHa.Forme(WidgetsHa.GRAPHIQUE, "barres", "7j") in f)
        // La mini-carte demande plusieurs entités : pas une forme d'une seule.
        assertFalse(f.any { it.style == WidgetsHa.MINI_CARTE })
        assertEquals(f.size, f.toSet().size)
    }

    @Test fun changer_de_forme_garde_le_reste_et_prend_la_taille_du_style() {
        val r = WidgetsHa.Reglage("zone-sensor.salon_temperature", listOf("sensor.salon_temperature"), WidgetsHa.TUILE, 2, 1, libelle = "Salon")
        val g = WidgetsHa.avecForme(r, WidgetsHa.Forme(WidgetsHa.GRAPHIQUE, "barres", "7j"))
        assertEquals(WidgetsHa.GRAPHIQUE, g.style)
        assertEquals("barres", g.variante)
        assertEquals("7j", g.periode)
        assertEquals(WidgetsHa.taillesPermises(WidgetsHa.GRAPHIQUE).first(), g.w to g.h)
        assertEquals("Salon", g.libelle)
        assertEquals(WidgetsHa.Forme(WidgetsHa.GRAPHIQUE, "barres", "7j"), WidgetsHa.formeDe(g))
        // Même style, autre variante : la taille reste.
        val l = WidgetsHa.avecForme(g.copy(w = 4, h = 3), WidgetsHa.Forme(WidgetsHa.GRAPHIQUE, "ligne", "24h"))
        assertEquals(4 to 3, l.w to l.h)
        // Hors graphique, variante et période ne distinguent pas deux formes.
        assertEquals(WidgetsHa.Forme(WidgetsHa.TUILE), WidgetsHa.formeDe(r.copy(variante = "barres")))
    }
}
