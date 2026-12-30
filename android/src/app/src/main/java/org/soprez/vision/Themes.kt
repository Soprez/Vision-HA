// SPDX-License-Identifier: MIT
package org.soprez.vision

/**
 * Les thèmes de couleurs de l'écran de veille et du lanceur. Les accents de
 * Vision (pourpre, or) restent les mêmes partout ; le fond, l'encre et les
 * lueurs changent. « Sombre » est aussi le mode nuit.
 */
class Theme(
    val nom: String,
    val fond: Int, val encre: Int, val encre2: Int, val encre3: Int,
    val carte: Int, val carteBord: Int, val pourpre: Int, val or: Int,
    val halos: IntArray, val sombre: Boolean,
)

object Themes {
    val liste: List<Theme> = listOf(
        // Palette calée sur la maquette du 04-10-2026 : cartes opaques, encre franche, or plus sombre sur les thèmes clairs.
        Theme("Beige", 0xFFEFE6D6.toInt(), 0xFF2A2026.toInt(), 0xFF6E5A5E.toInt(), 0xFF8F7D80.toInt(),
            0xFFFBF6EC.toInt(), 0x558C2F4B, 0xFF8C2F4B.toInt(), 0xFF8F6110.toInt(), intArrayOf(0xE8B45A, 0xD98A8A, 0x8FAAD6), false),
        Theme("Sombre", 0xFF17121C.toInt(), 0xFFF4EDE1.toInt(), 0xFFBDB1C4.toInt(), 0xFF8E8396.toInt(),
            0xFF251C2D.toInt(), 0x883A2D45.toInt(), 0xFFC2577B.toInt(), 0xFFE2B24A.toInt(), intArrayOf(0x8A4A2A, 0x5A2A3A, 0x2A3A5A), true),
        Theme("Bleu nuit", 0xFF0F1830.toInt(), 0xFFEAF0FA.toInt(), 0xFFB6C1D4.toInt(), 0xFF7F8CA3.toInt(),
            0xFF1A2647.toInt(), 0x882B3A64.toInt(), 0xFF6FA8E8.toInt(), 0xFFE2B24A.toInt(), intArrayOf(0x2E4C8A, 0x5A3A6A, 0x2A6A7A), true),
        Theme("Sauge", 0xFFDDE5DA.toInt(), 0xFF1F2A24.toInt(), 0xFF5E6E64.toInt(), 0xFF7F8F85.toInt(),
            0xFFF2F6EF.toInt(), 0x552F6B55, 0xFF2F6B55.toInt(), 0xFF7F5C0E.toInt(), intArrayOf(0xA9C98F, 0xE0CB7E, 0x98BDCF), false),
        // D'après les photos du salon (04-10) : mur greige, toiles en relief blanc cassé, chiffres en chêne clair, cadran d'acier noir, canapé taupe.
        Theme("Salon", 0xFFD9D1C5.toInt(), 0xFF2A2724.toInt(), 0xFF6B645C.toInt(), 0xFF8E867D.toInt(),
            0xFFF4F1EB.toInt(), 0x552A2724, 0xFFB07E4A.toInt(), 0xFF8A6433.toInt(), intArrayOf(0xD8B98F, 0xFFFFFF, 0x9A948B), false),
        Theme("Rose poudré", 0xFFF0DEDD.toInt(), 0xFF2C1F24.toInt(), 0xFF7A5A60.toInt(), 0xFF998287.toInt(),
            0xFFFBF1F0.toInt(), 0x5596405C, 0xFF96405C.toInt(), 0xFF875A12.toInt(), intArrayOf(0xEBA8B2, 0xEBCC95, 0xC2B0E0), false),
        // Thèmes d'univers : jeux (Tactique, Briques, Corsaire, Royale), passions (Circuit, Cockpit, Bourse, Écrin), dehors (Prairie, Large, Sommet, Sous-bois).
        Theme("Tactique", 0xFF0F1923.toInt(), 0xFFECE8E1.toInt(), 0xFF9AA7B1.toInt(), 0xFF69757F.toInt(),
            0xFF1B2733.toInt(), 0x55FF4655, 0xFFFF4655.toInt(), 0xFFFF4655.toInt(), intArrayOf(0xAB3644, 0x707C86, 0x763341), true),
        Theme("Briques", 0xFFF2F4F5.toInt(), 0xFF191B1D.toInt(), 0xFF60666C.toInt(), 0xFF93989C.toInt(),
            0xFFFFFFFF.toInt(), 0x550A84D6, 0xFF0A84D6.toInt(), 0xFF0A84D6.toInt(), intArrayOf(0x5BABE1, 0x8C9195, 0x9DCEEF), false),
        Theme("Corsaire", 0xFF0B2A3A.toInt(), 0xFFF4EBD0.toInt(), 0xFFA9C3C9.toInt(), 0xFF728D97.toInt(),
            0xFF123C50.toInt(), 0x55F2A93B, 0xFFF2A93B.toInt(), 0xFFF2A93B.toInt(), intArrayOf(0xA17D3B, 0x7A959E, 0x6C6848), true),
        Theme("Royale", 0xFF1B1035.toInt(), 0xFFF5F3FF.toInt(), 0xFFB9AEE0.toInt(), 0xFF8277A4.toInt(),
            0xFF2A1B55.toInt(), 0x55F8D21A, 0xFFF8D21A.toInt(), 0xFFF8D21A.toInt(), intArrayOf(0xAB8E23, 0x8A7FAD, 0x7C643D), true),
        Theme("Circuit", 0xFF121212.toInt(), 0xFFF2F2F2.toInt(), 0xFFA0A0A0.toInt(), 0xFF6E6E6E.toInt(),
            0xFF1E1E1E.toInt(), 0x55E5281B, 0xFFE5281B.toInt(), 0xFFE5281B.toInt(), intArrayOf(0x9B2018, 0x757575, 0x6E221D), true),
        Theme("Cockpit", 0xFF0E1A24.toInt(), 0xFFE8F1F8.toInt(), 0xFF9DB2C4.toInt(), 0xFF6B7D8C.toInt(),
            0xFF16283A.toInt(), 0x55FFB000, 0xFFFFB000.toInt(), 0xFFFFB000.toInt(), intArrayOf(0xAB7C0D, 0x728494, 0x735E23), true),
        Theme("Bourse", 0xFF0B0F0E.toInt(), 0xFFE6F2EC.toInt(), 0xFF8FA59B.toInt(), 0xFF61706A.toInt(),
            0xFF141B19.toInt(), 0x5521C77A, 0xFF21C77A.toInt(), 0xFF21C77A.toInt(), intArrayOf(0x198754, 0x677871, 0x196040), true),
        Theme("Écrin", 0xFF0E0C0A.toInt(), 0xFFF3EBDD.toInt(), 0xFFB4A68F.toInt(), 0xFF7A7060.toInt(),
            0xFF1A1714.toInt(), 0x55C9A45C, 0xFFC9A45C.toInt(), 0xFFC9A45C.toInt(), intArrayOf(0x886F3F, 0x827867, 0x604F31), true),
        Theme("Prairie", 0xFFEEF3E6.toInt(), 0xFF22301F.toInt(), 0xFF5F7058.toInt(), 0xFF919E8A.toInt(),
            0xFFFAFCF5.toInt(), 0x554F8A2B, 0xFF4F8A2B.toInt(), 0xFF4F8A2B.toInt(), intArrayOf(0x87AF6C, 0x8A9783, 0xB6CEA4), false),
        Theme("Large", 0xFFE6F1F5.toInt(), 0xFF12303D.toInt(), 0xFF55737F.toInt(), 0xFF889FA8.toInt(),
            0xFFF7FBFD.toInt(), 0x550F7EA3, 0xFF0F7EA3.toInt(), 0xFF0F7EA3.toInt(), intArrayOf(0x5AA6C0, 0x8099A2, 0x9AC9D9), false),
        Theme("Sommet", 0xFFE9EDF1.toInt(), 0xFF1F2933.toInt(), 0xFF5C6B7A.toInt(), 0xFF8D98A4.toInt(),
            0xFFF8FAFC.toInt(), 0x55C2553A, 0xFFC2553A.toInt(), 0xFFC2553A.toInt(), intArrayOf(0xD08A7A, 0x86929E, 0xE2B8AE), false),
        Theme("Sous-bois", 0xFF1A2119.toInt(), 0xFFECE6D6.toInt(), 0xFFA9B19C.toInt(), 0xFF777F6E.toInt(),
            0xFF252E23.toInt(), 0x55C58B3B, 0xFFC58B3B.toInt(), 0xFFC58B3B.toInt(), intArrayOf(0x89662F, 0x7E8675, 0x65532D), true),
        // Thèmes d'histoires : écran (Code, Plume, Galaxie, Rétro 85, Grimoire), contes (Féerie, Banquise, Lagon), créatures (Étincelle).
        Theme("Code", 0xFF030A05.toInt(), 0xFFD7FFE0.toInt(), 0xFF6FBF87.toInt(), 0xFF49805A.toInt(),
            0xFF0A1A10.toInt(), 0x552BEA6B, 0xFF2BEA6B.toInt(), 0xFF2BEA6B.toInt(), intArrayOf(0x1D9C47, 0x4F8960, 0x176D34), true),
        Theme("Plume", 0xFFE8F1F7.toInt(), 0xFF23313D.toInt(), 0xFF5F7482.toInt(), 0xFF8FA0AB.toInt(),
            0xFFF8FBFD.toInt(), 0x55A8552F, 0xFFA8552F.toInt(), 0xFFA8552F.toInt(), intArrayOf(0xBE8C75, 0x889AA5, 0xD8B9AB), false),
        Theme("Galaxie", 0xFF05060A.toInt(), 0xFFF4F1E4.toInt(), 0xFF9AA0B4.toInt(), 0xFF666A78.toInt(),
            0xFF10131C.toInt(), 0x55FFD426, 0xFFFFD426.toInt(), 0xFFFFD426.toInt(), intArrayOf(0xA88C1C, 0x6D7281, 0x706020), true),
        Theme("Rétro 85", 0xFF14100E.toInt(), 0xFFF6EDE2.toInt(), 0xFFB8A698.toInt(), 0xFF7F7268.toInt(),
            0xFF221B17.toInt(), 0x55FF7A1A, 0xFFFF7A1A.toInt(), 0xFFFF7A1A.toInt(), intArrayOf(0xAD5516, 0x87796F, 0x7A4118), true),
        Theme("Grimoire", 0xFF1C1210.toInt(), 0xFFF1E6CF.toInt(), 0xFFB9A583.toInt(), 0xFF82725B.toInt(),
            0xFF2A1C18.toInt(), 0x55D4A843, 0xFFD4A843.toInt(), 0xFFD4A843.toInt(), intArrayOf(0x947431, 0x8A7960, 0x6E5429), true),
        Theme("Féerie", 0xFF141A3C.toInt(), 0xFFF6F3FF.toInt(), 0xFFB4B8E0.toInt(), 0xFF7C81A7.toInt(),
            0xFF1F2757.toInt(), 0x55FFD36E, 0xFFFFD36E.toInt(), 0xFFFFD36E.toInt(), intArrayOf(0xAD925C, 0x8489AF, 0x796C60), true),
        Theme("Banquise", 0xFFE9F4FB.toInt(), 0xFF173247.toInt(), 0xFF5C7C92.toInt(), 0xFF8DA6B7.toInt(),
            0xFFF8FCFF.toInt(), 0x552F8FCB, 0xFF2F8FCB.toInt(), 0xFF2F8FCB.toInt(), intArrayOf(0x70B2DC, 0x86A0B2, 0xA8D0EA), false),
        Theme("Lagon", 0xFF06343B.toInt(), 0xFFF3F0DC.toInt(), 0xFF9CC7C2.toInt(), 0xFF689493.toInt(),
            0xFF0C4750.toInt(), 0x55FF8A5B, 0xFFFF8A5B.toInt(), 0xFFFF8A5B.toInt(), intArrayOf(0xA86C50, 0x6F9B9A, 0x6D6254), true),
        Theme("Étincelle", 0xFFFFF4CC.toInt(), 0xFF2B2416.toInt(), 0xFF75683F.toInt(), 0xFFA59970.toInt(),
            0xFFFFFBEA.toInt(), 0x55D93A2B, 0xFFD93A2B.toInt(), 0xFFD93A2B.toInt(), intArrayOf(0xE67B63, 0x9E9269, 0xF0AE9E), false),
        // 1.95.0 : les thèmes de l'agent PC 1.96.0 (« Vision », puis applis et jeux, noms à nous), mêmes couleurs que le PC.
        // Accent = « Or » du PC ; halos tirés du fond, du texte secondaire et de l'accent, comme les thèmes d'univers.
        Theme("Vision", 0xFF120609.toInt(), 0xFFFBF3EE.toInt(), 0xFFCDA8A6.toInt(), 0xFF8C666C.toInt(),
            0xFF27111A.toInt(), 0x55F2C14E, 0xFFF2C14E.toInt(), 0xFFF2C14E.toInt(), intArrayOf(0xA37F35, 0x947776, 0x78572E), true),
        Theme("Arene", 0xFF141416.toInt(), 0xFFF2EFEA.toInt(), 0xFFB0A9A3.toInt(), 0xFF77716C.toInt(),
            0xFF1F1F23.toInt(), 0x55DA292A, 0xFFDA292A.toInt(), 0xFFDA292A.toInt(), intArrayOf(0x942123, 0x817C78, 0x692325), true),
        Theme("Cubique", 0xFF1E2A17.toInt(), 0xFFF1EFE2.toInt(), 0xFFB9C2A4.toInt(), 0xFF828C6E.toInt(),
            0xFF2B3A20.toInt(), 0x557CBD3B, 0xFF7CBD3B.toInt(), 0xFF7CBD3B.toInt(), intArrayOf(0x5B892E, 0x8A9479, 0x4B6E2A), true),
        Theme("Archipel", 0xFF071F3A.toInt(), 0xFFF2F6FF.toInt(), 0xFFA8C0DE.toInt(), 0xFF6F88A6.toInt(),
            0xFF0E2F52.toInt(), 0x55FFB020, 0xFFFFB020.toInt(), 0xFFFFB020.toInt(), intArrayOf(0xA87D29, 0x778FAC, 0x6E623E), true),
        Theme("Tempete", 0xFF150F3A.toInt(), 0xFFF6F3FF.toInt(), 0xFFB8B0E6.toInt(), 0xFF8078B0.toInt(),
            0xFF21185A.toInt(), 0x552CC9FF, 0xFF2CC9FF.toInt(), 0xFF2CC9FF.toInt(), intArrayOf(0x2387BA, 0x877FB2, 0x255E9C), true),
        Theme("Turbo", 0xFF0B1B33.toInt(), 0xFFEAF2FF.toInt(), 0xFF9FB6D8.toInt(), 0xFF6A80A3.toInt(),
            0xFF12284A.toInt(), 0x55FF8A00, 0xFFFF8A00.toInt(), 0xFFFF8A00.toInt(), intArrayOf(0xA96311, 0x7287A6, 0x704F2C), true),
        Theme("Equipage", 0xFF0A0D1C.toInt(), 0xFFF1F4FF.toInt(), 0xFFA3ACCC.toInt(), 0xFF6C7494.toInt(),
            0xFF151A33.toInt(), 0x55E53935, 0xFFE53935.toInt(), 0xFFE53935.toInt(), intArrayOf(0x98292C, 0x757C97, 0x682633), true),
        Theme("Legende", 0xFF0F2420.toInt(), 0xFFF3EED9.toInt(), 0xFFB3C2AE.toInt(), 0xFF7D8E7A.toInt(),
            0xFF17332D.toInt(), 0x55E8C15A, 0xFFE8C15A.toInt(), 0xFFE8C15A.toInt(), intArrayOf(0x9C8A45, 0x819283, 0x6A6B3F), true),
        Theme("Dresseur", 0xFFF4F4F6.toInt(), 0xFF1E1E24.toInt(), 0xFF5E5E68.toInt(), 0xFF93939C.toInt(),
            0xFFFFFFFF.toInt(), 0x55E3350D, 0xFFE3350D.toInt(), 0xFFE3350D.toInt(), intArrayOf(0xE8775E, 0x8B8B92, 0xF3AE9E), false),
        Theme("Stade", 0xFF0B2516.toInt(), 0xFFF0F7EF.toInt(), 0xFFA9C7AE.toInt(), 0xFF739278.toInt(),
            0xFF123521.toInt(), 0x55E6F24A, 0xFFE6F24A.toInt(), 0xFFE6F24A.toInt(), intArrayOf(0x99AA37, 0x799680, 0x668031), true),
        Theme("Faille", 0xFF010A13.toInt(), 0xFFF0E6D2.toInt(), 0xFFA09B8C.toInt(), 0xFF6B6759.toInt(),
            0xFF0A1428.toInt(), 0x55C8AA6E, 0xFFC8AA6E.toInt(), 0xFFC8AA6E.toInt(), intArrayOf(0x82724E, 0x706F67, 0x565044), true),
        Theme("Heros", 0xFF1C222C.toInt(), 0xFFF4F6F8.toInt(), 0xFFAEB6C2.toInt(), 0xFF78808C.toInt(),
            0xFF28303C.toInt(), 0x55F99E1A, 0xFFF99E1A.toInt(), 0xFFF99E1A.toInt(), intArrayOf(0xAB7220, 0x828995, 0x7B5C2E), true),
        Theme("Bagarre", 0xFF1A0F3D.toInt(), 0xFFFFFFFF.toInt(), 0xFFC6B8F0.toInt(), 0xFF8E80B8.toInt(),
            0xFF2A1A5E.toInt(), 0x55FFD21F, 0xFFFFD21F.toInt(), 0xFFFFD21F.toInt(), intArrayOf(0xAE8D29, 0x9285BA, 0x7F6344), true),
        Theme("Voyageur", 0xFFF3EEE4.toInt(), 0xFF2D2A3A.toInt(), 0xFF6A6478.toInt(), 0xFF99928F.toInt(),
            0xFFFFFBF3.toInt(), 0x55B0863A, 0xFFB0863A.toInt(), 0xFFB0863A.toInt(), intArrayOf(0xC7AA75, 0x938D98, 0xDFCCA9), false),
        Theme("Vice", 0xFF1A0B26.toInt(), 0xFFFDEFFF.toInt(), 0xFFD1A8E0.toInt(), 0xFF9474A6.toInt(),
            0xFF2A1240.toInt(), 0x55FF3EA5, 0xFFFF3EA5.toInt(), 0xFFFF3EA5.toInt(), intArrayOf(0xAE2C78, 0x9A78A8, 0x7F2368), true),
        Theme("Rythme", 0xFF06142B.toInt(), 0xFFE9FFF3.toInt(), 0xFF8FC7B5.toInt(), 0xFF5A8F80.toInt(),
            0xFF0B2142.toInt(), 0x5539FF8A, 0xFF39FF8A.toInt(), 0xFF39FF8A.toInt(), intArrayOf(0x27AC68, 0x65918B, 0x1D795E), true),
        Theme("Bonbon", 0xFFFDEAF3.toInt(), 0xFF35203A.toInt(), 0xFF7A5E80.toInt(), 0xFFA98FAE.toInt(),
            0xFFFFF8FB.toInt(), 0x55E0399A, 0xFFE0399A.toInt(), 0xFFE0399A.toInt(), intArrayOf(0xEA76B9, 0xA188A2, 0xF2ABD4), false),
        Theme("Direct", 0xFF0E0E10.toInt(), 0xFFEFEFF1.toInt(), 0xFFADADB8.toInt(), 0xFF77777F.toInt(),
            0xFF18181B.toInt(), 0x559146FF, 0xFF9146FF.toInt(), 0xFF9146FF.toInt(), intArrayOf(0x6332AB, 0x7D7D85, 0x482A76), true),
        Theme("Studio", 0xFF0F0F0F.toInt(), 0xFFF1F1F1.toInt(), 0xFFAAAAAA.toInt(), 0xFF717171.toInt(),
            0xFF1C1C1C.toInt(), 0x55FF0033, 0xFFFF0033.toInt(), 0xFFFF0033.toInt(), intArrayOf(0xAB0526, 0x7B7B7B, 0x761025), true),
        Theme("Serveur", 0xFF1E1F22.toInt(), 0xFFF2F3F5.toInt(), 0xFFB5BAC1.toInt(), 0xFF80848E.toInt(),
            0xFF2B2D31.toInt(), 0x555865F2, 0xFF5865F2.toInt(), 0xFF5865F2.toInt(), intArrayOf(0x434CA9, 0x878B91, 0x3D437E), true),
        Theme("Platine", 0xFF121212.toInt(), 0xFFFFFFFF.toInt(), 0xFFB3B3B3.toInt(), 0xFF7A7A7A.toInt(),
            0xFF181818.toInt(), 0x551ED760, 0xFF1ED760.toInt(), 0xFF1ED760.toInt(), intArrayOf(0x199244, 0x828282, 0x1A6434), true),
        // 1.101.0 : thèmes jeux, sports et sciences, repris du PC (palette identique) ; chacun a sa scène animée (SceneVerrou).
        Theme("Jungle", 0xFF1C140C.toInt(), 0xFFF6EEDC.toInt(), 0xFFB5AD9E.toInt(), 0xFF8D8578.toInt(),
            0xFF2B231B.toInt(), 0x55F5C02E, 0xFFF5C02E.toInt(), 0xFFF5C02E.toInt(), intArrayOf(0xA98322, 0x877F72, 0x775C1A), true),
        Theme("Cavale", 0xFF11151C.toInt(), 0xFFF3EEE6.toInt(), 0xFFAFADA9.toInt(), 0xFF878685.toInt(),
            0xFF21242A.toInt(), 0x55F29A3E, 0xFFF29A3E.toInt(), 0xFFF29A3E.toInt(), intArrayOf(0xA36B32, 0x7F7F7E, 0x6F4C2A), true),
        Theme("Parcours", 0xFF151C27.toInt(), 0xFFEEF2F8.toInt(), 0xFFADB2B9.toInt(), 0xFF868B94.toInt(),
            0xFF242B36.toInt(), 0x55FF5A36, 0xFFFF5A36.toInt(), 0xFFFF5A36.toInt(), intArrayOf(0xAD4430, 0x7F858D, 0x77362D), true),
        Theme("Protocole", 0xFF0B1620.toInt(), 0xFFE6F2F2.toInt(), 0xFFA4B0B3.toInt(), 0xFF7D888D.toInt(),
            0xFF1A252F.toInt(), 0x5535D6C6, 0xFF35D6C6.toInt(), 0xFF35D6C6.toInt(), intArrayOf(0x26928B, 0x768186, 0x1C6665), true),
        Theme("Tribune", 0xFF0A1830.toInt(), 0xFFEEF4FB.toInt(), 0xFFAAB2BE.toInt(), 0xFF818A9A.toInt(),
            0xFF1A273E.toInt(), 0x555BC0FF, 0xFF5BC0FF.toInt(), 0xFF5BC0FF.toInt(), intArrayOf(0x3E85B6, 0x7A8393, 0x2C5E86), true),
        Theme("Fairway", 0xFFE7F0DF.toInt(), 0xFF1C2A1E.toInt(), 0xFF636F62.toInt(), 0xFF828D7E.toInt(),
            0xFFF5F9F2.toInt(), 0x552E6B3A, 0xFF2E6B3A.toInt(), 0xFF2E6B3A.toInt(), intArrayOf(0x6E9973, 0x8A9587, 0x99B899), false),
        Theme("Parquet", 0xFFE8CFA6.toInt(), 0xFF2A1A0E.toInt(), 0xFF6C5943.toInt(), 0xFF89745A.toInt(),
            0xFFF6ECDB.toInt(), 0x55B5400E, 0xFFB5400E.toInt(), 0xFFB5400E.toInt(), intArrayOf(0xC67243, 0x917C60, 0xD29266), false),
        Theme("Tapis", 0xFF0E2347.toInt(), 0xFFEEF2FA.toInt(), 0xFFABB4C4.toInt(), 0xFF828FA4.toInt(),
            0xFF1E3154.toInt(), 0x55D7263D, 0xFFD7263D.toInt(), 0xFFD7263D.toInt(), intArrayOf(0x902440, 0x7B889E, 0x622442), true),
        Theme("Ardoise", 0xFF1E2B25.toInt(), 0xFFEEF0E8.toInt(), 0xFFB0B5AE.toInt(), 0xFF8A918A.toInt(),
            0xFF2D3933.toInt(), 0x55F2D16B, 0xFFF2D16B.toInt(), 0xFFF2D16B.toInt(), intArrayOf(0xA79652, 0x848B84, 0x777042), true),
        Theme("Quadrille", 0xFFF4F6FA.toInt(), 0xFF18233A.toInt(), 0xFF656D7D.toInt(), 0xFF868C9A.toInt(),
            0xFFFBFBFD.toInt(), 0x551E5BD8, 0xFF1E5BD8.toInt(), 0xFF1E5BD8.toInt(), intArrayOf(0x6891E3, 0x8F96A2, 0x9AB4EB), false),
        Theme("Eprouvette", 0xFF0A1D23.toInt(), 0xFFE8F6F2.toInt(), 0xFFA5B5B4.toInt(), 0xFF7D8E8F.toInt(),
            0xFF1A2C31.toInt(), 0x5572EE95, 0xFF72EE95.toInt(), 0xFF72EE95.toInt(), intArrayOf(0x4DA46D, 0x768788, 0x357452), true),
        Theme("Silicium", 0xFF0A2A1F.toInt(), 0xFFECF3EE.toInt(), 0xFFA8B7B0.toInt(), 0xFF80938B.toInt(),
            0xFF1A382D.toInt(), 0x55E39B4C, 0xFFE39B4C.toInt(), 0xFFE39B4C.toInt(), intArrayOf(0x97733C, 0x788C84, 0x655931), true),
        // 1.122.0 (l'auteur, 29-12 : « un thème qui reprend l'apparence du nouveau tableau ») : la palette du tableau du plan 3D de
        // Home Assistant : bleu nuit, cartes bleu ardoise, accent bleu ciel, or ambré, lueurs violettes et bleues.
        Theme("Lofi", 0xFF101A30.toInt(), 0xFFEAF2FF.toInt(), 0xFFB9C8E2.toInt(), 0xFF7F8DA6.toInt(),
            0xFF18264A.toInt(), 0x557CC4FF, 0xFF7CC4FF.toInt(), 0xFFFFC76B.toInt(), intArrayOf(0x3A2E7A, 0x1E3F7A, 0x5A3A8A), true),
    )

