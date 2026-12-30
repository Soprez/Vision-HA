// SPDX-License-Identifier: MIT
package org.soprez.vision

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Outline
import android.graphics.Paint
import android.graphics.Rect
import android.graphics.RectF
import android.util.Base64
import android.util.LruCache
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.View
import android.view.ViewConfiguration
import android.view.ViewOutlineProvider
import android.view.accessibility.AccessibilityNodeInfo
import org.json.JSONObject
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import kotlin.math.abs

/** Les images de la pièce : gardées sur l'appareil ([CacheImages]) sous la version de la vue, une vue refaite est donc relue. */
class PieceImages(ctx: Context) {
    private val app = ctx.applicationContext
    private val cfg = Config(app)

    private fun demande(vararg champs: Pair<String, Any>): JSONObject =
        Net.post(app, cfg, MonEspace.CHEMIN, JSONObject().put("id", cfg.id).put("secret", cfg.secret).apply { champs.forEach { put(it.first, it.second) } })

    private fun octets(cle: String, telecharger: () -> ByteArray): ByteArray =
        CacheImages.lire(app, CacheImages.PLAN, cle) ?: telecharger().also { CacheImages.ecrire(app, CacheImages.PLAN, cle, it) }

    private fun decoder(r: JSONObject): ByteArray = Base64.decode(r.getString("image"), Base64.DEFAULT)

    fun image(version: String, n: Int): ByteArray = octets("piece:$version:$n") { decoder(demande("image" to n)) }
    fun calque(version: String, nom: String, n: Int): ByteArray = octets("piece:$version:$nom:$n") { decoder(demande("image" to n, "calque" to nom)) }
    fun tour(version: String): String = octets("piece:$version:tour") { demande("tour" to true).getString("tour").toByteArray() }.toString(Charsets.UTF_8)
}

/**
 * 1.124.0 : la pièce en volume, que l'on fait tourner du doigt (ou avec les flèches gauche et droite d'une télécommande).
 * Des images calculées d'avance, une par angle ; ce qui est allumé se pose dessus en calques transparents, et chaque
 * appareil garde son étiquette à sa place. Un appui sur une étiquette appelle [toucher].
 */
class PieceVue(ctx: Context, private val toucher: (MonEspace.Appareil) -> Unit) : View(ctx) {
    private val images = PieceImages(ctx)
    private val affichage: ExecutorService = Executors.newSingleThreadExecutor()
    private val avance: ExecutorService = Executors.newSingleThreadExecutor()
    private val pretes = LruCache<String, Bitmap>(8)
    private var vue: MonEspace.Vue? = null
    @Volatile private var tour: MonEspace.Tour? = null
    @Volatile private var allumes: List<String> = emptyList()
    private var appareils: List<MonEspace.Appareil> = emptyList()
    private var consigne = ""
    @Volatile private var voulu = 0
    @Volatile private var serie = 0
    @Volatile private var fini = false
    private var montre = -1
    private var bitmap: Bitmap? = null
    /** La pièce tourne : le tour est lu et a plus d'une image. */
    val tourne: Boolean get() = tour != null && (vue?.images ?: 0) > 1
    /** Appelé quand on sait si la pièce tourne. */
    var auTour: () -> Unit = {}
    /** Pour les essais : la première image est posée. */
    val prete: Boolean get() = bitmap != null

