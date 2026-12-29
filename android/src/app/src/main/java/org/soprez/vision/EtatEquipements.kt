// SPDX-License-Identifier: MIT
package org.soprez.vision

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.text.format.DateUtils
import android.view.View
import android.widget.LinearLayout
import android.widget.ScrollView
import org.json.JSONObject

/**
 * 1.119.0 (Home Assistant 2.5.12.105) : l'état des équipements du lieu, lu du relevé de l'espace gestion (clé
 * `equipements`). Lecture seule, et jamais de notification : la carte « À regarder » de la page Aujourd'hui n'existe
 * qu'en cas de souci, l'écran [EtatActivity] montre tout.
 */
object EtatEquipements {
    const val OK = "ok"
    /** Ne répond plus, mais depuis très peu de temps : pas encore un souci. */
    const val ATTENTE = "attente"
    const val COUPE = "coupe"
    const val FIGE = "fige"
    const val DEFAUT = "defaut"

    /** [depuis] et [releve] en millisecondes ; 0 = inconnu. */
    data class Equipement(val nom: String, val etat: String, val depuis: Long, val releve: Long, val valeur: String) {
        val souci get() = etat != OK && etat != ATTENTE
    }

    /** Les équipements, les soucis d'abord ; null avec un Home Assistant d'avant, ou si rien n'y est réglé. */
    fun lire(r: JSONObject?): List<Equipement>? {
        val a = r?.optJSONObject("equipements")?.optJSONArray("liste") ?: return null
        return (0 until a.length()).mapNotNull { a.optJSONObject(it) }.map {
            Equipement(it.optString("nom"), it.optString("etat"), it.optLong("depuis") * 1000, it.optLong("releve") * 1000, it.optString("valeur"))
        }.filter { it.nom.isNotEmpty() }.sortedBy { !it.souci }.ifEmpty { null }
    }

    /** « 20:14 » aujourd'hui, « lun. 28 déc. 20:14 » un autre jour. */
    private fun quand(ms: Long): String =
        if (DateUtils.isToday(ms)) Tr.heure(ms) else Tr.date(ms, "EEEdMMM") + " " + Tr.heure(ms)

    /** L'état en clair : « Injoignable depuis 14:05 ». */
    fun phrase(ctx: Context, e: Equipement): String {
        val etat = when (e.etat) {
            OK -> ctx.getString(R.string.etat_ok)
            ATTENTE -> ctx.getString(R.string.etat_attente)
            COUPE -> ctx.getString(R.string.etat_coupe)
            FIGE -> ctx.getString(R.string.etat_fige)
            else -> if (e.valeur.isEmpty()) ctx.getString(R.string.etat_defaut) else ctx.getString(R.string.etat_defaut_valeur, e.valeur)
        }
        return if (e.souci && e.depuis > 0) ctx.getString(R.string.etat_depuis, etat, quand(e.depuis)) else etat
    }

    fun releve(ctx: Context, e: Equipement): String = if (e.releve > 0) ctx.getString(R.string.etat_releve, quand(e.releve)) else ""
}

/** L'écran « État » d'un Décideur : une ligne par équipement, les soucis en tête. */
class EtatActivity : Activity() {
    private lateinit var racine: LinearLayout
    private val cfg by lazy { Config(this) }
    private val principal = Handler(Looper.getMainLooper())
    private var liste: List<EtatEquipements.Equipement>? = null
    private var recu = false
    private var erreur = ""
    @Volatile private var chargement = false
    private val rafraichir = object : Runnable {
        override fun run() { charger(); principal.postDelayed(this, 20_000) }
    }

    override fun onCreate(b: Bundle?) {
        super.onCreate(b)
        Ui.charger(this)
        if (android.os.Build.VERSION.SDK_INT >= 21) { window.statusBarColor = Ui.FOND; window.navigationBarColor = Ui.FOND }
        val scroll = ScrollView(this).apply { setBackgroundColor(Ui.FOND); isFillViewport = true }
        racine = Ui.colonne(this, Ui.dp(this, 20f))
        Ui.largeurLecture(racine)
        scroll.addView(racine)
        setContentView(scroll)
        donneesEssai?.let { liste = EtatEquipements.lire(JSONObject(it)); recu = true }
        dessiner()
    }

