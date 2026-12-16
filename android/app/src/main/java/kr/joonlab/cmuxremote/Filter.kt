package kr.joonlab.cmuxremote

import android.content.Context
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kr.joonlab.core.Lic
import kr.joonlab.core.MACHINES
import kr.joonlab.core.Machine

/*
 * 목록 거르기 — 웹 대시보드(:7788)와 같은 검색 + 맥 고르기(노트북·홈맥·둘 다).
 *
 * 폴링·알림은 두 맥 그대로 둔다(알림은 보이는 맥과 상관없이 와야 한다). **화면에 넘기기 직전에만** 거른다.
 * 검색 규칙은 웹 nav.js matches() 와 같다: 공백으로 나눈 낱말을 **모두** 포함(AND), 대소문자 무시.
 * 대상: 제목·워크스페이스·창·tab:N·세션 id·cwd·마지막 프롬프트·상태·그룹·질문 본문(+ 맥 이름).
 */
object ListFilter {
    /** "all" · "laptop" · "home" · "work" */
    var machines by mutableStateOf("all")
    var query by mutableStateOf("")
    /**
     * 서버 판정(에이전트 /search — 탭 정보 + 그 세션에서 사람이 한 말 **전부**). 맥 → (surfaceId → 걸린 프롬프트 조각 또는 "").
     * q 가 지금 검색어와 같을 때만 쓴다. 예전엔 lastPromptText(마지막 하나·180자)만 봐서 «프롬프트에 있던 말이 안 걸린다»(10-10).
     */
    var server by mutableStateOf<Pair<String, Map<String, Map<String, String>>>?>(null)

    fun normQ(q: String) = java.text.Normalizer.normalize(q, java.text.Normalizer.Form.NFC).trim().lowercase()

    private fun serverHits(machineKey: String): Map<String, String>? =
        server?.takeIf { it.first == normQ(query) }?.second?.get(machineKey)

    /** 프롬프트 안에서 걸렸으면 그 조각(카드에 🔎 로 보인다). */
    fun snippet(t: Tab): String? = serverHits(t.machine.key)?.get(t.surfaceId)?.takeIf { it.isNotEmpty() }

    fun load(ctx: Context) {
        machines = ctx.getSharedPreferences("ui", Context.MODE_PRIVATE).getString("machines", "all") ?: "all"
    }

    fun setMachines(ctx: Context, v: String) {
        machines = v
        ctx.getSharedPreferences("ui", Context.MODE_PRIVATE).edit().putString("machines", v).apply()
    }

    fun shown(): List<Machine> = if (machines == "all") MACHINES else MACHINES.filter { it.key == machines }

    private fun words() = normQ(query).split(Regex("\\s+")).filter { it.isNotEmpty() }

    private fun hit(hay: String, ws: List<String>) = ws.all { hay.contains(it) }

    fun tabHay(t: Tab) = java.text.Normalizer.normalize(listOfNotNull(t.title, t.workspaceTitle, t.windowLabel, tabRef(t.surfaceRef), t.surfaceRef,
        t.sessionId, t.cwd, t.lastPromptText, t.statusLabel, t.groupName, t.askText, t.machine.label)
        .joinToString(" "), java.text.Normalizer.Form.NFC).lowercase()

    /** 서버가 맞다고 했거나(전체 프롬프트) 폰 쪽 탭 정보에 다 있거나. */
    fun match(t: Tab): Boolean {
        val ws = words()
        return ws.isEmpty() || serverHits(t.machine.key)?.containsKey(t.surfaceId) == true || hit(tabHay(t), ws)
    }

    /** 보이는 맥만 + 검색에 맞는 탭만. 숨긴 맥은 맵에서 뺀다(목록·통계·보드가 모두 MACHINES 대신 shown() 을 돈다). */
    fun states(all: Map<String, MachineState>): Map<String, MachineState> {
        val ws = words()
        return shown().mapNotNull { m ->
            all[m.key]?.let { st -> m.key to if (ws.isEmpty()) st else st.copy(tabs = st.tabs.filter { match(it) }) }
        }.toMap()
    }