    /** Le nom d'un thème en clé simple (« Rose poudré » → « rose-poudre ») : c'est elle qui choisit l'horloge de la veille. */
    fun cle(nom: String): String = java.text.Normalizer.normalize(nom, java.text.Normalizer.Form.NFD).replace(Regex("\\p{Mn}+"), "").lowercase().replace(' ', '-')

    /**
     * Le nom d'un thème est un identifiant (enregistré dans les réglages, partagé avec Home Assistant, lu par
     * l'horloge de la veille) : il reste en français. Seul l'affichage le traduit, par cette table.
     */
    private val LIBELLES = mapOf(
        "Beige" to R.string.theme_beige,
        "Sombre" to R.string.theme_sombre,
        "Bleu nuit" to R.string.theme_bleu_nuit,
        "Sauge" to R.string.theme_sauge,
        "Salon" to R.string.theme_salon,
        "Rose poudré" to R.string.theme_rose_poudre,
        "Tactique" to R.string.theme_tactique,
        "Briques" to R.string.theme_briques,
        "Corsaire" to R.string.theme_corsaire,
        "Royale" to R.string.theme_royale,
        "Circuit" to R.string.theme_circuit,
        "Cockpit" to R.string.theme_cockpit,
        "Bourse" to R.string.theme_bourse,
        "Écrin" to R.string.theme_ecrin,
        "Prairie" to R.string.theme_prairie,
        "Large" to R.string.theme_large,
        "Sommet" to R.string.theme_sommet,
        "Sous-bois" to R.string.theme_sous_bois,
        "Code" to R.string.theme_code,
        "Plume" to R.string.theme_plume,
        "Galaxie" to R.string.theme_galaxie,
        "Rétro 85" to R.string.theme_retro_85,
        "Grimoire" to R.string.theme_grimoire,
        "Féerie" to R.string.theme_feerie,
        "Banquise" to R.string.theme_banquise,
        "Lagon" to R.string.theme_lagon,
        "Étincelle" to R.string.theme_etincelle,
        "Vision" to R.string.theme_vision,
        "Arene" to R.string.theme_arene,
        "Cubique" to R.string.theme_cubique,
        "Archipel" to R.string.theme_archipel,
        "Tempete" to R.string.theme_tempete,
        "Turbo" to R.string.theme_turbo,
        "Equipage" to R.string.theme_equipage,
        "Legende" to R.string.theme_legende,
        "Dresseur" to R.string.theme_dresseur,
        "Stade" to R.string.theme_stade,
        "Faille" to R.string.theme_faille,
        "Heros" to R.string.theme_heros,
        "Bagarre" to R.string.theme_bagarre,
        "Voyageur" to R.string.theme_voyageur,
        "Vice" to R.string.theme_vice,
        "Rythme" to R.string.theme_rythme,
        "Bonbon" to R.string.theme_bonbon,
        "Direct" to R.string.theme_direct,
        "Studio" to R.string.theme_studio,
        "Serveur" to R.string.theme_serveur,
        "Platine" to R.string.theme_platine,
        "Jungle" to R.string.theme_jungle,
        "Cavale" to R.string.theme_cavale,
        "Parcours" to R.string.theme_parcours,
        "Protocole" to R.string.theme_protocole,
        "Tribune" to R.string.theme_tribune,
        "Fairway" to R.string.theme_fairway,
        "Parquet" to R.string.theme_parquet,
        "Tapis" to R.string.theme_tapis,
        "Ardoise" to R.string.theme_ardoise,
        "Quadrille" to R.string.theme_quadrille,
        "Eprouvette" to R.string.theme_eprouvette,
        "Silicium" to R.string.theme_silicium,
        "Lofi" to R.string.theme_lofi,
    )

