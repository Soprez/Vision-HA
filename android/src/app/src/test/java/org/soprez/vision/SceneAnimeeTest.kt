// SPDX-License-Identifier: MIT
package org.soprez.vision

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/** 1.96.0 : les animations des messages et « trop de bruit » sur la télé et le téléphone (comme l'agent PC 1.97.0). */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class SceneAnimeeTest {
    private fun recette() = JSONObject("""{"id":"colere","son":"sifflet","texte":"Trop de bruit !","duree":6,
        "image":"/api/pc_parental/animation/colere.png?v=1a2b3c4d","version":"1a2b3c4d","images":16,"colonnes":4,"taille":256,"ips":12}""")

    @Test fun lit_la_recette_de_home_assistant() {
        val r = SceneAnimee.Recette.lire(recette())!!
        assertEquals("colere", r.id); assertEquals("Trop de bruit !", r.texte); assertEquals("sifflet", r.son)
        assertEquals(6.0, r.dureeS, 0.0); assertEquals(16, r.images); assertEquals(4, r.colonnes); assertEquals(12.0, r.ips, 0.0)
        assertEquals("colere-1a2b3c4d.png", r.fichier)
    }

    @Test fun recette_bornee_ou_refusee() {
        val r = SceneAnimee.Recette.lire(recette().put("duree", 300).put("ips", 0).put("version", "../x"))!!
        assertEquals(20.0, r.dureeS, 0.0); assertEquals(1.0, r.ips, 0.0); assertEquals("x", r.version)
        assertNull(SceneAnimee.Recette.lire(null))
        assertNull(SceneAnimee.Recette.lire(recette().put("id", "../../etc")))
        assertNull(SceneAnimee.Recette.lire(recette().put("image", "")))
    }

    @Test fun adresse_de_la_planche() {
        assertEquals("http://10.1.1.5:8123/api/pc_parental/animation/bravo.png?v=1",
            SceneAnimee.url("http://10.1.1.5:8123/", "/api/pc_parental/animation/bravo.png?v=1"))
        assertNull(SceneAnimee.url("", "/api/x.png"))
        assertNull(SceneAnimee.url("http://10.1.1.5:8123", "javascript:x"))
    }

    @Test fun decoupe_la_planche_sans_deborder() {
        val c = SceneAnimee.cases(1024, 1024, 16, 4)
        assertEquals(16, c.size)
        assertEquals(SceneAnimee.Case(0, 0, 256), c[0])
        assertEquals(SceneAnimee.Case(768, 768, 256), c[15])
        assertEquals(8, SceneAnimee.cases(1024, 512, 16, 4).size)  // planche plus courte : on s'arrête avant de déborder
        assertTrue(SceneAnimee.cases(0, 0, 16, 4).isEmpty())
    }

    @Test fun cadence_en_boucle_ou_image_fixe() {
        assertEquals(0, SceneAnimee.image(0, 12.0, 16, true))
        assertEquals(12, SceneAnimee.image(1000, 12.0, 16, true))
        assertEquals(8, SceneAnimee.image(2000, 12.0, 16, true))  // 24 % 16
        assertEquals(0, SceneAnimee.image(2000, 12.0, 16, bouge = false))  // « Supprimer les animations »
    }

    @Test fun une_fois_par_message_et_silence_respecte() {
        assertEquals("ab12", SceneAnimee.cle(JSONObject().put("uid", "ab12").put("id", 3)))
        assertEquals("id:3", SceneAnimee.cle(JSONObject().put("id", 3)))
        assertEquals("", SceneAnimee.cle(JSONObject()))
        assertEquals(40, SceneAnimee.volumeMessage("ms-winsoundevent:Notification.Default", "selon"))
        assertEquals(0, SceneAnimee.volumeMessage("silent", "selon"))
        assertEquals(0, SceneAnimee.volumeMessage("", MessagesV2.SON_SILENCIEUX))
    }

    @Test fun son_synthetise_sans_fichier() {
        for (nom in listOf("fanfare", "cloche", "carillon", "pouf", "sifflet", "tictac")) {
            val pcm = SceneAnimee.synthese(nom, 40)
            assertNotNull(nom, pcm)
            assertTrue(nom, pcm!!.isNotEmpty() && pcm.any { it.toInt() != 0 })
        }
        assertEquals((SceneAnimee.TAUX * 1.4).toInt() + 1, SceneAnimee.synthese("sifflet", 40)!!.size)
        assertNull(SceneAnimee.synthese("aucun", 40))
        assertNull(SceneAnimee.synthese("fanfare", 0))
    }
}