    /**
     * 창별 보기용 트리 거르기. 워크스페이스 이름·그룹·창 이름이 맞으면 그 워크스페이스 탭을 다 보이고,
     * 아니면 맞는 탭만 남긴다(claude 탭은 목록 쪽 Tab 정보 — 프롬프트·세션·cwd — 까지 본다). 빈 워크스페이스·창은 뺀다.
     */
    fun trees(all: Map<String, TreeState>, states: Map<String, MachineState>): Map<String, TreeState> {
        val ws = words()
        return shown().mapNotNull { m ->
            val tr = all[m.key] ?: return@mapNotNull null
            if (ws.isEmpty()) return@mapNotNull m.key to tr
            val claude = states[m.key]?.tabs.orEmpty().associateBy { it.surfaceId.uppercase() }
            val wins = tr.windows.mapNotNull { w ->
                val keptWs = w.workspaces.mapNotNull { x ->
                    val grp = w.groups.firstOrNull { it.id == x.groupId }?.name
                    val wsHay = listOfNotNull(x.title, grp, w.label, x.cwd, m.label).joinToString(" ").lowercase()
                    if (hit(wsHay, ws)) x
                    else {
                        val tabs = x.tabs.filter { t ->
                            val c = claude[t.surfaceId.uppercase()]
                            if (c != null && serverHits(m.key)?.containsKey(c.surfaceId) == true) return@filter true
                            val h = listOfNotNull(t.title, t.claudeTitle, t.ref, tabRef(t.ref), c?.let { tabHay(it) },
                                x.title, grp, w.label).joinToString(" ").lowercase()
                            hit(h, ws)
                        }
                        if (tabs.isEmpty()) null else x.copy(tabs = tabs)
                    }
                }
                if (keptWs.isEmpty()) null else w.copy(workspaces = keptWs)
            }
            m.key to tr.copy(windows = wins)
        }.toMap()
    }
}

/** 검색칸 + 맥 고르기 칩 — 목록 맨 위(통계 줄 위). */
@Composable
fun FilterBar() {
    val ctx = LocalContext.current
    Row(Modifier.fillMaxWidth().padding(start = 14.dp, end = 14.dp, top = 10.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Row(Modifier.weight(1f).background(C.panel2, RoundedCornerShape(10.dp)).border(1.dp, C.border, RoundedCornerShape(10.dp))
            .padding(horizontal = 10.dp, vertical = 9.dp), verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Lic("search", C.dim, 16.dp)
            Box(Modifier.weight(1f)) {
                if (ListFilter.query.isEmpty()) Text("탭·워크스페이스·그룹·창·세션·프롬프트 검색", color = C.dim, fontSize = 13.5.sp, maxLines = 1)
                BasicTextField(ListFilter.query, { ListFilter.query = it }, singleLine = true,
                    textStyle = TextStyle(color = C.text, fontSize = 13.5.sp), cursorBrush = SolidColor(C.accent),
                    modifier = Modifier.fillMaxWidth())
            }
            if (ListFilter.query.isNotEmpty()) Text("✕", color = C.dim, fontSize = 14.sp,
                modifier = Modifier.clickable { ListFilter.query = "" }.padding(horizontal = 4.dp))
        }
    }
    Row(Modifier.fillMaxWidth().padding(start = 14.dp, end = 14.dp, top = 8.dp),
        horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
        Text("보이는 맥", color = C.dim, fontSize = 12.5.sp)
        (listOf("all" to "전체") + MACHINES.map { it.key to it.label }).forEach { (k, lb) ->
            val on = ListFilter.machines == k
            Text(lb, color = if (on) C.onAccent else C.text, fontSize = 12.5.sp,
                modifier = Modifier.background(if (on) C.accent else C.panel2, RoundedCornerShape(8.dp))
                    .border(1.dp, if (on) C.accent else C.border, RoundedCornerShape(8.dp))
                    .clickable { ListFilter.setMachines(ctx, k) }.padding(horizontal = 11.dp, vertical = 6.dp))
        }
    }
}
