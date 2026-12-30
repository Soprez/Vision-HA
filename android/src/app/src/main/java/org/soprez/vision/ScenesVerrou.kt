// SPDX-License-Identifier: MIT
package org.soprez.vision

/**
 * 1.101.0 : la logique pure des scènes animées de l'écran de blocage (thèmes jeux, sports, sciences et Code), sans
 * Android, testée en JVM. Le dessin est dans [SceneVerrou]. Les scènes reprennent celles du PC (agent 1.103.0) : même
 * décor de 1280 x 720, mêmes durées.
 */
object ScenesVerrou {
    /** Les thèmes qui ont une scène, par leur clé ([Themes.cle]). */
    val SCENES = setOf("jungle", "cavale", "parcours", "protocole", "tribune", "fairway", "parquet", "tapis",
        "ardoise", "quadrille", "eprouvette", "silicium", "code")

    /** La scène d'un thème (sa clé), ou null : le thème garde son fond simple. */
    fun sceneDe(nomTheme: String): String? = Themes.cle(nomTheme).takeIf { it in SCENES }

    const val LARGEUR = 1280f
    const val HAUTEUR = 720f

    /**
     * L'échelle du décor (1280 x 720) sur un écran de [w] x [h] : il couvre un écran large (télé, PC) ; sur un écran
     * haut (téléphone), il garde au moins la moitié de sa largeur visible au lieu d'être agrandi jusqu'à couvrir.
     */
    fun echelle(w: Float, h: Float): Float =
        if (w >= h) maxOf(w / LARGEUR, h / HAUTEUR) else maxOf(w / LARGEUR, h / (HAUTEUR * 2f))

    /**
     * 1.123.0 : le décalage vertical du décor. Écran large : centré. Écran haut (téléphone) : calé en bas, sous les
     * cartes de l'écran de blocage (centré, il passait presque entier derrière elles) ; le sol des scènes touche le bas.
     */
    fun decalageVertical(w: Float, h: Float, echelle: Float): Float =
        if (w >= h) decalage(h, HAUTEUR, echelle) else h - HAUTEUR * echelle

    /** Le décalage qui centre le décor, en pixels. */
    fun decalage(ecran: Float, decor: Float, echelle: Float): Float = (ecran - decor * echelle) / 2f

    /** La part (0..1) d'un cycle de [duree] secondes au temps [t], départ décalé de [retard]. */
    fun cycle(t: Float, duree: Float, retard: Float = 0f): Float {
        val x = (t - retard) / duree
        return x - Math.floor(x.toDouble()).toFloat()
    }

    /** Un va-et-vient doux de a à b et retour en 2 x [duree] (comme l'AutoReverse du PC). */
    fun vaEtVient(t: Float, a: Float, b: Float, duree: Float, retard: Float = 0f): Float {
        val k = cycle(t, duree * 2f, retard) * 2f
        val u = if (k <= 1f) k else 2f - k
        val doux = (1f - Math.cos(Math.PI * u).toFloat()) / 2f
        return a + (b - a) * doux
    }

    /** Hauteurs des plates-formes de Parcours. */
    val PLATEFORMES = floatArrayOf(470f, 400f, 520f, 430f, 500f)
    const val PARCOURS_DUREE = 9.375f

    /**
     * La hauteur du cube de Parcours au temps [t] : il saute d'une plate-forme à la suivante toutes les 1,875 s,
     * monte en ralentissant jusqu'à 180 au-dessus de la plus haute des deux, puis retombe en accélérant.
     */
    fun sautCube(t: Float): Float {
        val pas = PARCOURS_DUREE / 5f
        val k = cycle(t, PARCOURS_DUREE) * PARCOURS_DUREE
        val j = minOf(4, (k / pas).toInt())
        val u = (k - j * pas) / pas
        val depart = PLATEFORMES[j % 5] - 30f
        val arrivee = PLATEFORMES[(j + 1) % 5] - 30f
        val sommet = minOf(PLATEFORMES[j % 5], PLATEFORMES[(j + 1) % 5]) - 180f
        return if (u < 0.5f) {
            val v = u / 0.5f
            depart + (sommet - depart) * (1f - (1f - v) * (1f - v))
        } else {
            val v = (u - 0.5f) / 0.5f
            sommet + (arrivee - sommet) * v * v
        }
    }

    /** Code : le pas (px) entre deux colonnes de chiffres, selon la densité et le plan (0 : loin, 1 : près). */
    fun pasColonnes(densite: Float, plan: Int, vif: Boolean): Float = densite * when {
        !vif -> 32f
        plan == 0 -> 15f
        else -> 22f
    }

    /** Un chiffre de 0 à 9 tiré de [graine] (toujours le même pour la même graine). */
    fun chiffre(graine: Int): Char {
        var x = graine * 374761393 + 668265263
        x = (x xor (x ushr 13)) * 1274126177
        return '0' + ((x xor (x ushr 16)) and 0x7FFFFFFF) % 10
    }

    /** Un nombre de 0 à 1, toujours le même pour [i] et [k]. */
    fun hasard(i: Int, k: Int): Float = FondLecteur.hasard(i, k)
}
