// SPDX-License-Identifier: MIT
package org.soprez.vision

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** « Autoriser le réseau local » (11/12) : quels noms vont au DNS de la box plutôt qu'au résolveur filtrant. */
class NomsLocauxTest {

    @Test fun un_nom_court_est_local() {
        assertTrue(NomsLocaux.estLocal("PC-SALON"))
        assertTrue(NomsLocaux.estLocal("pc-salon."))
        assertFalse(NomsLocaux.estLocal(""))
    }

    @Test fun les_suffixes_prives_sont_locaux() {
        for (n in listOf("nas.lan", "imprimante.local", "pc.home", "pc.home.arpa", "srv.internal", "box.localdomain"))
            assertTrue(n, NomsLocaux.estLocal(n))
    }

    @Test fun un_site_public_reste_au_filtre() {
        for (n in listOf("www.google.com", "youtube.com", "local.fr", "homeland.com", "lan.example.org"))
            assertFalse(n, NomsLocaux.estLocal(n))
    }

    @Test fun les_domaines_de_recherche_du_wifi_comptent() {
        val d = NomsLocaux.domaines("fritz.box maison.lan,")
        assertEquals(listOf("fritz.box", "maison.lan"), d)
        assertTrue(NomsLocaux.estLocal("pc-salon.fritz.box", d))
        assertFalse(NomsLocaux.estLocal("pc-salon.fritz.box"))
        assertEquals(emptyList<String>(), NomsLocaux.domaines(null))
    }

    @Test fun recherche_inverse_des_seules_adresses_privees() {
        assertTrue(NomsLocaux.estLocal("11.1.1.10.in-addr.arpa"))           // 10.1.1.11
        assertTrue(NomsLocaux.estLocal("20.1.168.192.in-addr.arpa"))        // 192.168.1.20
        assertTrue(NomsLocaux.estLocal("5.0.20.172.in-addr.arpa"))          // 172.20.0.5
        assertTrue(NomsLocaux.estLocal("1.1.254.169.in-addr.arpa"))         // 169.254.1.1
        assertFalse(NomsLocaux.estLocal("5.0.40.172.in-addr.arpa"))         // 172.40.0.5 : public
        assertFalse(NomsLocaux.estLocal("8.8.8.8.in-addr.arpa"))
        assertTrue(NomsLocaux.estLocal("1.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.8.e.f.ip6.arpa"))
        assertTrue(NomsLocaux.estLocal("1.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.2.1.d.f.ip6.arpa"))
        assertFalse(NomsLocaux.estLocal("1.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.6.2.ip6.arpa"))
    }
}
