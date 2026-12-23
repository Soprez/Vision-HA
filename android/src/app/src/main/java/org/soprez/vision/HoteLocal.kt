// SPDX-License-Identifier: MIT
package org.soprez.vision

import java.net.HttpURLConnection
import java.net.InetSocketAddress
import java.net.URL
import java.security.cert.X509Certificate
import javax.net.ssl.SSLSocket
import javax.net.ssl.SSLSocketFactory

/**
 * 1.90.3 (retour terrain, télé d'essai) : la découverte trouvait « http://10.1.1.11:8123 » alors que Home Assistant n'écoute
 * qu'en HTTPS. Le certificat présenté sur cette IP (chaîne validée normalement) donne l'adresse HTTPS à proposer à la liaison
 * ([adressesHttps]) : on ne lui fait confiance qu'après une vraie connexion HTTPS vérifiée.
 */
object HoteLocal {
    // ------------------------------------------------------------------ pur (testé en JVM)

    /** Les adresses HTTPS à essayer, d'après les noms du certificat (jamais un nom générique « *. »). */
    fun candidats(nomsCertificat: List<String>, port: Int): List<String> =
        nomsCertificat.map { it.trim().lowercase() }.filter { it.isNotEmpty() && !it.startsWith("*.") && it.contains('.') }
            .flatMap { if (port == 443) listOf("https://$it") else listOf("https://$it", "https://$it:$port") }.distinct()

    // ------------------------------------------------------------------ réseau

    /**
     * Les noms (DNS) du certificat présenté par cette IP. La chaîne est validée par le magasin du système ; seul le
     * nom n'est pas comparé ici (on s'adresse à une IP). Vide : pas de TLS, ou chaîne non reconnue.
     */
    fun nomsCertificat(ip: String, port: Int): List<String> = try {
        (SSLSocketFactory.getDefault().createSocket() as SSLSocket).use { s ->
            s.connect(InetSocketAddress(ip, port), 3_000); s.soTimeout = 4_000
            s.startHandshake()
            val c = s.session.peerCertificates.firstOrNull() as? X509Certificate
            c?.subjectAlternativeNames?.filter { (it[0] as? Int) == 2 }?.mapNotNull { it[1] as? String }.orEmpty()
        }
    } catch (_: Exception) { emptyList() }

    /** Home Assistant répond-il à cette adresse ? (`/api/` : 401 sans jeton, ou 200.) Vérification HTTPS normale. */
    fun repond(url: String): Boolean = try {
        val c = URL(url.trimEnd('/') + "/api/").openConnection() as HttpURLConnection
        c.connectTimeout = 4_000; c.readTimeout = 4_000; c.instanceFollowRedirects = false
        try { c.responseCode in setOf(200, 401) } finally { c.disconnect() }
    } catch (_: Exception) { false }

    /** Pour la découverte : les adresses HTTPS vérifiées de ce Home Assistant (d'après son certificat). */
    fun adressesHttps(ip: String, port: Int): List<String> =
        candidats(nomsCertificat(ip, port), port).filter(::repond).take(1)
}
