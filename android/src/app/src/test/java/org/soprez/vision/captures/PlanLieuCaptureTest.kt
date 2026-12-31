// SPDX-License-Identifier: MIT
package org.soprez.vision.captures

import android.app.Activity
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.RectF
import android.view.ViewGroup
import android.widget.FrameLayout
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
import org.soprez.vision.FluxPlan
import org.soprez.vision.Local
import org.soprez.vision.Palette
import org.soprez.vision.PlanVue
import org.soprez.vision.R
import java.io.ByteArrayOutputStream
import java.util.concurrent.TimeUnit

/**
 * 1.120.0 : le plan du lieu sur l'écran de veille et l'accueil de la télé, Home Assistant simulé jusqu'au flux et aux images.
 * Le lieu est inventé (six pièces, une porte d'entrée) : rien ne vient d'un vrai logement.
 */
@RunWith(ParameterizedRobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [34])
class PlanLieuCaptureTest(private val taille: Recette.Taille) {
    companion object {
        @JvmStatic
        @ParameterizedRobolectricTestRunner.Parameters(name = "{0}")
        fun parametres(): List<Array<Any>> = Recette.TAILLES.filter { it.tele }.map { arrayOf<Any>(it) }

        /** nom, gauche, haut, droite, bas (en % de l'image), température, lampes allumées. */
        private class P(val nom: String, val g: Float, val h: Float, val d: Float, val b: Float, val t: Double?, val n: Int)
        private val PIECES = listOf(
            P("Séjour", 3f, 4f, 46f, 60f, 20.5, 2), P("Cuisine", 48f, 4f, 72f, 45f, 21.2, 0), P("Bureau", 74f, 4f, 97f, 45f, 19.0, 1),
            P("Entrée", 48f, 48f, 63f, 96f, null, 1), P("Salle de bains", 65f, 48f, 97f, 70f, 22.4, 0), P("Chambre", 3f, 63f, 46f, 96f, 17.8, 0))

        private val ECRANS = setOf("Séjour", "Chambre", "Entrée")

        private fun png(b: Bitmap): ByteArray = ByteArrayOutputStream().also { b.compress(Bitmap.CompressFormat.PNG, 100, it) }.toByteArray()

        fun plan(allume: Boolean): ByteArray {
            val b = Bitmap.createBitmap(1200, 750, Bitmap.Config.ARGB_8888); val c = Canvas(b)
            val p = Paint(Paint.ANTI_ALIAS_FLAG)
            p.color = 0xFF4A4038.toInt(); c.drawRoundRect(RectF(12f, 8f, 1188f, 742f), 16f, 16f, p)
            for (x in PIECES) {
                p.color = if (allume) 0xFFFFE2A6.toInt() else 0xFFB9AFA2.toInt()
                c.drawRect(x.g * 12f, x.h * 7.5f, x.d * 12f, x.b * 7.5f, p)
                p.color = if (allume) 0xFFD9A65A.toInt() else 0xFF8F8578.toInt()
                c.drawRoundRect(RectF(x.g * 12f + 20, x.h * 7.5f + 20, x.g * 12f + 110, x.h * 7.5f + 60), 10f, 10f, p)
            }
            return png(b)
        }

        fun photo(): ByteArray {
            val b = Bitmap.createBitmap(960, 540, Bitmap.Config.ARGB_8888); val c = Canvas(b); val p = Paint(Paint.ANTI_ALIAS_FLAG)
            c.drawColor(0xFF5B6B78.toInt()); p.color = 0xFF3F4A3B.toInt(); c.drawRect(0f, 330f, 960f, 540f, p)
            p.color = 0xFF8C6A4A.toInt(); c.drawRect(610f, 130f, 780f, 400f, p)
            p.color = Color.DKGRAY; c.drawCircle(380f, 200f, 34f, p); c.drawRoundRect(RectF(335f, 240f, 425f, 430f), 30f, 30f, p)
            return png(b)
        }

        /** Ce qu'il y a dans une pièce : allumé ou éteint, en clair sur l'écran. */
        fun appareils(piece: String): JSONArray {
            fun a(nom: String, genre: String, allume: Boolean, vararg gestes: String) = JSONObject().put("cle", piece + nom).put("nom", nom).put("genre", genre)
                .put("la", true).put("allume", allume).put("gestes", JSONArray(gestes.toList()))
            return JSONArray(when (piece) {
                "Séjour" -> listOf(a("Lampadaire", "lampe", true, "allumer", "eteindre"), a("Plafonnier", "lampe", true, "allumer", "eteindre"),
                    a("Télévision", "lecteur", true, "allumer", "eteindre", "moins", "plus"), a("Prise du bureau", "prise", false),
                    a("Radiateur du séjour", "chauffage", true, "consigne").put("mesure", 20.5).put("consigne", 21).put("min", 7).put("max", 25),
                    a("Volet de la baie vitrée", "volet", false, "ouvrir", "fermer"), a("Porte-fenêtre", "contact", false))
                "Entrée" -> listOf(a("Applique", "lampe", true, "allumer", "eteindre"), a("Porte", "contact", true))
                else -> listOf(a("Lampe", "lampe", false, "allumer", "eteindre"))
            })
        }

        /** La même vue, pièce par pièce, avec le mode du lieu et la box internet. */
        fun tour(v: JSONObject, connecte: Boolean = true): JSONObject = v.apply {
            getJSONArray("vues").getJSONObject(0).put("defile", "pieces").put("duree_piece", 10).put("duree", 60).put("piloter", true)
                .put("mode", JSONObject().put("nom", "Mode").put("choisi", "Présent"))
                .put("reseau", reseau(connecte).put("x", 40).put("y", 50))
                .getJSONArray("pieces").let { l -> for (i in 0 until l.length()) l.getJSONObject(i).let { it.put("appareils", appareils(it.getString("id"))) } }
        }

        fun reseau(connecte: Boolean) = JSONObject().put("suivi", JSONArray(listOf("etat", "descendant", "montant", "wifi"))).put("connecte", connecte)
            .put("wifi", connecte).put("descendant", 5.6).put("montant", 1.2)

        /** Ce que reçoit la page en grand pour cette vue. */
        fun maison(): JSONObject = JSONObject().put("ok", true).put("niveaux", JSONArray(listOf(
            JSONObject().put("id", "vue-1").put("nom", "Rez-de-chaussée").put("cameras", JSONArray(listOf(JSONObject().put("id", "camera.exemple").put("nom", "Porte d'entrée"))))
                .put("pieces", JSONArray(PIECES.map { JSONObject().put("id", it.nom).put("nom", it.nom).put("temperature", it.t ?: JSONObject.NULL).put("appareils", appareils(it.nom)) })),
            JSONObject().put("id", "vue-2").put("nom", "Étage").put("cameras", JSONArray())
                .put("pieces", JSONArray((1..14).map { JSONObject().put("id", "p$it").put("nom", "Chambre numéro $it").put("temperature", 19.5).put("appareils", JSONArray()) })))))
            .put("mode", JSONObject().put("nom", "Mode du lieu").put("options", JSONArray(listOf("Présent", "Absent", "Bientôt de retour"))).put("choisi", "Présent"))
            .put("reseau", reseau(true))

        fun vue(image: Boolean, detection: Boolean, ou: String, longs: Boolean = false): JSONObject {
            val pieces = JSONArray()
            for (x in PIECES) pieces.put(JSONObject().put("id", x.nom).put("nom", if (longs) x.nom + " du premier étage" else x.nom).put("allumees", x.n).put("ecrans", if (x.nom in ECRANS) 1 else 0).apply {
                if (x.t != null) put("temperature", x.t)
                if (image) {
                    put("x", (x.g + x.d) / 2); put("y", (x.h + x.b) / 2)
                    put("forme", JSONArray(listOf(JSONArray(listOf(x.g, x.h)), JSONArray(listOf(x.d, x.h)), JSONArray(listOf(x.d, x.b)), JSONArray(listOf(x.g, x.b)))))
                }
            })
            val v = JSONObject().put("id", "vue-1").put("nom", "Rez-de-chaussée").put("ou", JSONArray(listOf(ou))).put("unite", "°C").put("pieces", pieces)
                .put("images", if (image) JSONObject().put("eteint", "1-1").put("allume", "1-2").put("ratio", 1.6) else JSONObject())
                .put("cameras_mode", "detection").put("cameras", JSONArray()).put("apres", 20).put("pause", 60)
                .put("detections", JSONArray(if (!detection) emptyList() else listOf(JSONObject().put("id", "camera.exemple").put("nom", "Porte d'entrée").put("actif", true)
                    .put("depuis", "2026-01-01T10:00:00+00:00").put("reste", 20))))
            return JSONObject().put("vues", JSONArray(listOf(v)))
        }
    }

