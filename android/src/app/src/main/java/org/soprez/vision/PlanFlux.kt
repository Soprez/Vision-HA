// SPDX-License-Identifier: MIT
package org.soprez.vision

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import org.json.JSONObject
import java.io.File
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.CopyOnWriteArraySet
import javax.net.ssl.HttpsURLConnection

/**
 * Les vues du plan de cet appareil, tenues à jour par UNE connexion (/api/pc_parental/plan/flux) pour l'accueil et l'écran
 * de veille : une détection arrive tout de suite, sans attendre le relevé. La connexion vit tant qu'un des deux écoute.
 * Le dernier état est gardé sur l'appareil : sans Home Assistant, le plan reste, ses valeurs grisées avec leur heure.
 */
object FluxPlan {
    private val main = Handler(Looper.getMainLooper())
    private val ecoutes = CopyOnWriteArraySet<() -> Unit>()
    @Volatile private var fil: Thread? = null
    @Volatile private var connexion: HttpURLConnection? = null
    private var lu = false

    @Volatile var vues: List<PlanLieu.Vue> = emptyList(); private set
    /** L'heure du dernier état reçu (0 : jamais). */
    @Volatile var recuA = 0L; private set
    @Volatile var enDirect = false; private set
    /** Une coupure brève (reconnexion, passage de l'accueil à la veille) ne grise pas les valeurs. */
    val aJour: Boolean get() = enDirect || (coupeA > 0L && SystemClock.uptimeMillis() - coupeA < GRACE_MS)
    @Volatile private var coupeA = 0L
    private const val GRACE_MS = 15_000L
    /** Un état est arrivé (ou a été relu) : une liste vide veut alors dire « aucune vue ». */
    val connu: Boolean get() = recuA > 0L

    private const val ATTENTE_REFUS_MS = 600_000L

    @Synchronized fun ajouter(ctx: Context, ecoute: () -> Unit) {
        ecoutes.add(ecoute)
        val app = ctx.applicationContext
        if (!lu) { lu = true; relire(app) }
        if (fil?.isAlive == true) return
        fil = Thread { boucle(app) }.also { it.isDaemon = true; it.start() }
    }

    @Synchronized fun retirer(ecoute: () -> Unit) {
        ecoutes.remove(ecoute)
        if (ecoutes.isNotEmpty()) return
        val t = fil; val c = connexion
        if (enDirect) coupeA = SystemClock.uptimeMillis()
        fil = null; connexion = null; enDirect = false
        t?.interrupt()
        // Fermer une connexion peut attendre le réseau : jamais sur le fil de l'écran.
        if (c != null) Thread { try { c.disconnect() } catch (_: Exception) {} }.also { it.isDaemon = true }.start()
    }

    private fun prevenir() { main.post { ecoutes.forEach { it() } } }

    // ------------------------------------------------------------------ dernier état gardé

    private fun fichier(ctx: Context) = File(ctx.filesDir, "plan.json")

    private fun relire(ctx: Context) {
        try {
            val f = fichier(ctx).takeIf { it.isFile } ?: return
            vues = PlanLieu.lire(JSONObject(f.readText())).map { it.sansDetections() }
            recuA = f.lastModified()
        } catch (_: Exception) {}
    }

    private fun recevoir(ctx: Context, texte: String) {
        vues = PlanLieu.lire(JSONObject(texte))
        recuA = System.currentTimeMillis()
        enDirect = true
        try {
            val tmp = File(ctx.filesDir, "plan.json.tmp")
            tmp.writeText(texte); tmp.renameTo(fichier(ctx))
        } catch (_: Exception) {}
        prevenir()
    }

    /** Pour les essais : un état, sans connexion. */
    internal fun poserEssai(j: JSONObject, direct: Boolean) {
        lu = true; vues = PlanLieu.lire(j).let { l -> if (direct) l else l.map { it.sansDetections() } }
        recuA = System.currentTimeMillis(); enDirect = direct; coupeA = 0L; prevenir()
    }

    private fun couper(moi: Thread) {
        // Plus rien n'arrive : une détection en cours ne doit pas rester à l'écran.
        if (fil === moi && enDirect) { coupeA = SystemClock.uptimeMillis(); enDirect = false; vues = vues.map { it.sansDetections() }; prevenir() }
    }

