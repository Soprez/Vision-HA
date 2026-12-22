// SPDX-License-Identifier: MIT
package org.soprez.vision.captures

import android.widget.ImageView
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.ParameterizedRobolectricTestRunner
import org.robolectric.Robolectric
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import org.robolectric.shadows.ShadowLooper
import org.soprez.vision.QuestionsActivity
import java.util.Base64
import java.util.concurrent.TimeUnit

/**
 * 1.112.0 (demande de l'auteur : « tout ce qui est leçon doit être à droite de la question, avec des illustrations ») :
 * la leçon envoyée par Home Assistant (règle + figure) à droite de la question sur un écran large (télé, tablette,
 * téléphone couché), sous l'énoncé sur un téléphone debout. Home Assistant simulé ([FauxHa]).
 */
@RunWith(ParameterizedRobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [34])
class QuestionsLeconCaptureTest(private val taille: Recette.Taille) {
    companion object {
        @JvmStatic
        @ParameterizedRobolectricTestRunner.Parameters(name = "{0}")
        fun parametres(): List<Array<Any>> = Recette.TAILLES.filter { it.nom in setOf("412dp", "tablette-paysage", "tv-1080p") }
            .map { arrayOf<Any>(it) }
    }

    @Test fun lecon_a_droite_de_la_question() {
        FauxHa().use { ha ->
            Recette.poser(taille, 1.0f)
            val ctx = RuntimeEnvironment.getApplication()
            org.soprez.vision.Config(ctx).apply { id = "essai"; secret = "s".repeat(32); urlInterne = ha.adresse; urlExterne = ""; urlActive = "" }
            val png = Base64.getEncoder().encodeToString(javaClass.getResource("/captures/lecon-rectangle.png")!!.readBytes())
            val question = JSONObject().put("jeton", "j").put("texte", "Quelle est l'aire d'un rectangle de 7 cm sur 4 cm ?")
                .put("choix", JSONArray(listOf("22 cm²", "28 cm²", "11 cm²", "30 cm²"))).put("theme", "Maths")
                .put("aide", "Aire d'un rectangle = longueur × largeur (en unités carrées : cm²).").put("aide_image", png)
            val serie = JSONObject().put("bonnes", 3).put("erreurs", 0).put("objectif", 0).put("erreurs_max", 0).put("question", question)
            ha.reponses[org.soprez.vision.QuestionsBonus.CHEMIN] = { JSONObject().put("ok", true).put("actif", true).put("serie", serie) }
            val a = Robolectric.buildActivity(QuestionsActivity::class.java).setup().visible().get()
            for (i in 0 until 40) {
                ShadowLooper.idleMainLooper(100, TimeUnit.MILLISECONDS)
                if (a.window.decorView.findViewWithTag<android.view.View>("lecon") != null) break
                Thread.sleep(50)
            }
            val lecon = a.window.decorView.findViewWithTag<android.view.View>("lecon")
            assertTrue("leçon affichée", lecon != null)
            val img = (lecon as android.view.ViewGroup).getChildAt(1) as ImageView
            assertTrue("figure affichée", img.drawable != null)
            val large = a.resources.configuration.screenWidthDp >= QuestionsActivity.LARGE_DP
            // À droite : dans une rangée horizontale, après la colonne de la question.
            val rangee = lecon.parent as android.widget.LinearLayout
            assertEquals(large, rangee.orientation == android.widget.LinearLayout.HORIZONTAL)
            val defauts = Recette.capturer(a.window.decorView, "questions-lecon", taille, 1.0f)
            assertTrue(defauts.joinToString("\n"), defauts.isEmpty())
        }
    }
}
