// SPDX-License-Identifier: MIT
package org.soprez.vision

import org.junit.Assert.assertEquals
import org.junit.Test

/** 1.90.3 (télé d'essai) : l'adresse HTTPS de Home Assistant, d'après son certificat. */
class HoteLocalTest {
    @Test fun candidats_https_depuis_le_certificat() {
        assertEquals(listOf("https://exemple.exemple.org", "https://exemple.exemple.org:8123"),
            HoteLocal.candidats(listOf("exemple.exemple.org", "*.exemple.org"), 8123))
        assertEquals(listOf("https://exemple.exemple.org"), HoteLocal.candidats(listOf("Exemple.exemple.org"), 443))
        assertEquals(emptyList<String>(), HoteLocal.candidats(listOf("*.exemple.org", "localhost"), 8123))
    }
}
