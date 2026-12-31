// SPDX-License-Identifier: MIT
package org.soprez.vision

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** 1.120.0 : le plan du lieu, ce qui se calcule sans Android. */
class PlanLieuTest {
    private fun det(cam: String, actif: Boolean, depuis: String, reste: Long = 20_000) = PlanLieu.Detection(PlanLieu.Camera(cam, cam), actif, depuis, reste)
    private fun vue(vararg d: PlanLieu.Detection) = listOf(PlanLieu.Vue("v", "", setOf("veille"), "", "", 0f, emptyList(), emptyList(), d.toList(), 60_000, true))

    @Test fun la_camera_reste_apres_la_fin_puis_se_repose() {
        val s = SuiviDetections()
        s.recevoir(vue(det("a", true, "10:00:00")), 1_000)
        assertEquals("a", s.montree(1_000)?.camera?.id)
        s.recevoir(vue(det("a", false, "10:00:12")), 13_000)
        assertEquals("a", s.montree(32_000)?.camera?.id)
        assertNull("20 s après la fin, le plan revient", s.montree(33_500))
        s.recevoir(vue(det("a", true, "10:00:40")), 41_000)
        assertNull("pas deux fois dans la minute", s.montree(41_000))
        assertEquals("après la pause, si la détection dure encore", "a", s.montree(94_000)?.camera?.id)
    }

    @Test fun la_plus_recente_l_emporte_et_celles_en_cours_d_abord() {
        val s = SuiviDetections()
        s.recevoir(vue(det("a", true, "10:00:00")), 0)
        assertEquals("a", s.montree(0)?.camera?.id)
        s.recevoir(vue(det("b", true, "10:00:05"), det("a", true, "10:00:00")), 5_000)
        assertEquals("b", s.montree(5_000)?.camera?.id)
        s.recevoir(vue(det("b", false, "10:00:15"), det("a", true, "10:00:00")), 15_000)
        assertEquals("a est encore en cours", "a", s.montree(15_000)?.camera?.id)
    }

    @Test fun une_detection_sans_fin_rend_l_ecran() {
        val s = SuiviDetections()
        s.recevoir(vue(det("a", true, "10:00:00")), 0)
        assertEquals("a", s.montree(0)?.camera?.id)
        assertEquals("a", s.montree(SuiviDetections.MAX_MS)?.camera?.id)
        assertNull(s.montree(SuiviDetections.MAX_MS + 1))
        assertNull("toujours la même : elle ne revient pas après la pause", s.montree(SuiviDetections.MAX_MS + 70_000))
        s.recevoir(vue(det("a", false, "10:05:00")), 300_000)
        s.recevoir(vue(det("a", true, "10:06:00")), 360_000)
        assertEquals("une nouvelle, si", "a", s.montree(360_000)?.camera?.id)
    }

    @Test fun fermee_par_l_utilisateur() {
        val s = SuiviDetections()
        s.recevoir(vue(det("a", true, "10:00:00")), 0)
        s.montree(0); s.fermer(100)
        assertNull(s.montree(200))
        s.recevoir(emptyList(), 300)
        assertNull(s.montree(300))
    }

    @Test fun les_etiquettes_ne_se_chevauchent_pas_et_restent_dans_la_zone() {
        val b = listOf(PlanLieu.Boite(100f, 40f, 200f, 100f), PlanLieu.Boite(100f, 40f, 210f, 110f), PlanLieu.Boite(100f, 40f, 0f, 0f), PlanLieu.Boite(100f, 40f, 190f, 90f))
        assertTrue(PlanLieu.ecarter(b, 0f, 0f, 400f, 300f, 4f))
        for (i in b.indices) {
            assertTrue(b[i].x >= 0 && b[i].y >= 0 && b[i].x + b[i].l <= 400 && b[i].y + b[i].h <= 300)
            for (k in i + 1 until b.size) assertFalse("$i sur $k",
                b[i].x < b[k].x + b[k].l && b[k].x < b[i].x + b[i].l && b[i].y < b[k].y + b[k].h && b[k].y < b[i].y + b[i].h)
        }
        assertFalse("pas la place", PlanLieu.ecarter(List(6) { PlanLieu.Boite(100f, 40f, 50f, 50f) }, 0f, 0f, 120f, 90f, 4f))
    }

    @Test fun la_grille_montre_toutes_les_pieces_lisibles() {
        val une = PlanLieu.grille(6, 900f, 500f, 7f, 20f, 40f)
        assertEquals(6, une.parPage); assertTrue(une.texte >= 20f); assertTrue(une.colonnes * une.lignes >= 6)
        val serree = PlanLieu.grille(20, 300f, 200f, 7f, 14f, 40f)
        assertTrue("sur plusieurs pages", serree.parPage < 20); assertTrue(serree.texte >= 14f)
        assertEquals(1, PlanLieu.grille(3, 20f, 10f, 9f, 14f, 40f).parPage)
    }

    @Test fun les_vues_defilent_dans_l_ordre_et_s_arretent_pendant_une_detection() {
        fun v(id: String, s: Long) = PlanLieu.Vue(id, id, setOf("accueil"), "", "", 0f, emptyList(), emptyList(), emptyList(), 60_000, true, s * 1000)
        val vues = listOf(v("bas", 10), v("haut", 5), v("dehors", 5))
        val d = PlanLieu.Defilement()
        assertFalse(d.avancer(vues, 100_000, false))
        assertEquals("bas", d.courante(vues)?.id)
        assertEquals(4_000L, d.resteMs(vues, 106_000))
        assertFalse(d.avancer(vues, 109_000, false))
        assertTrue(d.avancer(vues, 110_000, false)); assertEquals("haut", d.courante(vues)?.id)
        assertFalse("une détection garde la vue", d.avancer(vues, 130_000, true))
        assertFalse("elle a toute sa durée ensuite", d.avancer(vues, 134_000, false))
        assertTrue(d.avancer(vues, 135_000, false)); assertEquals("dehors", d.courante(vues)?.id)
        d.passer(vues, 136_000); assertEquals("OK passe à la suivante, puis au début", "bas", d.courante(vues)?.id)
        assertFalse(d.avancer(vues.take(1), 999_000, false))
        assertEquals("une vue retirée : la première prend sa place", "haut", d.courante(vues.drop(1))?.id)
    }

