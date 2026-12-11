@file:OptIn(androidx.compose.foundation.ExperimentalFoundationApi::class)

package com.abrovagroup.mmcli

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Typeface
import android.view.HapticFeedbackConstants
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.Surface
import android.view.View
import android.view.inputmethod.InputMethodManager
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.spring
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.gestures.Orientation
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.detectVerticalDragGestures
import androidx.compose.foundation.gestures.draggable
import androidx.compose.foundation.gestures.rememberDraggableState
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.ime
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBars
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Edit
import androidx.compose.material.icons.rounded.Keyboard
import androidx.compose.material.icons.rounded.KeyboardHide
import androidx.compose.material.icons.rounded.Stop
import androidx.compose.material.icons.rounded.ChatBubbleOutline
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.RoundRect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Outline
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import com.termux.terminal.TerminalColors
import com.termux.terminal.TerminalSession
import com.termux.terminal.TextStyle
import com.termux.view.TerminalView
import com.termux.view.TerminalViewClient
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import java.util.Properties
import kotlin.math.floor

// MARK: - Atmosféra

/** Měkká světla tónu jako pozadí v Mailu; [blend] prolíná do tónu [next] (tah mezi relacemi). */
@Composable
fun AtmosphereBackground(tone: Tone, next: Tone?, blend: Float, dark: Boolean, modifier: Modifier = Modifier) {
    Canvas(modifier.fillMaxSize()) {
        fun paint(atmosphere: Atmosphere, alpha: Float) {
            drawRect(Color(atmosphere.base), alpha = alpha)
            val longest = maxOf(size.width, size.height)
            for (light in atmosphere.lights) {
                val color = Color(light.color)
                val center = Offset(light.x * size.width, light.y * size.height)
                val radius = light.radius * longest
                drawCircle(
                    brush = Brush.radialGradient(
                        0f to color.copy(alpha = light.strength * alpha),
                        0.3f to color.copy(alpha = light.strength * 0.78f * alpha),
                        0.62f to color.copy(alpha = light.strength * 0.3f * alpha),
                        1f to color.copy(alpha = 0f),
                        center = center, radius = radius,
                    ),
                    radius = radius, center = center,
                    blendMode = if (dark) BlendMode.Screen else BlendMode.SrcOver,
                )
            }
        }
        paint(tone.atmosphere(dark), 1f)
        if (next != null && blend > 0.01f) paint(next.atmosphere(dark), blend.coerceIn(0f, 1f))
        // Dole lehce ztmavit (zesvětlit), jako v Mailu.
        drawRect(Brush.verticalGradient(0.55f to Color.Transparent, 1f to if (dark) Color(0x57000000) else Color(0x2EFFFFFF)))
    }
}

// MARK: - Rozbitý roh

/** Roh v dp pro velikost okna a otočení displeje; null, když je vypnutý. */
fun deadZone(store: Store, width: Float, height: Float, rotation: Int): Rect? {
    if (!store.deadZoneEnabled) return null
    val portraitWidth = minOf(width, height)
    val zoneW = portraitWidth * store.deadZoneWidth
    val zoneH = store.deadZoneHeight
    return when (rotation) {
        // Horní hrana telefonu vlevo: roh vlevo dole.
        Surface.ROTATION_90 -> Rect(0f, height - zoneW, zoneH, height)
        // Horní hrana telefonu vpravo: roh vpravo nahoře.
        Surface.ROTATION_270 -> Rect(width - zoneH, 0f, width, zoneW)
        else -> Rect(0f, 0f, zoneW, zoneH)
    }
}

/** Zaoblený obdélník s výřezem vlevo nahoře (tvar L), výřez obchází rozbitý roh. */
class NotchShape(private val notch: Size, private val radius: Dp, private val inner: Dp) : Shape {
    override fun createOutline(size: Size, layoutDirection: LayoutDirection, density: Density): Outline {
        val r = with(density) { radius.toPx() }
        val ri = with(density) { inner.toPx() }
        val nw = with(density) { notch.width.dp.toPx() }
        val nh = with(density) { notch.height.dp.toPx() }
        if (nw <= 0f || nh <= 0f || nw > size.width - 2 * r || nh > size.height - 2 * r) {
            return Outline.Rounded(RoundRect(0f, 0f, size.width, size.height, CornerRadius(r, r)))
        }
        return Outline.Generic(lShape(size, nw, nh, r, ri))
    }

    companion object {
        fun lShape(size: Size, nw: Float, nh: Float, r: Float, ri: Float): Path {
            val rTop = minOf(r, nh / 2)
            val rLeft = minOf(r, nw / 2)
            val rIn = minOf(ri, nh / 2, nw / 2)
            return Path().apply {
                moveTo(nw + rTop, 0f)
                lineTo(size.width - r, 0f)
                arcTo(Rect(size.width - 2 * r, 0f, size.width, 2 * r), -90f, 90f, false)
                lineTo(size.width, size.height - r)
                arcTo(Rect(size.width - 2 * r, size.height - 2 * r, size.width, size.height), 0f, 90f, false)
                lineTo(r, size.height)
                arcTo(Rect(0f, size.height - 2 * r, 2 * r, size.height), 90f, 90f, false)
                lineTo(0f, nh + rLeft)
                arcTo(Rect(0f, nh, 2 * rLeft, nh + 2 * rLeft), 180f, 90f, false)
                lineTo(nw - rIn, nh)
                // Vnitřní (vydutý) roh výřezu.
                arcTo(Rect(nw - 2 * rIn, nh - 2 * rIn, nw, nh), 90f, -90f, false)
                lineTo(nw, rTop)
                arcTo(Rect(nw, 0f, nw + 2 * rTop, 2 * rTop), 180f, 90f, false)
                close()
            }
        }
    }
}

