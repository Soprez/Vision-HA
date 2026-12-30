// SPDX-License-Identifier: MIT
package org.soprez.vision

import android.webkit.WebView
import androidx.webkit.WebViewCompat
import androidx.webkit.WebViewFeature

/**
 * 1.121.0 : « Son de la veille ». Une carte d'un tableau de bord (vidéo, flux) peut faire du son dans la page de veille ;
 * par défaut la page est muette et ses images continuent (comme un onglet rendu muet).
 *
 * Un WebView trop ancien ne sait pas couper le son d'une page : le son y attend alors un geste, il ne part donc jamais seul.
 */
object SonVeille {
    /** Pure : la lecture doit-elle attendre un geste ? Seulement si le silence est voulu et que la page ne peut pas être rendue muette. */
    fun gesteRequis(autorise: Boolean, coupure: Boolean): Boolean = !autorise && !coupure

    /** À appeler sur le fil de l'écran. */
    fun appliquer(w: WebView, autorise: Boolean) {
        val coupure = try {
            if (WebViewFeature.isFeatureSupported(WebViewFeature.MUTE_AUDIO)) { WebViewCompat.setAudioMuted(w, !autorise); true } else false
        } catch (_: Throwable) { false }
        w.settings.mediaPlaybackRequiresUserGesture = gesteRequis(autorise, coupure)
    }
}
