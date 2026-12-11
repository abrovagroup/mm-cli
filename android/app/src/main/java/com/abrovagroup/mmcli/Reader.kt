package com.abrovagroup.mmcli

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

/** Čtecí kopie obrazovky Clauda nebo Codexu. Psaní a ovládání jde dál do původní relace. */
object AgentScreen {
    enum class Style { TEXT, QUESTION, ANSWER, CODE, TOOL, STATUS }
    data class Block(val style: Style, var text: String)

    /** Pozná Clauda nebo Codex v panelu iTerm2 podle názvu a obrazovky. */
    fun identify(title: String?, screen: String): String? {
        val name = title?.lowercase().orEmpty()
        if (name.contains("claude") || name.startsWith("✳")) return "Claude Code"
        if (name.contains("codex")) return "Codex"
        val lines = screen.split('\n')
        if (lines.any { it.startsWith("⏺ ") || it.startsWith("⏵⏵") }) return "Claude Code"
        if (lines.any { it.startsWith("› ") } && lines.any { it.startsWith("• ") || it.contains("codex", ignoreCase = true) }) return "Codex"
        return null
    }

    /** Na konci obrazovky je otázka s volbami (Claude čeká na potvrzení). */
    fun isAskingChoice(screen: String): Boolean {
        val tail = screen.trimEnd().split('\n').takeLast(14).map { it.trim() }
        val choices = tail.count { Regex("^(❯\\s*)?\\d\\.\\s").containsMatchIn(it) }
        return choices >= 2 && tail.any { it.contains("Do you want") || it.contains("Esc to cancel") || it.startsWith("❯") }
    }

    private fun isRule(line: String): Boolean {
        val text = line.trim()
        return text.length >= 4 && text.all { it in "─━╌╍═" }
    }

    fun blocks(screen: String): List<Block> {
        val result = mutableListOf<Block>()
        var separated = true
        var fence: String? = null
        val codeLines = mutableListOf<String>()
        var lines = screen.split('\n')
        // Claude má prázdnou výzvu mezi dvěma čarami a pod ní nápovědu; jen tehdy ji vynechat.
        val prompt = lines.indexOfLast { it.trim() == "❯" }
        if (prompt > 0 && prompt + 1 < lines.size && lines.size - prompt <= 6 && isRule(lines[prompt - 1]) && isRule(lines[prompt + 1])) {
            lines = lines.subList(0, prompt - 1)
        }
        fun append(style: Style, value: String) {
            result += Block(style, value)
            separated = false
        }
        for (raw in lines) {
            val line = raw.trimEnd()
            val text = line.trim()
            val open = fence
            if (open != null) {
                if (text.startsWith(open)) {
                    result += Block(Style.CODE, codeLines.joinToString("\n"))
                    codeLines.clear()
                    fence = null
                    separated = true
                } else codeLines += line
                continue
            }
            if (text.startsWith("```") || text.startsWith("~~~")) {
                fence = text.take(3)
                separated = false
                continue
            }
            if (text.isEmpty() || text == "❯" || text == "›" || isRule(text)) {
                separated = true
                continue
            }
            if (line.startsWith("❯ ") || line.startsWith("› ")) { append(Style.QUESTION, text.drop(2)); continue }
            if (line.startsWith("⏺ ") || line.startsWith("• ")) { append(Style.ANSWER, text.drop(2)); continue }
            if (text.startsWith("⎿") || text.startsWith("└ ")) {
                val detail = text.drop(1).trim()
                if (!separated && result.lastOrNull()?.style == Style.TOOL) result.last().text += "\n" + detail
                else append(Style.TOOL, detail)
                continue
            }
            if (!separated && result.lastOrNull()?.style == Style.TOOL && line.startsWith("    ")) {
                result.last().text += "\n" + text
                continue
            }
            if (text.startsWith("── ") && text.endsWith("─")) {
                append(Style.STATUS, text.trim('─', ' '))
                continue
            }
            if (text.startsWith("✻ ") || text.startsWith("⏵⏵") || text.startsWith("▸ ")) {
                append(Style.STATUS, text)
                continue
            }
            val indented = line.startsWith("    ") || line.startsWith("\t")
            if (indented || text.startsWith("│") || text.startsWith("|")) {
                if (!separated && result.lastOrNull()?.style == Style.CODE) result.last().text += "\n" + line
                else append(Style.CODE, line)
                continue
            }
            val startsItem = text.startsWith("- ") || text.startsWith("* ") || text.startsWith("• ") ||
                text.startsWith("#") || Regex("^\\d+[.)]\\s").containsMatchIn(text)
            val last = result.lastOrNull()
            if (!startsItem && !separated && last != null && last.style in setOf(Style.TEXT, Style.QUESTION, Style.ANSWER)) {
                last.text += " $text"
            } else {
                append(Style.TEXT, text)
            }
        }
        if (fence != null) result += Block(Style.CODE, codeLines.joinToString("\n"))
        return result.filter { it.text.isNotBlank() }
    }
}