    /** Le nom affiché d'un thème, dans la langue de l'appareil ; inconnu : tel quel. */
    fun libelle(nom: String): String = liste.firstOrNull { it.nom.equals(nom, ignoreCase = true) }
        ?.let { t -> LIBELLES[t.nom]?.let { Tr.s(it) } } ?: nom

    fun parNom(nom: String): Theme = liste.firstOrNull { it.nom.equals(nom, ignoreCase = true) } ?: liste[0]

    // ------------------------------------------------ 1.72.0 : la variante sombre de chaque thème (point 14.4)

    /**
     * La version sombre d'un thème clair : fond presque noir teinté de son accent, cartes un cran plus
     * claires, encre claire teintée de son fond d'origine, accent et or éclaircis jusqu'à se lire sur le
     * noir. Un thème déjà sombre est rendu tel quel. Calcul pur (sans Android) : testé.
     */
    fun versionSombre(t: Theme): Theme {
        if (t.sombre) return t
        val fond = melanger(0xFF141118.toInt(), t.pourpre, 0.07f)
        val carte = melanger(0xFF221D27.toInt(), t.pourpre, 0.10f)
        val encre = melanger(0xFFF5EFE6.toInt(), t.fond, 0.15f)
        val pourpre = eclaircir(t.pourpre, 0.45f)
        val or = eclaircir(t.or, 0.55f)
        val halos = IntArray(t.halos.size) { melanger(t.halos[it] or 0xFF000000.toInt(), fond, 0.45f) and 0x00FFFFFF }
        return Theme(t.nom, fond, encre, melanger(encre, fond, 0.30f), melanger(encre, fond, 0.50f),
            carte, (pourpre and 0x00FFFFFF) or 0x55000000, pourpre, or, halos, true)
    }

