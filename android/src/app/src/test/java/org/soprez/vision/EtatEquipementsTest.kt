// SPDX-License-Identifier: MIT
package org.soprez.vision

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config

/** 1.119.0 : l'état des équipements lu du relevé. Robolectric : le vrai org.json et les vrais textes. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], qualifiers = "fr-rFR")
class EtatEquipementsTest {
    private fun lire(liste: String) = EtatEquipements.lire(JSONObject("""{"equipements":{"soucis":0,"liste":$liste}}"""))

    @Test fun rien_a_montrer() {
        assertNull("un Home Assistant d'avant", EtatEquipements.lire(JSONObject("""{"ok":true}""")))
        assertNull("rien de réglé", EtatEquipements.lire(JSONObject("""{"equipements":null}""")))
        assertNull(lire("[]"))
    }

    @Test fun les_soucis_d_abord_et_une_attente_n_en_est_pas_un() {
        val l = lire("""[{"nom":"A","etat":"ok"},{"nom":"B","etat":"attente"},{"nom":"C","etat":"coupe"},{"nom":"D","etat":"fige"}]""")!!
        assertEquals(listOf("C", "D", "A", "B"), l.map { it.nom })
        assertEquals(2, l.count { it.souci })
    }

    @Test fun les_phrases() {
        val ctx = RuntimeEnvironment.getApplication()
        val s = System.currentTimeMillis() / 1000
        val l = lire("""[{"nom":"A","etat":"defaut","valeur":"5","depuis":0},{"nom":"B","etat":"coupe","depuis":$s},{"nom":"C","etat":"ok","depuis":0,"releve":$s}]""")!!
        assertEquals("En défaut (5)", EtatEquipements.phrase(ctx, l[0]))
        assertTrue(EtatEquipements.phrase(ctx, l[1]).startsWith("Injoignable depuis "))
        assertEquals("En marche", EtatEquipements.phrase(ctx, l[2]))
        assertTrue(EtatEquipements.releve(ctx, l[2]).startsWith("Dernier relevé : "))
        assertEquals("", EtatEquipements.releve(ctx, l[0]))
    }
}
