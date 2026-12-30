// SPDX-License-Identifier: MIT
package org.soprez.vision

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

/** 1.124.0 : « Mon espace » : ce qui est lu, la marge du chauffage, la télécommande, le tour de la pièce. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], qualifiers = "fr-rFR")
class MonEspaceTest {
    private fun page(personne: String) = MonEspace.lire(JSONObject("""{"ok":true,"personne":$personne}"""))

    private val chauffage = """{"mesure":19.4,"consigne":20.0,"prevu":20.0,"ecart":2,"pas":0.5,"reglable":true,"raison":"","chauffe":true,"unite":"°C","min":18.0,"max":22.0}"""

    @Test fun rien_de_regle() {
        assertNull(page("null"))
        val p = page("""{"piece":"","temperature":null,"devoirs":null,"notes":null,"chauffage":null,"appareils":[],"allumes":[],"a_faire":[],"vue":null}""")!!
        assertNull(p.chauffage); assertNull(p.devoirs); assertNull(p.notes); assertNull(p.vue); assertTrue(p.appareils.isEmpty())
    }

    @Test fun la_consigne_reste_dans_la_marge() {
        val c = page("""{"chauffage":$chauffage}""")!!.chauffage!!
        assertEquals(20.5, MonEspace.consigne(c, 20.0, 1)!!, 0.0)
        assertEquals(22.0, MonEspace.consigne(c, 22.0, 1)!!, 0.0)
        assertEquals(18.0, MonEspace.consigne(c, 18.0, -1)!!, 0.0)
        // Une tête tournée à la main hors de la marge y revient.
        assertEquals(22.0, MonEspace.consigne(c, 26.0, -1)!!, 0.0)
        assertNull("suspendu : rien ne part", MonEspace.consigne(c.copy(reglable = false), 20.0, 1))
        // Sans marge connue, le réglage n'est jamais proposé.
        assertFalse(page("""{"chauffage":{"consigne":20,"reglable":true}}""")!!.chauffage!!.reglable)
    }

    @Test fun la_telecommande_ne_montre_que_les_gestes_permis() {
        assertEquals(listOf(listOf("eteindre"), listOf("moins")), MonEspace.rangees(listOf("eteindre", "moins")))
        assertEquals(listOf("gauche", "ok", "droite"), MonEspace.rangees(listOf("ok", "haut", "bas", "gauche", "droite"))[1])
        assertTrue(MonEspace.rangees(emptyList()).isEmpty())
    }

    @Test fun un_geste_garde_le_reste_de_la_page() {
        val p = page("""{"chauffage":$chauffage,"devoirs":[{"date":"2026-01-05","matiere":"Maths","texte":"Ex 3","fait":false}],
            "appareils":[{"cle":"a1","nom":"Lampe","genre":"lampe","allume":false,"gestes":["allumer","eteindre"],"raison":""}],"allumes":[]}""")!!
        val q = MonEspace.apresGeste(p, JSONObject("""{"ok":true,"chauffage":null,"appareils":[{"cle":"a1","nom":"Lampe","genre":"lampe","allume":true,"gestes":[]}],"allumes":["lampe"]}"""))
        assertTrue(q.appareils.single().allume); assertEquals(listOf("lampe"), q.allumes); assertEquals(1, q.devoirs!!.size); assertNull(q.chauffage)
        assertEquals("un refus sans état ne change rien", p, MonEspace.apresGeste(p, JSONObject("""{"ok":false}""")))
    }

    @Test fun le_tour_de_la_piece() {
        val texte = """{"taille":[960,557],"calques":{"tele":[[204,114],null]},"places":{"tele":[[35.4,41.0],null]}}"""
        val t = MonEspace.lireTour(texte, 2)!!
        assertNull(t.calques["tele"]!![1])
        assertNull("une image de trop", MonEspace.lireTour(texte, 3)); assertNull(MonEspace.lireTour("abîmé", 2))
        val tele = MonEspace.Appareil("a", "Télé", "tele", true, emptyList(), "", null, "", "tele", MonEspace.Point(1f, 2f))
        assertEquals(35.4f, MonEspace.place(tele, t, 0)!!.x, 0.01f)
        assertNull("cachée derrière un mur", MonEspace.place(tele, t, 1))
        assertEquals("sans tour : la place réglée", 1f, MonEspace.place(tele, null, 0)!!.x, 0f)
        assertNull(MonEspace.place(tele, null, 1))
        assertEquals(35, MonEspace.boucle(-1, 36)); assertEquals(0, MonEspace.boucle(36, 36)); assertEquals(0, MonEspace.boucle(5, 0))
        assertEquals((0 until 36).toList(), MonEspace.ordre(36).sorted())
        assertEquals(listOf(0, 4, 8), MonEspace.ordre(36).take(3))
    }

    @Test fun les_jours() {
        val midi = java.util.Calendar.getInstance().apply { set(2026, 0, 5, 12, 0, 0) }.timeInMillis
        assertEquals(0, MonEspace.dansJours("2026-01-05", midi)); assertEquals(1, MonEspace.dansJours("2026-01-06", midi))
        assertNull(MonEspace.dansJours("demain", midi))
        assertEquals("20,5\u00A0°C", MonEspace.degres(20.5, "°C"))
    }

    @Test fun propose_seulement_avec_un_espace_et_jamais_a_un_decideur() {
        val ctx = RuntimeEnvironment.getApplication()
        val cfg = org.soprez.vision.Config(ctx).apply { id = "essai"; secret = "s".repeat(32); urlInterne = "http://127.0.0.1:9" }
        fun releve(espace: String) = Etat.appliquer(JSONObject("""{"action":"none"$espace}"""), null)
        try {
            releve(""); assertFalse("un Home Assistant d'avant", MonEspaceActivity.propose(ctx))
            releve(""","espace":true"""); assertEquals(cfg.inscrit && !cfg.modeParent, MonEspaceActivity.propose(ctx)); assertTrue(MonEspaceActivity.propose(ctx))
            releve(""","espace":false"""); assertFalse(MonEspaceActivity.propose(ctx))
        } finally { Etat.espace = false }
    }

    @Test fun le_message_d_annonce_ouvre_l_espace() {
        val ctx = RuntimeEnvironment.getApplication()
        org.soprez.vision.Config(ctx).apply { id = "essai"; secret = "s".repeat(32); urlInterne = "http://127.0.0.1:9" }
        Etat.espace = true
        try {
            val a = org.robolectric.Robolectric.buildActivity(MessageActivity::class.java,
                MessageActivity.intention(ctx, "Il y a du nouveau", "Regarde !", false, null, null, MonEspace.LIEN)).setup().get()
            val b = bouton(a.window.decorView, "Regarder")
            assertNotNull(b); b!!.performClick()
            assertEquals(MonEspaceActivity::class.java.name, shadowOf(a).nextStartedActivity.component!!.className)
            // Un autre message garde son simple « OK ».
            val o = org.robolectric.Robolectric.buildActivity(MessageActivity::class.java, MessageActivity.intention(ctx, "Vision", "Bonjour", false, null)).setup().get()
            assertNull(bouton(o.window.decorView, "Regarder"))
        } finally { Etat.espace = false }
    }

    private fun bouton(v: android.view.View, texte: String): android.view.View? {
        if (v is android.widget.Button && v.text.toString() == texte) return v
        if (v is android.view.ViewGroup) for (i in 0 until v.childCount) bouton(v.getChildAt(i), texte)?.let { return it }
        return null
    }
}