// MARK: - Hlavní obrazovka

@OptIn(ExperimentalFoundationApi::class)
@Composable
fun MainScreen(state: AppState) {
    val store = state.store
    val view = LocalView.current
    val density = LocalDensity.current
    val scope = rememberCoroutineScope()
    val dark = state.dark
    val sessions = state.sessions
    val current = state.current ?: return
    val palette = Palette(current.tone, dark)

    val pager = rememberPagerState(initialPage = state.selected) { sessions.size }
    // Výběr z přehledu nebo z bubliny → stránka; usazená stránka → výběr.
    LaunchedEffect(state.selected, sessions.size) {
        if (pager.currentPage != state.selected && state.selected in sessions.indices) pager.animateScrollToPage(state.selected)
    }
    LaunchedEffect(pager) {
        snapshotFlow { pager.settledPage }.collect { page ->
            if (page in state.sessions.indices && page != state.selected) {
                val keyboard = isImeVisible(view)
                state.select(page)
                if (keyboard) state.requestKeyboard()
            }
        }
    }
    LaunchedEffect(state.keyboardRequest) {
        if (state.keyboardRequest == 0) return@LaunchedEffect
        delay(60)
        state.current?.view?.let { showKeyboard(it) }
    }

    val position = pager.currentPage + pager.currentPageOffsetFraction
    val base = floor(position).toInt().coerceIn(0, maxOf(0, sessions.size - 1))
    val nextTone = sessions.getOrNull(base + 1)?.tone
    AtmosphereBackground(sessions.getOrNull(base)?.tone ?: current.tone, nextTone, position - base, dark)

    BoxWithConstraints(Modifier.fillMaxSize()) {
        val widthDp = maxWidth.value
        val heightDp = maxHeight.value
        val rotation = view.display?.rotation ?: Surface.ROTATION_0
        val zone = deadZone(store, widthDp, heightDp, rotation)
        val statusTop = with(density) { WindowInsets.statusBars.getTop(this).toDp() }
        val navBottom = with(density) { WindowInsets.navigationBars.getBottom(this).toDp() }
        val imeBottom = with(density) { WindowInsets.ime.getBottom(this).toDp() }
        val imeVisible = imeBottom > navBottom + 40.dp
        val quickActions = quickActions(state, current)
        val showQuick = quickActions.isNotEmpty() && !imeVisible

        // Sklo: nahoře pod stavovým řádkem, dole nad lištou (nebo nad lištou kláves a klávesnicí).
        var paneLeft = 8.dp
        var paneRight = 8.dp
        var barLeft = 12.dp
        val paneTop = statusTop + 4.dp
        val paneBottom = if (imeVisible) imeBottom + KEY_BAR_HEIGHT + 4.dp
        else navBottom + 6.dp + BAR_HEIGHT + 10.dp + if (showQuick) 50.dp else 0.dp
        var notch = Size.Zero
        if (zone != null) {
            when {
                zone.top <= 0f && zone.left <= 0f && rotation == Surface.ROTATION_0 ->
                    notch = Size(zone.right + 8f - paneLeft.value, zone.bottom + 8f - paneTop.value)
                zone.top <= 0f -> paneRight = (widthDp - zone.left + 8f).dp
                zone.left <= 0f -> { paneLeft = (zone.right + 8f).dp; barLeft = (zone.right + 12f).dp }
            }
        }
        val contentNotch = if (notch == Size.Zero) Size.Zero else Size(notch.width - 8f + 6f, notch.height - 10f + 6f)

        // Sklo s terminálem.
        Box(
            Modifier
                .padding(start = paneLeft, end = paneRight, top = paneTop, bottom = paneBottom)
                .fillMaxSize()
                .drawBehind {
                    val shape = NotchShape(notch, 26.dp, 18.dp).createOutline(size, layoutDirection, this)
                    val path = (shape as? Outline.Generic)?.path ?: Path().apply { addRoundRect((shape as Outline.Rounded).roundRect) }
                    drawPath(path, palette.paneTint)
                    drawPath(path, Brush.linearGradient(
                        0f to palette.rimHigh, 0.3f to Color.Transparent, 0.72f to Color.Transparent, 1f to palette.rimLow,
                        start = Offset(size.width * 0.1f, 0f), end = Offset(size.width * 0.9f, size.height),
                    ), style = Stroke(1.dp.toPx()))
                },
        ) {
            Box(
                Modifier
                    .padding(start = 8.dp, top = 10.dp, end = 6.dp, bottom = 6.dp)
                    .fillMaxSize()
                    .graphicsLayer { shape = NotchShape(contentNotch, 18.dp, 12.dp); clip = true },
            ) {
                HorizontalPager(
                    state = pager,
                    userScrollEnabled = false,
                    beyondViewportPageCount = 1,
                    pageSpacing = 28.dp,
                    key = { index -> sessions.getOrNull(index)?.terminal?.mHandle ?: index },
                    modifier = Modifier.fillMaxSize(),
                ) { page ->
                    val session = sessions.getOrNull(page) ?: return@HorizontalPager
                    val pagePalette = Palette(session.tone, dark)
                    if (session.readsScreen) {
                        ReaderView(session, pagePalette, session.readingAgent ?: "Výstup", store.fontSize, contentNotch.height.dp)
                    } else {
                        TerminalPage(state, session, pagePalette)
                    }
                }
            }
        }

        // Stav spojení: jen když vybraná relace není připojená (vedle rohu, nebo nahoře na skle).
        ConnectionStatus(current, palette, Modifier
            .align(Alignment.TopEnd)
            .padding(top = if (notch != Size.Zero) statusTop + 8.dp else paneTop + 12.dp, end = paneRight + 10.dp)
            .widthIn(max = if (zone != null && notch != Size.Zero) (widthDp - zone.right - 24f).dp else 320.dp))

        // Dole: rychlé odpovědi a lišta relace, nebo lišta kláves nad klávesnicí.
        if (!imeVisible) {
            Column(
                Modifier.align(Alignment.BottomCenter).padding(start = barLeft, end = 12.dp, bottom = navBottom + 6.dp),
                verticalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                AnimatedVisibility(showQuick, enter = fadeIn() + slideInVertically { it / 2 }, exit = fadeOut() + slideOutVertically { it / 2 }) {
                    QuickActionsRow(quickActions, palette)
                }
                SessionBar(state, current, palette, onSwipe = { delta -> pager.dispatchRawDelta(-delta) }, onSwipeEnd = { velocity ->
                    scope.launch {
                        val fraction = pager.currentPageOffsetFraction
                        val target = when {
                            velocity < -600 -> pager.currentPage + if (fraction >= 0) 1 else 0
                            velocity > 600 -> pager.currentPage - if (fraction <= 0) 1 else 0
                            fraction > 0.33f -> pager.currentPage + 1
                            fraction < -0.33f -> pager.currentPage - 1
                            else -> pager.currentPage
                        }.coerceIn(0, sessions.size - 1)
                        if (target != pager.currentPage) view.performHapticFeedback(HapticFeedbackConstants.CLOCK_TICK)
                        pager.animateScrollToPage(target, animationSpec = spring(dampingRatio = 0.9f, stiffness = 500f))
                    }
                })
            }
        } else {
            KeyBar(state, current, palette, Modifier.align(Alignment.BottomCenter).padding(bottom = imeBottom))
        }

        ToastHost(state, palette, Modifier.align(Alignment.BottomCenter).padding(
            start = 12.dp, end = 12.dp,
            bottom = if (imeVisible) imeBottom + KEY_BAR_HEIGHT + 10.dp else navBottom + 6.dp + BAR_HEIGHT + 12.dp + if (showQuick) 50.dp else 0.dp,
        ))
    }
}

