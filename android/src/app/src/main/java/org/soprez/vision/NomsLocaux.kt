// SPDX-License-Identifier: MIT
package org.soprez.vision

import java.util.Locale

/**
 * « Autoriser le réseau local » (l'auteur, 11/12 : « sur Vision, je veux me connecter à un PC et je ne peux pas, tout
 * en étant en local »). Le VPN de Vision ne capte que le DNS ([DnsVpnService]) : le trafic vers le réseau local ne
 * passe jamais par lui. Mais toutes les questions DNS partaient vers le résolveur filtrant (Cloudflare, Quad9), qui
 * ne connaît pas les noms de la maison (« PC-SALON », « nas.lan », « imprimante.local ») : un PC appelé par son nom
 * devenait introuvable, et les domaines de recherche du Wi-Fi étaient perdus.
 *
 * Ici, pur (essais JVM) : quels noms sont locaux. Ceux-là vont d'abord au DNS du réseau (la box), comme sans Vision.
 */
object NomsLocaux {

    /** Suffixes réservés aux réseaux privés (RFC 6762, RFC 8375, usages courants des box et routeurs). */
    private val SUFFIXES = listOf("local", "lan", "home", "home.arpa", "internal", "localdomain", "intranet", "private")

    /** Ce nom est-il celui d'une machine de la maison ? [domainesRecherche] : ceux du Wi-Fi (« home », « fritz.box »…). */
    fun estLocal(nom: String, domainesRecherche: Collection<String> = emptyList()): Boolean {
        val h = nom.lowercase(Locale.ROOT).trim().trimEnd('.')
        if (h.isEmpty()) return false
        if (!h.contains('.')) return true                                  // « PC-SALON » : un nom court
        if (SUFFIXES.any { h == it || h.endsWith(".$it") }) return true
        if (domainesRecherche.any { d -> val s = d.lowercase(Locale.ROOT).trim().trim('.'); s.isNotEmpty() && (h == s || h.endsWith(".$s")) }) return true
        return inversePrive(h)
    }

    /** Recherche inverse (PTR) d'une adresse privée : 10/8, 172.16/12, 192.168/16, 169.254/16, fe80::/10, fc00::/7. */
    fun inversePrive(h: String): Boolean {
        if (h.endsWith(".in-addr.arpa")) {
            val o = h.removeSuffix(".in-addr.arpa").split('.').reversed().map { it.toIntOrNull() ?: return false }
            if (o.isEmpty()) return false
            return when (o[0]) {
                10 -> true
                192 -> o.size < 2 || o[1] == 168
                172 -> o.size < 2 || o[1] in 16..31
                169 -> o.size < 2 || o[1] == 254
                else -> false
            }
        }
        if (h.endsWith(".ip6.arpa")) {
            // Les quartets, du plus fort au plus faible : « fd12::1 » s'écrit « 1.0…2.1.d.f.ip6.arpa ».
            val debut = h.removeSuffix(".ip6.arpa").split('.').reversed().joinToString("")
            return debut.startsWith("fc") || debut.startsWith("fd") ||
                listOf("fe8", "fe9", "fea", "feb").any { debut.startsWith(it) }
        }
        return false
    }

    /** Les domaines de recherche du réseau (LinkProperties.getDomains : « home lan », séparés par des espaces ou virgules). */
    fun domaines(brut: String?): List<String> =
        brut.orEmpty().split(' ', ',', ';').map { it.trim().trim('.') }.filter { it.isNotEmpty() }.distinct()
}
