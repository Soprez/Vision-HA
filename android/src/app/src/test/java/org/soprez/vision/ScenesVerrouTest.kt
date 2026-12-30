// SPDX-License-Identifier: MIT
package org.soprez.vision

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/** 1.101.0 : les thèmes jeux, sports et sciences et leurs scènes animées sur l'écran de blocage. */
class ScenesVerrouTest {
    private val nouveaux = listOf("Jungle", "Cavale", "Parcours", "Protocole", "Tribune", "Fairway", "Parquet", "Tapis",
        "Ardoise", "Quadrille", "Eprouvette", "Silicium")

    /** Un fichier du dépôt, cherché en remontant depuis le dossier où tournent les essais (app/ ou android/src/). */
    private fun fichier(chemin: String): File = generateSequence(File("").absoluteFile) { it.parentFile }
        .map { File(it, chemin) }.first { it.exists() }

    @Test fun lesDouzeThemesExistentEtOntUneScene() {
        for (n in nouveaux) {
            assertEquals(n, Themes.parNom(n).nom)
            assertEquals(n.lowercase(), ScenesVerrou.sceneDe(n))
        }
        assertEquals("code", ScenesVerrou.sceneDe("Code"))
        assertNull(ScenesVerrou.sceneDe("Beige"))
        assertNull(ScenesVerrou.sceneDe("Vision"))
        assertEquals(13, ScenesVerrou.SCENES.size)
        for (s in ScenesVerrou.SCENES) assertTrue(s, Themes.liste.any { Themes.cle(it.nom) == s })
    }

    @Test fun lesPalettesSontCellesDuPc() {
        val agent = fichier("custom_components/pc_parental/client/ha-parental-agent.ps1").readText()
        for (n in nouveaux) {
            val ligne = Regex("'$n' = @\\{[^\\n]*").find(agent)?.value ?: error("$n absent du PC")
            fun c(cle: String) = Regex("\\b$cle = '#([0-9A-F]{8})'").find(ligne)!!.groupValues[1].toLong(16).toInt()
            val t = Themes.parNom(n)
            assertEquals("$n fond", c("Fond"), t.fond)
            assertEquals("$n carte", c("Carte"), t.carte)
            assertEquals("$n accent", c("Or"), t.or)
            assertEquals("$n texte", c("Texte"), t.encre)
        }
    }

    @Test fun leTexteResteLisible() {
        for (n in nouveaux) {
            val t = Themes.parNom(n)
            assertTrue("$n : ${Themes.contrasteTexte(t.encre, t.fond, t.carte)}", Themes.contrasteTexte(t.encre, t.fond, t.carte) >= Themes.CONTRASTE_TEXTE_MIN)
            assertEquals("$n : sombre selon son fond", Themes.luminance(t.fond) < 0.5f, t.sombre)
        }
    }

    @Test fun lesNomsSontTraduitsDansLesSixLangues() {
        for (d in listOf("values", "values-fr", "values-de", "values-es", "values-it", "values-nl")) {
            val xml = fichier("app/src/main/res/$d/strings_themes_scenes.xml").readText()
            for (n in nouveaux) assertTrue("$d : theme_${n.lowercase()}", xml.contains("name=\"theme_${n.lowercase()}\""))
        }
    }

    @Test fun leDecorCouvreUnEcranLargeEtResteLisibleSurUnTelephone() {
        // Télé 1920 x 1080 : le décor couvre tout, sans rien couper.
        assertEquals(1.5f, ScenesVerrou.echelle(1920f, 1080f), 1e-4f)
        // Écran 4:3 : il couvre en hauteur.
        assertTrue(ScenesVerrou.echelle(1280f, 1000f) * 720f >= 999.9f)
        // Téléphone en hauteur : au moins la moitié de la largeur du décor reste visible.
        val e = ScenesVerrou.echelle(1080f, 2400f)
        assertTrue(1080f / e >= 640f)
        assertTrue(e * 1280f >= 1080f)
        assertEquals(-60f, ScenesVerrou.decalage(1080f, 1280f, 0.9375f), 1e-3f)
        // 1.123.0 : en hauteur, le décor est calé en bas de l'écran ; sur une télé, centré.
        assertEquals(2400f, ScenesVerrou.decalageVertical(1080f, 2400f, e) + 720f * e, 1e-2f)
        assertEquals(0f, ScenesVerrou.decalageVertical(1920f, 1080f, 1.5f), 1e-3f)
    }

    @Test fun lesCyclesEtVaEtVient() {
        assertEquals(0.25f, ScenesVerrou.cycle(2.5f, 10f), 1e-5f)
        assertEquals(0.75f, ScenesVerrou.cycle(-2.5f, 10f), 1e-5f)
        assertEquals(0.5f, ScenesVerrou.cycle(6f, 2f, 1f), 1e-5f)
        assertEquals(2f, ScenesVerrou.vaEtVient(0f, 2f, 8f, 3f), 1e-4f)
        assertEquals(8f, ScenesVerrou.vaEtVient(3f, 2f, 8f, 3f), 1e-4f)
        assertEquals(2f, ScenesVerrou.vaEtVient(6f, 2f, 8f, 3f), 1e-4f)
    }

    @Test fun leCubeSauteDePlateFormeEnPlateForme() {
        val pas = ScenesVerrou.PARCOURS_DUREE / 5f
        for (j in 0 until 5) {
            assertEquals(ScenesVerrou.PLATEFORMES[j] - 30f, ScenesVerrou.sautCube(j * pas), 1e-2f)
            val sommet = minOf(ScenesVerrou.PLATEFORMES[j], ScenesVerrou.PLATEFORMES[(j + 1) % 5]) - 180f
            assertEquals(sommet, ScenesVerrou.sautCube(j * pas + pas / 2f), 1e-2f)
        }
    }

    @Test fun laPluieNeDonneQueDesChiffres() {
        val vus = HashSet<Char>()
        for (g in 0 until 500) { val c = ScenesVerrou.chiffre(g); assertTrue(c in '0'..'9'); vus.add(c) }
        assertEquals(10, vus.size)
        assertTrue(ScenesVerrou.pasColonnes(2f, 0, true) < ScenesVerrou.pasColonnes(2f, 1, true))
        assertTrue(ScenesVerrou.pasColonnes(2f, 1, false) > ScenesVerrou.pasColonnes(2f, 1, true))
    }

    @Test fun lEcranDeBlocagePoseLaScene() {
        val src = fichier("app/src/main/java/org/soprez/vision/BlockActivity.kt").readText()
        assertTrue(src.contains("ScenesVerrou.sceneDe(th.nom)"))
        assertTrue(src.contains("SceneVerrou(this@BlockActivity, th, scene, tele)"))
    }
}