    // ------------------------------------------------------------------ connexion

    private fun boucle(ctx: Context) {
        var essai = 0
        val moi = Thread.currentThread()
        while (fil === moi && !moi.isInterrupted) {
            var attente = 0L
            try {
                ecouter(ctx, moi) { essai = 0 }
            } catch (e: Net.Echec) {
                // Module coupé, appareil inconnu ou intégration d'avant le plan : inutile d'insister.
                if (e.code in 400..499) attente = ATTENTE_REFUS_MS
            } catch (_: Exception) {}
            couper(moi)
            if (fil !== moi) return
            try { Thread.sleep(if (attente > 0) attente else WidgetsHa.delaiReconnexion(essai++)) } catch (_: InterruptedException) { return }
        }
    }

    private fun ecouter(ctx: Context, moi: Thread, connecte: () -> Unit) {
        val cfg = Config(ctx)
        val base = cfg.urlActive.ifEmpty { cfg.adresses().firstOrNull() ?: throw java.io.IOException(ctx.getString(R.string.widgetsserveur_aucune_adresse)) }
        val c = URL(base + "/api/pc_parental/plan/flux").openConnection() as HttpURLConnection
        if (c is HttpsURLConnection) c.sslSocketFactory = Net.fabriqueSsl(ctx)
        connexion = c
        c.connectTimeout = 15_000
        c.readTimeout = 70_000   // battement toutes les 25 s : 70 s sans rien = coupure
        c.requestMethod = "POST"
        c.doOutput = true
        c.setRequestProperty("Content-Type", "application/json; charset=utf-8")
        c.setRequestProperty("Accept", "text/event-stream")
        c.setRequestProperty("User-Agent", "Vision-Android/" + BuildConfigCompat.version(ctx))
        try {
            // Le secret part dans le corps (POST), jamais dans l'adresse.
            c.outputStream.use { it.write(JSONObject().put("id", cfg.id).put("secret", cfg.secret).toString().toByteArray(Charsets.UTF_8)) }
            val code = c.responseCode
            if (code !in 200..299) throw Net.Echec(code, "HTTP $code", null)
            val sse = WidgetsHa.LecteurSse()
            c.inputStream.bufferedReader(Charsets.UTF_8).use { r ->
                while (fil === moi) {
                    val ev = sse.ligne(r.readLine() ?: break) ?: continue
                    if (ev.type == "fin") break
                    if (ev.donnees.isEmpty()) continue
                    recevoir(ctx, ev.donnees)
                    connecte()
                }
            }
        } finally {
            try { c.disconnect() } catch (_: Exception) {}
            if (connexion === c) connexion = null
        }
    }
}

/**
 * Les deux images d'une vue (éteinte, allumée), relues du cache de l'appareil ou demandées à Home Assistant, décodées hors
 * du fil de l'écran et réduites à la largeur affichée. En mémoire : la vue à l'écran, et la suivante quand elles défilent.
 */
class ImagesPlan(private val ctx: Context, private val pret: () -> Unit) {
    private val main = Handler(Looper.getMainLooper())
    private class Prete(val cle: String, val bitmap: Bitmap?)
    private var gardees: Set<String> = emptySet()
    private val pretes = HashMap<String, Prete>()
    private val enCours = HashSet<String>()
    private val reessai = HashMap<String, Long>()

    /** L'image, ou null tant qu'elle n'est pas là (l'ancienne version reste affichée en attendant la nouvelle). */
    fun image(v: PlanLieu.Vue, genre: String, largeur: Int): Bitmap? {
        val version = if (genre == ALLUME) v.allume else v.eteint
        if (version.isEmpty() || largeur <= 0) return null
        if (v.id !in gardees) garder(setOf(v.id))
        val rang = v.id + "|" + genre
        // Par paliers : un glissement de quelques pixels ne relance pas le décodage.
        val palier = ((largeur + 159) / 160) * 160
        val cle = "${v.id}|$genre|$version|$palier"
        val p = pretes[rang]
        if (p?.cle != cle && cle !in enCours && SystemClock.uptimeMillis() >= (reessai[cle] ?: 0L)) charger(v.id, genre, version, palier, cle)
        return p?.bitmap
    }

