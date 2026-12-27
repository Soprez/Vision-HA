// SPDX-License-Identifier: MIT
package org.soprez.vision

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/** 1.116.0 : « Filtrage DNS (VPN) » : le bloc du relevé, le choix en cours, et la coupure par la liste des modules. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class FiltrageVpnTest {
    @Test fun sans_bloc_pas_de_reglage() = assertNull(FiltrageVpn.lire(null))

    @Test fun le_bloc_du_releve() {
        val actif = FiltrageVpn.lire(JSONObject("""{"coupe":false,"jusqua":0}"""))!!
        assertFalse(actif.coupe)
        assertEquals(FiltrageVpn.ACTIF, FiltrageVpn.choixActuel(actif))
        val heure = FiltrageVpn.lire(JSONObject("""{"coupe":true,"jusqua":1893456000}"""))!!
        assertEquals(1893456000_000L, heure.jusquaMs)
        assertEquals(FiltrageVpn.HEURE, FiltrageVpn.choixActuel(heure))
        val coupe = FiltrageVpn.lire(JSONObject("""{"coupe":true,"jusqua":0}"""))!!
        assertTrue(coupe.coupe)
        assertEquals(FiltrageVpn.COUPE, FiltrageVpn.choixActuel(coupe))
    }

    /** La liste sans « filtrage » coupe le module (donc le VPN) ; avec, elle le reprend. */
    @Test fun la_coupure_passe_par_les_modules() {
        val avec = Modules.lire(JSONObject("""{"modules":["filtrage","temps"]}"""))
        val sans = Modules.lire(JSONObject("""{"modules":["temps"]}"""))
        assertTrue(Modules.coupes(avec, sans).contains("filtrage"))
        assertTrue(Modules.repris(sans, avec).contains("filtrage"))
    }
}
