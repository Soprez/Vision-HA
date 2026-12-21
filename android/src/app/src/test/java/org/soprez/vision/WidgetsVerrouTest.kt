// SPDX-License-Identifier: MIT
package org.soprez.vision

import org.junit.Assert.assertEquals
import org.junit.Test

/** 1.103.0 : les widgets de l'écran de blocage, choisis sur l'appareil (même règle que l'agent PC 1.107.0). */
class WidgetsVerrouTest {
    private val ids = listOf("horloge", "sensor.a", "sensor.b", "sensor.c", "sensor.d", "sensor.e", "sensor.f")

    @Test fun sansChoixLesCinqPremiers() =
        assertEquals(listOf("horloge", "sensor.a", "sensor.b", "sensor.c", "sensor.d"), WidgetsVerrou.trier(ids, emptySet(), emptyList()))

    @Test fun lesCachesLaissentPlaceAuxSuivants() =
        assertEquals(listOf("horloge", "sensor.b", "sensor.c", "sensor.d", "sensor.e"), WidgetsVerrou.trier(ids, setOf("sensor.a"), emptyList()))

    @Test fun lOrdreChoisiPasseDevant() =
        assertEquals(listOf("sensor.c", "horloge", "sensor.b"), WidgetsVerrou.trier(ids.take(4), setOf("sensor.a"), listOf("sensor.c", "horloge")))

    @Test fun toutCacheRienAMontrer() =
        assertEquals(emptyList<String>(), WidgetsVerrou.trier(ids, ids.toSet(), emptyList()))

    @Test fun rangerGardeLesCaches() =
        assertEquals(listOf("sensor.b", "horloge", "sensor.a"), WidgetsVerrou.ranger(listOf("horloge", "sensor.a", "sensor.b"), listOf("sensor.b")))

    @Test fun monterEchangeAvecLePrecedent() {
        assertEquals(listOf("b", "a", "c"), WidgetsVerrou.monter(listOf("a", "b", "c"), "b"))
        assertEquals(listOf("a", "b", "c"), WidgetsVerrou.monter(listOf("a", "b", "c"), "a"))
        assertEquals(listOf("a", "b", "c"), WidgetsVerrou.monter(listOf("a", "b", "c"), "z"))
    }
}
