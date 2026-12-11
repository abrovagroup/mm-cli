@file:OptIn(androidx.compose.foundation.ExperimentalFoundationApi::class)

package com.abrovagroup.mmcli

import android.view.HapticFeedbackConstants
import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.gestures.detectVerticalDragGestures
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.ime
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBars
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowForward
import androidx.compose.material.icons.rounded.ArrowUpward
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.Edit
import androidx.compose.material.icons.rounded.Folder
import androidx.compose.material.icons.rounded.OpenWith
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.Slider
import androidx.compose.material3.SliderDefaults
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.SwipeToDismissBox
import androidx.compose.material3.SwipeToDismissBoxValue
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TextField
import androidx.compose.material3.TextFieldDefaults
import androidx.compose.material3.rememberSwipeToDismissBoxState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.launch
import kotlin.math.roundToInt

// MARK: - List zespodu

/**
 * Skleněný list zespodu. Nikdy nesahá do rozbitého rohu: jeho výška je omezená tak, aby horní okraj
 * zůstal pod rohem, i když nad ním je klávesnice. Tahem dolů za horní okraj se zavře.
 */
@Composable
fun GlassSheet(state: AppState, visible: Boolean, onDismiss: () -> Unit, content: @Composable () -> Unit) {
    val palette = state.palette()
    val density = LocalDensity.current
    val view = LocalView.current
    AnimatedVisibility(visible, enter = fadeIn(), exit = fadeOut()) {
        Box(Modifier.fillMaxSize().background(Color(0x66000000)).clickable(
            interactionSource = remember { MutableInteractionSource() }, indication = null, onClick = onDismiss))
    }
    AnimatedVisibility(visible, enter = slideInVertically { it }, exit = slideOutVertically { it }) {
        BackHandler(onBack = onDismiss)
        BoxWithConstraints(Modifier.fillMaxSize()) {
            val statusTop = with(density) { WindowInsets.statusBars.getTop(this).toDp() }
            val imeBottom = with(density) { WindowInsets.ime.getBottom(this).toDp() }
            val navBottom = with(density) { WindowInsets.navigationBars.getBottom(this).toDp() }
            val rotation = view.display?.rotation ?: 0
            val zone = deadZone(state.store, maxWidth.value, maxHeight.value, rotation)
            val topLimit = maxOf(statusTop + 12.dp, if (zone != null && zone.top <= 0f) (zone.bottom + 10f).dp else 0.dp)
            val bottom = maxOf(imeBottom, navBottom)
            val maxHeight = maxHeight - topLimit - bottom
            val drag = remember { Animatable(0f) }
            val scope = rememberCoroutineScope()
            Column(
                Modifier
                    .align(Alignment.BottomCenter)
                    .padding(bottom = bottom)
                    .offset { IntOffset(0, drag.value.roundToInt()) }
                    .fillMaxWidth()
                    .heightIn(max = maxHeight)
                    .glass(palette, RoundedCornerShape(topStart = 30.dp, topEnd = 30.dp), palette.sheet)
                    .clickable(interactionSource = remember { MutableInteractionSource() }, indication = null) {},
            ) {
                // Úchyt: tah dolů zavře.
                Box(
                    Modifier.fillMaxWidth().height(24.dp).pointerInput(Unit) {
                        detectVerticalDragGestures(
                            onDragEnd = {
                                scope.launch {
                                    if (drag.value > 80f) { onDismiss(); drag.snapTo(0f) } else drag.animateTo(0f)
                                }
                            },
                        ) { _, amount -> scope.launch { drag.snapTo((drag.value + amount).coerceAtLeast(0f)) } }
                    },
                    contentAlignment = Alignment.Center,
                ) { Box(Modifier.size(36.dp, 5.dp).clip(CircleShape).background(palette.tertiary)) }
                content()
            }
        }
    }
}

@Composable
fun Sheets(state: AppState) {
    GlassSheet(state, state.sheet == Sheet.OVERVIEW, { state.sheet = null }) { Overview(state) }
    GlassSheet(state, state.sheet == Sheet.SETTINGS, { state.sheet = null }) { Settings(state) }
    GlassSheet(state, state.sheet == Sheet.COMPOSER, { state.sheet = null }) { Composer(state) }
    GlassSheet(state, state.sheet == Sheet.GESTURES, { state.sheet = null }) { Gestures(state) }
    if (state.deadZoneEditor) DeadZoneEditor(state)
    Dialogs(state)
}

