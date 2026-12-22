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
import java.io.File

/** 1.99.0 : questions bonus (Home Assistant 2.5.12.43, docs/questions.md). */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class QuestionsBonusTest {
    private fun bloc(possible: Boolean = true, mode: String = "immediat") = QuestionsBonus.lire(JSONObject()
        .put("mode", mode).put("objectif", 10).put("minutes", 10).put("reste", 30).put("possible", possible).put("raison", ""))

    @Test fun bloc_du_releve() {
        assertNull(QuestionsBonus.lire(null))
        val b = bloc()!!
        assertEquals(10, b.objectif); assertEquals(10, b.minutes); assertEquals(30, b.reste); assertTrue(b.possible)
        // Le relevé passe par Etat : sans bloc (Home Assistant d'avant), rien.
        Etat.appliquer(JSONObject().put("action", "lock"), null)
        assertNull(Etat.questions)
        Etat.appliquer(JSONObject().put("action", "lock").put("questions", JSONObject().put("possible", true).put("minutes", 10)), null)
        assertTrue(Etat.questions!!.possible)
        Etat.appliquer(JSONObject(), null)
    }

    /** Le bouton ne se montre que si une série est possible et que l'appareil entier est fermé. */
    @Test fun quand_proposer() {
        assertTrue(QuestionsBonus.proposer(bloc(), appareilFerme = true))
        assertFalse(QuestionsBonus.proposer(bloc(), appareilFerme = false))
        assertFalse(QuestionsBonus.proposer(bloc(possible = false), appareilFerme = true))
        assertFalse(QuestionsBonus.proposer(null, appareilFerme = true))
        // Dans l'appli, appareil ouvert : seulement en mode « immediat » (en « avance », il faut une coupure qui finit bientôt).
        assertTrue(QuestionsBonus.proposerOuvert(bloc()))
        assertFalse(QuestionsBonus.proposerOuvert(bloc(mode = "avance")))
    }

    @Test fun clavier_des_chiffres_pour_un_calcul() {
        assertTrue(QuestionsBonus.clavierChiffres("7 × 8"))
        assertTrue(QuestionsBonus.clavierChiffres("7 x 8 = ?"))
        assertTrue(QuestionsBonus.clavierChiffres("56 ÷ 7"))
        assertFalse(QuestionsBonus.clavierChiffres("Capitale de l'Italie ?"))
        assertFalse(QuestionsBonus.clavierChiffres("Combien font 7 × 8 ?"))
        assertFalse(QuestionsBonus.clavierChiffres(""))
    }

    @Test fun serie_et_question() {
        val s = QuestionsBonus.serie(JSONObject().put("bonnes", 3).put("erreurs", 1).put("objectif", 10).put("erreurs_max", 3)
            .put("question", JSONObject().put("jeton", "abc").put("texte", "6 × 7")))!!
        assertEquals(3, s.bonnes); assertEquals(1, s.erreurs); assertEquals("6 × 7", s.question!!.texte)
        assertEquals("", s.question!!.aide)
        // 1.110.0 : l'aide de Home Assistant, nettoyée et bornée.
        val a = QuestionsBonus.serie(JSONObject().put("question", JSONObject().put("jeton", "j").put("texte", "6 × 7")
            .put("aide", "  × 5 : la moitié de × 10  " + "x".repeat(400))))!!.question!!.aide
        assertTrue(a.startsWith("× 5 : la moitié de × 10")); assertEquals(QuestionsBonus.AIDE_MAX, a.length)
        // Pas de jeton : pas de question à poser.
        assertNull(QuestionsBonus.serie(JSONObject().put("question", JSONObject().put("texte", "6 × 7")))!!.question)
        assertTrue(QuestionsBonus.garderQuestion("trop_vite"))
        assertFalse(QuestionsBonus.garderQuestion("jeton"))
    }

    /** Mêmes clés et mêmes champs dans les 6 langues, sans mot interdit du vocabulaire neutre. */
    @Test fun textes_dans_les_six_langues() {
        val champs = Regex("""%\d\$[sd]""")
        val interdits = Regex("""(?i)\b(famil\w*|maison|parents?|enfants?|house|eltern|kind(er)?|padres|genitori|ouders|child\w*|kids?)\b""")
        fun lire(dossier: String): Map<String, String> = Regex("""<string name="([^"]+)">([^<]*)</string>""")
            .findAll(File(TrJvm.res, "$dossier/strings_questions.xml").readText()).associate { it.groupValues[1] to it.groupValues[2] }
        val en = lire("values")
        assertTrue(en.size >= 15)
        for (l in listOf("fr", "de", "es", "it", "nl")) {
            val t = lire("values-$l")
            assertEquals("clés ($l)", en.keys, t.keys)
            for ((k, v) in t) {
                assertEquals("champs de $k ($l)", champs.findAll(en.getValue(k)).map { it.value }.toSet(), champs.findAll(v).map { it.value }.toSet())
                assertNull("$k ($l) : $v", interdits.find(v))
            }
        }
    }

    /** 1.100.0 : QCM (choix), image, thème, ligne de progression du mode « par_bonne ». */
    @Test fun qcm_image_et_par_bonne() {
        val s = QuestionsBonus.serie(JSONObject().put("bonnes", 2).put("erreurs", 0).put("objectif", 0).put("erreurs_max", 3)
            .put("progres", "2 bonnes réponses · réouverture à 13h40")
            .put("question", JSONObject().put("jeton", "j").put("texte", "Quelle fraction ?").put("theme", "Maths")
                .put("choix", org.json.JSONArray().put("3/8").put("5/8").put("").put("3/5")).put("image", "")))!!
        assertEquals(listOf("3/8", "5/8", "3/5"), s.question!!.choix)
        assertEquals("Maths", s.question!!.theme)
        assertEquals(0, s.objectif)
        assertEquals("2 bonnes réponses · réouverture à 13h40", s.progres)
        assertNull(QuestionsBonus.image(""))
        assertNull(QuestionsBonus.image("pas-une-image"))
        assertTrue(QuestionsBonus.estImage(byteArrayOf(0x89.toByte(), 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0)))
        assertTrue(QuestionsBonus.estImage(byteArrayOf(0xFF.toByte(), 0xD8.toByte(), 0xFF.toByte())))
        assertTrue(!QuestionsBonus.estImage("<svg".toByteArray()))
        assertEquals("Faux : 10 cm.\nLe diamètre vaut 2 fois le rayon.", QuestionsBonus.avecExplication("Faux : 10 cm.", " Le diamètre vaut 2 fois le rayon. "))
        assertEquals("Juste !", QuestionsBonus.avecExplication("Juste !", ""))
        // Sans choix : réponse à taper (tables).
        val t = QuestionsBonus.serie(JSONObject().put("question", JSONObject().put("jeton", "j").put("texte", "6 × 7")))!!
        assertTrue(t.question!!.choix.isEmpty())
        assertTrue(QuestionsBonus.tailleTexte("6 × 7") > QuestionsBonus.tailleTexte("Quel est le sujet de la phrase « Le chat de ma voisine dort au soleil » ?"))
        val b = QuestionsBonus.lire(JSONObject().put("mode", "par_bonne").put("minutes", 1).put("possible", true).put("reouverture", 1_766_321_400.0))!!
        assertEquals(1_766_321_400L, b.reouverture)
    }

    @Test
    fun temps_limite_et_compte_a_rebours() {
        // 1.108.0 : « limite » et « lecture » viennent de Home Assistant ; le compte à rebours part après la lecture.
        val s = QuestionsBonus.serie(JSONObject().put("question", JSONObject().put("jeton", "j").put("texte", "6 × 7")
            .put("limite", 15).put("lecture", 6)))!!
        assertEquals(15, s.question!!.limite)
        assertEquals(6, s.question!!.lecture)
        assertEquals(15.0, QuestionsBonus.reste(15, 6, 5_000), 0.001)
        assertEquals(10.0, QuestionsBonus.reste(15, 6, 11_000), 0.001)
        assertEquals(0.0, QuestionsBonus.reste(15, 6, 60_000), 0.001)
        assertEquals(0.0, QuestionsBonus.reste(0, 0, 1_000), 0.001)
        val sans = QuestionsBonus.serie(JSONObject().put("question", JSONObject().put("jeton", "j").put("texte", "6 × 7")))!!
        assertEquals(0, sans.question!!.limite)
    }
}
