package org.soprez.vision

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/** 1.97.0 : réveil du relevé (docs/messages.md § 3 bis). */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class AttenteReleveTest {
    @Test fun le_numero_suit_la_reponse() {
        assertEquals(42L, AttenteReleve.suivant(JSONObject("""{"ok":true,"v":42,"nouveau":true}""")))
        assertNull(AttenteReleve.suivant(JSONObject("""{"ok":true}""")))
    }

    @Test fun les_erreurs_espacent_les_essais_sans_depasser_5_min() {
        assertEquals(0L, AttenteReleve.repli(0))
        assertEquals(5_000L, AttenteReleve.repli(1))
        assertEquals(10_000L, AttenteReleve.repli(2))
        assertEquals(160_000L, AttenteReleve.repli(6))
        assertEquals(300_000L, AttenteReleve.repli(7))
        assertEquals(300_000L, AttenteReleve.repli(50))
    }

}