    private fun ha(v: JSONObject): FauxHa = FauxHa().apply {
        flux["/api/pc_parental/plan/flux"] = { v }
        octets["/api/pc_parental/plan/image"] = { plan(it.optString("genre") == "allume") }
        octets["/api/pc_parental/veille/image"] = { photo() }
    }

    private fun attendre(quoi: String, ms: Long = 8000, f: () -> Boolean) {
        val fin = System.currentTimeMillis() + ms
        while (System.currentTimeMillis() < fin) { ShadowLooper.idleMainLooper(100, TimeUnit.MILLISECONDS); if (f()) return; Thread.sleep(30) }
        throw AssertionError("rien : $quoi")
    }

    /** Laisse arriver les images (cache, réseau, décodage) entre deux dessins. */
    private fun laisser(dessiner: () -> Unit) { repeat(8) { dessiner(); Thread.sleep(120); ShadowLooper.idleMainLooper(200, TimeUnit.MILLISECONDS) } }

    private fun vider() { val c = RuntimeEnvironment.getApplication(); org.soprez.vision.CacheImages.vider(c); java.io.File(c.filesDir, "plan.json").delete() }

    // ------------------------------------------------------------------ écran de veille

    private fun veille(nom: String, theme: String, v: JSONObject, seul: Boolean = false): List<String> {
        Recette.poser(taille, 1.0f); vider()
        Local.poserTheme(RuntimeEnvironment.getApplication(), theme)
        ha(v).use { ha ->
            val tableaux = JSONObject().put("tableaux", JSONObject().put("liste", JSONArray(
                (if (seul) listOf(JSONObject().put("code", "horloge").put("duree", 15)) else emptyList()) +
                    JSONObject().put("code", "plan").put("id", "vue-1").put("titre", "").put("duree", 30).put("seul", seul))))
            val vue = VeilleEssai.vue(ha) { tableaux }
            try {
                attendre("le flux du plan") { FluxPlan.enDirect }
                val b = Bitmap.createBitmap(vue.width, vue.height, Bitmap.Config.ARGB_8888)
                laisser { vue.draw(Canvas(b)) }
                return VeilleEssai.dessiner(vue, nom, taille)
            } finally { vue.arreter() }
        }
    }

