package com.abrovagroup.mmcli

import androidx.compose.ui.graphics.Color

/** Světlo atmosféry: pozice v podílu okna, poloměr v podílu delší strany, barva, síla. */
data class Light(val x: Float, val y: Float, val radius: Float, val color: Long, val strength: Float)

data class Atmosphere(val base: Long, val lights: List<Light>)

/**
 * Tón relace, stejný jako projekty v aplikaci Mail (a jako v MM CLI pro iPhone): barva písma
 * a tlačítek, dlaždice a „atmosféra“, tedy měkká světla na pozadí za sklem.
 */
data class Tone(
    val id: String,
    val name: String,
    val accentDark: Long,
    val accentLight: Long,
    val fillDark: Long,
    val fillLight: Long,
    val tile: Triple<Long, Long, Long>,
    val dark: Atmosphere,
    val light: Atmosphere,
) {
    fun accent(dark: Boolean) = Color(if (dark) accentDark else accentLight)
    fun fill(dark: Boolean) = Color(if (dark) fillDark else fillLight)
    fun atmosphere(dark: Boolean) = if (dark) this.dark else light

    companion object {
        private fun l(x: Float, y: Float, r: Float, c: Long, s: Float) = Light(x, y, r, c, s)

        val ruby = Tone(
            "ruby", "Rubín", 0xFFFF5C67, 0xFFB10F1A, 0xFFC8202C, 0xFFB10F1A, Triple(0xFFFF7A59, 0xFFB10F1A, 0xFF3B0716),
            Atmosphere(0xFF120406, listOf(l(0.18f, 0.1f, 0.62f, 0xFFB10F1A, 0.95f), l(0.04f, 0.5f, 0.36f, 0xFFFF7A45, 0.55f), l(0.62f, -0.08f, 0.5f, 0xFF6E0B2B, 0.85f), l(0.92f, 0.62f, 0.58f, 0xFF3A0A28, 0.9f), l(0.48f, 0.98f, 0.5f, 0xFFE0402C, 0.42f), l(0.78f, 0.22f, 0.24f, 0xFFFF9A6B, 0.28f))),
            Atmosphere(0xFFFBEEEA, listOf(l(0.16f, 0.08f, 0.6f, 0xFFF6A39A, 0.85f), l(0.04f, 0.55f, 0.38f, 0xFFFFD2B0, 0.8f), l(0.66f, -0.1f, 0.52f, 0xFFF3B8C6, 0.7f), l(0.94f, 0.66f, 0.56f, 0xFFE9C3D8, 0.75f), l(0.48f, 1.0f, 0.5f, 0xFFFFB29B, 0.6f))),
        )
        val emerald = Tone(
            "emerald", "Smaragd", 0xFF4FD8A0, 0xFF0A7A52, 0xFF12865D, 0xFF0A7A52, Triple(0xFFB6F07A, 0xFF17A673, 0xFF063A33),
            Atmosphere(0xFF03100D, listOf(l(0.2f, 0.06f, 0.6f, 0xFF0F7A58, 0.95f), l(0.02f, 0.6f, 0.38f, 0xFF0B4F5C, 0.85f), l(0.7f, -0.06f, 0.48f, 0xFF1F9E74, 0.7f), l(0.94f, 0.6f, 0.56f, 0xFF06303A, 0.95f), l(0.5f, 1.0f, 0.5f, 0xFF2BB27C, 0.42f), l(0.82f, 0.2f, 0.22f, 0xFFC7F27F, 0.22f))),
            Atmosphere(0xFFECF6EF, listOf(l(0.18f, 0.06f, 0.6f, 0xFFA8E3C7, 0.9f), l(0.02f, 0.6f, 0.38f, 0xFFB9E1E6, 0.8f), l(0.7f, -0.06f, 0.48f, 0xFFD6F3B4, 0.75f), l(0.94f, 0.62f, 0.56f, 0xFFBFE0D6, 0.8f), l(0.5f, 1.0f, 0.5f, 0xFF9FDCBC, 0.6f))),
        )
        val amber = Tone(
            "amber", "Jantar", 0xFFFFB547, 0xFFA85200, 0xFFB86100, 0xFFA85200, Triple(0xFFFFD36B, 0xFFF08A1C, 0xFF5A2306),
            Atmosphere(0xFF120A02, listOf(l(0.2f, 0.08f, 0.6f, 0xFFC96A08, 0.9f), l(0.04f, 0.56f, 0.36f, 0xFF7A2E06, 0.85f), l(0.68f, -0.08f, 0.5f, 0xFFF0A12A, 0.55f), l(0.94f, 0.64f, 0.56f, 0xFF3D1A06, 0.95f), l(0.5f, 1.0f, 0.5f, 0xFFE0761A, 0.4f), l(0.84f, 0.24f, 0.22f, 0xFFFFD36B, 0.22f))),
            Atmosphere(0xFFFBF3E6, listOf(l(0.18f, 0.08f, 0.6f, 0xFFFFD59A, 0.9f), l(0.04f, 0.58f, 0.38f, 0xFFF7C3A0, 0.8f), l(0.7f, -0.08f, 0.5f, 0xFFFFE7A8, 0.8f), l(0.94f, 0.64f, 0.56f, 0xFFF2D2B8, 0.8f), l(0.5f, 1.0f, 0.5f, 0xFFFFC27A, 0.6f))),
        )
        val slate = Tone(
            "slate", "Břidlice", 0xFF9AB8FF, 0xFF2F55C9, 0xFF3F63D6, 0xFF2F55C9, Triple(0xFFE6ECF7, 0xFF6B82B3, 0xFF121A2E),
            Atmosphere(0xFF06080E, listOf(l(0.2f, 0.08f, 0.6f, 0xFF2C3D63, 0.95f), l(0.04f, 0.58f, 0.36f, 0xFF1A2440, 0.9f), l(0.68f, -0.08f, 0.5f, 0xFF51648F, 0.7f), l(0.94f, 0.62f, 0.56f, 0xFF121827, 0.95f), l(0.5f, 1.0f, 0.5f, 0xFF3B4D78, 0.5f), l(0.82f, 0.22f, 0.24f, 0xFFC9D6EE, 0.2f))),
            Atmosphere(0xFFEEF1F7, listOf(l(0.18f, 0.08f, 0.6f, 0xFFC4D0EA, 0.9f), l(0.04f, 0.58f, 0.38f, 0xFFD9DFEC, 0.8f), l(0.7f, -0.08f, 0.5f, 0xFFB9C8E8, 0.75f), l(0.94f, 0.62f, 0.56f, 0xFFD3D9E6, 0.8f), l(0.5f, 1.0f, 0.5f, 0xFFC7D3EE, 0.6f))),
        )
        val violet = Tone(
            "violet", "Fialka", 0xFFC4A1FF, 0xFF6B2FC9, 0xFF7A45D6, 0xFF6B2FC9, Triple(0xFFD7B8FF, 0xFF7A3FD6, 0xFF1F0D3D),
            Atmosphere(0xFF0A0612, listOf(l(0.2f, 0.08f, 0.6f, 0xFF5A2BB0, 0.95f), l(0.04f, 0.56f, 0.36f, 0xFFA1348F, 0.5f), l(0.66f, -0.08f, 0.5f, 0xFF3A1D7A, 0.9f), l(0.94f, 0.62f, 0.58f, 0xFF1C0F45, 0.95f), l(0.5f, 1.0f, 0.5f, 0xFF7B3FD6, 0.42f), l(0.8f, 0.22f, 0.24f, 0xFFD9B8FF, 0.24f))),
            Atmosphere(0xFFF3EEFB, listOf(l(0.18f, 0.08f, 0.6f, 0xFFCDB6F5, 0.9f), l(0.04f, 0.58f, 0.38f, 0xFFF0C2E3, 0.75f), l(0.7f, -0.08f, 0.5f, 0xFFC3C0F7, 0.75f), l(0.94f, 0.64f, 0.56f, 0xFFDCCDF2, 0.8f), l(0.5f, 1.0f, 0.5f, 0xFFC9AEF7, 0.6f))),
        )
        val ocean = Tone(
            "ocean", "Oceán", 0xFF5FD0F0, 0xFF0B6B8F, 0xFF1583A8, 0xFF0B6B8F, Triple(0xFF9BE7FF, 0xFF1487B0, 0xFF062A3D),
            Atmosphere(0xFF03090F, listOf(l(0.2f, 0.08f, 0.6f, 0xFF0B6B8F, 0.95f), l(0.04f, 0.58f, 0.36f, 0xFF0A3F73, 0.85f), l(0.68f, -0.08f, 0.5f, 0xFF1593B8, 0.6f), l(0.94f, 0.62f, 0.56f, 0xFF062238, 0.95f), l(0.5f, 1.0f, 0.5f, 0xFF1B86A6, 0.42f), l(0.82f, 0.22f, 0.22f, 0xFF9BE7FF, 0.22f))),
            Atmosphere(0xFFEAF5F9, listOf(l(0.18f, 0.08f, 0.6f, 0xFFA5DCEE, 0.9f), l(0.04f, 0.58f, 0.38f, 0xFFB8CDF0, 0.8f), l(0.7f, -0.08f, 0.5f, 0xFFB9ECEE, 0.75f), l(0.94f, 0.62f, 0.56f, 0xFFC2DBE8, 0.8f), l(0.5f, 1.0f, 0.5f, 0xFF9FD7EA, 0.6f))),
        )
        val rose = Tone(
            "rose", "Růže", 0xFFFF86B3, 0xFFB8245F, 0xFFC93A72, 0xFFB8245F, Triple(0xFFFFB3CF, 0xFFD2377A, 0xFF3D0A22),
            Atmosphere(0xFF12040A, listOf(l(0.18f, 0.1f, 0.62f, 0xFFB8245F, 0.92f), l(0.04f, 0.52f, 0.36f, 0xFFFF7A8A, 0.45f), l(0.64f, -0.08f, 0.5f, 0xFF6E0F4A, 0.85f), l(0.92f, 0.62f, 0.58f, 0xFF3A0A34, 0.9f), l(0.48f, 0.98f, 0.5f, 0xFFE0407E, 0.4f), l(0.78f, 0.22f, 0.24f, 0xFFFFB3CF, 0.26f))),
            Atmosphere(0xFFFBEEF3, listOf(l(0.16f, 0.08f, 0.6f, 0xFFF6A7C4, 0.85f), l(0.04f, 0.55f, 0.38f, 0xFFFFD0C4, 0.8f), l(0.66f, -0.1f, 0.52f, 0xFFECB8E0, 0.7f), l(0.94f, 0.66f, 0.56f, 0xFFE6C6E6, 0.75f), l(0.48f, 1.0f, 0.5f, 0xFFFFB0C8, 0.6f))),
        )
        val graphite = Tone(
            "graphite", "Grafit", 0xFFE5E5EA, 0xFF3A3A40, 0xFF55555C, 0xFF3A3A40, Triple(0xFFD9D9DE, 0xFF6E6E76, 0xFF161618),
            Atmosphere(0xFF08080A, listOf(l(0.2f, 0.08f, 0.6f, 0xFF3A3A42, 0.95f), l(0.04f, 0.58f, 0.36f, 0xFF2A2622, 0.9f), l(0.68f, -0.08f, 0.5f, 0xFF55555E, 0.6f), l(0.94f, 0.62f, 0.56f, 0xFF16161A, 0.95f), l(0.5f, 1.0f, 0.5f, 0xFF44444C, 0.45f), l(0.82f, 0.22f, 0.24f, 0xFFD9D9DE, 0.16f))),
            Atmosphere(0xFFF1F1F3, listOf(l(0.18f, 0.08f, 0.6f, 0xFFD2D2D8, 0.9f), l(0.04f, 0.58f, 0.38f, 0xFFE2DCD6, 0.8f), l(0.7f, -0.08f, 0.5f, 0xFFC9C9D2, 0.75f), l(0.94f, 0.62f, 0.56f, 0xFFDADADE, 0.8f), l(0.5f, 1.0f, 0.5f, 0xFFCFCFD6, 0.6f))),
        )

        /** Pořadí, ve kterém dostávají barvu nové relace. */
        val all = listOf(ruby, ocean, emerald, amber, violet, rose, slate, graphite)

        fun withId(id: String?) = all.firstOrNull { it.id == id } ?: ruby
    }
}

