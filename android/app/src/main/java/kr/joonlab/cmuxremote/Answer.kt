package kr.joonlab.cmuxremote

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectVerticalDragGestures
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.ScrollState
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import org.json.JSONArray
import kotlinx.coroutines.launch
import kr.joonlab.core.Lic
import kr.joonlab.core.Machine

/** 보내기가 열려 있는가. allowlist 는 테스트 surface 전용이라 폰의 실제 탭에는 늘 403 이다 → «닫힘»으로 본다. */
fun sendOpen(mode: String?) = mode == "on"

fun sendClosedReason(mode: String?) = when (mode) {
    null -> "보내기 상태를 아직 모릅니다"
    "allowlist" -> "보내기는 테스트 탭에만 열려 있습니다(CMR_SEND=allowlist)"
    else -> "보내기가 닫혀 있습니다(CMR_SEND=$mode) — 맥에서 열어야 답할 수 있습니다"
}

private val sheetShape = RoundedCornerShape(topStart = 22.dp, topEnd = 22.dp)

/**
 * 사람의 답을 기다리는 시트의 틀 — **본문은 스크롤, 버튼(footer)은 늘 바닥에 보인다**(10-24 요청: 글자를 키우거나
 * 커버 화면·가로 자세처럼 높이가 모자라면 «보내기»가 화면 밖으로 밀려 안 보였다).
 * 높이는 읽는 영역의 78% 까지 — 위쪽 대화가 조금은 남아 맥락을 볼 수 있게. 본문이 더 있으면 경계에 «아래에 더» 띠.
 */
@Composable
private fun Sheet(key: String, summary: String, page: Any? = null,
                  footer: @Composable ColumnScope.() -> Unit = {}, content: @Composable ColumnScope.() -> Unit) {
    // 손잡이를 누르거나 아래로 끌면 한 줄로 접힌다 — 긴 질문 시트가 대화를 다 가리지 않게(사용자 요청 2026-09-25).
    // 같은 프롬프트(key=sig) 동안만 접힌 채 유지하고, 새 요청이 오면 다시 펼쳐서 보여 준다.
    var folded by androidx.compose.runtime.saveable.rememberSaveable(key) { mutableStateOf(false) }
    val sc = remember(key, page) { ScrollState(0) }                 // 질문 페이지를 넘기면 맨 위부터
    val scope = rememberCoroutineScope()
    BoxWithConstraints(Modifier.fillMaxWidth()) {
    val screenH = LocalConfiguration.current.screenHeightDp.dp
    val cap = (if (constraints.hasBoundedHeight) maxHeight else screenH) * 0.78f
    Column(
        Modifier.fillMaxWidth().heightIn(max = cap)
            .background(C.raised, sheetShape)
            .border(1.dp, C.blockedLine, sheetShape)
            .padding(start = 16.dp, end = 16.dp, bottom = if (folded) 4.dp else 12.dp),
        verticalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Column(Modifier.fillMaxWidth()
            .clickable { folded = !folded }
            .pointerInput(key) {
                detectVerticalDragGestures { _, dy -> if (dy > 6) folded = true else if (dy < -6) folded = false }
            }
            .padding(top = 10.dp, bottom = if (folded) 8.dp else 0.dp),
            horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Box(Modifier.size(40.dp, 4.dp).background(C.border, RoundedCornerShape(2.dp)))
            if (folded) Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Lic("lock-keyhole", C.amber, 15.dp)
                Text(summary, color = C.amberText, fontSize = 13.5.sp, fontWeight = FontWeight.SemiBold, maxLines = 1,
                    overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
                Text("펼치기", color = C.accent, fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
            }
        }
        if (!folded) {
            Column(Modifier.weight(1f, fill = false).verticalScroll(sc), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                content()
            }
            if (sc.canScrollForward) Text("▼ 아래에 더 있습니다", color = C.accent, fontSize = 12.sp, textAlign = TextAlign.Center,
                modifier = Modifier.fillMaxWidth().clickable { scope.launch { sc.animateScrollTo(sc.maxValue) } }
                    .padding(vertical = 2.dp))
            footer()
        }
    }
    }
}

/**
 * 답하던 중의 상태(고른 선택지·직접 입력·페이지) — **시트 밖에** 둔다(10-24 요청: 다른 세션을 보고 오거나 앱을 나갔다 오면
 * 1·2번에서 고르던 게 초기화돼 처음부터 다시 골라야 했다). 같은 프롬프트(질문 묶음·권한 sig) 동안 앱 프로세스가 살아 있는 한 이어진다.
 */
private class QDraft {
    val picks = mutableStateMapOf<Int, List<String>>()
    val others = mutableStateMapOf<Int, String>()
    var page by mutableStateOf(0)
    var pick by mutableStateOf<Int?>(null)          // 권한·검토 시트의 고른 번호
}
private val drafts = object : LinkedHashMap<String, QDraft>(16, .75f, true) {
    override fun removeEldestEntry(eldest: MutableMap.MutableEntry<String, QDraft>?) = size > 40
}
private fun draftOf(key: String) = synchronized(drafts) { drafts.getOrPut(key) { QDraft() } }

/** 미리보기(AskUserQuestion preview) — 고정폭 글을 줄 바꿈 없이, 길면 상자 안에서 가로·세로로 민다. */
@Composable
private fun PreviewBox(title: String, text: String) {
    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Note(title)
        Box(Modifier.fillMaxWidth().heightIn(max = 240.dp)
            .background(C.sunken, RoundedCornerShape(10.dp)).border(1.dp, C.border, RoundedCornerShape(10.dp))
            .verticalScroll(rememberScrollState()).horizontalScroll(rememberScrollState()).padding(10.dp)) {
            Mono(text, color = C.textCode, size = 12)
        }
    }
}