    private fun charger(id: String, genre: String, version: String, largeur: Int, cle: String) {
        enCours.add(cle)
        Thread {
            val bm = try {
                val disque = "$id|$genre|$version"
                val octets = CacheImages.lire(ctx, CacheImages.PLAN, disque) ?: run {
                    val cfg = Config(ctx)
                    Net.postBytes(ctx, cfg, "/api/pc_parental/plan/image",
                        JSONObject().put("id", cfg.id).put("secret", cfg.secret).put("vue", id).put("genre", genre), 20_000)
                        ?.also { CacheImages.ecrire(ctx, CacheImages.PLAN, disque, it) }
                }
                octets?.let { reduire(it, largeur) }
            } catch (_: Exception) { null } catch (_: OutOfMemoryError) { null }
            main.post {
                enCours.remove(cle)
                if (bm == null) reessai[cle] = SystemClock.uptimeMillis() + 60_000
                else if (id in gardees) { pretes["$id|$genre"] = Prete(cle, bm); pret() }
            }
        }.also { it.isDaemon = true }.start()
    }

    private fun reduire(octets: ByteArray, largeur: Int): Bitmap? {
        val bornes = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(octets, 0, octets.size, bornes)
        if (bornes.outWidth <= 0) return null
        var pas = 1
        while (bornes.outWidth / (pas * 2) >= largeur) pas *= 2
        val b = BitmapFactory.decodeByteArray(octets, 0, octets.size, BitmapFactory.Options().apply { inSampleSize = pas }) ?: return null
        if (b.width <= largeur) return b
        return Bitmap.createScaledBitmap(b, largeur, (b.height * largeur.toLong() / b.width).toInt().coerceAtLeast(1), true)
    }

    /** Les vues à garder en mémoire ; les images des autres sont lâchées. */
    fun garder(ids: Set<String>) {
        if (ids == gardees) return
        gardees = ids
        pretes.keys.retainAll { it.substringBeforeLast('|') in ids }
    }

    fun vider() { pretes.clear(); gardees = emptySet() }

    companion object { const val ETEINT = "eteint"; const val ALLUME = "allume" }
}

/** La dernière photo d'une caméra, renouvelée toutes les trois secondes : elle s'affiche avant la vidéo, et la remplace si elle ne vient pas. */
class PhotoCamera(private val ctx: Context, private val pret: () -> Unit) {
    private val main = Handler(Looper.getMainLooper())
    @Volatile private var fil: Thread? = null
    var bitmap: Bitmap? = null; private set
    /** Vraie quand la vidéo joue : plus besoin de photos. */
    @Volatile var enPause = false

    @Volatile var camera: String = ""
        set(v) {
            if (field == v) return
            field = v
            fil?.interrupt(); fil = null; bitmap = null
            if (v.isNotEmpty()) fil = Thread { boucle(v) }.also { it.isDaemon = true; it.start() }
        }

    private fun boucle(cam: String) {
        val moi = Thread.currentThread()
        val cfg = Config(ctx)
        while (camera == cam && !moi.isInterrupted) {
            val b = if (enPause) null else try {
                Net.postBytes(ctx, cfg, "/api/pc_parental/veille/image", JSONObject().put("id", cfg.id).put("secret", cfg.secret).put("entite", cam), 10_000)?.let { o ->
                    val bornes = BitmapFactory.Options().apply { inJustDecodeBounds = true }
                    BitmapFactory.decodeByteArray(o, 0, o.size, bornes)
                    var pas = 1
                    while (bornes.outWidth / (pas * 2) >= LARGEUR) pas *= 2
                    BitmapFactory.decodeByteArray(o, 0, o.size, BitmapFactory.Options().apply { inSampleSize = pas; inPreferredConfig = Bitmap.Config.RGB_565 })
                }
            } catch (_: Exception) { null } catch (_: OutOfMemoryError) { null }
            if (b != null) main.post { if (camera == cam) { bitmap = b; pret() } }
            try { Thread.sleep(3000) } catch (_: InterruptedException) { return }
        }
    }

    private companion object { const val LARGEUR = 960 }
}