/** Barvy pro jeden tón a vzhled: terminál, sklo kolem něj a ovládání. */
data class Palette(val tone: Tone, val dark: Boolean) {
    /** Podklad terminálu (neprůhledný): inverzní text, text pod kurzorem. */
    val background = if (dark) Color(0xFF141016) else Color(0xFFFBF9F8)
    /** Barva skla pod terminálem, přes ni prosvítá atmosféra. */
    val paneTint = if (dark) Color(0xB3100C10) else Color(0xCCFFFFFF)
    val foreground = if (dark) Color(0xF0FFFFFF) else Color(0xFF1C1C1E)
    val secondary = if (dark) Color(0xB3FFFFFF) else Color(0xAD1C1C1E)
    val tertiary = if (dark) Color(0x75FFFFFF) else Color(0x751C1C1E)
    val fill = if (dark) Color(0x12FFFFFF) else Color(0x0D000000)
    val strongFill = if (dark) Color(0x21FFFFFF) else Color(0x17000000)
    val glass = if (dark) Color(0xB31E1A20) else Color(0xCCFFFFFF)
    val glassThick = if (dark) Color(0xE6221C24) else Color(0xF2FAF8F8)
    /** Listy zespodu: Android neumí rozmazat pozadí, proto skoro neprůhledné, s nádechem tónu. */
    val sheet = if (dark) Color(0xFA1C1519).compositeTint(tone.fill(true), 0.06f) else Color(0xFAFBF8F7).compositeTint(tone.fill(false), 0.04f)
    /** Řádek v listu (neprůhledný, ať pod ním při tahu neprosvítá akce). */
    val row = if (dark) Color(0xFF29222A) else Color(0xFFF1ECEC)
    val rowSelected = if (dark) Color(0xFF3A3038) else Color(0xFFE6DFDF)
    val rimHigh = if (dark) Color(0x52FFFFFF) else Color(0xFFFFFFFF)
    val rimLow = if (dark) Color(0x1AFFFFFF) else Color(0x80FFFFFF)
    val accent = tone.accent(dark)
    val accentFill = tone.fill(dark)
    val ansi: LongArray = if (dark) DARK_ANSI else LIGHT_ANSI