    @Test fun veille_image() {
        val t = veille("plan-veille-image", "Sombre", vue(image = true, detection = false, ou = "veille"))
        for (x in listOf("REZ-DE-CHAUSSÉE", "Séjour", "20,5°", "Salle de bains", "22,4°", "Entrée")) assertTrue("« $x » manque : $t", x in t)
        assertTrue("pas de caméra sans détection : $t", t.none { it.contains("Porte") })
    }

    @Test fun veille_a_la_place_des_tableaux() {
        val t = veille("plan-veille-seul", "Sombre", vue(image = true, detection = false, ou = "veille"), seul = true)
        assertTrue("le plan passe avant l'horloge et les tableaux de bord : $t", "20,5°" in t)
        assertTrue("la page de Home Assistant n'est pas chargée", Local.planSeul(RuntimeEnvironment.getApplication()))
    }

    @Test fun veille_cartes() {
        val t = veille("plan-veille-cartes", "Beige", vue(image = false, detection = false, ou = "veille"))
        for (x in listOf("Séjour", "20,5°", "Entrée", "Chambre")) assertTrue("« $x » manque : $t", x in t)
    }

    @Test fun veille_detection() {
        val t = veille("plan-veille-detection", "Sombre", vue(image = true, detection = true, ou = "veille"))
        assertTrue("la détection manque : $t", RuntimeEnvironment.getApplication().getString(R.string.plan_detection, "Porte d'entrée") in t)
        assertTrue("le plan reste à côté : $t", "20,5°" in t)
    }

    // ------------------------------------------------------------------ widget de l'accueil