val BAR_HEIGHT = 58.dp
val KEY_BAR_HEIGHT = 54.dp

fun isImeVisible(view: View): Boolean =
    androidx.core.view.ViewCompat.getRootWindowInsets(view)?.isVisible(androidx.core.view.WindowInsetsCompat.Type.ime()) == true

fun showKeyboard(view: View) {
    view.requestFocus()
    val imm = view.context.getSystemService(Context.INPUT_METHOD_SERVICE) as InputMethodManager
    imm.showSoftInput(view, InputMethodManager.SHOW_IMPLICIT)
}

fun hideKeyboard(view: View) {
    val imm = view.context.getSystemService(Context.INPUT_METHOD_SERVICE) as InputMethodManager
    imm.hideSoftInputFromWindow(view.windowToken, 0)
}

// MARK: - Terminál

/** Barvy terminálu pro vzhled (sdílené všemi relacemi), kurzor v barvě relace. */
fun applyTerminalColors(session: MMSession, palette: Palette) {
    val properties = Properties().apply {
        setProperty("foreground", hex(palette.foreground))
        // Výchozí podklad se nekreslí (sklo prosvítá); neprůhledný je kvůli inverznímu textu.
        setProperty("background", hex(palette.background))
        setProperty("cursor", hex(palette.accent))
        palette.ansi.forEachIndexed { index, color -> setProperty("color$index", hex(Color(color))) }
    }
    TerminalColors.COLOR_SCHEME.updateWith(properties)
    session.terminal.emulator?.mColors?.reset()
    session.terminal.emulator?.mColors?.mCurrentColors?.set(TextStyle.COLOR_INDEX_CURSOR, palette.accent.toArgb())
    session.view?.invalidate()
}

private fun hex(color: Color) = "#%06X".format(color.toArgb() and 0xFFFFFF)