    private val pinceau = Paint(Paint.FILTER_BITMAP_FLAG or Paint.ANTI_ALIAS_FLAG)
    private val fondEtiquette = Paint(Paint.ANTI_ALIAS_FLAG)
    private val bord = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE; strokeWidth = Ui.dp(ctx, 1.5f).toFloat() }
    private val encre = Paint(Paint.ANTI_ALIAS_FLAG).apply { textSize = Ui.dp(ctx, 12f).toFloat(); typeface = Polices.gras(ctx) }
    private val etiquettes = ArrayList<Pair<RectF, MonEspace.Appareil>>()

    init {
        isFocusable = true; isClickable = true
        contentDescription = ctx.getString(R.string.monespace_piece)
        setBackgroundColor(Ui.CARTE)
        clipToOutline = true
        outlineProvider = object : ViewOutlineProvider() {
            override fun getOutline(v: View, o: Outline) = o.setRoundRect(0, 0, v.width, v.height, Ui.dp(ctx, 22f).toFloat())
        }
    }

    /** L'état de la pièce ; les images ne sont relues que si la vue ou ce qui est allumé a changé. */
    fun poser(v: MonEspace.Vue, liste: List<MonEspace.Appareil>, on: List<String>, texteConsigne: String) {
        if (fini) return
        appareils = liste; consigne = texteConsigne
        val autreVue = v != vue
        // Une image ou un tour manqué (réseau) se redemande au passage suivant.
        if (!autreVue && on == allumes && bitmap != null && (tour != null || !v.tour)) { invalidate(); return }
        allumes = on
        if (autreVue) { vue = v; tour = null; voulu = 0; montre = -1; bitmap = null; pretes.evictAll() }
        val s = ++serie
        if (v.tour && tour == null) affichage.execute {
            val t = try { MonEspace.lireTour(images.tour(v.version), v.images) } catch (_: Exception) { null }
            if (t != null) post { if (!fini && vue == v) { tour = t; montre = -1; montrer(); requestLayout(); auTour(); preparer(v, serie) } }
        }
        montrer()
        preparer(v, s)
    }

    /** Le reste de la vue arrive en arrière-plan, pour que la pièce tourne sans attendre. */
    private fun preparer(v: MonEspace.Vue, s: Int) {
        if (tour == null || fini) return
        val on = allumes
        avance.execute {
            var ratees = 0
            for (n in MonEspace.ordre(v.images)) {
                if (fini || s != serie || ratees >= 3) return@execute
                try { images.image(v.version, n); posables(n, on).forEach { images.calque(v.version, it, n) } } catch (_: Exception) { ratees++ }
            }
        }
    }

    private fun posables(n: Int, on: List<String>): List<String> = on.filter { tour?.calques?.get(it)?.getOrNull(n) != null }

    private fun cle(v: MonEspace.Vue, n: Int, on: List<String>) = "${v.version}:$n:${tour != null}:${on.joinToString(",")}"

    private fun montrer() {
        val v = vue?.takeIf { !fini } ?: return
        val n = voulu; val on = allumes
        val cle = cle(v, n, on)
        pretes.get(cle)?.let { bitmap = it; montre = n; invalidate(); return }
        affichage.execute {
            // Le doigt est déjà plus loin : cet angle ne servira pas.
            if (fini || n != voulu) return@execute
            val b = try { composer(v, n, on) } catch (_: Exception) { null } catch (_: OutOfMemoryError) { null } ?: return@execute
            post {
                if (fini || vue != v) return@post
                pretes.put(cle, b)
                if (n == voulu) { val premiere = bitmap == null; bitmap = b; montre = n; if (premiere) requestLayout(); invalidate() }
            }
        }
    }

    private fun composer(v: MonEspace.Vue, n: Int, on: List<String>): Bitmap? {
        val o = images.image(v.version, n)
        val b = BitmapFactory.decodeByteArray(o, 0, o.size, BitmapFactory.Options().apply { inMutable = true }) ?: return null
        val t = tour ?: return b
        val c = Canvas(b).apply { scale(b.width / t.largeur.toFloat(), b.height / t.hauteur.toFloat()) }
        for (nom in posables(n, on)) {
            val coin = t.calques[nom]?.get(n) ?: continue
            // Un calque raté n'efface pas la pièce : l'appareil reste éteint sur cet angle.
            val l = try { images.calque(v.version, nom, n).let { BitmapFactory.decodeByteArray(it, 0, it.size) } } catch (_: Exception) { null } ?: continue
            c.drawBitmap(l, null, RectF(coin.x, coin.y, coin.x + l.width, coin.y + l.height), pinceau)
        }
        return b
    }

    fun tourner(crans: Int) {
        if (!tourne || crans == 0) return
        voulu = MonEspace.boucle(voulu + crans, vue!!.images)
        montrer()
    }

    fun arreter() { fini = true; affichage.shutdownNow(); avance.shutdownNow() }

    // ------------------------------------------------------------------ Dessin

    override fun onMeasure(largeurSpec: Int, hauteurSpec: Int) {
        val l = MeasureSpec.getSize(largeurSpec)
        val ratio = tour?.let { it.hauteur / it.largeur.toFloat() } ?: bitmap?.let { it.height / it.width.toFloat() } ?: 0.58f
        // Téléphone couché : la pièce tient dans l'écran, sans bande vide de chaque côté.
        val h = (l * ratio).coerceAtMost(resources.displayMetrics.heightPixels * 0.62f)
        setMeasuredDimension((h / ratio).toInt().coerceAtMost(l), h.toInt())
    }

    private val cadre = Rect()

    override fun onDraw(c: Canvas) {
        super.onDraw(c)
        etiquettes.clear()
        val b = bitmap ?: return
        val e = minOf(width / b.width.toFloat(), height / b.height.toFloat())
        val l = (b.width * e).toInt(); val h = (b.height * e).toInt()
        cadre.set((width - l) / 2, (height - h) / 2, (width + l) / 2, (height + h) / 2)
        c.drawBitmap(b, null, cadre, pinceau)
        val px = Ui.dp(context, 10f).toFloat(); val haut = Ui.dp(context, 28f).toFloat(); val marge = Ui.dp(context, 6f).toFloat()
        // Juste sous l'appareil : l'étiquette ne cache pas ce qui est allumé.
        val dessous = Ui.dp(context, 24f).toFloat()
        for (a in appareils) {
            val p = MonEspace.place(a, tour, montre) ?: continue
            val texte = if (a.radiateur && consigne.isNotEmpty()) consigne else a.nom
            val demi = encre.measureText(texte) / 2 + px
            val x = (cadre.left + l * p.x / 100).coerceIn(demi + marge, maxOf(demi + marge, width - demi - marge))
            val y = (cadre.top + h * p.y / 100 + dessous).coerceIn(haut / 2 + marge, height - haut / 2 - marge)
            val r = RectF(x - demi, y - haut / 2, x + demi, y + haut / 2)
            val on = if (a.radiateur) a.calque in allumes else a.allume
            fondEtiquette.color = if (on) Ui.OR else (Ui.CARTE and 0x00FFFFFF) or 0xE6000000.toInt()
            encre.color = if (on) Ui.OR_SOMBRE else Ui.TEXTE
            bord.color = if (on) Ui.OR else Ui.LIGNE
            c.drawRoundRect(r, haut / 2, haut / 2, fondEtiquette)
            c.drawRoundRect(r, haut / 2, haut / 2, bord)
            c.drawText(texte, r.left + px, y - (encre.ascent() + encre.descent()) / 2, encre)
            etiquettes.add(r to a)
        }
        if (isFocused) { bord.color = Ui.OR; val r = Ui.dp(context, 22f).toFloat(); c.drawRoundRect(RectF(1f, 1f, width - 1f, height - 1f), r, r, bord) }
    }

    // ------------------------------------------------------------------ Doigt, télécommande, lecteur d'écran

    private var departX = 0f
    private var departY = 0f
    private var dernierX = 0f
    private var glisse = false
    private val seuil = ViewConfiguration.get(ctx).scaledTouchSlop
    /** Une largeur d'écran fait un peu moins d'un tour. */
    private fun cran(): Float = (width * 1.2f / (vue?.images ?: 36).coerceAtLeast(1)).coerceAtLeast(1f)

    override fun onTouchEvent(e: MotionEvent): Boolean {
        when (e.actionMasked) {
            MotionEvent.ACTION_DOWN -> { departX = e.x; departY = e.y; dernierX = e.x; glisse = false }
            MotionEvent.ACTION_MOVE -> {
                // À l'horizontale, la pièce tourne ; à la verticale, la page défile.
                if (!glisse && tourne && abs(e.x - departX) > seuil && abs(e.x - departX) > abs(e.y - departY)) {
                    glisse = true; dernierX = e.x; parent?.requestDisallowInterceptTouchEvent(true)
                }
                if (glisse) {
                    val crans = ((e.x - dernierX) / cran()).toInt()
                    if (crans != 0) { dernierX += crans * cran(); tourner(-crans) }
                }
            }
            MotionEvent.ACTION_UP -> {
                parent?.requestDisallowInterceptTouchEvent(false)
                if (!glisse && abs(e.x - departX) <= seuil && abs(e.y - departY) <= seuil) { touche(e.x, e.y); performClick() }
            }
            MotionEvent.ACTION_CANCEL -> parent?.requestDisallowInterceptTouchEvent(false)
        }
        return true
    }

    /** L'étiquette sous le doigt, avec une marge : la cible fait au moins 48 dp. */
    private fun touche(x: Float, y: Float) {
        val m = Ui.dp(context, 10f).toFloat()
        etiquettes.lastOrNull { (r, _) -> x in (r.left - m)..(r.right + m) && y in (r.top - m)..(r.bottom + m) }?.let { toucher(it.second) }
    }

    override fun performClick(): Boolean { super.performClick(); return true }

    override fun onKeyDown(code: Int, e: KeyEvent?): Boolean = when {
        tourne && code == KeyEvent.KEYCODE_DPAD_LEFT -> { tourner(1); true }
        tourne && code == KeyEvent.KEYCODE_DPAD_RIGHT -> { tourner(-1); true }
        else -> super.onKeyDown(code, e)
    }

    override fun onInitializeAccessibilityNodeInfo(info: AccessibilityNodeInfo) {
        super.onInitializeAccessibilityNodeInfo(info)
        if (!tourne) return
        info.isScrollable = true
        info.addAction(AccessibilityNodeInfo.AccessibilityAction.ACTION_SCROLL_FORWARD)
        info.addAction(AccessibilityNodeInfo.AccessibilityAction.ACTION_SCROLL_BACKWARD)
    }

    override fun performAccessibilityAction(action: Int, args: android.os.Bundle?): Boolean = when (action) {
        AccessibilityNodeInfo.ACTION_SCROLL_FORWARD -> { tourner(3); true }
        AccessibilityNodeInfo.ACTION_SCROLL_BACKWARD -> { tourner(-3); true }
        else -> super.performAccessibilityAction(action, args)
    }
}