    private fun widget(nom: String, theme: String, l: Int, h: Int, v: JSONObject, couper: Boolean = false): PlanVue {
        Recette.poser(taille, 1.0f); vider()
        val ctx = RuntimeEnvironment.getApplication()
        Local.poserTheme(ctx, theme)
        ha(v).use { ha ->
            org.soprez.vision.Config(ctx).apply { id = "essai_tele"; secret = "s".repeat(32); urlInterne = ha.adresse; urlExterne = ""; urlActive = "" }
            val a: Activity = Robolectric.buildActivity(Activity::class.java).setup().visible().get()
            val d = ctx.resources.displayMetrics.density
            val th = Local.themeEffectif(ctx, Palette.APPLI)
            val w = PlanVue(a, th, 12f * d, 16f * d)
            w.background = android.graphics.drawable.GradientDrawable().apply { setColor(th.carte); cornerRadius = 8f * d }
            val racine = FrameLayout(a).apply { setBackgroundColor(th.fond); setPadding((12 * d).toInt(), (12 * d).toInt(), 0, 0) }
            racine.addView(w, FrameLayout.LayoutParams((l * d).toInt(), if (h > 0) (h * d).toInt() else ViewGroup.LayoutParams.WRAP_CONTENT))
            a.setContentView(racine)
            attendre("le flux du plan") { FluxPlan.enDirect }
            val b = Bitmap.createBitmap(racine.width, racine.height, Bitmap.Config.ARGB_8888)
            laisser { w.draw(Canvas(b)) }
            if (couper) { ha.close(); attendre("la coupure") { !FluxPlan.enDirect }
                assertTrue("une coupure brève ne grise rien", FluxPlan.aJour)
                ShadowLooper.idleMainLooper(16, TimeUnit.SECONDS)
                assertTrue("une coupure qui dure se voit", !FluxPlan.aJour)
                laisser { w.draw(Canvas(b)) } }
            Recette.dessiner(racine, java.io.File(Recette.dossier, "recette-calc-$nom-${taille.nom}-100.png"))
            val e = VeilleEssai.Enregistreur(b); w.draw(e); textes = e.textes
            val px = IntArray(b.width * b.height); b.getPixels(px, 0, b.width, 0, 0, b.width, b.height)
            sols = px.count { it == 0xFFB9AFA2.toInt() }
            racine.removeAllViews()
            return w
        }
    }
    private var textes: List<String> = emptyList()
    /** Les pixels au sol d'une pièce éteinte : zéro si l'image du plan n'est pas dessinée. */
    private var sols = 0

    @Test fun widget_image() {
        val w = widget("plan-widget-image", "Sombre", 400, 0, vue(image = true, detection = false, ou = "accueil"))
        assertTrue("les températures manquent : $textes", "20,5°" in textes)
        assertTrue(w.contentDescription.toString().contains("Séjour 20,5°"))
    }

    /** Trois niveaux qui défilent : chacun son tour, dans l'ordre, et le widget garde sa taille. */
    @Test fun widget_les_niveaux_defilent() {
        val base = vue(image = true, detection = false, ou = "accueil").getJSONArray("vues").getJSONObject(0)
        fun niveau(id: String, nom: String) = JSONObject(base.toString()).put("id", id).put("nom", nom).put("duree", 5)
        val v = JSONObject().put("vues", JSONArray(listOf(niveau("v1", "Sous-sol"), niveau("v2", "Rez-de-chaussée"), niveau("v3", "Dehors"))))
        Recette.poser(taille, 1.0f); vider()
        val ctx = RuntimeEnvironment.getApplication()
        Local.poserTheme(ctx, "Sombre")
        ha(v).use { ha ->
            org.soprez.vision.Config(ctx).apply { id = "essai_tele"; secret = "s".repeat(32); urlInterne = ha.adresse; urlExterne = ""; urlActive = "" }
            val a: Activity = Robolectric.buildActivity(Activity::class.java).setup().visible().get()
            val d = ctx.resources.displayMetrics.density
            val w = PlanVue(a, Local.themeEffectif(ctx, Palette.APPLI), 12f * d, 16f * d)
            val racine = FrameLayout(a).apply { addView(w, FrameLayout.LayoutParams((400 * d).toInt(), ViewGroup.LayoutParams.WRAP_CONTENT)) }
            a.setContentView(racine)
            attendre("le flux du plan") { FluxPlan.enDirect }
            val b = Bitmap.createBitmap(racine.width, racine.height, Bitmap.Config.ARGB_8888)
            fun lire(): List<String> { val e = VeilleEssai.Enregistreur(b); w.draw(e); return e.textes }
            val vus = ArrayList<String>(); val hauteurs = HashSet<Int>()
            attendre("les trois niveaux, deux fois", 20_000) {
                lire().firstOrNull { " / 3" in it }?.let { if (vus.lastOrNull() != it) vus.add(it) }
                hauteurs.add(w.height); vus.size >= 5
            }
            val debut = vus.indexOf("Sous-sol  1 / 3")
            assertTrue("$vus", debut in 0..2)
            assertEquals(listOf("Sous-sol  1 / 3", "Rez-de-chaussée  2 / 3", "Dehors  3 / 3"), vus.drop(debut).take(3))
            assertEquals("le widget change de taille : $hauteurs", 1, hauteurs.count { it > 0 })
            assertTrue("la sélection reste à la tuile, qui a OK et Menu", !w.isFocusable && w.isClickable)
            val avant = vus.last(); w.performClick()
            assertTrue("OK passe à la suivante", lire().none { it == avant })
            racine.removeAllViews()
        }
    }

