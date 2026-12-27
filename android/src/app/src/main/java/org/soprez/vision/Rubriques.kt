// SPDX-License-Identifier: MIT
package org.soprez.vision

/**
 * 1.116.0 : les réglages du téléphone et de la tablette, rangés en six rubriques. L'espace Réglages ne montre que leurs
 * noms ; chacune ouvre sa page, et Retour y ramène. La télé garde ses pages à elle (ReglagesTvActivity).
 */
object Rubriques {
    const val APPARENCE = "apparence"
    const val VERROU = "verrou"
    const val NOTIFICATIONS = "notifications"
    const val INTERNET = "internet"
    const val SECURITE = "securite"
    const val APPAREIL = "appareil"

    /** Du plus courant au plus rare. */
    val TOUTES = listOf(APPARENCE, VERROU, NOTIFICATIONS, INTERNET, SECURITE, APPAREIL)

    /** La rubrique ouverte, ou null pour la liste (rien de demandé, ou un nom inconnu). */
    fun valide(r: String?): String? = r?.takeIf { it in TOUTES }

    fun titre(r: String): Int = when (r) {
        APPARENCE -> R.string.rubrique_apparence
        VERROU -> R.string.rubrique_verrou
        NOTIFICATIONS -> R.string.rubrique_notifications
        INTERNET -> R.string.rubrique_internet
        SECURITE -> R.string.rubrique_securite
        else -> R.string.rubrique_appareil
    }

    fun detail(r: String): Int = when (r) {
        APPARENCE -> R.string.rubrique_apparence_detail
        VERROU -> R.string.rubrique_verrou_detail
        NOTIFICATIONS -> R.string.rubrique_notifications_detail
        INTERNET -> R.string.rubrique_internet_detail
        SECURITE -> R.string.rubrique_securite_detail
        else -> R.string.rubrique_appareil_detail
    }
}
