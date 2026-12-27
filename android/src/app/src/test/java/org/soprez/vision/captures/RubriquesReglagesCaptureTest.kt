// SPDX-License-Identifier: MIT
package org.soprez.vision.captures

import android.app.Activity
import android.content.Intent
import android.view.View
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.ParameterizedRobolectricTestRunner
import org.robolectric.Robolectric
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import org.robolectric.shadows.ShadowLooper
import org.soprez.vision.Espaces
import org.soprez.vision.Etat
import org.soprez.vision.FiltrageVpn
import org.soprez.vision.Rubriques
import org.soprez.vision.SetupActivity
import java.util.concurrent.TimeUnit

/**
 * 1.116.0 : Réglages en six rubriques, sur téléphone et tablette, aux deux tailles de police.
 * - la liste montre les six rubriques ; chacune ouvre sa page, et Retour ramène à la liste sans quitter Réglages ;
 * - chaque réglage est sur la page prévue ;
 * - « Filtrage DNS (VPN) » n'est là que si Home Assistant le permet (bloc du relevé).
 */
@RunWith(ParameterizedRobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [34])
class RubriquesReglagesCaptureTest(private val taille: Recette.Taille, private val police: Float) {
    companion object {
        @JvmStatic
        @ParameterizedRobolectricTestRunner.Parameters(name = "{0} {1}")
        fun parametres(): List<Array<Any>> = Recette.combinaisons(Recette.TELEPHONES_TABLETTES)

        /** Les réglages attendus sur chaque page (étiquettes des lignes). */
        val ATTENDUS = mapOf(
            Rubriques.APPARENCE to listOf("r_couleurs", "r_disposition", "liste_applis", "oeil_accueil", "accueil_defaut"),
            Rubriques.VERROU to listOf("widgets_verrou"),
            Rubriques.NOTIFICATIONS to listOf("son_messages", "preavis_compteur"),
            Rubriques.INTERNET to listOf("reseau_local", "filtrage_vpn"),
            Rubriques.SECURITE to emptyList(),
            Rubriques.APPAREIL to listOf("mode_appareil", "cache_images"),
        )
    }

    @After fun nettoyer() { Etat.filtrageVpn = null; Etat.parent = false }

    private fun attendre() = ShadowLooper.idleMainLooper(300, TimeUnit.MILLISECONDS)
    private fun ligne(a: Activity, tag: String): View? = a.window.decorView.findViewWithTag(tag)
    private fun contenu(a: Activity): View = ligne(a, "rubrique_retour") ?: ligne(a, "rubrique_${Rubriques.APPARENCE}") ?: a.window.decorView

    private fun ouvrir(): Activity {
        Recette.poser(taille, police)
        val ctx = RuntimeEnvironment.getApplication()
        org.soprez.vision.Config(ctx).apply { id = "essai"; secret = "s".repeat(32); urlInterne = "http://127.0.0.1:9"; urlExterne = ""; urlActive = ""; nom = "Téléphone" }
        Etat.parent = true
        val a = Robolectric.buildActivity(SetupActivity::class.java,
            Intent(ctx, SetupActivity::class.java).putExtra(SetupActivity.EXTRA_ESPACE, Espaces.REGLAGES)).setup().visible().get()
        attendre()
        return a
    }

    @Test fun six_rubriques_et_leurs_reglages() {
        Etat.filtrageVpn = FiltrageVpn.Bloc(coupe = true, jusquaMs = 0)
        val a = ouvrir()
        val defauts = ArrayList(Recette.capturer(contenu(a), "reglages-rubriques", taille, police))
        for (r in Rubriques.TOUTES) {
            val l = ligne(a, "rubrique_$r")
            if (l == null) { defauts += "pas de ligne « $r »"; continue }
            l.performClick(); attendre()
            for (t in ATTENDUS.getValue(r)) if (ligne(a, t) == null) defauts += "$r : pas de ligne « $t »"
            defauts += Recette.capturer(contenu(a), "reglages-$r", taille, police)
            @Suppress("DEPRECATION") a.onBackPressed(); attendre()
            if (a.isFinishing || ligne(a, "rubrique_$r") == null) defauts += "$r : Retour ne ramène pas à la liste"
        }
        assertEquals(defauts.joinToString("\n"), 0, defauts.size)
    }

    @Test fun pas_de_filtrage_sans_l_accord_de_home_assistant() {
        Etat.filtrageVpn = null
        val a = ouvrir()
        ligne(a, "rubrique_${Rubriques.INTERNET}")!!.performClick(); attendre()
        assertEquals(null, ligne(a, "filtrage_vpn"))
    }
}
