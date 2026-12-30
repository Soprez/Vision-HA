// SPDX-License-Identifier: MIT
package org.soprez.vision.captures

import org.json.JSONObject
import java.net.InetAddress
import java.net.ServerSocket
import java.util.concurrent.CopyOnWriteArrayList

/**
 * 17-10 : un Home Assistant de recette, sur 127.0.0.1, pour bâtir les écrans qui le lisent (lecteur de musique…) sans
 * émulateur. Chaque chemin rend la réponse posée dans [reponses] (sinon `{}`) ; les corps reçus sont gardés dans [recus].
 * Un serveur HTTP minimal (une requête POST par connexion), le JDK de l'appli de test n'ayant pas com.sun.net.httpserver.
 */
class FauxHa : AutoCloseable {
    val reponses = HashMap<String, () -> JSONObject>()
    /** 1.120.0 : des octets (une image) rendus tels quels, et des flux d'événements tenus ouverts jusqu'à la fermeture. */
    val octets = HashMap<String, (JSONObject) -> ByteArray?>()
    val flux = HashMap<String, () -> JSONObject>()
    val recus = CopyOnWriteArrayList<Pair<String, JSONObject>>()
    private val prise = ServerSocket(0, 50, InetAddress.getByName("127.0.0.1"))
    val adresse: String get() = "http://127.0.0.1:${prise.localPort}"

    init {
        Thread {
            while (!prise.isClosed) {
                val s = try { prise.accept() } catch (_: Exception) { break }
                Thread { try { s.use { servir(it) } } catch (_: Exception) {} }.also { it.isDaemon = true }.start()
            }
        }.also { it.isDaemon = true }.start()
    }

    private fun servir(s: java.net.Socket) {
        val entree = s.getInputStream().buffered()
        fun ligne(): String {
            val b = StringBuilder()
            while (true) { val c = entree.read(); if (c < 0 || c == '\n'.code) break; if (c != '\r'.code) b.append(c.toChar()) }
            return b.toString()
        }
        val chemin = ligne().split(' ').getOrElse(1) { "/" }.substringBefore('?')
        var longueur = 0
        while (true) { val l = ligne(); if (l.isEmpty()) break; if (l.lowercase().startsWith("content-length:")) longueur = l.substringAfter(':').trim().toIntOrNull() ?: 0 }
        val lus = ByteArray(longueur); var lu = 0
        while (lu < longueur) { val n = entree.read(lus, lu, longueur - lu); if (n < 0) break; lu += n }
        val corps = try { JSONObject(String(lus, Charsets.UTF_8)) } catch (_: Exception) { JSONObject() }
        recus += chemin to corps
        flux[chemin]?.let { f ->
            val o = s.getOutputStream()
            o.write("HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nConnection: close\r\n\r\n".toByteArray())
            o.write("data: ${f()}\n\n".toByteArray(Charsets.UTF_8)); o.flush()
            while (!prise.isClosed) Thread.sleep(50)
            return
        }
        octets[chemin]?.let { f ->
            val b = f(corps); val o = s.getOutputStream()
            o.write("HTTP/1.1 ${if (b == null) "404 Not Found" else "200 OK"}\r\nContent-Type: image/png\r\nContent-Length: ${b?.size ?: 0}\r\nConnection: close\r\n\r\n".toByteArray())
            if (b != null) o.write(b); o.flush()
            return
        }
        val r = (reponses[chemin]?.invoke() ?: JSONObject()).toString().toByteArray(Charsets.UTF_8)
        val sortie = s.getOutputStream()
        sortie.write("HTTP/1.1 200 OK\r\nContent-Type: application/json; charset=utf-8\r\nContent-Length: ${r.size}\r\nConnection: close\r\n\r\n".toByteArray())
        sortie.write(r); sortie.flush()
    }

    override fun close() = prise.close()
}
