// SPDX-License-Identifier: MIT
package org.soprez.vision

import android.view.View
import android.view.ViewGroup
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.ScrollView
import androidx.test.core.app.ApplicationProvider
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/** 1.125.0 (télé du salon) : la colonne des applis défile seule ; la page ne suit que les tuiles. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class ZoneAjusteeDefilementTest {
    private val ctx = ApplicationProvider.getApplicationContext<android.content.Context>()

    private fun monter(za: ZoneAjustee, hauteur: Int) {
        za.measure(View.MeasureSpec.makeMeasureSpec(1000, View.MeasureSpec.EXACTLY), View.MeasureSpec.makeMeasureSpec(hauteur, View.MeasureSpec.EXACTLY))
        za.layout(0, 0, 1000, hauteur)
    }

    @Test fun une_appli_du_bas_de_la_colonne_ne_fait_pas_defiler_la_page() {
        val liste = LinearLayout(ctx).apply { orientation = LinearLayout.VERTICAL }
        repeat(20) { liste.addView(View(ctx), LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 100)) }
        val defile = ScrollView(ctx).apply { addView(liste) }
        val contenu = FrameLayout(ctx)
        contenu.addView(defile, FrameLayout.LayoutParams(300, 900))
        val bas = View(ctx)
        contenu.addView(bas, FrameLayout.LayoutParams(300, 400).apply { topMargin = 1200 })
        val za = ZoneAjustee(ctx, defiler = true).apply { addView(contenu, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT)) }
        monter(za, 1000)
        za.montrer(liste.getChildAt(19))
        assertEquals(0f, za.decalageVise, 0.5f)
        // Une tuile sous l'écran fait toujours venir la page.
        za.montrer(bas)
        assertTrue(za.decalageVise > 0f)
    }
}
