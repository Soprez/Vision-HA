// SPDX-License-Identifier: MIT
package org.soprez.vision

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/** 1.125.0 : ce que l'appli lit des réponses de Home Assistant pour le plan et sa page en grand. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], application = android.app.Application::class)
class MaisonPageTest {
    @Test fun une_vue_d_un_home_assistant_d_avant_reste_la_meme() {
        val v = PlanLieu.lire(org.json.JSONObject("""{"vues":[{"id":"v","nom":"Haut","ou":["veille"],"pieces":[{"id":"a","nom":"A"}],"duree":20}]}""")).single()
        assertEquals(0L, v.pieceMs); assertFalse(v.piloter); assertNull(v.reseau); assertEquals("", v.mode); assertNull(PlanLieu.etape(v, 0))
    }

    @Test fun la_page_en_grand() {
        val p = MaisonPage.lire(org.json.JSONObject("""{"niveaux":[{"id":"n","nom":"Haut","pieces":[{"id":"a","nom":"A","temperature":null,"appareils":[
            {"cle":"k","nom":"Radiateur","genre":"chauffage","la":true,"allume":false,"gestes":["consigne"],"mesure":19,"consigne":20,"min":7,"max":20.5}]}],
            "cameras":[{"id":"c","nom":"Porte"}]}],"mode":{"nom":"Mode","options":["Jour","Nuit"],"choisi":"Jour"},"reseau":null}"""))
        val a = p.niveaux[0].pieces[0].appareils[0]
        assertNull(p.niveaux[0].pieces[0].temperature); assertEquals(listOf("Jour", "Nuit"), p.mode?.options); assertEquals("c", p.cameras.single().id)
        assertEquals(20.5, MaisonPage.consigne(a, null, 1)!!, 0.0); assertEquals("jamais au-delà du maximum", 20.5, MaisonPage.consigne(a, 20.5, 1)!!, 0.0)
        assertEquals("c", MaisonPage.voisin(listOf("a", "b", "c"), 0, -1)); assertNull(MaisonPage.voisin(emptyList<String>(), 0, 1))
    }

    @Test fun une_box_muette_n_est_pas_une_box_coupee() {
        val r = PlanLieu.reseau(org.json.JSONObject("""{"suivi":["etat","wifi"],"connecte":null,"wifi":false,"descendant":null}"""))!!
        assertNull(r.connecte); assertEquals(false, r.wifi); assertNull(r.descendant); assertNull(r.x)
    }
}
