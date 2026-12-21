// SPDX-License-Identifier: MIT
package org.soprez.vision

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** 1.104.0 : le widget « Résultats aux questions » de l'accueil, proposé seulement si Home Assistant l'annonce. */
class WidgetQuestionsTest {
    @Test fun homeAssistantDecide() {
        assertFalse(Accueil.disponible("questions", setOf("temps", "demandes")))
        assertTrue(Accueil.disponible("questions", setOf("temps", "demandes", "questions")))
        assertTrue(Modules.widgetVisible(emptySet(), "questions"))
    }
}
