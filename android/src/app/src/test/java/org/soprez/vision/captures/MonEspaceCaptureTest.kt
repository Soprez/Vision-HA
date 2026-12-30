// SPDX-License-Identifier: MIT
package org.soprez.vision.captures

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.widget.Button
import android.widget.ScrollView
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.ParameterizedRobolectricTestRunner
import org.robolectric.Robolectric
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import org.robolectric.shadows.ShadowLooper
import org.soprez.vision.MonEspace
import org.soprez.vision.MonEspaceActivity
import org.soprez.vision.PieceVue
import java.io.ByteArrayOutputStream
import java.io.File
import java.util.Base64
import java.util.concurrent.TimeUnit

/**
 * 1.124.0 : « Mon espace » sur téléphone et tablette, avec un Home Assistant simulé ([FauxHa]) : la pièce se charge et
 * tourne, le chauffage envoie un seul réglage pour plusieurs appuis, la télécommande envoie ses gestes, l'école et les
 * tâches s'affichent, sans texte coupé. La pièce est dessinée ici ; `-Dcaptures.piece=<dossier>` en montre une vraie.
 */
@RunWith(ParameterizedRobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [34])
class MonEspaceCaptureTest(private val taille: Recette.Taille, private val police: Float) {
    companion object {
        private const val N = 12

        @JvmStatic
        @ParameterizedRobolectricTestRunner.Parameters(name = "{0} {1}")
        fun parametres(): List<Array<Any>> = Recette.combinaisons(Recette.TAILLES.filter { it.nom in setOf("360dp", "412dp", "360dp-paysage", "tablette-portrait") })
    }

    private val vraie: File? = System.getProperty("captures.piece")?.takeIf { it.isNotBlank() }?.let { File(it) }?.takeIf { it.isDirectory }
    private val n = if (vraie != null) 36 else N

    private fun png(l: Int, h: Int, dessin: (Canvas, Paint) -> Unit): ByteArray {
        val b = Bitmap.createBitmap(l, h, Bitmap.Config.ARGB_8888)
        dessin(Canvas(b), Paint(Paint.ANTI_ALIAS_FLAG))
        return ByteArrayOutputStream().also { b.compress(Bitmap.CompressFormat.PNG, 100, it) }.toByteArray()
    }

    private fun tour(): String = vraie?.let { File(it, "vue.json").readText() } ?: JSONObject().put("taille", JSONArray(listOf(480, 280)))
        .put("calques", JSONObject().put("tele", JSONArray((0 until N).map { JSONArray(listOf(60 + it * 10, 90)) })))
        .put("places", JSONObject().put("tele", JSONArray((0 until N).map { JSONArray(listOf(20.0 + it * 2, 40.0)) }))
            .put("radiateur", JSONArray((0 until N).map { JSONArray(listOf(80.0 - it * 2, 70.0)) }))).toString()

    private fun image(k: Int, calque: String): ByteArray = when {
        vraie != null -> File(vraie, if (calque.isEmpty()) "%02d.jpg".format(k) else "$calque-%02d.png".format(k)).readBytes()
        calque.isNotEmpty() -> png(80, 50) { c, p -> p.color = Color.CYAN; c.drawRect(0f, 0f, 80f, 50f, p) }
        else -> png(480, 280) { c, p -> c.drawColor(Color.rgb(200, 180 + k, 160)); p.color = Color.DKGRAY; c.drawRect(60f + k * 10, 90f, 140f + k * 10, 140f, p) }
    }

    private fun appareil(cle: String, nom: String, genre: String, allume: Boolean, vararg gestes: String) = JSONObject().put("cle", cle).put("nom", nom)
        .put("genre", genre).put("la", true).put("allume", allume).put("gestes", JSONArray(gestes.toList())).put("raison", "")

    private var consigne = 20.0

    private fun piece() = JSONObject()
        .put("chauffage", JSONObject().put("mesure", 19.4).put("consigne", consigne).put("prevu", 20.0).put("ecart", 2).put("pas", 0.5).put("reglable", true)
            .put("raison", "").put("chauffe", false).put("unite", "°C").put("min", 18.0).put("max", 22.0))
        .put("appareils", JSONArray(listOf(appareil("aaaaaaaaaa", "Radiateur", "chauffage", false).put("calque", "radiateur"),
            appareil("bbbbbbbbbb", "Télé", "tele", true, "allumer", "eteindre", "haut", "bas", "gauche", "droite", "ok", "retour", "accueil", "plus", "moins", "muet", "lecture")
                .put("calque", "tele").put("volume", 30).put("titre", "Documentaire"),
            appareil("cccccccccc", "Lampe de bureau", "lampe", false, "allumer", "eteindre"))))
        .put("allumes", JSONArray(listOf("tele")))

