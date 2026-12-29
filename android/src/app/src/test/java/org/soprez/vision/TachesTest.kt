// SPDX-License-Identifier: MIT
package org.soprez.vision

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/** 1.117.0 : les tâches lues du relevé (écran « Tâches » et écran de blocage). Robolectric : le vrai org.json. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], qualifiers = "fr-rFR")
class TachesTest {
    @Test fun ecran_du_decideur() {
        assertNull("un Home Assistant d'avant n'a pas d'écran « Tâches »", Taches.lire(JSONObject("""{"ok":true}""")))
        val t = Taches.lire(JSONObject("""{"taches":{"pret":true,
            "raccourcis":[{"texte":"Sortir les poubelles","ouverte":true}],
            "personnes":[{"entite":"person.demandeur_1","prenom":"Lou"}],
            "liste":[{"id":"a1","texte":"Faire sa chambre","personne":"person.demandeur_1","prenom":"Lou","valider":true,"bloquer":true,"attente":true},
                     {"id":"b2","texte":"Sortir les poubelles","personne":"","prenom":"","valider":false,"bloquer":false,"attente":false}]},
            "demandes":[{"id":"a1","genre":"tache","pc":"pc_1"},{"id":"z","genre":"temps","pc":"pc_2"}]}"""))!!
        assertTrue(t.pret)
        assertTrue(t.raccourcis.single().ouverte)
        assertEquals(listOf("person.demandeur_1" to "Lou"), t.personnes)
        assertEquals(listOf(true, false), t.liste.map { it.attente })
        assertFalse(t.liste[1].valider)
        // Refuser demande l'appareil d'où vient la demande ; les autres genres n'y sont pas.
        assertEquals(mapOf("a1" to "pc_1"), t.demandes)
    }

    @Test fun ecran_de_blocage() {
        val l = Taches.lireVerrou(JSONArray("""[{"id":"a1","texte":" Faire sa chambre ","attente":false,"bloque":true},{"id":"","texte":"x"},{"id":"c","texte":""}]"""))
        assertEquals(listOf(Taches.Verrou("a1", "Faire sa chambre", attente = false, bloque = true)), l)
        assertTrue(Taches.lireVerrou(null).isEmpty())
    }

    /** 1.118.0 : les minutes d'une tâche, la réserve, l'historique ; tout à zéro avec un Home Assistant d'avant. */
    @Test fun minutes_des_taches() {
        val t = Taches.lire(JSONObject("""{"taches":{"pret":true,"temps":true,
            "personnes":[{"entite":"person.demandeur_1","prenom":"Lou","avance":20},{"entite":"person.demandeur_2","prenom":"Sam","avance":0}],
            "historique":[{"tache":"Ranger","prenom":"Lou","par":"Alix","etat":"refusee","minutes":-5,"ts":1000.5}],
            "liste":[{"id":"a1","texte":"Ranger","gain":15,"perte":5,"effet_gain":15,"effet_perte":0},{"id":"b2","texte":"Balayer"}]}}"""))!!
        assertTrue(t.temps)
        assertEquals(listOf("Lou" to 20), t.avances)
        assertEquals(Taches.Reponse("Ranger", "Lou", "Alix", validee = false, minutes = -5, quand = 1000), t.historique.single())
        assertEquals("+15 min / −5 min", Taches.minutes(t.liste[0].gain, t.liste[0].perte))
        assertEquals("", Taches.minutes(t.liste[1].gain, t.liste[1].perte))
        assertEquals("Valider (+15 min)", Taches.bouton("Valider", t.liste[0].effetGain))
        assertEquals("Refuser", Taches.bouton("Refuser", -t.liste[0].effetPerte))
    }

    /** Ajouter garde la garde ordinaire ; tout le reste peut rouvrir un appareil : une preuve à chaque fois. */
    @Test fun la_garde_suit_l_operation() {
        fun octroi(op: String) = Octroi.estOctroi(ParentsActivity.CHEMIN, JSONObject().put("action", Taches.ACTION).put("op", op))
        assertFalse(octroi(Taches.AJOUTER))
        for (op in listOf(Taches.FAITE, Taches.MODIFIER, Taches.SUPPRIMER, "")) assertTrue(op, octroi(op))
    }
}
