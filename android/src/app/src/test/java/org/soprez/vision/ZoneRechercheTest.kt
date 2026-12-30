// SPDX-License-Identifier: MIT
package org.soprez.vision

import org.junit.Assert.assertEquals
import org.junit.Test

/** La recherche dans la liste des widgets d'une zone (1.124.0) : sans accents ni casse, choisis toujours montrés, liste bornée. */
class ZoneRechercheTest {
    private val noms = mapOf("ha:sensor.cuve" to "Fioul restant", "ha:climate.salon" to "Température du salon", "horloge" to "Horloge")
    private fun nom(c: String) = noms[c] ?: c

    @Test fun sansRecherche_choisisPuisCatalogue() {
        val t = ZoneHaut.trier(listOf("horloge", "ha:sensor.cuve", "ha:climate.salon"), setOf("ha:climate.salon"), "", 80, ::nom)
        assertEquals(listOf("ha:climate.salon", "horloge", "ha:sensor.cuve"), t.montres)
        assertEquals(0, t.caches)
    }

    @Test fun rechercheSansAccentsSurNomEtCode() {
        val ordre = listOf("horloge", "ha:sensor.cuve", "ha:climate.salon")
        assertEquals(listOf("ha:climate.salon"), ZoneHaut.trier(ordre, emptySet(), "TEMPERATURE", 80, ::nom).montres)
        assertEquals(listOf("ha:sensor.cuve"), ZoneHaut.trier(ordre, emptySet(), "cuve", 80, ::nom).montres)
        assertEquals(emptyList<String>(), ZoneHaut.trier(ordre, emptySet(), "zzz", 80, ::nom).montres)
    }

    @Test fun listeBornee() {
        val ordre = (1..200).map { "ha:sensor.s$it" }
        val t = ZoneHaut.trier(ordre, setOf("ha:sensor.s150"), "", 80, ::nom)
        assertEquals(80, t.montres.size)
        assertEquals("ha:sensor.s150", t.montres.first())
        assertEquals(120, t.caches)
    }
}
