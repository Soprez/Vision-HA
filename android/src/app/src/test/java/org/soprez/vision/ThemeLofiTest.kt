// SPDX-License-Identifier: MIT
package org.soprez.vision

import org.junit.Assert.assertTrue
import org.junit.Test

/** 1.124.0 : le thème « Lofi » (palette du tableau du plan 3D) se lit sur la télé, avec les seuils des autres thèmes sombres. */
class ThemeLofiTest {
    @Test fun lisible() {
        val t = Themes.parNom("Lofi")
        assertTrue(t.nom == "Lofi" && t.sombre)
        assertTrue(Themes.contraste(t.encre, t.fond) >= 7f)
        assertTrue(Themes.contraste(t.encre, t.carte) >= 7f)
        assertTrue(Themes.contraste(t.encre2, t.carte) >= 4.5f)
        assertTrue(Themes.contraste(t.pourpre, t.fond) >= 3f)
        assertTrue(Themes.contraste(t.or, t.carte) >= 4.5f)
    }
}
