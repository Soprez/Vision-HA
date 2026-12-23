// SPDX-License-Identifier: MIT
package org.soprez.vision

import android.content.Context
import java.io.File
import java.security.MessageDigest

/**
 * 1.90.2 : les pochettes des lecteurs de Home Assistant ([Pochettes]) gardées aussi sur disque, dans le cache de l'appli,
 * bornées ([MAX_OCTETS], [MAX_FICHIERS], les plus anciennes partent d'abord) ; les bornes suffisent, rien ne les vide.
 */
object CachePochettes {
    const val MAX_OCTETS = 20L * 1024 * 1024
    const val MAX_FICHIERS = 120
    private const val DOSSIER = "party-pochettes"

    private fun dossier(ctx: Context): File = File(ctx.applicationContext.cacheDir, DOSSIER)

    fun nom(cle: String): String =
        MessageDigest.getInstance("SHA-1").digest(cle.toByteArray()).joinToString("") { "%02x".format(it) }

    fun lire(ctx: Context, cle: String): ByteArray? = try {
        File(dossier(ctx), nom(cle)).takeIf { it.isFile }?.let { f -> f.setLastModified(System.currentTimeMillis()); f.readBytes() }
    } catch (_: Exception) { null }

    @Synchronized fun ecrire(ctx: Context, cle: String, octets: ByteArray) {
        try {
            val d = dossier(ctx).apply { mkdirs() }
            val tmp = File(d, nom(cle) + ".tmp")
            tmp.writeBytes(octets)
            tmp.renameTo(File(d, nom(cle)))
            borner(d)
        } catch (_: Exception) {}
    }

    /** Pure sur la liste : les fichiers à retirer (les plus anciens) pour tenir dans les bornes. */
    fun aRetirer(fichiers: List<Triple<String, Long, Long>>, maxOctets: Long = MAX_OCTETS, maxFichiers: Int = MAX_FICHIERS): List<String> {
        var total = fichiers.sumOf { it.second }
        var n = fichiers.size
        val sortie = mutableListOf<String>()
        for ((nom, taille, _) in fichiers.sortedBy { it.third }) {
            if (total <= maxOctets && n <= maxFichiers) break
            sortie += nom; total -= taille; n--
        }
        return sortie
    }

    private fun borner(d: File) {
        val l = d.listFiles()?.filter { it.isFile && !it.name.endsWith(".tmp") } ?: return
        val retirer = aRetirer(l.map { Triple(it.name, it.length(), it.lastModified()) }).toSet()
        l.filter { it.name in retirer }.forEach { it.delete() }
    }

    /** Essais : le disque vidé. */
    internal fun essaiVider(ctx: Context) { dossier(ctx).listFiles()?.forEach { it.delete() } }

    fun taille(ctx: Context): Long = dossier(ctx).listFiles()?.sumOf { it.length() } ?: 0L
}
