package kr.joonlab.cmuxremote

import android.content.Context
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

/**
 * 펼친 화면의 목록 | 바 | 대화 .
 *
 * - 비율은 **연속값**(목록 폭 ÷ 쓸 수 있는 폭)으로 저장한다. dp 로 저장하던 예전 방식은 펼침·자세가 바뀌면 칸 비율이 틀어졌고,
 *   목록 최소 260dp·대화 최소 320dp 에 양쪽이 금방 걸려 «몇 개 정해진 폭에만 붙는» 느낌이었다.
 * - 끄는 동안은 제한 없이 손가락을 따라간다. 놓을 때만 판정한다:
 *     왼쪽 끝 근처(목록 < FOLD_DP)  → 목록 접기(대화 전체)
 *     오른쪽 끝 근처(대화 < FULL_DP) → 목록 전체 화면(«전체 화면» 체크와 같다)
 *     그 사이                        → 그 비율 그대로(양쪽 최소 폭만 지킨다)
 *   경계를 넘는 순간 진동 한 번 + 남는 칸에 «놓으면 …» 안내.
 * - 전체 화면일 때도 오른쪽 끝에 바가 남는다 — 왼쪽으로 끌어 내리면 다시 나뉜다. 바를 탭하면 접기/펼치기(전체 화면이면 풀기).
 * - 공용 core/Split.kt 는 기록 앱도 쓰므로 건드리지 않고 관제실 앱에만 둔다.
 */
private const val FOLD_DP = 180f
private const val FULL_DP = 220f
private const val MIN_LIST = 240f
private const val MIN_REST = 300f
private val RAIL = 30.dp

class FlexPane(private val prefs: android.content.SharedPreferences) {
    var ratio by mutableFloatStateOf(prefs.getFloat("listR", 0.42f))
    var folded by mutableStateOf(prefs.getBoolean("listFolded", false))
    /** 끄는 중의 목록 폭(dp). null 이면 안 끄는 중. */
    var dragW by mutableStateOf<Float?>(null)

    fun save() { prefs.edit().putFloat("listR", ratio).putBoolean("listFolded", folded).apply() }
    fun toggleFold() { folded = !folded; save() }
}

@Composable
fun rememberFlexPane(): FlexPane {
    val ctx = LocalContext.current
    return remember { FlexPane(ctx.getSharedPreferences("ui", Context.MODE_PRIVATE)) }
}

private enum class Zone { FOLD, SPLIT, FULL }

private fun zoneOf(w: Float, avail: Float) = when {
    w < FOLD_DP -> Zone.FOLD
    avail - w < FULL_DP -> Zone.FULL
    else -> Zone.SPLIT
}

@Composable
fun FlexSplit(
    state: FlexPane,
    totalW: Dp,
    full: Boolean,
    onFull: (Boolean) -> Unit,
    railExtra: @Composable ColumnScope.() -> Unit = {},
    pane: @Composable () -> Unit,
    rest: @Composable BoxScope.() -> Unit,
) {
    val avail = (totalW - RAIL).value
    val settledW = when {
        full -> avail
        state.folded -> 0f
        else -> (state.ratio * avail).coerceIn(MIN_LIST, (avail - MIN_REST).coerceAtLeast(MIN_LIST))
    }
    val w = state.dragW ?: settledW
    val zone = if (state.dragW != null) zoneOf(w, avail) else if (full) Zone.FULL else if (state.folded) Zone.FOLD else Zone.SPLIT
    Row(Modifier.fillMaxSize()) {
        if (w > 1f) Box(Modifier.width(w.dp).fillMaxHeight()) {
            pane()
            if (state.dragW != null && zone == Zone.FOLD) DropHint("놓으면 목록을 접습니다", Modifier.align(Alignment.Center))
        }
        FlexRail(state, avail, settledW, full, onFull, zone, railExtra)
        if (avail - w > 1f) Box(Modifier.weight(1f).fillMaxHeight()) {
            if (state.dragW != null && zone == Zone.FULL) DropHint("놓으면 목록 전체 화면", Modifier.align(Alignment.Center))
            else rest()
        }
    }
}

@Composable
private fun DropHint(text: String, modifier: Modifier) {
    Text(text, color = C.onAccent, fontSize = 14.sp, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center,
        modifier = modifier.padding(12.dp).background(C.accent, RoundedCornerShape(12.dp)).padding(horizontal = 14.dp, vertical = 10.dp))
}

@Composable
private fun FlexRail(state: FlexPane, avail: Float, settledW: Float, full: Boolean, onFull: (Boolean) -> Unit, zone: Zone,
                     railExtra: @Composable ColumnScope.() -> Unit) {
    val haptic = LocalHapticFeedback.current
    val dragging = state.dragW != null
    Column(Modifier.width(RAIL).fillMaxHeight().background(if (dragging) C.accentTint else C.panel)
        .pointerInput(avail, settledW, full) {
            var last = Zone.SPLIT
            detectHorizontalDragGestures(
                onDragStart = { state.dragW = settledW; last = zoneOf(settledW, avail) },
                onDragEnd = {
                    val x = state.dragW ?: settledW
                    state.dragW = null
                    when (zoneOf(x, avail)) {
                        Zone.FOLD -> { state.folded = true; if (full) onFull(false) }
                        Zone.FULL -> { state.folded = false; if (!full) onFull(true) }
                        Zone.SPLIT -> {
                            state.folded = false
                            state.ratio = (x.coerceIn(MIN_LIST, avail - MIN_REST) / avail).coerceIn(0.1f, 0.9f)
                            if (full) onFull(false)
                        }
                    }
                    state.save()
                },
                onDragCancel = { state.dragW = null },
            ) { ch, dx ->
                ch.consume()
                val x = ((state.dragW ?: settledW) + dx / density).coerceIn(0f, avail)
                state.dragW = x
                val z = zoneOf(x, avail)
                if (z != last) { haptic.performHapticFeedback(HapticFeedbackType.LongPress); last = z }
            }
        }
        .pointerInput(full) {
            detectTapGestures(onTap = { if (full) onFull(false) else state.toggleFold() })
        },
        horizontalAlignment = Alignment.CenterHorizontally) {
        Spacer(Modifier.size(14.dp))
        Text(when (zone) { Zone.FOLD -> "›"; Zone.FULL -> "‹"; Zone.SPLIT -> "‹›" }, color = C.accent, fontSize = 18.sp,
            fontWeight = FontWeight.Bold)
        if (zone == Zone.FOLD && !dragging) railExtra()
        Spacer(Modifier.weight(1f))
        Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
            repeat(5) { Box(Modifier.size(4.dp).background(if (dragging) C.accent else C.dim.copy(alpha = .5f), CircleShape)) }
        }
        if (dragging) Text("${(state.dragW!! / avail * 100).toInt()}%", color = C.accent, fontSize = 10.sp,
            modifier = Modifier.padding(top = 6.dp))
        Spacer(Modifier.weight(1f))
    }
}