    private fun piece(id: String, vararg f: Pair<Float, Float>) = PlanLieu.Piece(id, id, null, null, f.toList(), null, 0)

    @Test fun piece_par_piece() {
        val v = PlanLieu.Vue("v", "", setOf("accueil"), "", "", 0f, listOf(piece("a"), piece("b"), piece("c")), emptyList(), emptyList(), 60_000, true, 30_000, 10_000)
        assertEquals("la première arrive depuis tout le niveau", PlanLieu.Etape(-1, 0, 0f), PlanLieu.etape(v, 0))
        assertEquals(PlanLieu.Etape(-1, 0, 1f), PlanLieu.etape(v, 5_000))
        assertEquals(PlanLieu.Etape(0, 1, 0.5f), PlanLieu.etape(v, 10_000 + PlanLieu.GLISSE_MS / 2))
        assertEquals("sans animation, elle est là tout de suite", PlanLieu.Etape(0, 1, 1f), PlanLieu.etape(v, 10_000, glisse = false))
        assertEquals("une vue seule recommence", PlanLieu.Etape(2, 0, 1f), PlanLieu.etape(v, 35_000))
        assertNull(PlanLieu.etape(PlanLieu.Vue("v", "", emptySet(), "", "", 0f, v.pieces, emptyList(), emptyList(), 0, true), 0))

        val d = PlanLieu.Defilement(); val l = listOf(v)
        assertFalse(d.avancer(l, 1_000, false))
        assertEquals("il se réveille pour la pièce suivante", 9_000L, d.resteMs(l, 2_000))
        d.suivante(l, 3_000); assertEquals(1, PlanLieu.etape(v, d.depuisMs(4_700))?.piece)
        d.suivante(l, 5_000); d.suivante(l, 6_000); assertEquals("après la dernière, la première", 0, PlanLieu.etape(v, d.depuisMs(7_700))?.piece)
        val autre = PlanLieu.Vue("w", "", setOf("accueil"), "", "", 0f, emptyList(), emptyList(), emptyList(), 0, true)
        val e = PlanLieu.Defilement(); e.avancer(listOf(v, autre), 0, false)
        repeat(3) { e.suivante(listOf(v, autre), 100L * it) }
        assertEquals("après la dernière pièce, la vue suivante", "w", e.courante(listOf(v, autre))?.id)
    }

    @Test fun le_cadre_d_une_piece() {
        val coin = piece("a", 0f to 0f, 30f to 0f, 30f to 40f, 0f to 40f)
        val c = PlanLieu.cadre(coin, 1.6f, 1.2f)
        assertTrue("toute la pièce", c.x <= 0.001f && c.y <= 0.001f && c.x + c.l >= 0.48f && c.y + c.h >= 0.4f)
        assertEquals("à la proportion de la zone", 1.2f, c.l / c.h, 0.001f)
        assertTrue("agrandie", c.l < 1.2f)
        val tout = PlanLieu.cadre(piece("b", 0f to 0f, 100f to 0f, 100f to 100f, 0f to 100f), 1.6f, 1.2f)
        assertEquals(PlanLieu.cadreEntier(1.6f, 1.2f), tout)
        assertTrue(PlanLieu.contient(coin, 10f, 20f)); assertFalse(PlanLieu.contient(coin, 50f, 20f)); assertFalse(PlanLieu.contient(piece("c"), 1f, 1f))
    }

    @Test fun une_vue_d_un_home_assistant_d_avant_reste_la_meme() {
        val v = PlanLieu.lire(org.json.JSONObject("""{"vues":[{"id":"v","nom":"Haut","ou":["veille"],"pieces":[{"id":"a","nom":"A"}],"duree":20}]}""")).single()
        assertEquals(0L, v.pieceMs); assertFalse(v.piloter); assertNull(v.reseau); assertEquals("", v.mode); assertNull(PlanLieu.etape(v, 0))
    }

    @Test fun les_debits_se_lisent() {
        java.util.Locale.setDefault(java.util.Locale.FRANCE)
        assertEquals("5,6" to false, PlanLieu.debit(5.63)); assertEquals("320" to false, PlanLieu.debit(319.6)); assertEquals("2,4" to true, PlanLieu.debit(2400.0))
        val r = PlanLieu.reseau(org.json.JSONObject("""{"suivi":["etat","wifi"],"connecte":null,"wifi":false,"descendant":null}"""))!!
        assertNull(r.connecte); assertEquals(false, r.wifi); assertNull(r.descendant); assertNull(r.x)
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

    @Test fun ce_qui_depasse_passe_sur_une_autre_page() {
        assertEquals(listOf(0..2), MaisonPage.pages(listOf(10, 10, 10), 30, 10))
        assertEquals(listOf(0..1, 2..3), MaisonPage.pages(listOf(10, 10, 10, 10), 30, 10))
        assertEquals("une ligne trop haute a sa page", listOf(0..0, 1..1), MaisonPage.pages(listOf(50, 10), 30, 10))
        assertTrue(MaisonPage.pages(emptyList(), 30, 10).single().isEmpty())
    }
}