    companion object {
        val DARK_ANSI = longArrayOf(
            0xFF2A2328, 0xFFFF6B6B, 0xFF8FD68B, 0xFFF2C46D, 0xFF7AB0FF, 0xFFD29BF5, 0xFF5FD0D0, 0xFFD8D4D6,
            0xFF6E6670, 0xFFFF8F8F, 0xFFA8E8A3, 0xFFFFD88A, 0xFF9CC4FF, 0xFFE2B6FA, 0xFF86E3E3, 0xFFF8F6F7,
        )
        val LIGHT_ANSI = longArrayOf(
            0xFF26272B, 0xFFC2312E, 0xFF2E7D32, 0xFF9A6700, 0xFF1F5FBF, 0xFF8E3BB0, 0xFF0E7A86, 0xFF6B6E75,
            0xFF5C6068, 0xFFD7443F, 0xFF3B9142, 0xFFB07D0B, 0xFF2F74D9, 0xFFA350C7, 0xFF16919F, 0xFF1A1B1E,
        )
    }
}

/** Smíchá barvu s nádechem jiné (zachová průhlednost). */
fun Color.compositeTint(tint: Color, amount: Float) = Color(
    red = red + (tint.red - red) * amount,
    green = green + (tint.green - green) * amount,
    blue = blue + (tint.blue - blue) * amount,
    alpha = alpha,
)

object Status {
    val online = Color(0xFF4FD18B)
    val pending = Color(0xFFF2B84B)
    val offline = Color(0xFFFF5C5C)
    val attention = Color(0xFFFF8A3D)
}
