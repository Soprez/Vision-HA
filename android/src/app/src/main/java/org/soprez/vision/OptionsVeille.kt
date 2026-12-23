// SPDX-License-Identifier: MIT
package org.soprez.vision

import android.content.Context
import org.json.JSONObject

/**
 * Le coin du logo (l'œil de Vision) sur l'écran de veille de CET appareil (en bas à gauche par défaut, ou masqué), réglé sur la
 * télé (Réglages › Écran de veille) ou depuis Home Assistant (service pc_parental.veille_regler, bloc « veille_options » du
 * relevé). Le dernier qui règle gagne : un réglage venu de Home Assistant s'applique quand il est plus récent que le dernier
 * reçu (« depuis ») ; un choix fait ensuite sur la télé reste jusqu'au prochain réglage de Home Assistant.
 */
object OptionsVeille {
    private const val PREFS = "veille_options"
    private fun p(ctx: Context) = ctx.applicationContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    const val HG = "haut_gauche"
    const val HD = "haut_droite"
    const val BG = "bas_gauche"
    const val BD = "bas_droite"
    const val CACHE = "cache"
    val COINS = listOf(HG, HD, BG, BD)
    const val LOGO_DEFAUT = BG

    private fun valide(c: String?): Boolean = c != null && (c in COINS || c == CACHE)

    fun logo(ctx: Context): String = p(ctx).getString("logo", null)?.takeIf { valide(it) } ?: LOGO_DEFAUT

    fun poserLogo(ctx: Context, coin: String) {
        if (!valide(coin)) return
        p(ctx).edit().putString("logo", coin).apply(); Local.toucher()
    }

    /** Le bloc « veille_options » du relevé ; rend vrai si un réglage a changé. Bloc absent (HA plus ancien) : rien. */
    fun releve(ctx: Context, o: JSONObject?): Boolean {
        if (o == null) return false
        val depuis = o.optLong("depuis", 0L)
        if (depuis <= 0L || depuis <= p(ctx).getLong("depuis_ha", 0L)) return false
        val e = p(ctx).edit().putLong("depuis_ha", depuis)
        o.optString("logo").takeIf { valide(it) }?.let { e.putString("logo", it) }
        e.apply()
        Local.toucher()
        return true
    }
}
