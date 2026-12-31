// SPDX-License-Identifier: MIT
package org.soprez.vision.captures

import android.content.Intent
import android.view.View
import android.view.ViewGroup
import android.widget.TextView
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
import org.soprez.vision.FluxPlan
import org.soprez.vision.MaisonActivity
import org.soprez.vision.MaisonPage
import java.util.concurrent.TimeUnit

/**
 * 1.125.0 : le plan en grand sur téléphone, tablette et télé, avec un Home Assistant simulé : tout tient dans l'écran (rien ne
 * défile, rien n'est coupé), les gestes ne portent qu'une clé, plusieurs appuis sur le chauffage font un seul réglage.
 */
@RunWith(ParameterizedRobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [34])
class MaisonCaptureTest(private val taille: Recette.Taille, private val police: Float) {
    companion object {
        @JvmStatic
        @ParameterizedRobolectricTestRunner.Parameters(name = "{0} {1}")
        fun parametres(): List<Array<Any>> = Recette.combinaisons()
    }

    private fun attendre(quoi: String, vrai: () -> Boolean) {
        for (i in 0 until 200) { ShadowLooper.idleMainLooper(50, TimeUnit.MILLISECONDS); if (vrai()) return; Thread.sleep(20) }
        throw AssertionError("jamais : $quoi")
    }

    private fun vues(v: View): List<View> = listOf(v) + if (v is ViewGroup) (0 until v.childCount).flatMap { vues(v.getChildAt(it)) } else emptyList()

    @Test fun pieces_cameras_et_mode() {
        FauxHa().use { ha ->
            Recette.poser(taille, police)
            val ctx = RuntimeEnvironment.getApplication()
            org.soprez.vision.CacheImages.vider(ctx); java.io.File(ctx.filesDir, "plan.json").delete()
            org.soprez.vision.Config(ctx).apply { id = "essai"; secret = "s".repeat(32); urlInterne = ha.adresse; urlExterne = ""; urlActive = "" }
            val flux = PlanLieuCaptureTest.tour(PlanLieuCaptureTest.vue(true, false, "accueil"))
            ha.flux["/api/pc_parental/plan/flux"] = { flux }
            ha.octets["/api/pc_parental/plan/image"] = { PlanLieuCaptureTest.plan(it.optString("genre") == "allume") }
            ha.octets["/api/pc_parental/veille/image"] = { PlanLieuCaptureTest.photo() }
            ha.reponses[MaisonPage.CHEMIN] = { PlanLieuCaptureTest.maison() }
            ha.reponses[MaisonPage.CHEMIN_GESTE] = { PlanLieuCaptureTest.maison() }
            val a = Robolectric.buildActivity(MaisonActivity::class.java, Intent().putExtra(MaisonActivity.NIVEAU, "vue-1").putExtra(MaisonActivity.PIECE, "Séjour")).setup().visible().get()
            val decor = a.window.decorView
            fun repere(t: String): View? = vues(decor).firstOrNull { it.tag == t && it.isShown }
            fun toucher(t: String) { repere(t)?.performClick() ?: throw AssertionError("« $t » n'est pas à l'écran : " + vues(decor).filter { it.isShown }.mapNotNull { it.tag }) }
            fun gestes(): List<JSONObject> = ha.recus.filter { it.first == MaisonPage.CHEMIN_GESTE }.map { it.second }
            fun textes() = vues(decor).filter { it.isShown }.filterIsInstance<TextView>().map { it.text.toString() }
            val defauts = ArrayList<String>()
            fun capturer(nom: String) {
                repeat(6) { ShadowLooper.idleMainLooper(120, TimeUnit.MILLISECONDS); Thread.sleep(60) }
                defauts += Recette.capturer(a.findViewById<ViewGroup>(android.R.id.content).getChildAt(0), nom, taille, police)
            }

            attendre("la page est là, avec le plan") { FluxPlan.enDirect && repere("piece:Séjour") != null }
            attendre("l'image du plan") { ha.recus.any { it.first.endsWith("/plan/image") } }
            capturer("maison-piece")
            assertTrue("${textes()}", textes().any { it.contains("5,6") })

            // Tous les appareils se trouvent, au besoin sur une autre page ; rien ne défile.
            val vus = LinkedHashSet<String>()
            repeat(8) { vus += vues(decor).filter { it.isShown }.mapNotNull { it.contentDescription?.toString() }; repere("liste:suite")?.performClick(); ShadowLooper.idleMainLooper(100, TimeUnit.MILLISECONDS) }
            for (x in listOf("Lampadaire", "Télévision", "Porte-fenêtre", "Volet de la baie vitrée", "Radiateur du séjour")) assertTrue("« $x » manque : $vus", vus.any { it.startsWith(x) })
            assertTrue("rien ne défile", vues(decor).none { it is android.widget.ScrollView && it.isShown })

            fun chercher(t: String) { for (i in 0 until 8) { if (repere(t) != null) return; repere("liste:suite")?.performClick(); ShadowLooper.idleMainLooper(100, TimeUnit.MILLISECONDS) } }
            chercher("geste:SéjourLampadaire:bascule"); toucher("geste:SéjourLampadaire:bascule")
            attendre("la lampe s'éteint") { gestes().size == 1 }
            assertEquals("eteindre", gestes()[0].getString("geste")); assertEquals("SéjourLampadaire", gestes()[0].getString("appareil"))
            repeat(3) { chercher("geste:SéjourRadiateur du séjour:plus"); toucher("geste:SéjourRadiateur du séjour:plus") }
            attendre("le réglage part") { gestes().size == 2 }
            assertEquals("trois appuis, un réglage", 22.5, gestes()[1].getDouble("valeur"), 0.0)

            toucher("mode"); capturer("maison-mode"); toucher("mode:Absent")
            attendre("le mode part") { gestes().size == 3 }
            assertEquals("Absent", gestes()[2].getString("option"))

            toucher("cameras")
            attendre("la photo de la caméra") { ha.recus.any { it.first.endsWith("/veille/image") } }
            capturer("maison-camera")
            a.onBackPressed(); toucher("apres"); capturer("maison-grille")
            assertTrue("${textes()}", textes().any { it.startsWith("Chambre numéro 1") })
            a.finish()
            assertTrue(defauts.joinToString("\n"), defauts.isEmpty())
        }
    }
}
