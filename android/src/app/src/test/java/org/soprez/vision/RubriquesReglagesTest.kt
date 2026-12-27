// SPDX-License-Identifier: MIT
package org.soprez.vision

import android.app.Activity
import android.content.Intent
import android.view.View
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.robolectric.shadows.ShadowLooper
import java.util.concurrent.TimeUnit

/** 1.116.0 : Réglages en six rubriques : chacune s'ouvre, montre ses réglages, et Retour ramène à la liste. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], qualifiers = "fr-w412dp-h915dp-port-xxhdpi")
class RubriquesReglagesTest {
    private val attendus = mapOf(
        Rubriques.APPARENCE to listOf("r_couleurs", "r_disposition", "liste_applis", "accueil_defaut"),
        Rubriques.VERROU to listOf("widgets_verrou"),
        Rubriques.NOTIFICATIONS to listOf("son_messages", "preavis_compteur"),
        Rubriques.INTERNET to listOf("reseau_local", "filtrage_vpn"),
        Rubriques.SECURITE to emptyList(),
        Rubriques.APPAREIL to listOf("mode_appareil", "cache_images"),
    )

    @After fun nettoyer() { Etat.filtrageVpn = null; Etat.parent = false }

    private fun ligne(a: Activity, tag: String): View? = a.window.decorView.findViewWithTag(tag)
    private fun attendre() = ShadowLooper.idleMainLooper(300, TimeUnit.MILLISECONDS)

    private fun ouvrir(): Activity {
        val ctx = RuntimeEnvironment.getApplication()
        org.soprez.vision.Config(ctx).apply { id = "essai"; secret = "s".repeat(32); urlInterne = "http://127.0.0.1:9"; urlExterne = ""; urlActive = ""; nom = "Téléphone" }
        Etat.parent = true
        val a = Robolectric.buildActivity(SetupActivity::class.java,
            Intent(ctx, SetupActivity::class.java).putExtra(SetupActivity.EXTRA_ESPACE, Espaces.REGLAGES)).setup().get()
        attendre()
        return a
    }

    @Test fun chaque_rubrique_montre_ses_reglages_et_retour_ramene_a_la_liste() {
        Etat.filtrageVpn = FiltrageVpn.Bloc(coupe = true, jusquaMs = 0)
        val a = ouvrir()
        assertEquals(Rubriques.TOUTES.toSet(), attendus.keys)
        for ((r, tags) in attendus) {
            assertNotNull("ligne $r", ligne(a, "rubrique_$r"))
            ligne(a, "rubrique_$r")!!.performClick(); attendre()
            for (t in tags) assertNotNull("$r : $t", ligne(a, t))
            @Suppress("DEPRECATION") a.onBackPressed(); attendre()
            assertFalse("$r : Retour quitte Réglages", a.isFinishing)
        }
        assertNotNull(ligne(a, "rubrique_${Rubriques.APPARENCE}"))
    }

    @Test fun pas_de_filtrage_sans_le_bloc_de_home_assistant() {
        val a = ouvrir()
        ligne(a, "rubrique_${Rubriques.INTERNET}")!!.performClick(); attendre()
        assertNotNull(ligne(a, "reseau_local"))
        assertNull(ligne(a, "filtrage_vpn"))
    }
}