/**
 * Konverzace zalomená podle telefonu: dotazy tučně, výpisy nástrojů sbalené (klepnutím se rozbalí).
 * Drží se konce, dokud uživatel neodroluje nahoru.
 */
@Composable
fun ReaderView(session: MMSession, palette: Palette, agent: String, fontSize: Float) {
    val revision = session.revision
    val blocks = remember(revision) { AgentScreen.blocks(session.readingText()) }
    val expanded = remember(session) { mutableStateListOf<Int>() }
    val list = rememberLazyListState()
    val atEnd by remember { derivedStateOf { !list.canScrollForward } }
    LaunchedEffect(blocks.size, revision) {
        if (atEnd || list.firstVisibleItemIndex == 0 && blocks.isNotEmpty()) list.scrollToItem(maxOf(0, blocks.size - 1), Int.MAX_VALUE / 2)
    }
    val body = (fontSize + 3).sp
    LazyColumn(
        state = list,
        modifier = Modifier.fillMaxSize(),
        contentPadding = PaddingValues(start = 10.dp, end = 10.dp, top = 10.dp, bottom = 24.dp),
    ) {
        itemsIndexed(blocks) { index, block ->
            when (block.style) {
                AgentScreen.Style.QUESTION, AgentScreen.Style.ANSWER -> Column(Modifier.padding(bottom = 12.dp)) {
                    val question = block.style == AgentScreen.Style.QUESTION
                    Text(if (question) "Ty" else agent, color = if (question) palette.accent else palette.secondary, fontSize = 12.sp,
                        modifier = Modifier.padding(bottom = 3.dp))
                    Text(block.text, color = palette.foreground, fontSize = body,
                        fontWeight = if (question) FontWeight.SemiBold else FontWeight.Normal, lineHeight = body * 1.3f)
                }
                AgentScreen.Style.TEXT -> Text(block.text, color = palette.foreground, fontSize = body, lineHeight = body * 1.3f,
                    modifier = Modifier.padding(bottom = 9.dp))
                AgentScreen.Style.CODE -> Text(block.text.trim('\n'), color = palette.foreground, fontFamily = FontFamily.Monospace,
                    fontSize = (fontSize + 1).coerceAtLeast(12f).sp, modifier = Modifier.padding(bottom = 9.dp))
                AgentScreen.Style.STATUS -> Text(block.text, color = palette.secondary, fontSize = 12.sp, modifier = Modifier.padding(bottom = 8.dp))
                AgentScreen.Style.TOOL -> Column(Modifier.padding(bottom = 10.dp)) {
                    val open = index in expanded
                    val count = block.text.count { it == '\n' } + 1
                    Text(if (open) "▾ Skrýt výpis" else "▸ Výpis nástroje ($count)", color = palette.accent, fontSize = 15.sp,
                        modifier = Modifier.clickable { if (open) expanded.remove(index) else expanded.add(index) }.padding(vertical = 2.dp))
                    if (open) Text(block.text, color = palette.foreground, fontFamily = FontFamily.Monospace,
                        fontSize = (fontSize + 1).coerceAtLeast(12f).sp, modifier = Modifier.padding(top = 4.dp))
                }
            }
        }
    }
}