@Composable
private fun PrimaryButton(text: String, enabled: Boolean, onClick: () -> Unit) {
    Text(
        text, textAlign = TextAlign.Center,
        color = if (enabled) C.onAccent else C.dim,
        fontSize = 15.sp, fontWeight = FontWeight.Bold,
        modifier = Modifier.fillMaxWidth().heightIn(min = 50.dp)
            .background(if (enabled) C.blocked else C.panel2, RoundedCornerShape(14.dp))
            .clickable(enabled = enabled, onClick = onClick)
            .padding(vertical = 15.dp),
    )
}

@Composable
fun Note(text: String, color: Color = C.muted) =
    Text(text, color = color, fontSize = 12.sp, lineHeight = 17.sp)

@Composable
private fun OptRow(n: Int?, label: String, desc: String?, selected: Boolean, multi: Boolean, onClick: () -> Unit) {
    val shape = RoundedCornerShape(14.dp)
    Row(
        Modifier.fillMaxWidth().heightIn(min = 52.dp)
            .background(if (selected) C.amberTint else C.raised, shape)
            .border(1.dp, if (selected) C.blocked else C.border, shape)
            .clickable(onClick = onClick).padding(horizontal = 14.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        val mark = when {
            multi -> if (selected) "✔" else ""
            n != null -> "$n"
            else -> if (selected) "●" else ""
        }
        Text(mark, color = if (selected) C.onAccent else C.text, fontSize = 13.sp,
            fontWeight = FontWeight.SemiBold, fontFamily = FontFamily.Monospace, textAlign = TextAlign.Center,
            modifier = Modifier.size(26.dp)
                .background(if (selected) C.blocked else C.panel2, RoundedCornerShape(if (multi) 6.dp else 8.dp))
                .padding(top = 4.dp))
        Column(Modifier.weight(1f)) {
            Text(label, color = C.text, fontSize = 14.5.sp, fontWeight = FontWeight.Medium)
            if (!desc.isNullOrBlank()) Text(desc, color = C.dim, fontSize = 12.5.sp, lineHeight = 18.sp)
        }
    }
}

/** 권한 요청 — 화면에서 읽은 선택지. 고른 뒤 «보내기»를 한 번 더 눌러야 간다(폰 오터치 방지). */
@Composable
fun PermissionSheet(p: Prompt, sendMode: String?, busy: Boolean, msg: String?, onAnswer: (Int) -> Unit) {
    val d = remember(p.sig) { draftOf("p:" + p.sig) }
    var pick by d::pick
    val open = sendOpen(sendMode)
    Sheet(p.sig, "권한 요청 · " + (p.question ?: ""), footer = {
        PrimaryButton(
            when {
                busy -> "보내는 중…"
                pick == null -> "선택지를 고르세요"
                else -> "${pick}번 보내기"
            },
            enabled = open && pick != null && !busy,
        ) { pick?.let(onAnswer) }
        Note(if (!open) sendClosedReason(sendMode) else "보내기 직전에 화면을 다시 읽어, 같은 요청일 때만 누릅니다")
        if (msg != null) Note(msg, color = C.red)
    }) {
        Text(p.title ?: "권한 요청", color = C.blocked, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
        Text(p.question ?: "", color = C.text, fontSize = 16.sp, fontWeight = FontWeight.Bold)
        // 무인 세션은 시간이 지나면 Claude Code 가 스스로 거절한다 — 남은 시간을 1초마다 줄여 보인다
        p.autoDenySec?.let { start ->
            var left by remember(p.sig) { mutableStateOf(start) }
            androidx.compose.runtime.LaunchedEffect(p.sig) {
                while (left > 0) { kotlinx.coroutines.delay(1000); left-- }
            }
            Text(if (left > 0) "⏱ 자동 거절까지 ${left / 60}:${"%02d".format(left % 60)} — 그 전에 골라야 합니다"
                 else "⏱ 자동 거절 시간이 지났습니다 — 다시 불러오세요",
                color = C.red, fontSize = 12.5.sp, fontWeight = FontWeight.SemiBold)
        }
        if (!p.body.isNullOrBlank()) {
            Box(Modifier.fillMaxWidth().heightIn(max = 180.dp)
                .background(C.sunken, RoundedCornerShape(10.dp))
                .border(1.dp, C.border, RoundedCornerShape(10.dp))
                .verticalScroll(rememberScrollState()).padding(10.dp)) {
                Mono((if (p.truncatedTop) "…\n" else "") + p.body, color = C.textCode, size = 12)
            }
        }
        p.options.forEach { o ->
            OptRow(o.n, o.label, null, pick == o.n, multi = false) { pick = o.n }
        }
    }
}

/** 질문 검토 화면(«Review your answers»). 자동 제출이 대조에 실패해 멈췄거나 맥에서 여기까지 온 경우의 출구. */
@Composable
fun ReviewSheet(p: Prompt, sendMode: String?, busy: Boolean, msg: String?, onAnswer: (Int) -> Unit) {
    val d = remember(p.sig) { draftOf("r:" + p.sig).also { if (it.pick == null) it.pick = p.options.firstOrNull { o -> o.label.startsWith("Submit") }?.n } }
    var pick by d::pick
    val open = sendOpen(sendMode)
    Sheet(p.sig, "답 검토 — 제출 전 확인", footer = {
        PrimaryButton(if (busy) "보내는 중…" else if (pick == null) "선택지를 고르세요" else "${pick}번 보내기",
            enabled = open && pick != null && !busy) { pick?.let(onAnswer) }
        Note(if (!open) sendClosedReason(sendMode) else "보내기 직전에 화면을 다시 읽어, 같은 검토 화면일 때만 누릅니다")
        if (msg != null) Note(msg, color = C.red)
    }) {
        Text("답 검토 — 제출 전 마지막 확인", color = C.blocked, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
            p.answers.forEach { (q, a) ->
                Column {
                    Text(q, color = C.muted, fontSize = 13.sp, lineHeight = 19.sp)
                    Text("→ $a", color = C.text, fontSize = 14.5.sp, fontWeight = FontWeight.SemiBold)
                }
            }
            if (p.answers.isEmpty()) Note("답 목록을 화면에서 읽지 못했습니다 — «화면»으로 확인하세요")
        }
        p.options.forEach { o ->
            val label = when {
                o.label.startsWith("Submit") -> "이대로 제출"
                o.label.startsWith("Cancel") -> "취소(질문을 닫음)"
                else -> o.label
            }
            OptRow(o.n, label, null, pick == o.n, multi = false) { pick = o.n }
        }
    }
}

/** 질문(AskUserQuestion). 정본은 transcript 의 questions(설명·다중선택 포함), 없으면 화면에서 읽은 현재 질문 하나. */
data class QSpec(val question: String, val header: String?, val multi: Boolean, val labels: List<Pair<String, String>>,
                 val previews: Map<String, String> = emptyMap())   // label → 미리보기(있는 선택지만)

fun specsFromTranscript(qs: JSONArray?): List<QSpec> {
    if (qs == null) return emptyList()
    return (0 until qs.length()).map { i ->
        val q = qs.getJSONObject(i)
        val opts = q.optJSONArray("options") ?: JSONArray()
        val os = (0 until opts.length()).map { opts.getJSONObject(it) }
        QSpec(q.optString("question"), q.optString("header").ifBlank { null }, q.optBoolean("multiSelect"),
            os.map { it.optString("label") to it.optString("description") },
            os.mapNotNull { o -> o.optString("preview").takeIf { it.isNotBlank() }?.let { o.optString("label") to it } }.toMap())
    }
}

fun specFromScreen(p: Prompt): QSpec =
    QSpec(p.question ?: "", null, p.multi, p.options.filter { it.n != p.otherN }.map { it.label to it.desc })

@Composable
fun QuestionSheet(specs: List<QSpec>, fromScreen: Boolean, sendMode: String?, busy: Boolean, msg: String?,
                  screenQuestions: Int = 0, onAnswer: (List<QAns>) -> Unit) {
    // 화면엔 질문이 여럿인데 시트는 그중 하나만 안다(대화 기록이 아직 안 들어옴) → 보내면 뒷 질문이 빈다. 막는다
    val partial = screenQuestions > specs.size
    val d = remember(specs) { draftOf("q:" + specs.joinToString("\u001f") { it.question }) }
    val picks = d.picks
    val others = d.others
    var page by d::page
    val q = specs.getOrNull(page) ?: return
    val answered = { i: Int -> picks[i].orEmpty().isNotEmpty() || !others[i].isNullOrBlank() }
    val last = page == specs.size - 1
    val open = sendOpen(sendMode)
    Sheet(specs.joinToString("|") { it.question }, "질문 대기 · " + q.question, page = page, footer = {
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            if (page > 0) Text("이전", color = C.text, fontSize = 14.sp, textAlign = TextAlign.Center,
                modifier = Modifier.width(90.dp).border(1.dp, C.border, RoundedCornerShape(14.dp))
                    .clickable { page-- }.padding(vertical = 15.dp))
            Box(Modifier.weight(1f)) {
                if (!last) PrimaryButton("다음", enabled = answered(page)) { page++ }
                else PrimaryButton(if (busy) "보내는 중…" else "이 답 보내기",
                    enabled = open && !busy && !partial && specs.indices.all(answered)) {
                    onAnswer(specs.mapIndexed { i, s ->
                        // 다중 선택은 화면 순서대로 늘어놓는다(검토 화면과 대조하기 쉽게)
                        val chosen = picks[i].orEmpty()
                        QAns(s.question, s.labels.map { it.first }.filter { it in chosen },
                            others[i]?.trim()?.ifBlank { null })
                    })
                }
            }
        }
        Note(when {
            !open -> sendClosedReason(sendMode)
            partial -> "질문이 ${screenQuestions}개인데 아직 하나만 읽었습니다 — 대화 기록을 불러오는 중입니다(잠시 뒤 «질문 1 / ${screenQuestions}»로 바뀝니다)"
            fromScreen -> "질문을 터미널 화면에서 읽었습니다 — 설명이 잘렸을 수 있습니다"
            else -> "질문과 선택지는 대화 기록의 AskUserQuestion 입력에서 읽었습니다"
        })
        if (msg != null) Note(msg, color = C.red)
    }) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            if (q.header != null) Chip(q.header, color = C.blocked, bg = C.amberTint)
            Text("질문 ${page + 1} / ${specs.size} · ${if (q.multi) "여러 개 고르기" else "하나 고르기"}",
                color = C.blocked, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
        }
        Text(q.question, color = C.text, fontSize = 16.sp, fontWeight = FontWeight.Bold, lineHeight = 23.sp)
        q.labels.forEachIndexed { i, (label, desc) ->
            val cur = picks[page].orEmpty()
            OptRow(i + 1, label, desc, label in cur, q.multi) {
                picks[page] = if (q.multi) (if (label in cur) cur - label else cur + label)
                else (if (label in cur) emptyList() else listOf(label))
                if (!q.multi) others.remove(page)
            }
        }
        // 미리보기 질문 — 고른 선택지의 미리보기, 아직 안 골랐으면 첫 선택지 것을 보인다(맥 화면의 오른쪽 상자)
        if (q.previews.isNotEmpty()) {
            val chosen = picks[page].orEmpty().lastOrNull { it in q.previews } ?: q.labels.first { it.first in q.previews }.first
            PreviewBox("미리보기 — $chosen" + if (picks[page].isNullOrEmpty()) " (고르면 바뀝니다)" else "", q.previews.getValue(chosen))
        }
        if (q.previews.isEmpty()) {          // 미리보기 질문엔 맥 화면에도 «직접 입력» 칸이 없다
            Note("기타 — 직접 입력")
            Field(others[page].orEmpty(), "선택지 대신 내 말로 답하기(한 줄)", singleLine = true) {
                others[page] = it.replace("\n", " ")
                if (!q.multi && it.isNotBlank()) picks[page] = emptyList()
            }
        }
    }
}