    /** Vers le blanc, par petits pas, jusqu'à la clarté voulue (0..1). */
    fun eclaircir(c: Int, clarte: Float): Int {
        var x = c; var n = 0
        while (luminance(x) < clarte && n++ < 12) x = melanger(x, 0xFFFFFFFF.toInt(), 0.12f)
        return x
    }

    fun luminance(c: Int): Float = (0.2126f * ((c shr 16) and 0xFF) + 0.7152f * ((c shr 8) and 0xFF) + 0.0722f * (c and 0xFF)) / 255f

    /** a vers b, à la proportion t (0 = a, 1 = b), opaque. */
    fun melanger(a: Int, b: Int, t: Float): Int {
        val u = t.coerceIn(0f, 1f)
        fun m(dec: Int): Int { val x = (a shr dec) and 0xFF; val y = (b shr dec) and 0xFF; return (x + (y - x) * u).toInt().coerceIn(0, 255) }
        return (0xFF shl 24) or (m(16) shl 16) or (m(8) shl 8) or m(0)
    }

    /** Lot 1 (A7) : contraste minimal d'un texte courant (WCAG AA). */
    const val CONTRASTE_TEXTE_MIN = 4.5f

    /** Le plus faible des deux contrastes du texte : sur le fond et sur les cartes. */
    fun contrasteTexte(encre: Int, fond: Int, carte: Int): Float = minOf(contraste(encre, fond), contraste(encre, carte))

