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
}
