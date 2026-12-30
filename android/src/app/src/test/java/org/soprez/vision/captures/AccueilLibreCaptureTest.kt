// SPDX-License-Identifier: MIT
package org.soprez.vision.captures

import android.app.Activity
import android.content.ComponentName
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.ApplicationInfo
import android.content.pm.PackageInfo
import android.graphics.Rect
import android.view.KeyEvent
import android.view.View
import android.view.ViewGroup
import android.widget.ScrollView
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.ParameterizedRobolectricTestRunner
import org.robolectric.Robolectric
import org.robolectric.Shadows.shadowOf
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import org.robolectric.shadows.ShadowLooper
import org.soprez.vision.Accueil
import org.soprez.vision.DispositionAccueil
import org.soprez.vision.LanceurActivity
import org.soprez.vision.WidgetsHa
import org.soprez.vision.WidgetsHaStock
import org.soprez.vision.ZoneAjustee
import org.soprez.vision.ZoneHaut
import org.soprez.vision.ZoneSure
import java.util.concurrent.TimeUnit

/**
 * 1.124.0 (l'auteur, 29-12 : grille libre et thème « Lofi ») : une télé en « Vertical » (colonne à gauche, zone de droite)
 * passe en grille libre : la colonne devient une tuile pleine hauteur, les widgets gardent leur place. Captures à valider.
 */
@RunWith(ParameterizedRobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [34])
class AccueilLibreCaptureTest(private val taille: Recette.Taille) {
    companion object {
        @JvmStatic
        @ParameterizedRobolectricTestRunner.Parameters(name = "{0}")
        fun parametres(): List<Array<Any>> = Recette.TAILLES.filter { it.tele }.map { arrayOf<Any>(it) }
    }

    private val ctx get() = RuntimeEnvironment.getApplication()

    private fun installer() {
        val pm = shadowOf(ctx.packageManager)
        for ((pkg, nom) in AccueilMiseAJourCaptureTest.APPLIS) {
            pm.installPackage(PackageInfo().apply {
                packageName = pkg
                applicationInfo = ApplicationInfo().apply { packageName = pkg; nonLocalizedLabel = nom; enabled = true }
            })
            pm.setApplicationIcon(pkg, android.graphics.drawable.ShapeDrawable(android.graphics.drawable.shapes.OvalShape()).apply {
                paint.color = 0xFF000000.toInt() or (pkg.hashCode() and 0x00FFFFFF); intrinsicWidth = 96; intrinsicHeight = 96 })
            val cn = ComponentName(pkg, "$pkg.Principale")
            pm.addActivityIfNotPresent(cn)
            pm.addIntentFilterForActivity(cn, IntentFilter(Intent.ACTION_MAIN).apply { addCategory(Intent.CATEGORY_LEANBACK_LAUNCHER) })
        }
        ctx.getSharedPreferences("lanceur", android.content.Context.MODE_PRIVATE).edit().putString("tele_mode", "masquees").commit()
    }

    @Test fun grille_libre_lofi() {
        FauxHa().use { ha ->
            Recette.poser(taille, 1.0f)
            installer()
            ZoneSure.poser(ctx, 5, 5)
            org.soprez.vision.Config(ctx).apply { id = "essai_tele"; secret = "s".repeat(32); urlInterne = ha.adresse; urlExterne = ""; urlActive = "" }
            val cat = javaClass.getResource("/captures/catalogue_widgets.json")!!.readText()
            WidgetsHaStock.garderCatalogue(ctx, cat)
            val eid = "input_number.consigne"
            WidgetsHaStock.ecrire(ctx, WidgetsHa.Reglage("zone-$eid", listOf(eid), WidgetsHa.REGLAGE, 2, 2, libelle = "Consigne chauffage"))
            org.soprez.vision.Local.poserTheme(ctx, "Lofi")
            // Une télé en « Vertical » d'avant (préférence écrite telle quelle, sans choix fait) : la reprise doit se faire.
            ctx.getSharedPreferences("lanceur", android.content.Context.MODE_PRIVATE).edit()
                .putString("tele_disposition", DispositionAccueil.TELE_VERTICAL).putString("tele_colonne", DispositionAccueil.COLONNE_GAUCHE).commit()
            DispositionAccueil.poserWidgetsZone(ctx, DispositionAccueil.ZONE_D,
                listOf(ZoneHaut.HORLOGE, Accueil.PREFIXE_WIDGET + "chauffage", ZoneHaut.PREFIXE_HA + eid, Accueil.PREFIXE_WIDGET + "fioul", ZoneHaut.METEO))
            DispositionAccueil.poserZoneActivee(ctx, DispositionAccueil.ZONE_D, true)
            androidx.test.platform.app.InstrumentationRegistry.getInstrumentation().setInTouchMode(false)
            val a = Robolectric.buildActivity(LanceurActivity::class.java).setup().visible().get()
            ShadowLooper.idleMainLooper(800, TimeUnit.MILLISECONDS)
            val d = a.window.decorView
            val defauts = ArrayList<String>()
            if (DispositionAccueil.disposTele(ctx) != DispositionAccueil.TELE_LIBRE) defauts += "pas passée en grille libre"
            val w = DispositionAccueil.widgetsZone(ctx, DispositionAccueil.ZONE_L)
            if (w.firstOrNull() != DispositionAccueil.APPLIS || w.size != 6) defauts += "zone libre : $w"
            val tuile = d.findViewWithTag<View>("carte_zone_${DispositionAccueil.ZONE_L}_${DispositionAccueil.APPLIS}")
            if (tuile?.isShown != true) defauts += "pas de tuile de la colonne"
            val grille = d.findViewWithTag<ViewGroup>("zone_tele_${DispositionAccueil.ZONE_L}")
            if (grille == null) defauts += "pas de grille libre"
            // La colonne tient dans l'écran (sa liste défile dedans).
            tuile?.let { t -> if (t.height > d.height) defauts += "colonne plus haute que l'écran (${t.height} > ${d.height})" }
            Recette.capturer(d, "accueil-libre-lofi", taille, 1.0f)
            assertEquals("${taille.nom} :\n" + defauts.joinToString("\n"), emptyList<String>(), defauts)
        }
    }