@Composable
fun Field(value: String, hint: String, singleLine: Boolean = false, modifier: Modifier = Modifier.fillMaxWidth(),
          onChange: (String) -> Unit) {
    Box(modifier.heightIn(min = 46.dp)
        .background(C.raised, RoundedCornerShape(14.dp))
        .border(1.dp, C.border, RoundedCornerShape(14.dp))
        .padding(horizontal = 14.dp, vertical = 12.dp)) {
        if (value.isEmpty()) Text(hint, color = C.dim, fontSize = 14.5.sp)
        BasicTextField(value, onChange, singleLine = singleLine, maxLines = if (singleLine) 1 else 6,
            textStyle = TextStyle(color = C.text, fontSize = 14.5.sp, lineHeight = 21.sp),
            cursorBrush = SolidColor(C.accent), modifier = Modifier.fillMaxWidth())
    }
}

val CLAUDE_KEYS = listOf("Esc" to "escape", "⏎" to "enter", "⇧Tab" to "shift+tab", "↑" to "up", "↓" to "down")
val SHELL_KEYS = listOf("^C" to "ctrl+c", "⏎" to "enter", "↑" to "up", "↓" to "down", "Tab" to "tab", "Esc" to "escape")

/** 입력창 + 키 줄 + 스니펫. 에이전트가 CMR_SEND=on 일 때만 누를 수 있다. */
@Composable
fun Composer(sendMode: String?, busy: Boolean, msg: String?, keys: List<Pair<String, String>> = CLAUDE_KEYS,
             hint: String = "메시지 — 작업 중이면 대기열에 들어갑니다", mono: Boolean = false,
             upload: ((android.net.Uri) -> Pair<String, Long>)? = null,
             onSend: (String, (Boolean) -> Unit) -> Unit, onKey: (String) -> Unit) {
    val st = remember { SnippetFieldState() }
    val open = sendOpen(sendMode)
    val ctx = androidx.compose.ui.platform.LocalContext.current
    val scope = androidx.compose.runtime.rememberCoroutineScope()
    var attachMsg by remember { mutableStateOf<Pair<String, Boolean>?>(null) }     // (문구, 오류?)
    // 📎 사진·파일 — 맥의 올리기 폴더(에이전트 CMR_UPLOAD_DIR)에 올리고 경로를 입력칸에(보내지 않는다)
    fun sendUris(uris: List<android.net.Uri>) {
        if (uris.isEmpty() || upload == null) return
        attachMsg = "올리는 중… (${uris.size}개)" to false
        scope.launch {
            val got = mutableListOf<String>()
            var bytes = 0L
            var fail: String? = null
            for (u in uris) {
                val r = kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) { runCatching { upload(u) } }
                r.onSuccess { (path, n) -> got += path; bytes += n }.onFailure { fail = it.message }
            }
            if (got.isNotEmpty()) st.value = insertAtCursor(st.value, got.joinToString(" ") { quotePath(it) })
            attachMsg = when {
                fail != null && got.isEmpty() -> "올리기 실패: $fail" to true
                fail != null -> "${got.size}개 올림, 일부 실패: $fail" to true
                else -> "맥에 ${got.size}개 올렸습니다(${bytes / 1024}KB) — 경로가 입력칸에 들어갔습니다. 확인 후 보내세요" to false
            }
        }
    }
    val pickPhotos = androidx.activity.compose.rememberLauncherForActivityResult(
        androidx.activity.result.contract.ActivityResultContracts.PickMultipleVisualMedia(10)) { sendUris(it) }
    val pickFiles = androidx.activity.compose.rememberLauncherForActivityResult(
        androidx.activity.result.contract.ActivityResultContracts.OpenMultipleDocuments()) { sendUris(it) }
    var attachMenu by remember { mutableStateOf(false) }
    // 🎤 받아쓰기 — 누르면 듣기, 다시 누르면 멈추고 모은 글을 커서 자리에(뜸 들여도 안 끊김 · 자동 전송 금지)
    val dict = remember { Dictation(ctx) { said -> st.value = insertAtCursor(st.value, said); attachMsg = null } }
    androidx.compose.runtime.DisposableEffect(Unit) { onDispose { dict.release() } }
    val micPerm = androidx.activity.compose.rememberLauncherForActivityResult(
        androidx.activity.result.contract.ActivityResultContracts.RequestPermission()) { ok ->
        if (ok) dict.start() else attachMsg = "마이크 권한이 없어 받아쓸 수 없습니다" to true
    }
    Column(Modifier.fillMaxWidth().background(C.panel).padding(horizontal = 12.dp, vertical = 10.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp)) {
        if (!open) {
            Note(sendClosedReason(sendMode))
            return@Column
        }
        Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            keys.forEach { (lb, k) ->
                Text(lb, color = C.text, fontSize = 12.5.sp, fontFamily = FontFamily.Monospace,
                    textAlign = TextAlign.Center,
                    modifier = Modifier.width(52.dp).background(C.panel2, RoundedCornerShape(10.dp))
                        .border(1.dp, C.border, RoundedCornerShape(10.dp))
                        .clickable(enabled = !busy) { onKey(k) }.padding(vertical = 9.dp))
            }
        }
        SnippetBar(st)
        Row(verticalAlignment = Alignment.Bottom, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            if (upload != null) Box {
                AttachBtn("📎", !busy) { attachMenu = true }
                androidx.compose.material3.DropdownMenu(attachMenu, { attachMenu = false }) {
                    androidx.compose.material3.DropdownMenuItem(text = { Text("사진·동영상") }, onClick = {
                        attachMenu = false
                        pickPhotos.launch(androidx.activity.result.PickVisualMediaRequest(
                            androidx.activity.result.contract.ActivityResultContracts.PickVisualMedia.ImageAndVideo))
                    })
                    androidx.compose.material3.DropdownMenuItem(text = { Text("파일") }, onClick = {
                        attachMenu = false; pickFiles.launch(arrayOf("*/*"))
                    })
                }
            }
            AttachBtn(if (dict.active) "⏹" else "🎤", !busy, on = dict.active) {
                when {
                    dict.active -> dict.stop()
                    ctx.checkSelfPermission(android.Manifest.permission.RECORD_AUDIO) ==
                        android.content.pm.PackageManager.PERMISSION_GRANTED -> dict.start()
                    else -> micPerm.launch(android.Manifest.permission.RECORD_AUDIO)
                }
            }
            SnippetField(st, hint, modifier = Modifier.weight(1f), mono = mono)
            val text = st.value.text
            Text("↑", color = C.onAccent, fontSize = 20.sp, fontWeight = FontWeight.Bold, textAlign = TextAlign.Center,
                modifier = Modifier.size(48.dp)
                    .background(if (text.isNotBlank() && !busy) C.accent else C.panel2, RoundedCornerShape(24.dp))
                    .clickable(enabled = text.isNotBlank() && !busy) { onSend(text) { ok -> if (ok) { st.clear(); attachMsg = null } } }
                    .padding(top = 10.dp))
        }
        if (dict.active) Note("● 듣는 중 — 다 말하면 ⏹ 를 누르세요" + if (dict.preview.isNotBlank()) "\n${dict.preview}" else "",
            color = C.accent)
        dict.error?.let { Note(it, color = C.red) }
        attachMsg?.let { (t, bad) -> Note(t, color = if (bad) C.red else C.dim) }
        if (msg != null) Note(msg, color = C.red)
    }
}