@Composable
fun SheetTitle(title: String, subtitle: String?, palette: Palette, trailing: @Composable () -> Unit = {}) {
    Row(Modifier.fillMaxWidth().padding(start = 22.dp, end = 16.dp, bottom = 10.dp), verticalAlignment = Alignment.Bottom) {
        Column(Modifier.weight(1f)) {
            Text(title, color = palette.foreground, fontSize = 30.sp, fontWeight = FontWeight.Bold)
            if (subtitle != null) Text(subtitle, color = palette.secondary, fontSize = 14.sp)
        }
        trailing()
    }
}

@Composable
fun SectionLabel(text: String, palette: Palette) {
    Text(text, color = palette.tertiary, fontSize = 13.sp, fontWeight = FontWeight.SemiBold, modifier = Modifier.padding(start = 22.dp, top = 14.dp, bottom = 6.dp))
}

// MARK: - Přehled relací

@OptIn(ExperimentalMaterial3Api::class, ExperimentalFoundationApi::class)
@Composable
fun Overview(state: AppState) {
    val palette = state.palette()
    val view = LocalView.current
    val count = state.sessions.size
    val route = (state.current?.state as? Connection.State.Connected)?.let { Connection.route(it.host) } ?: "bez spojení"
    val noun = if (count < 5) "relace" else "relací"
    LazyColumn(Modifier.fillMaxWidth()) {
        item { SheetTitle("Relace", "${state.config?.name ?: "Mac"} · $route · $count $noun", palette) }
        items(state.sessions, key = { it.terminal.mHandle }) { session ->
            val dismiss = rememberSwipeToDismissBoxState(confirmValueChange = { value ->
                when (value) {
                    SwipeToDismissBoxValue.EndToStart -> { view.performHapticFeedback(HapticFeedbackConstants.CONFIRM); state.requestClose(session); false }
                    SwipeToDismissBoxValue.StartToEnd -> { state.renaming = session; false }
                    else -> false
                }
            })
            SwipeToDismissBox(
                dismiss,
                enableDismissFromEndToStart = !session.isDesktop,
                modifier = Modifier.padding(horizontal = 14.dp, vertical = 3.dp).clip(RoundedCornerShape(18.dp)),
                backgroundContent = {
                    val toEnd = dismiss.dismissDirection == SwipeToDismissBoxValue.StartToEnd
                    Box(
                        Modifier.fillMaxSize().background(if (toEnd) session.tone.fill(state.dark) else Status.offline).padding(horizontal = 20.dp),
                        contentAlignment = if (toEnd) Alignment.CenterStart else Alignment.CenterEnd,
                    ) {
                        Icon(if (toEnd) Icons.Rounded.Edit else Icons.Rounded.Close, null, tint = Color.White)
                    }
                },
            ) { SessionRow(state, session, palette) }
        }
        item {
            SectionLabel("Nová relace", palette)
            Row(Modifier.fillMaxWidth().padding(horizontal = 14.dp), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                QuickStart("Terminál", "›_", Tone.graphite, palette, Modifier.weight(1f)) { state.sheet = null; state.addSession() }
                QuickStart("Claude", "✳", Tone.ruby, palette, Modifier.weight(1f)) { state.sheet = null; state.addSession(command = "claude") }
                QuickStart("Pokračovat", "↻", Tone.amber, palette, Modifier.weight(1f)) { state.sheet = null; state.addSession(command = "claude --continue") }
            }
        }
        val folders = state.store.recentDirectories.take(5)
        if (folders.isNotEmpty()) {
            item { SectionLabel("Nedávné složky", palette) }
            items(folders, key = { "dir:$it" }) { directory -> FolderRow(state, directory, palette) }
        }
        item {
            Row(Modifier.fillMaxWidth().padding(start = 14.dp, end = 14.dp, top = 18.dp, bottom = 22.dp), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                FooterButton("Gesta", palette, Modifier.weight(1f)) { state.sheet = Sheet.GESTURES }
                FooterButton("Nastavení", palette, Modifier.weight(1f)) { state.sheet = Sheet.SETTINGS }
            }
        }
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
fun SessionRow(state: AppState, session: MMSession, palette: Palette) {
    val current = session === state.current
    var menu by remember { mutableStateOf(false) }
    val view = LocalView.current
    Box {
        Row(
            Modifier.fillMaxWidth().background(if (current) palette.rowSelected else palette.row)
                .combinedClickable(
                    onClick = { state.sheet = null; state.select(session) },
                    onLongClick = { view.performHapticFeedback(HapticFeedbackConstants.LONG_PRESS); menu = true },
                )
                .padding(horizontal = 14.dp, vertical = 10.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            SessionTile(session.item(), 40.dp, palette)
            Spacer(Modifier.width(12.dp))
            Column(Modifier.weight(1f)) {
                Text(session.displayTitle, color = palette.foreground, fontSize = 16.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                val subtitle = subtitle(session)
                if (subtitle.isNotEmpty()) Text(subtitle, color = palette.secondary, fontSize = 13.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
            if (current) Icon(Icons.Rounded.Check, "Vybraná", tint = session.tone.accent(state.dark), modifier = Modifier.size(18.dp))
        }
        SessionMenu(state, session, menu) { menu = false }
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
fun QuickStart(title: String, symbol: String, tone: Tone, palette: Palette, modifier: Modifier, onClick: () -> Unit) {
    Column(
        modifier.clip(RoundedCornerShape(20.dp)).background(palette.fill).combinedClickable(onClick = onClick).padding(vertical = 14.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        SessionTile(SessionItem(title, tone, Indicator.IDLE, false, symbol), 36.dp, palette)
        Spacer(Modifier.height(8.dp))
        Text(title, color = palette.foreground, fontSize = 13.sp, fontWeight = FontWeight.SemiBold, maxLines = 1)
    }
}

@Composable
fun FolderRow(state: AppState, directory: String, palette: Palette) {
    var menu by remember { mutableStateOf(false) }
    Box(Modifier.padding(horizontal = 14.dp, vertical = 3.dp)) {
        Row(
            Modifier.fillMaxWidth().clip(RoundedCornerShape(18.dp)).background(palette.fill).clickable { menu = true }.padding(horizontal = 14.dp, vertical = 10.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Icon(Icons.Rounded.Folder, null, tint = palette.accent, modifier = Modifier.size(22.dp))
            Spacer(Modifier.width(14.dp))
            Column(Modifier.weight(1f)) {
                Text(MMSession.folderName(directory), color = palette.foreground, fontSize = 15.sp, fontWeight = FontWeight.Medium)
                val path = MMSession.displayPath(directory)
                if (path != MMSession.folderName(directory)) Text(path, color = palette.secondary, fontSize = 13.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
            Text("+", color = palette.tertiary, fontSize = 18.sp, fontWeight = FontWeight.Bold)
        }
        DropdownMenu(menu, { menu = false }, containerColor = palette.sheet) {
            DropdownMenuItem(text = { Text("Claude v této složce", color = palette.foreground) }, onClick = { menu = false; state.sheet = null; state.addSession(directory, "claude") })
            DropdownMenuItem(text = { Text("Claude: pokračovat", color = palette.foreground) }, onClick = { menu = false; state.sheet = null; state.addSession(directory, "claude --continue") })
            DropdownMenuItem(text = { Text("Terminál v této složce", color = palette.foreground) }, onClick = { menu = false; state.sheet = null; state.addSession(directory) })
        }
    }
}

@Composable
fun FooterButton(title: String, palette: Palette, modifier: Modifier, onClick: () -> Unit) {
    Box(modifier.height(48.dp).clip(RoundedCornerShape(18.dp)).background(palette.fill).clickable(onClick = onClick), contentAlignment = Alignment.Center) {
        Text(title, color = palette.foreground, fontSize = 14.sp, fontWeight = FontWeight.SemiBold)
    }
}

// MARK: - Napsat

/** Delší zpráva (hlavně pro Clauda) s běžnou klávesnicí: opravy, diktování. Neodeslaný text zůstane jako koncept. */
@Composable
fun Composer(state: AppState) {
    val session = state.current ?: return
    val palette = state.palette(session)
    var text by remember { mutableStateOf(state.store.composerDraft) }
    val focus = remember { FocusRequester() }
    val view = LocalView.current
    LaunchedEffect(Unit) { focus.requestFocus() }
    Column(Modifier.fillMaxWidth().padding(horizontal = 16.dp).padding(bottom = 12.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Box(Modifier.size(36.dp).clip(CircleShape).background(palette.fill).clickable { state.store.composerDraft = text; state.sheet = null },
                contentAlignment = Alignment.Center) { Icon(Icons.Rounded.Close, "Zavřít, text zůstane jako koncept", tint = palette.secondary, modifier = Modifier.size(18.dp)) }
            Column(Modifier.weight(1f), horizontalAlignment = Alignment.CenterHorizontally) {
                Text("Zpráva", color = palette.foreground, fontSize = 17.sp, fontWeight = FontWeight.SemiBold)
                Text("do relace ${session.displayTitle}", color = palette.secondary, fontSize = 13.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
            val empty = text.isBlank()
            Box(
                Modifier.size(36.dp).clip(CircleShape).background(if (empty) palette.accentFill.copy(alpha = 0.35f) else palette.accentFill)
                    .clickable(enabled = !empty) {
                        view.performHapticFeedback(HapticFeedbackConstants.CONFIRM)
                        session.paste(text, submit = true)
                        state.store.composerDraft = ""
                        state.sheet = null
                    },
                contentAlignment = Alignment.Center,
            ) { Icon(Icons.Rounded.ArrowUpward, "Odeslat", tint = Color.White, modifier = Modifier.size(20.dp)) }
        }
        Spacer(Modifier.height(12.dp))
        Box(Modifier.fillMaxWidth().heightIn(min = 140.dp)) {
            if (text.isEmpty()) Text("Napiš, co má Claude udělat, nebo příkaz pro terminál…", color = palette.tertiary, fontSize = 17.sp)
            BasicTextField(
                text, { text = it; state.store.composerDraft = it },
                modifier = Modifier.fillMaxWidth().heightIn(min = 140.dp).focusRequester(focus),
                textStyle = TextStyle(color = palette.foreground, fontSize = 17.sp, lineHeight = 23.sp),
                cursorBrush = SolidColor(palette.accent),
            )
        }
    }
}

// MARK: - Nastavení

@Composable
fun Settings(state: AppState) {
    val store = state.store
    val session = state.current
    val palette = state.palette()
    Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(bottom = 24.dp)) {
        SheetTitle("Nastavení", null, palette) {
            TextButton(onClick = { state.sheet = null }) { Text("Hotovo", color = palette.accent, fontWeight = FontWeight.SemiBold) }
        }
        SectionLabel("Vzhled", palette)
        Row(Modifier.padding(horizontal = 14.dp).fillMaxWidth().clip(RoundedCornerShape(16.dp)).background(palette.fill).padding(4.dp)) {
            for ((value, title) in listOf("dark" to "Tmavý", "light" to "Světlý", "system" to "Podle systému")) {
                val selected = store.appearance == value
                Box(
                    Modifier.weight(1f).height(36.dp).clip(RoundedCornerShape(12.dp)).background(if (selected) palette.strongFill else Color.Transparent)
                        .clickable { store.updateAppearance(value) },
                    contentAlignment = Alignment.Center,
                ) { Text(title, color = palette.foreground, fontSize = 14.sp, fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal) }
            }
        }
        if (session != null) {
            SectionLabel("Barva relace ${session.displayTitle}", palette)
            Column(Modifier.padding(horizontal = 14.dp).clip(RoundedCornerShape(18.dp)).background(palette.fill).padding(vertical = 10.dp)) {
                for (row in Tone.all.chunked(4)) {
                    Row(Modifier.fillMaxWidth().padding(vertical = 6.dp), horizontalArrangement = Arrangement.SpaceEvenly) {
                        for (tone in row) {
                            Column(Modifier.width(70.dp).clickable { session.setTone(tone) }, horizontalAlignment = Alignment.CenterHorizontally) {
                                Box(Modifier.border(if (tone == session.tone) 2.dp else 0.dp, tone.accent(state.dark), RoundedCornerShape(17.dp)).padding(4.dp)) {
                                    SessionTile(SessionItem(tone.name, tone, Indicator.IDLE, false, if (tone == session.tone) "✓" else null), 44.dp, palette)
                                }
                                Text(tone.name, color = if (tone == session.tone) palette.foreground else palette.secondary, fontSize = 12.sp)
                            }
                        }
                    }
                }
            }
        }
        SectionLabel("Rozbitý displej", palette)
        Column(Modifier.padding(horizontal = 14.dp).clip(RoundedCornerShape(18.dp)).background(palette.fill)) {
            SettingSwitch("Levý horní roh nechat prázdný", store.deadZoneEnabled, palette) { store.setDeadZone(it) }
            if (store.deadZoneEnabled) {
                Row(Modifier.fillMaxWidth().clickable { state.sheet = null; state.deadZoneEditor = true }.padding(horizontal = 16.dp, vertical = 14.dp)) {
                    Text("Vyznačit rozbité místo", color = palette.accent, fontSize = 16.sp, modifier = Modifier.weight(1f))
                    Icon(Icons.AutoMirrored.Rounded.ArrowForward, null, tint = palette.tertiary, modifier = Modifier.size(18.dp))
                }
            }
        }
        Text("V rohu nebudou žádná tlačítka a okna zespodu do něj nesahají. Terminál jde normálně až nahoru, co v rohu není vidět, stačí odrolovat.", color = palette.tertiary, fontSize = 13.sp,
            modifier = Modifier.padding(horizontal = 22.dp, vertical = 6.dp))
        SectionLabel("Terminál", palette)
        Column(Modifier.padding(horizontal = 14.dp).clip(RoundedCornerShape(18.dp)).background(palette.fill).padding(16.dp)) {
            Row {
                Text("Velikost písma", color = palette.foreground, fontSize = 16.sp, modifier = Modifier.weight(1f))
                Text("${store.fontSize.roundToInt()} b", color = palette.secondary, fontSize = 16.sp)
            }
            Slider(store.fontSize, { store.updateFontSize(it.roundToInt().toFloat()) }, valueRange = Store.MIN_FONT..Store.MAX_FONT,
                colors = SliderDefaults.colors(thumbColor = palette.accentFill, activeTrackColor = palette.accentFill, inactiveTrackColor = palette.strongFill))
            Text("Písmo jde měnit i přímo v terminálu roztažením nebo stažením dvěma prsty.", color = palette.tertiary, fontSize = 13.sp)
        }
        SectionLabel("Ovládání", palette)
        Column(Modifier.padding(horizontal = 14.dp).clip(RoundedCornerShape(18.dp)).background(palette.fill)) {
            SettingSwitch("Hmatová odezva", store.haptics, palette) { store.updateHaptics(it) }
            Row(Modifier.fillMaxWidth().clickable { state.sheet = Sheet.GESTURES }.padding(horizontal = 16.dp, vertical = 14.dp)) {
                Text("Všechna gesta", color = palette.accent, fontSize = 16.sp, modifier = Modifier.weight(1f))
                Icon(Icons.AutoMirrored.Rounded.ArrowForward, null, tint = palette.tertiary, modifier = Modifier.size(18.dp))
            }
        }
        SectionLabel("Připojení", palette)
        Column(Modifier.padding(horizontal = 14.dp).clip(RoundedCornerShape(18.dp)).background(palette.fill).padding(16.dp)) {
            Text(state.config?.name ?: "Mac", color = palette.foreground, fontSize = 16.sp, fontWeight = FontWeight.SemiBold)
            Text(state.config?.hosts?.joinToString(", ") ?: "", color = palette.secondary, fontSize = 13.sp)
            Text("Jiný Mac nebo nové adresy: android/scripts/install-usb.sh na Macu.", color = palette.tertiary, fontSize = 13.sp, modifier = Modifier.padding(top = 6.dp))
        }
        Text("Verze ${BuildInfo.version}", color = palette.tertiary, fontSize = 13.sp, modifier = Modifier.padding(horizontal = 22.dp, vertical = 14.dp))
    }
}

@Composable
fun SettingSwitch(title: String, checked: Boolean, palette: Palette, onChange: (Boolean) -> Unit) {
    Row(Modifier.fillMaxWidth().clickable { onChange(!checked) }.padding(horizontal = 16.dp, vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(title, color = palette.foreground, fontSize = 16.sp, modifier = Modifier.weight(1f))
        Switch(checked, onChange, colors = SwitchDefaults.colors(checkedTrackColor = palette.accentFill, checkedThumbColor = Color.White))
    }
}

// MARK: - Gesta

@Composable
fun Gestures(state: AppState) {
    val palette = state.palette()
    val groups = listOf(
        "Relace" to listOf(
            "Tah do strany po spodní liště" to "Další nebo předchozí relace, obrazovka jede s prstem.",
            "Tah nahoru po spodní liště nebo klepnutí" to "Přehled všech relací.",
            "Podržení spodní lišty" to "Přejmenovat, barva, restartovat, zavřít.",
            "V přehledu tah doleva" to "Zavřít relaci.",
            "V přehledu tah doprava" to "Přejmenovat relaci.",
        ),
        "Terminál" to listOf(
            "Klepnutí" to "Klávesnice.",
            "Tah dolů po liště kláves" to "Schovat klávesnici.",
            "Roztažení a stažení dvěma prsty" to "Velikost písma.",
            "Podržení textu" to "Výběr a kopírování.",
        ),
        "Ovládání" to listOf(
            "Podržení Napsat" to "Akce a Claude.",
            "Tah po přepínači Čtení a Terminál" to "Přepne zobrazení konverzace.",
            "Podržení šipky na liště kláves" to "Opakuje se.",
            "Bublina dole" to "Klepnutím do relace, tahem dolů pryč.",
        ),
    )
    Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(bottom = 24.dp)) {
        SheetTitle("Gesta", null, palette) {
            TextButton(onClick = { state.sheet = null }) { Text("Hotovo", color = palette.accent, fontWeight = FontWeight.SemiBold) }
        }
        for ((group, items) in groups) {
            SectionLabel(group, palette)
            Column(Modifier.padding(horizontal = 14.dp).clip(RoundedCornerShape(18.dp)).background(palette.fill)) {
                for ((title, detail) in items) {
                    Column(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 10.dp)) {
                        Text(title, color = palette.foreground, fontSize = 16.sp, fontWeight = FontWeight.SemiBold)
                        Text(detail, color = palette.secondary, fontSize = 14.sp)
                    }
                }
            }
        }
    }
}

// MARK: - Rozbitý roh

/** Vyznačení rozbitého rohu: obdélník od levého horního rohu, za kolečko se táhne. */
@Composable
fun DeadZoneEditor(state: AppState) {
    val store = state.store
    val palette = state.palette()
    val density = LocalDensity.current
    BackHandler { state.deadZoneEditor = false }
    BoxWithConstraints(Modifier.fillMaxSize().clickable(interactionSource = remember { MutableInteractionSource() }, indication = null) {}) {
        val width = maxWidth.value
        var zoneW by remember { mutableFloatStateOf(width * store.deadZoneWidth) }
        var zoneH by remember { mutableFloatStateOf(store.deadZoneHeight) }
        AtmosphereBackground(palette.tone, null, 0f, state.dark)
        Box(Modifier.size(zoneW.dp, zoneH.dp).background(Status.offline.copy(alpha = 0.18f)).border(2.dp, Status.offline.copy(alpha = 0.9f)))
        Box(
            Modifier.offset((zoneW - 26f).dp, (zoneH - 26f).dp).size(52.dp).glass(palette, CircleShape, palette.glassThick)
                .pointerInput(Unit) {
                    detectDragGestures { change, amount ->
                        change.consume()
                        zoneW = (zoneW + amount.x / density.density).coerceIn(60f, width - 40f)
                        zoneH = (zoneH + amount.y / density.density).coerceIn(60f, maxHeight.value * 0.6f)
                    }
                },
            contentAlignment = Alignment.Center,
        ) { Icon(Icons.Rounded.OpenWith, "Velikost rozbitého rohu", tint = palette.foreground) }
        Column(Modifier.align(Alignment.BottomCenter).padding(horizontal = 24.dp).padding(bottom = 32.dp + with(density) { WindowInsets.navigationBars.getBottom(this).toDp() })) {
            Text("Rozbitý roh", color = palette.foreground, fontSize = 30.sp, fontWeight = FontWeight.Bold)
            Text("Táhni kolečkem, dokud červená plocha nepřekryje rozbité místo. Nebudou tam žádná tlačítka a horní okraj oken zůstane pod ním.",
                color = palette.secondary, fontSize = 16.sp, modifier = Modifier.padding(top = 8.dp, bottom = 24.dp))
            Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                Box(Modifier.weight(1f).height(52.dp).clip(CircleShape).background(palette.strongFill).clickable {
                    zoneW = width * 0.5f
                    zoneH = 116f
                }, contentAlignment = Alignment.Center) { Text("Výchozí", color = palette.foreground, fontSize = 16.sp, fontWeight = FontWeight.SemiBold) }
                Box(Modifier.weight(1f).height(52.dp).clip(CircleShape).background(palette.accentFill).clickable {
                    store.setDeadZone(true, zoneW / width, zoneH)
                    state.deadZoneEditor = false
                }, contentAlignment = Alignment.Center) { Text("Hotovo", color = Color.White, fontSize = 16.sp, fontWeight = FontWeight.SemiBold) }
            }
        }
    }
}

// MARK: - Dialogy

@Composable
fun Dialogs(state: AppState) {
    val palette = state.palette()
    state.renaming?.let { session ->
        var name by remember(session) { mutableStateOf(session.name ?: "") }
        AlertDialog(
            onDismissRequest = { state.renaming = null },
            containerColor = palette.sheet,
            title = { Text("Název relace", color = palette.foreground) },
            text = {
                Column {
                    Text("Prázdný název: automaticky podle složky a příkazu.", color = palette.secondary, fontSize = 14.sp)
                    Spacer(Modifier.height(10.dp))
                    TextField(name, { name = it }, singleLine = true, placeholder = { Text(session.displayTitle) },
                        colors = TextFieldDefaults.colors(focusedContainerColor = palette.fill, unfocusedContainerColor = palette.fill,
                            focusedTextColor = palette.foreground, unfocusedTextColor = palette.foreground, cursorColor = palette.accent,
                            focusedIndicatorColor = palette.accent))
                }
            },
            confirmButton = { TextButton({ session.rename(name); state.renaming = null }) { Text("Uložit", color = palette.accent) } },
            dismissButton = { TextButton({ state.renaming = null }) { Text("Zrušit", color = palette.secondary) } },
        )
    }
    state.confirmClose?.let { session ->
        val what = if (session.isClaude) "Claude" else session.runningCommand?.let(MMSession::commandName) ?: "příkaz"
        AlertDialog(
            onDismissRequest = { state.confirmClose = null },
            containerColor = palette.sheet,
            title = { Text("Zavřít relaci ${session.displayTitle}?", color = palette.foreground) },
            text = { Text("Běží v ní $what. Na Macu se ukončí taky.", color = palette.secondary) },
            confirmButton = { TextButton({ state.confirmClose = null; state.close(session) }) { Text("Zavřít", color = Status.offline) } },
            dismissButton = { TextButton({ state.confirmClose = null }) { Text("Zrušit", color = palette.secondary) } },
        )
    }
    state.confirmRestart?.let { session ->
        AlertDialog(
            onDismissRequest = { state.confirmRestart = null },
            containerColor = palette.sheet,
            title = { Text("Restartovat shell?", color = palette.foreground) },
            text = { Text("Ukončí se, co v relaci běží, a otevře se čistý shell.", color = palette.secondary) },
            confirmButton = { TextButton({ state.confirmRestart = null; state.restart(session) }) { Text("Restartovat", color = Status.offline) } },
            dismissButton = { TextButton({ state.confirmRestart = null }) { Text("Zrušit", color = palette.secondary) } },
        )
    }
    state.pendingSetup?.let { config ->
        AlertDialog(
            onDismissRequest = { state.pendingSetup = null },
            containerColor = palette.sheet,
            title = { Text("Propojit s Macem ${config.name}?", color = palette.foreground) },
            text = { Text("Aplikace dostala nový klíč a adresy Macu. Otevřené relace se zavřou (na Macu poběží dál).", color = palette.secondary) },
            confirmButton = { TextButton({ state.applySetup(config) }) { Text("Propojit", color = palette.accent) } },
            dismissButton = { TextButton({ state.pendingSetup = null }) { Text("Zrušit", color = palette.secondary) } },
        )
    }
}