    private fun personne(): JSONObject {
        val jour = java.text.SimpleDateFormat("yyyy-MM-dd", java.util.Locale.US).format(java.util.Date())
        return piece().put("piece", "Pièce").put("temperature", JSONObject().put("valeur", 19.4).put("unite", "°C"))
            .put("devoirs", JSONArray(listOf(JSONObject().put("date", jour).put("matiere", "Mathématiques").put("texte", "Exercices 12 et 14 page 87, à rendre sur feuille").put("fait", false),
                JSONObject().put("date", "2099-03-02").put("matiere", "Histoire-Géographie").put("texte", "Apprendre la leçon 4").put("fait", true))))
            .put("notes", JSONObject().put("moyenne", 13.4).put("liste", JSONArray(listOf(JSONObject().put("date", jour).put("matiere", "Anglais").put("note", "15/20").put("classe", "12,1").put("sujet", "Oral")))))
            .put("a_faire", JSONArray(listOf(JSONObject().put("id", "t1").put("texte", "Ranger le bureau").put("gain", 15), JSONObject().put("id", "t2").put("texte", "Vider le lave-vaisselle").put("attente", true))))
            .put("vue", JSONObject().put("version", "essai-$n-${vraie?.name}").put("images", n).put("tour", true))
    }

    private fun attendre(quoi: String, vrai: () -> Boolean) {
        for (i in 0 until 200) { ShadowLooper.idleMainLooper(50, TimeUnit.MILLISECONDS); if (vrai()) return; Thread.sleep(20) }
        throw AssertionError("jamais : $quoi")
    }

    private fun <T : View> trouver(v: View, type: Class<T>, vrai: (T) -> Boolean = { true }): T? {
        if (type.isInstance(v)) type.cast(v)!!.let { if (vrai(it)) return it }
        if (v is ViewGroup) for (i in 0 until v.childCount) trouver(v.getChildAt(i), type, vrai)?.let { return it }
        return null
    }

    @Test fun piece_ecole_et_taches() {
        FauxHa().use { ha ->
            Recette.poser(taille, police)
            val ctx = RuntimeEnvironment.getApplication()
            org.soprez.vision.Config(ctx).apply { id = "essai"; secret = "s".repeat(32); urlInterne = ha.adresse; urlExterne = ""; urlActive = "" }
            ha.octets[MonEspace.CHEMIN] = { corps ->
                val r = JSONObject().put("ok", true)
                when {
                    corps.has("image") -> r.put("image", Base64.getEncoder().encodeToString(image(corps.getInt("image"), corps.optString("calque"))))
                    corps.has("tour") -> r.put("tour", tour())
                    else -> r.put("personne", personne())
                }
                r.toString().toByteArray()
            }
            ha.octets[MonEspace.CHEMIN_ACTION] = { corps ->
                if (corps.optString("geste") == "consigne") consigne = corps.getDouble("valeur")
                piece().put("ok", true).put("retour", "").toString().toByteArray()
            }
            val a = Robolectric.buildActivity(MonEspaceActivity::class.java).setup().visible().get()
            val decor = a.window.decorView
            fun bouton(description: String) = trouver(decor, Button::class.java) { it.contentDescription?.toString() == description }
            fun gestes() = ha.recus.filter { it.first == MonEspace.CHEMIN_ACTION }.map { it.second }
            val defauts = ArrayList<String>()
            fun capturer(nom: String) { defauts += Recette.capturer(trouver(decor, ScrollView::class.java)!!.getChildAt(0), nom, taille, police) }

            attendre("la pièce est là et tourne") { trouver(decor, PieceVue::class.java)?.let { it.prete && it.tourne } == true }
            capturer("mon-espace-piece")

            // Trois appuis de suite : un seul réglage part, le dernier.
            repeat(3) { bouton("Plus chaud")!!.performClick() }
            attendre("le réglage part") { gestes().isNotEmpty() }
            assertEquals(1, gestes().size); assertEquals(21.5, gestes()[0].getDouble("valeur"), 0.0)

            // Le doigt fait tourner la pièce : les images voisines sont demandées et la page ne casse pas.
            val vue = trouver(decor, PieceVue::class.java)!!
            fun doigt(action: Int, x: Float) = MotionEvent.obtain(0, 0, action, x, vue.height / 2f, 0).also { vue.dispatchTouchEvent(it); it.recycle() }
            doigt(MotionEvent.ACTION_DOWN, vue.width * 0.8f); doigt(MotionEvent.ACTION_MOVE, vue.width * 0.6f); doigt(MotionEvent.ACTION_MOVE, vue.width * 0.2f); doigt(MotionEvent.ACTION_UP, vue.width * 0.2f)
            attendre("toutes les images arrivent") { ha.recus.filter { it.second.has("image") && !it.second.has("calque") }.map { it.second.getInt("image") }.toSet().size == n }
            ShadowLooper.idleMainLooper(300, TimeUnit.MILLISECONDS); Thread.sleep(300)
            capturer("mon-espace-tournee")

            // La télécommande n'envoie qu'une clé et un geste, jamais une entité.
            bouton("Commande, Télé")!!.performClick()
            bouton("OK")!!.performClick()
            attendre("le geste part") { gestes().size == 2 }
            assertEquals("bbbbbbbbbb" to "ok", gestes()[1].let { it.getString("appareil") to it.getString("geste") })
            assertTrue(gestes().none { it.toString().contains("entity") })
            ShadowLooper.idleMainLooper(200, TimeUnit.MILLISECONDS)
            capturer("mon-espace-telecommande")

            bouton("École")!!.performClick(); capturer("mon-espace-ecole")
            bouton("À faire")!!.performClick(); capturer("mon-espace-a-faire")
            assertNotNull(bouton("Tâche faite, Ranger le bureau"))
            a.finish()
            assertTrue(defauts.joinToString("\n"), defauts.isEmpty())
        }
    }
}