@SuppressLint("ClickableViewAccessibility")
@Composable
fun TerminalPage(state: AppState, session: MMSession, palette: Palette) {
    val store = state.store
    val density = LocalDensity.current
    val fontPx = with(density) { store.fontSize.sp.toPx() }.toInt()
    AndroidView(
        modifier = Modifier.fillMaxSize(),
        factory = { context ->
            TerminalView(context, null).apply {
                setTerminalViewClient(TerminalClient(state, session, this))
                // Velikost nejdřív: vytvoří vykreslovač, typ písma ho potřebuje.
                setTextSize(fontPx)
                setTypeface(Typeface.MONOSPACE)
                isFocusable = true
                isFocusableInTouchMode = true
                setBackgroundColor(android.graphics.Color.TRANSPARENT)
                session.view = this
                attachSession(session.terminal)
                applyTerminalColors(session, palette)
            }
        },
        update = { view ->
            session.view = view
            view.setTextSize(fontPx)
            applyTerminalColors(session, palette)
        },
        onRelease = { view -> if (session.view === view) session.view = null },
    )
}

/** Klávesnice, gesta a písmo terminálu (rozhraní knihovny z Termuxu). */
class TerminalClient(private val state: AppState, private val session: MMSession, private val view: TerminalView) : TerminalViewClient {
    override fun onScale(scale: Float): Float {
        // Roztažení a stažení dvěma prsty mění písmo po kroku.
        if (scale < 0.9f || scale > 1.1f) {
            state.store.updateFontSize(state.store.fontSize + if (scale > 1f) 1f else -1f)
            view.performHapticFeedback(HapticFeedbackConstants.CLOCK_TICK)
            return 1f
        }
        return scale
    }

    override fun onSingleTapUp(e: MotionEvent?) = showKeyboard(view)
    override fun shouldBackButtonBeMappedToEscape() = false
    override fun shouldEnforceCharBasedInput() = true
    override fun shouldUseCtrlSpaceWorkaround() = false
    override fun isTerminalViewSelected() = true
    override fun copyModeChanged(copyMode: Boolean) = Unit
    override fun onKeyDown(keyCode: Int, e: KeyEvent?, session: TerminalSession?) = false
    override fun onKeyUp(keyCode: Int, e: KeyEvent?) = false
    override fun onLongPress(event: MotionEvent?) = false

    override fun readControlKey(): Boolean {
        val armed = state.ctrlArmed
        if (armed) state.ctrlArmed = false
        return armed
    }

    override fun readAltKey(): Boolean {
        val armed = state.altArmed
        if (armed) state.altArmed = false
        return armed
    }

    override fun readShiftKey() = false
    override fun readFnKey() = false
    override fun onCodePoint(codePoint: Int, ctrlDown: Boolean, session: TerminalSession?) = false
    override fun onEmulatorSet() = applyTerminalColors(this.session, state.palette(this.session))
    override fun logError(tag: String?, message: String?) = Unit
    override fun logWarn(tag: String?, message: String?) = Unit
    override fun logInfo(tag: String?, message: String?) = Unit
    override fun logDebug(tag: String?, message: String?) = Unit
    override fun logVerbose(tag: String?, message: String?) = Unit
    override fun logStackTraceWithMessage(tag: String?, message: String?, e: Exception?) = Unit
    override fun logStackTrace(tag: String?, e: Exception?) = Unit
}

// MARK: - Spodní lišta