    override fun onResume() { super.onResume(); Garde.exigerCodeDecideur(this); principal.post(rafraichir) }
    override fun onPause() { super.onPause(); principal.removeCallbacks(rafraichir) }

    private fun charger() {
        if (donneesEssai != null || chargement) return
        chargement = true
        Thread {
            try {
                val r = ParentsActivity.relire(this, cfg)
                Modules.memoriser(this, r)
                val lue = EtatEquipements.lire(r)
                principal.post {
                    // Rien de neuf : l'écran n'est pas redessiné (le défilement ne bouge pas).
                    val change = !recu || lue != liste || erreur.isNotEmpty()
                    liste = lue; recu = true; erreur = ""
                    if (change) dessiner()
                }
            }
            catch (e: Net.Echec) { echouer(getString(if (e.code == 403) R.string.geste_echec_droits else R.string.parents_err_reponse)) }
            catch (_: Exception) { echouer(getString(R.string.parents_err_injoignable)) }
            finally { chargement = false }
        }.start()
    }

    private fun echouer(phrase: String) = principal.post { erreur = phrase; dessiner() }

    private fun dessiner() {
        racine.removeAllViews()
        racine.addView(Ui.marque(this))
        racine.addView(Ui.marge(this, Ui.titre(this, getString(R.string.etat_titre)), bas = 14f))
        if (erreur.isNotEmpty()) racine.addView(note(erreur, Ui.ROUGE))
        val l = liste
        if (l == null) {
            if (recu) racine.addView(note(getString(R.string.etat_rien_regle)))
            else if (erreur.isEmpty()) racine.addView(note(getString(R.string.commun_chargement)))
            return
        }
        val (soucis, reste) = l.partition { it.souci }
        if (soucis.isEmpty()) racine.addView(note(getString(R.string.etat_tout_va_bien), Ui.VERT))
        else {
            racine.addView(Ui.section(this, getString(R.string.etat_a_regarder)))
            soucis.forEach { racine.addView(carte(it)) }
        }
        if (reste.isNotEmpty()) {
            racine.addView(Ui.section(this, getString(R.string.etat_section_ok)))
            reste.forEach { racine.addView(carte(it)) }
        }
        racine.addView(Ui.espace(this, 24f))
    }

    private fun carte(e: EtatEquipements.Equipement): View = Ui.carte(this, Ui.CARTE_HAUTE).apply {
        val ctx = this@EtatActivity
        val couleur = when { e.souci -> Ui.ROUGE; e.etat == EtatEquipements.OK -> Ui.VERT; else -> Ui.TEXTE_2 }
        addView(Ui.texte(ctx, e.nom, 17f, Ui.TEXTE, gras = true))
        addView(Ui.marge(ctx, Ui.texte(ctx, EtatEquipements.phrase(ctx, e), 14f, couleur, gras = true), haut = 4f))
        EtatEquipements.releve(ctx, e).takeIf { it.isNotEmpty() }?.let {
            addView(Ui.marge(ctx, Ui.texte(ctx, it, 13f, Ui.TEXTE_2), haut = 4f))
        }
        // À la télécommande, chaque carte reçoit le focus : la liste défile, sans rien à toucher.
        if (ReglagesTvActivity.estTele(ctx)) { isFocusable = true; Ui.anneauFocus(this, Ui.themeActif(ctx), 22f, agrandir = false) }
    }

    private fun note(t: String, couleur: Int = Ui.TEXTE_2): View =
        Ui.carte(this).apply { addView(Ui.texte(this@EtatActivity, t, 14f, couleur)) }

    companion object {
        /** Essais : une réponse /parent toute faite ; non nulle, rien n'est lu sur le réseau. */
        @Volatile @JvmStatic var donneesEssai: String? = null

        fun ouvrir(ctx: Context) = ctx.startActivity(Intent(ctx, EtatActivity::class.java))
    }
}
