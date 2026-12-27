// SPDX-License-Identifier: MIT
package org.soprez.vision

import android.app.Activity
import android.content.Context
import org.json.JSONObject

/**
 * 1.116.0 : « Filtrage DNS (VPN) ». Des applis refusent de marcher dès qu'un VPN est actif, même le nôtre, qui ne capte
 * que le DNS ([DnsVpnService]). Un Décideur peut le couper pour lui, une heure ou jusqu'à nouvel ordre.
 *
 * Home Assistant décide (filtrage_vpn.py) : le bloc `filtrage_vpn` du relevé n'existe que sur l'appareil d'un Décideur,
 * et la coupure arrive par la liste des modules, sans « filtrage » ; [Modules] arrête ou relance alors le VPN. Couper
 * demande l'empreinte ou le code à chaque fois ([Octroi]) ; remettre, non.
 */
object FiltrageVpn {
    const val ACTION = "filtrage_vpn"
    const val ACTIF = "actif"
    const val HEURE = "heure"
    const val COUPE = "coupe"
    val CHOIX = listOf(ACTIF, HEURE, COUPE)

    /** [jusquaMs] : l'heure de reprise ; 0 : coupé jusqu'à nouvel ordre (ou actif). */
    data class Bloc(val coupe: Boolean, val jusquaMs: Long)

    /** Le bloc du relevé ; null : cet appareil ne peut pas couper son filtrage (la ligne n'est pas montrée). */
    fun lire(o: JSONObject?): Bloc? = o?.let { Bloc(it.optBoolean("coupe", false), it.optLong("jusqua", 0L) * 1000) }

    /** Le choix en cours, à cocher dans la liste. */
    fun choixActuel(b: Bloc): String = when {
        !b.coupe -> ACTIF
        b.jusquaMs > 0 -> HEURE
        else -> COUPE
    }

    fun libelle(ctx: Context, b: Bloc): String = when {
        !b.coupe -> ctx.getString(R.string.filtragevpn_actif)
        b.jusquaMs > 0 -> ctx.getString(R.string.filtragevpn_coupe_jusqua, Etat.heure(b.jusquaMs))
        else -> ctx.getString(R.string.filtragevpn_coupe)
    }

    /** La liste des trois choix, puis la preuve (empreinte ou code) et l'envoi ; [apres] sur le fil principal. */
    fun choisir(a: Activity, apres: () -> Unit) {
        val b = Etat.filtrageVpn ?: return
        val libelles = listOf(R.string.filtragevpn_actif, R.string.filtragevpn_choix_heure, R.string.filtragevpn_choix_coupe).map { a.getString(it) }
        ReglagesPartages.choisirParmi(a, a.getString(R.string.filtragevpn_titre), libelles, CHOIX.indexOf(choixActuel(b))) { k ->
            envoyer(a, CHOIX[k], apres)
        }
    }

    private fun envoyer(a: Activity, decision: String, apres: () -> Unit) {
        val cfg = Config(a)
        val corps = JSONObject().put("id", cfg.id).put("secret", cfg.secret).put("action", ACTION).put("decision", decision)
        Garde.exigerPour(a, a.getString(R.string.filtragevpn_raison), ParentsActivity.CHEMIN, corps) {
            Thread {
                val echec = try {
                    val r = Net.post(a, cfg, ParentsActivity.CHEMIN, corps)
                    Etat.filtrageVpn = lire(r.optJSONObject(ACTION))
                    Modules.memoriser(a, r)
                    ""
                } catch (e: Net.Echec) {
                    e.corps?.optString("retour").orEmpty().ifEmpty { Geste.messageEchec(e.code) }
                } catch (e: Exception) { ReseauLocal.message(a, e) }
                a.runOnUiThread {
                    if (a.isFinishing) return@runOnUiThread
                    if (echec.isNotEmpty()) Ui.toast(a, echec, genre = OeilModele.Genre.ERREUR) else apres()
                }
            }.start()
        }
    }
}