    @Test fun piece_par_piece() {
        for (image in listOf(true, false)) {
            val n = if (image) "image" else "cartes"
            val t = veille("plan-veille-pieces-$n", "Sombre", tour(vue(image, false, "veille")))
            for (x in listOf("Lampadaire", "Prise du bureau", "Séjour")) assertTrue("« $x » manque : $t", x in t)
            assertTrue("$t", t.any { it.contains("Présent") } && t.any { it.contains("5,6") } && t.none { it == "Bureau" })
            widget("plan-widget-pieces-$n", "Beige", 400, 0, tour(vue(image, false, "accueil")))
            assertTrue("$textes", textes.any { it == "Séjour" } && textes.any { it.contains("5,6") })
        }
        widget("plan-widget-pieces-petit", "Sombre", 220, 150, tour(vue(true, false, "accueil"), connecte = false))
        val coupe = RuntimeEnvironment.getApplication().getString(R.string.plan_internet_coupe)
        assertTrue("internet coupé se voit même en petit : $textes", coupe in textes)
    }

    /** Tout le niveau d'un coup, avec la box à sa place et le mode dessous. */
    @Test fun niveau_avec_box() {
        val v = tour(vue(true, false, "veille")); v.getJSONArray("vues").getJSONObject(0).put("defile", "niveau")
        val t = veille("plan-veille-box", "Sombre", v)
        assertTrue("$t", t.any { it.contains("↓") } && t.any { it.contains("Présent") } && "22,4°" in t)
    }

    @Test fun widget_petit_et_noms_longs() {
        widget("plan-widget-petit", "Sombre", 220, 150, vue(image = true, detection = false, ou = "accueil"))
        assertTrue("les températures manquent : $textes", "20,5°" in textes)
        widget("plan-widget-noms-longs", "Beige", 400, 230, vue(image = false, detection = false, ou = "accueil", longs = true))
        assertTrue("noms coupés : $textes", textes.any { it == "Séjour du premier étage" })
    }

    @Test fun widget_detection() {
        widget("plan-widget-detection-large", "Sombre", 560, 260, vue(image = true, detection = true, ou = "accueil"))
        assertTrue("$textes", textes.any { it.contains("Porte d'entrée") } && "20,5°" in textes)
        widget("plan-widget-detection-petit", "Sombre", 280, 200, vue(image = true, detection = true, ou = "accueil"))
        assertTrue("$textes", textes.any { it.contains("Porte d'entrée") })
        assertEquals("la caméra prend la place du plan", false, "20,5°" in textes)
    }

    @Test fun widget_sans_home_assistant() {
        widget("plan-widget-hors-ligne", "Sombre", 400, 0, vue(image = true, detection = true, ou = "accueil"), couper = true)
        val ctx = RuntimeEnvironment.getApplication()
        assertTrue("$textes", textes.any { it.contains(ctx.getString(R.string.plan_cameras_indisponibles)) })
        assertTrue("le plan n'est pas dessiné", sols > 1000)
        assertTrue("plus de détection : $textes", textes.none { it.contains("Porte d'entrée") })
    }
}