    /** Écart de contraste WCAG entre deux couleurs (1 à 21). */
    fun contraste(a: Int, b: Int): Float {
        fun lin(v: Int): Double { val s = v / 255.0; return if (s <= 0.03928) s / 12.92 else Math.pow((s + 0.055) / 1.055, 2.4) }
        fun l(c: Int) = 0.2126 * lin((c shr 16) and 0xFF) + 0.7152 * lin((c shr 8) and 0xFF) + 0.0722 * lin(c and 0xFF)
        val (x, y) = l(a) to l(b)
        return ((maxOf(x, y) + 0.05) / (minOf(x, y) + 0.05)).toFloat()
    }

    /** Le réglage « Mode sombre » : jamais, comme le système, ou toujours. */
    const val SOMBRE_JAMAIS = "jamais"
    const val SOMBRE_SYSTEME = "systeme"
    const val SOMBRE_TOUJOURS = "toujours"
    val MODES_SOMBRE: List<Pair<String, String>> get() = listOf(SOMBRE_JAMAIS to Tr.s(R.string.themes_sombre_jamais),
        SOMBRE_SYSTEME to Tr.s(R.string.themes_sombre_systeme), SOMBRE_TOUJOURS to Tr.s(R.string.themes_sombre_toujours))

    /** Le choix pur : faut-il la version sombre ? (la plage de nuit l'impose aussi). */
    fun sombreVoulu(mode: String, systemeSombre: Boolean, nuit: Boolean): Boolean =
        nuit || mode == SOMBRE_TOUJOURS || (mode == SOMBRE_SYSTEME && systemeSombre)
}