@Composable
private fun AttachBtn(glyph: String, enabled: Boolean, on: Boolean = false, onClick: () -> Unit) {
    Box(Modifier.size(44.dp).background(if (on) C.accent.copy(alpha = .25f) else C.panel2, RoundedCornerShape(22.dp))
        .border(1.dp, if (on) C.accent else C.border, RoundedCornerShape(22.dp))
        .clickable(enabled = enabled, onClick = onClick), contentAlignment = Alignment.Center) {
        Text(glyph, fontSize = 18.sp, modifier = Modifier.then(if (enabled) Modifier else Modifier.padding(0.dp)))
    }
}

/**
 * 질문 보드(ask-board) — 복잡한 AskUserQuestion 을 PreToolUse 훅이 맥의 보드(127.0.0.1:8772)로 돌린 경우.
 * 화면엔 훅 스피너뿐이라 화면 파서·키 입력으로는 답할 수 없다. 보드를 preview 프록시(:8795)로 WebView 에 열어
 * 노트북 브라우저와 같은 화면에서 답한다. 제출하면 훅이 답을 받아 Claude 에게 «User answered …» 로 넘긴다.
 */
@android.annotation.SuppressLint("SetJavaScriptEnabled")
@Composable
fun BoardSheet(p: Prompt, m: Machine) {
    var open by remember(p.sig) { mutableStateOf(false) }
    val url = "${WorkApi.previewBase(m)}/__cmr/open?port=${p.boardPort ?: 8772}&path=" +
        java.net.URLEncoder.encode(p.boardPath ?: "/", "UTF-8")
    Sheet(p.sig, "질문 보드 · " + (p.question ?: ""), footer = {
        PrimaryButton("보드에서 답하기", enabled = true) { open = true }
        Note("보드에서 제출하면 Claude 가 이어서 진행합니다. 노트북 브라우저(127.0.0.1:${p.boardPort ?: 8772})에서 답해도 됩니다")
    }) {
        Text("질문 보드", color = C.blocked, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
        Text(p.question ?: "", color = C.text, fontSize = 16.sp, fontWeight = FontWeight.Bold)
        if (!p.body.isNullOrBlank()) Note(p.body)
    }
    if (open) androidx.compose.ui.window.Dialog(
        onDismissRequest = { open = false },
        properties = androidx.compose.ui.window.DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false),
    ) {
        var wv by remember { mutableStateOf<android.webkit.WebView?>(null) }
        Column(Modifier.fillMaxSize().background(C.bg)) {
            Row(Modifier.fillMaxWidth().padding(8.dp), verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                Text("‹ 닫기", color = C.accent, fontSize = 14.sp, modifier = Modifier.clickable { open = false }.padding(6.dp))
                Text("↻", color = C.accent, fontSize = 16.sp, modifier = Modifier.clickable { wv?.reload() }.padding(6.dp))
                Text("질문 보드 · ${m.label}", color = C.dim, fontSize = 12.sp)
            }
            androidx.compose.ui.viewinterop.AndroidView(factory = { ctx ->
                android.webkit.WebView(ctx).apply {
                    settings.javaScriptEnabled = true
                    settings.domStorageEnabled = true
                    webViewClient = android.webkit.WebViewClient()
                    android.webkit.CookieManager.getInstance().setAcceptCookie(true)
                    // preview 는 모든 포트가 같은 주소라 다른 앱 캐시가 남으면 그 앱이 뜬다(Work.kt 10-10) — 열 때마다 비운다
                    clearCache(true)
                    settings.cacheMode = android.webkit.WebSettings.LOAD_NO_CACHE
                    loadUrl(url)
                    wv = this
                }
            }, modifier = Modifier.fillMaxWidth().weight(1f))
        }
    }
}
