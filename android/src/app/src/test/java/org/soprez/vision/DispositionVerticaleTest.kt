package org.soprez.vision

import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/**
 * 1.111.0 (l'auteur : « sur l'autre télé, je peux pas redimensionner ni positionner mes widgets ») : « Vertical » est la
 * disposition par défaut de la télé, et une télé restée en « Rangées » sans l'avoir choisi y passe en gardant ses widgets.
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class DispositionVerticaleTest {
    @Test fun les_widgets_de_l_accueil_passent_dans_la_zone() {
        val zoneHaut = listOf(ZoneHaut.HORLOGE, ZoneHaut.CLASSIQUE)
        val poses = listOf("widget:chauffage", "ha:climate.salon", "widget:inconnu", "widget:chauffage")
        assertEquals(listOf(ZoneHaut.HORLOGE, "widget:chauffage", "ha:climate.salon"), DispositionAccueil.versVertical(zoneHaut, poses))
    }

    @Test fun vertical_par_defaut() {
        val ctx = org.robolectric.RuntimeEnvironment.getApplication()
        assertEquals(DispositionAccueil.TELE_VERTICAL, DispositionAccueil.disposTele(ctx))
    }
}