@OptIn(ExperimentalFoundationApi::class)
@Composable
fun SessionBar(state: AppState, session: MMSession, palette: Palette, onSwipe: (Float) -> Unit, onSwipeEnd: (Float) -> Unit) {
    val view = LocalView.current
    var actions by remember { mutableStateOf(false) }
    var menu by remember { mutableStateOf(false) }
    Row(Modifier.fillMaxWidth().height(BAR_HEIGHT), verticalAlignment = Alignment.CenterVertically) {
        if (session.hasReadingMode) {
            ModeSwitch(session.readsScreen, palette, onRead = {
                if (!session.readsScreen) { session.setReading(true); hideKeyboard(view) }
            }, onTerminal = { state.requestKeyboard() })
        } else {
            GlassCircle(palette, onClick = { state.requestKeyboard() }) {
                Icon(Icons.Rounded.Keyboard, "Klávesnice", tint = palette.foreground)
            }
        }
        Spacer(Modifier.width(8.dp))

        // Bublina relace: tah do strany přepíná relace, nahoru nebo klepnutí přehled, podržení nabídka.
        Box(Modifier.weight(1f)) {
            val dragging = rememberDraggableState { delta -> onSwipe(delta) }
            Row(
                Modifier
                    .fillMaxWidth()
                    .height(BAR_HEIGHT)
                    .glass(palette, RoundedCornerShape(29.dp))
                    .draggable(dragging, Orientation.Horizontal, onDragStopped = { velocity -> onSwipeEnd(velocity) })
                    .pointerInput(Unit) {
                        var total = 0f
                        detectVerticalDragGestures(onDragStart = { total = 0f }, onDragEnd = {
                            if (total < -24f) { view.performHapticFeedback(HapticFeedbackConstants.VIRTUAL_KEY); state.sheet = Sheet.OVERVIEW }
                        }) { _, amount -> total += amount }
                    }
                    .combinedClickable(
                        interactionSource = remember { MutableInteractionSource() }, indication = null,
                        onClick = { view.performHapticFeedback(HapticFeedbackConstants.VIRTUAL_KEY); state.sheet = Sheet.OVERVIEW },
                        onLongClick = { view.performHapticFeedback(HapticFeedbackConstants.LONG_PRESS); menu = true },
                    )
                    .padding(horizontal = 12.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                SessionTile(session.item(), 34.dp, palette)
                Spacer(Modifier.width(10.dp))
                Column(Modifier.weight(1f)) {
                    Text(session.displayTitle, color = palette.foreground, fontSize = 15.sp, fontWeight = FontWeight.SemiBold,
                        maxLines = 1, overflow = TextOverflow.Ellipsis)
                    val subtitle = subtitle(session)
                    if (subtitle.isNotEmpty()) Text(subtitle, color = palette.secondary, fontSize = 12.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                }
                PageDots(state.sessions.size, state.selected, palette)
            }
            SessionMenu(state, session, menu) { menu = false }
        }
        Spacer(Modifier.width(8.dp))

        // Napsat (podržení: akce a Claude).
        Box {
            Box(
                Modifier
                    .size(52.dp)
                    .clip(CircleShape)
                    .background(palette.accentFill)
                    .combinedClickable(
                        onClick = { view.performHapticFeedback(HapticFeedbackConstants.VIRTUAL_KEY); state.sheet = Sheet.COMPOSER },
                        onLongClick = { view.performHapticFeedback(HapticFeedbackConstants.LONG_PRESS); actions = true },
                    ),
                contentAlignment = Alignment.Center,
            ) { Icon(Icons.Rounded.Edit, "Napsat zprávu", tint = Color.White) }
            ActionsMenu(state, session, actions) { actions = false }
        }
    }
}

fun Modifier.glass(palette: Palette, shape: Shape, color: Color = palette.glass): Modifier = this
    .clip(shape)
    .background(color)
    .border(1.dp, Brush.linearGradient(0f to palette.rimHigh, 0.35f to Color.Transparent, 1f to palette.rimLow), shape)

@Composable
fun GlassCircle(palette: Palette, size: Dp = 52.dp, onClick: () -> Unit, content: @Composable () -> Unit) {
    val view = LocalView.current
    Box(
        Modifier.size(size).glass(palette, CircleShape)
            .combinedClickable(onClick = { view.performHapticFeedback(HapticFeedbackConstants.VIRTUAL_KEY); onClick() }),
        contentAlignment = Alignment.Center,
    ) { content() }
}

@Composable
fun ModeSwitch(reading: Boolean, palette: Palette, onRead: () -> Unit, onTerminal: () -> Unit) {
    val view = LocalView.current
    val knob by animateFloatAsState(if (reading) 0f else 1f, spring(dampingRatio = 0.78f), label = "knob")
    Box(
        Modifier.width(100.dp).height(52.dp).glass(palette, RoundedCornerShape(26.dp))
            .pointerInput(reading) {
                var total = 0f
                detectHorizontalDragGestures(onDragStart = { total = 0f }, onDragEnd = {
                    if (total > 12f && reading) onTerminal()
                    if (total < -12f && !reading) onRead()
                }) { _, amount -> total += amount }
            },
    ) {
        Box(Modifier.offset(x = 5.dp + 45.dp * knob, y = 5.dp).size(45.dp, 42.dp).clip(RoundedCornerShape(21.dp)).background(palette.accentFill))
        Row(Modifier.fillMaxSize().padding(5.dp)) {
            Box(Modifier.weight(1f).fillMaxHeight().clip(RoundedCornerShape(21.dp))
                .combinedClickable(onClick = { view.performHapticFeedback(HapticFeedbackConstants.CLOCK_TICK); onRead() }),
                contentAlignment = Alignment.Center) {
                Icon(Icons.Rounded.ChatBubbleOutline, "Čtení", tint = if (reading) Color.White else palette.foreground, modifier = Modifier.size(20.dp))
            }
            Box(Modifier.weight(1f).fillMaxHeight().clip(RoundedCornerShape(21.dp))
                .combinedClickable(onClick = { view.performHapticFeedback(HapticFeedbackConstants.CLOCK_TICK); onTerminal() }),
                contentAlignment = Alignment.Center) {
                Icon(Icons.Rounded.Keyboard, "Terminál", tint = if (reading) palette.foreground else Color.White, modifier = Modifier.size(20.dp))
            }
        }
    }
}

@Composable
fun PageDots(count: Int, index: Int, palette: Palette) {
    if (count <= 1) return
    if (count > 7) {
        Text("${index + 1}/$count", color = palette.secondary, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
        return
    }
    Row(horizontalArrangement = Arrangement.spacedBy(5.dp), modifier = Modifier.padding(start = 8.dp, end = 4.dp)) {
        repeat(count) { i ->
            Box(Modifier.size(5.dp).clip(CircleShape).background(if (i == index) palette.foreground else palette.foreground.copy(alpha = 0.25f)))
        }
    }
}

/** Popis relace pro dlaždici a seznam. */
data class SessionItem(val title: String, val tone: Tone, val indicator: Indicator, val attention: Boolean, val symbol: String?) {
    val monogram: String get() = (title.firstOrNull { it.isLetterOrDigit() } ?: '~').uppercase()
}

fun MMSession.item(): SessionItem {
    val symbol = when {
        isClaude -> "✳"
        readingAgent == "Codex" -> "</>"
        displayTitle == "~" -> "⌂"
        else -> null
    }
    return SessionItem(displayTitle, tone, indicator, attention, symbol)
}

fun subtitle(session: MMSession): String {
    var place = session.cwd?.let(MMSession::displayPath) ?: ""
    if (place == session.displayTitle) place = ""
    val status = when (session.indicator) {
        Indicator.OFFLINE -> "bez spojení"
        Indicator.CONNECTING -> "připojuji…"
        Indicator.CLAUDE_WORKING -> "Claude pracuje"
        Indicator.CLAUDE_WAITING -> "čeká na odpověď"
        Indicator.RUNNING -> session.runningCommand?.let { "běží ${MMSession.commandName(it)}" }
        Indicator.CLAUDE_IDLE -> if (session.attention) "hotovo" else null
        Indicator.IDLE -> if (session.attention) "nové" else null
    }
    return listOfNotNull(place.ifEmpty { null }, status).joinToString(" · ")
}

/** Dlaždice relace jako projekt v Mailu: zaoblený čtverec se světlem, písmeno nebo značka, tečka stavu. */
@Composable
fun SessionTile(item: SessionItem, size: Dp, palette: Palette) {
    val (a, b, c) = item.tone.tile
    Box(Modifier.size(size)) {
        Box(
            Modifier.fillMaxSize().clip(RoundedCornerShape(size * 0.3f)).drawBehind {
                drawRect(Brush.radialGradient(
                    0f to Color(a), 0.48f to Color(b), 1f to Color(c),
                    center = Offset(this.size.width * 0.22f, this.size.height * 0.08f), radius = this.size.width * 1.4f,
                ))
            },
            contentAlignment = Alignment.Center,
        ) {
            Text(item.symbol ?: item.monogram, color = Color.White, fontWeight = FontWeight.SemiBold,
                fontSize = (size.value * if (item.symbol != null) 0.4f else 0.46f).sp)
        }
        val (color, _) = badge(item)
        if (color != null) {
            Box(Modifier.align(Alignment.TopEnd).offset(x = 3.dp, y = (-3).dp).size(11.dp).clip(CircleShape)
                .background(palette.background).padding(2.dp).clip(CircleShape).background(color))
        }
    }
}

fun badge(item: SessionItem): Pair<Color?, Boolean> = when (item.indicator) {
    Indicator.OFFLINE -> Status.offline to false
    Indicator.CONNECTING -> Status.pending to true
    Indicator.CLAUDE_WAITING -> Status.attention to false
    Indicator.CLAUDE_WORKING, Indicator.RUNNING -> Status.online to true
    Indicator.IDLE, Indicator.CLAUDE_IDLE -> (if (item.attention) Status.attention else null) to false
}

// MARK: - Rychlé odpovědi Claudovi

data class QuickAction(val title: String, val run: () -> Unit)

fun quickActions(state: AppState, session: MMSession): List<QuickAction> = when (session.indicator) {
    Indicator.CLAUDE_WAITING -> listOf("1", "2", "3").map { key -> QuickAction(key) { session.type(key) } } +
        QuickAction("Esc") { session.type("\u001b") } +
        (if (session.readsScreen) listOf(QuickAction("Volby") { state.requestKeyboard() }) else emptyList())
    Indicator.CLAUDE_WORKING -> listOf(QuickAction("■ Přerušit") { session.type("\u001b") })
    else -> emptyList()
}

@Composable
fun QuickActionsRow(actions: List<QuickAction>, palette: Palette) {
    val view = LocalView.current
    Row(Modifier.fillMaxWidth().height(40.dp), horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.CenterHorizontally)) {
        for (action in actions) {
            Box(
                Modifier.height(40.dp).widthIn(min = 48.dp).glass(palette, RoundedCornerShape(20.dp))
                    .combinedClickable(onClick = { view.performHapticFeedback(HapticFeedbackConstants.VIRTUAL_KEY); action.run() })
                    .padding(horizontal = 16.dp),
                contentAlignment = Alignment.Center,
            ) { Text(action.title, color = palette.foreground, fontSize = 15.sp, fontWeight = FontWeight.SemiBold) }
        }
    }
}

// MARK: - Lišta nad klávesnicí

@Composable
fun KeyBar(state: AppState, session: MMSession, palette: Palette, modifier: Modifier = Modifier) {
    val view = LocalView.current
    var actions by remember { mutableStateOf(false) }
    fun terminal() = session.view
    Row(
        modifier.fillMaxWidth().height(KEY_BAR_HEIGHT).padding(horizontal = 8.dp)
            .pointerInput(Unit) {
                var total = 0f
                detectVerticalDragGestures(onDragStart = { total = 0f }, onDragEnd = {
                    if (total > 24f) terminal()?.let(::hideKeyboard)
                }) { _, amount -> total += amount }
            },
        verticalAlignment = Alignment.CenterVertically,
    ) {
        GlassCircle(palette, 44.dp, onClick = { terminal()?.let(::hideKeyboard) }) {
            Icon(Icons.Rounded.KeyboardHide, "Skrýt klávesnici", tint = palette.foreground, modifier = Modifier.size(20.dp))
        }
        Spacer(Modifier.width(6.dp))
        Row(
            Modifier.weight(1f).height(44.dp).glass(palette, RoundedCornerShape(22.dp)).horizontalScroll(rememberScrollState()).padding(horizontal = 4.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Key("✎", palette, prominent = true) { state.sheet = Sheet.COMPOSER }
            Key("esc", palette) { session.type("\u001b") }
            Key("⇧⇥", palette) { session.type("\u001b[Z") }
            Key("↑", palette, repeats = true) { terminal()?.handleKeyCode(KeyEvent.KEYCODE_DPAD_UP, 0) }
            Key("↓", palette, repeats = true) { terminal()?.handleKeyCode(KeyEvent.KEYCODE_DPAD_DOWN, 0) }
            Key("←", palette, repeats = true) { terminal()?.handleKeyCode(KeyEvent.KEYCODE_DPAD_LEFT, 0) }
            Key("→", palette, repeats = true) { terminal()?.handleKeyCode(KeyEvent.KEYCODE_DPAD_RIGHT, 0) }
            Key("tab", palette) { session.type("\t") }
            Key("ctrl", palette, active = state.ctrlArmed) { state.ctrlArmed = !state.ctrlArmed }
            Key("alt", palette, active = state.altArmed) { state.altArmed = !state.altArmed }
            Key("^C", palette) { session.type("\u0003") }
            Key("⇧↵", palette) { session.type("\n") }
            for (symbol in listOf("/", "@", "!", "#", "~", "|", "-", "_", ":", "$", "*", "\\", "`", "\"", "'", "<", ">", "&", ";", "=", "{", "}", "[", "]", "(", ")")) {
                Key(symbol, palette) { terminal()?.inputCodePoint(symbol.codePointAt(0), false, false) ?: session.type(symbol) }
            }
            Key("home", palette) { terminal()?.handleKeyCode(KeyEvent.KEYCODE_MOVE_HOME, 0) }
            Key("end", palette) { terminal()?.handleKeyCode(KeyEvent.KEYCODE_MOVE_END, 0) }
        }
        Spacer(Modifier.width(6.dp))
        Box {
            GlassCircle(palette, 44.dp, onClick = { actions = true }) {
                Text("✳", color = palette.accent, fontSize = 20.sp, fontWeight = FontWeight.Bold)
            }
            ActionsMenu(state, session, actions) { actions = false }
        }
    }
}

@Composable
fun Key(label: String, palette: Palette, prominent: Boolean = false, active: Boolean = false, repeats: Boolean = false, action: () -> Unit) {
    val view = LocalView.current
    val scope = rememberCoroutineScope()
    val pressed = remember { Animatable(1f) }
    Box(
        Modifier
            .padding(horizontal = 1.dp)
            .height(36.dp)
            .widthIn(min = 40.dp)
            .graphicsLayer { scaleX = pressed.value; scaleY = pressed.value }
            .clip(RoundedCornerShape(12.dp))
            .background(if (active) palette.accentFill else Color.Transparent)
            .pointerInput(repeats) {
                detectTapGestures(onPress = {
                    view.performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP)
                    scope.launch { pressed.animateTo(0.9f, spring(stiffness = 2000f)) }
                    if (repeats) {
                        action()
                        val job = scope.launch {
                            delay(420)
                            while (true) { action(); delay(70) }
                        }
                        tryAwaitRelease()
                        job.cancel()
                    } else if (tryAwaitRelease()) {
                        action()
                    }
                    scope.launch { pressed.animateTo(1f, spring(dampingRatio = 0.6f)) }
                })
            }
            .padding(horizontal = 10.dp),
        contentAlignment = Alignment.Center,
    ) {
        Text(label, fontSize = 16.sp, fontWeight = FontWeight.Medium,
            color = if (active) Color.White else if (prominent) palette.accent else palette.foreground)
    }
}

// MARK: - Nabídky

@Composable
fun ActionsMenu(state: AppState, session: MMSession, expanded: Boolean, onDismiss: () -> Unit) {
    val palette = state.palette(session)
    fun item(title: String, run: () -> Unit): @Composable () -> Unit = {
        DropdownMenuItem(text = { Text(title, color = palette.foreground) }, onClick = { onDismiss(); run() })
    }
    DropdownMenu(expanded, onDismiss, containerColor = palette.sheet) {
        item("Napsat zprávu") { state.sheet = Sheet.COMPOSER }()
        HorizontalDivider(color = palette.fill)
        if (session.isClaude) {
            item("Přerušit (Esc)") { session.type("\u001b") }()
            item("Přepnout režim (⇧⇥)") { session.type("\u001b[Z") }()
            item("Upravit předchozí zprávu") {
                session.type("\u001b")
                state.later(120) { session.type("\u001b") }
            }()
        } else {
            item("Spustit Claude") { session.run("claude") }()
            item("Claude: pokračovat") { session.run("claude --continue") }()
            item("Claude: vybrat starší") { session.run("claude --resume") }()
        }
        HorizontalDivider(color = palette.fill)
        for ((command, detail) in listOf("/clear" to "nová konverzace", "/compact" to "zhustit kontext", "/context" to "zaplnění kontextu", "/model" to "změnit model", "/usage" to "využití limitů")) {
            item("$command · $detail") {
                session.type(command)
                state.later(150) { session.type("\r") }
            }()
        }
        HorizontalDivider(color = palette.fill)
        item("Znovu připojit") { state.sessions.forEach { it.connection.reconnectNow() } }()
        item("Nastavení") { state.sheet = Sheet.SETTINGS }()
    }
}

@Composable
fun SessionMenu(state: AppState, session: MMSession, expanded: Boolean, onDismiss: () -> Unit) {
    val palette = state.palette(session)
    DropdownMenu(expanded, onDismiss, containerColor = palette.sheet) {
        Text(session.cwd?.let(MMSession::displayPath) ?: session.statusLine, color = palette.secondary, fontSize = 12.sp,
            modifier = Modifier.padding(horizontal = 16.dp, vertical = 6.dp))
        DropdownMenuItem(text = { Text("Přejmenovat", color = palette.foreground) }, onClick = { onDismiss(); state.renaming = session })
        Row(Modifier.padding(horizontal = 12.dp, vertical = 6.dp), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            for (tone in Tone.all) {
                Box(
                    Modifier.size(26.dp).clip(CircleShape).background(Color(tone.tile.second))
                        .border(if (tone == session.tone) 2.dp else 0.dp, palette.foreground, CircleShape)
                        .combinedClickable(onClick = { session.setTone(tone) }),
                )
            }
        }
        DropdownMenuItem(text = { Text("Nová relace ve stejné složce", color = palette.foreground) }, enabled = session.cwd != null,
            onClick = { onDismiss(); state.addSession(directory = session.cwd) })
        DropdownMenuItem(text = { Text("Všechny relace", color = palette.foreground) }, onClick = { onDismiss(); state.sheet = Sheet.OVERVIEW })
        HorizontalDivider(color = palette.fill)
        DropdownMenuItem(text = { Text("Restartovat shell", color = palette.foreground) }, onClick = { onDismiss(); state.confirmRestart = session })
        DropdownMenuItem(text = { Text("Zavřít relaci", color = Status.offline) }, onClick = { onDismiss(); state.requestClose(session) })
    }
}

// MARK: - Stav spojení, bubliny

@Composable
fun ConnectionStatus(session: MMSession, palette: Palette, modifier: Modifier) {
    val sessionState = session.state
    var show by remember(session) { mutableStateOf(false) }
    LaunchedEffect(sessionState is Connection.State.Connected, session) {
        show = false
        if (sessionState !is Connection.State.Connected) {
            delay(1200)
            show = true
        }
    }
    val visible = show && sessionState !is Connection.State.Connected
    AnimatedVisibility(visible, modifier, enter = fadeIn() + slideInVertically { -it / 2 }, exit = fadeOut()) {
        val (text, color, actionable) = when (sessionState) {
            is Connection.State.Waiting -> Triple(sessionState.reason, Status.offline, true)
            is Connection.State.Paused -> Triple(sessionState.reason, Status.offline, true)
            else -> Triple("Připojuji k ${session.connection.config.name}…", Status.pending, false)
        }
        Row(
            Modifier.height(34.dp).glass(palette, RoundedCornerShape(17.dp), palette.sheet)
                .combinedClickable(enabled = actionable, onClick = { session.connection.reconnectNow() })
                .padding(horizontal = 14.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Box(Modifier.size(7.dp).clip(CircleShape).background(color))
            Spacer(Modifier.width(8.dp))
            Text(if (actionable) "$text · Zkusit znovu" else text, color = palette.foreground, fontSize = 13.sp,
                fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
    }
}

@Composable
fun ToastHost(state: AppState, palette: Palette, modifier: Modifier) {
    val toast = state.toast
    val view = LocalView.current
    LaunchedEffect(toast?.id) {
        if (toast == null) return@LaunchedEffect
        delay(toast.seconds * 1000)
        if (state.toast?.id == toast.id) state.toast = null
    }
    AnimatedVisibility(toast != null, modifier, enter = fadeIn() + slideInVertically { it }, exit = fadeOut() + slideOutVertically { it }) {
        val shown = toast ?: return@AnimatedVisibility
        Row(
            Modifier.fillMaxWidth().glass(palette, RoundedCornerShape(26.dp), palette.sheet)
                .pointerInput(shown.id) {
                    var total = 0f
                    detectVerticalDragGestures(onDragStart = { total = 0f }, onDragEnd = { if (total > 20f) state.toast = null }) { _, amount -> total += amount }
                }
                .combinedClickable(onClick = {
                    view.performHapticFeedback(HapticFeedbackConstants.VIRTUAL_KEY)
                    state.toast = null
                    shown.onTap?.invoke()
                })
                .padding(horizontal = 18.dp, vertical = 11.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Box(Modifier.size(9.dp).clip(CircleShape).background(shown.tint))
            Spacer(Modifier.width(12.dp))
            Column(Modifier.weight(1f)) {
                Text(shown.title, color = palette.foreground, fontSize = 15.sp, fontWeight = FontWeight.SemiBold, maxLines = 2)
                if (shown.body.isNotEmpty()) Text(shown.body, color = palette.secondary, fontSize = 13.sp, maxLines = 2, overflow = TextOverflow.Ellipsis)
            }
            shown.action?.let {
                Spacer(Modifier.width(12.dp))
                Text(it, color = palette.accent, fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
            }
        }
    }
}