    @Test fun plan_pose_en_dernier_visible_sans_defiler() {
        FauxHa().use { ha ->
            Recette.poser(taille, 1.0f)
            installer()
            ZoneSure.poser(ctx, 5, 5)
            org.soprez.vision.Config(ctx).apply { id = "essai_tele"; secret = "s".repeat(32); urlInterne = ha.adresse; urlExterne = ""; urlActive = "" }
            val cat = javaClass.getResource("/captures/catalogue_widgets.json")!!.readText()
            WidgetsHaStock.garderCatalogue(ctx, cat)
            val eid = "input_number.consigne"
            WidgetsHaStock.ecrire(ctx, WidgetsHa.Reglage("zone-$eid", listOf(eid), WidgetsHa.REGLAGE, 2, 2, libelle = "Consigne chauffage"))
            org.soprez.vision.Local.poserTheme(ctx, "Lofi")
            // Une télé en « Vertical » d'avant (préférence écrite telle quelle, sans choix fait) : la reprise doit se faire.
            ctx.getSharedPreferences("lanceur", android.content.Context.MODE_PRIVATE).edit()
                .putString("tele_disposition", DispositionAccueil.TELE_VERTICAL).putString("tele_colonne", DispositionAccueil.COLONNE_DROITE).commit()
            DispositionAccueil.poserWidgetsZone(ctx, DispositionAccueil.ZONE_G,
                listOf(ZoneHaut.HORLOGE, Accueil.PREFIXE_WIDGET + "chauffage", ZoneHaut.PREFIXE_HA + eid, Accueil.PREFIXE_WIDGET + "fioul", ZoneHaut.METEO, DispositionAccueil.PLAN))
            DispositionAccueil.poserZoneActivee(ctx, DispositionAccueil.ZONE_G, true)
            androidx.test.platform.app.InstrumentationRegistry.getInstrumentation().setInTouchMode(false)
            val a = Robolectric.buildActivity(LanceurActivity::class.java).setup().visible().get()
            ShadowLooper.idleMainLooper(800, TimeUnit.MILLISECONDS)
            val d = a.window.decorView
            val defauts = ArrayList<String>()
            if (DispositionAccueil.disposTele(ctx) != DispositionAccueil.TELE_LIBRE) defauts += "pas passée en grille libre"
            val w = DispositionAccueil.widgetsZone(ctx, DispositionAccueil.ZONE_L)
            if (w.firstOrNull() != DispositionAccueil.APPLIS || w.size != 7) defauts += "zone libre : $w"
            val tuile = d.findViewWithTag<View>("carte_zone_${DispositionAccueil.ZONE_L}_${DispositionAccueil.APPLIS}")
            if (tuile?.isShown != true) defauts += "pas de tuile de la colonne"
            val grille = d.findViewWithTag<ViewGroup>("zone_tele_${DispositionAccueil.ZONE_L}")
            if (grille == null) defauts += "pas de grille libre"
            // La colonne tient dans l'écran (sa liste défile dedans).
            tuile?.let { t -> if (t.height > d.height) defauts += "colonne plus haute que l'écran (${t.height} > ${d.height})" }
            val plan = d.findViewWithTag<View>("carte_zone_${DispositionAccueil.ZONE_L}_${DispositionAccueil.PLAN}")
            if (plan == null) defauts += "pas de plan" else {
                val p = IntArray(2).also { plan.getLocationInWindow(it) }; val c = IntArray(2).also { tuile?.getLocationInWindow(it) }
                if (p[1] < 0 || p[1] + plan.height > d.height) defauts += "plan hors de l'écran (${p[1]} + ${plan.height} > ${d.height})"
                if (p[0] + plan.width > c[0]) defauts += "plan pas à gauche des applis"
                if (!plan.requestFocus() && plan.findFocus() == null) defauts += "plan sans sélection"
            }
            Recette.capturer(d, "accueil-libre-plan", taille, 1.0f)
            assertEquals("${taille.nom} :\n" + defauts.joinToString("\n"), emptyList<String>(), defauts)
        }
    }
}
