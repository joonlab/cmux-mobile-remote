package kr.joonlab.cmuxremote

import android.annotation.SuppressLint
import android.graphics.BitmapFactory
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kr.joonlab.core.Http
import kr.joonlab.core.Machine
import kr.joonlab.core.str
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder

/*
 * P4 작업 확인(2026-10-09) — 세션 작업 폴더의 git 변경 · 파일 · dev 서버 미리보기. **읽기 전용.**
 * 에이전트 worktree.py(울타리·비밀 파일) / preview.py(:8795, 쿠키로 포트 선택)가 정본이다.
 */

private fun enc(s: String) = URLEncoder.encode(s, "UTF-8").replace("+", "%20")

object WorkApi {
    fun git(m: Machine, sid: String): JSONObject = Http.call("${m.base}/api/v1/sessions/$sid/git", readMs = 20000)
    fun diff(m: Machine, sid: String, path: String?): JSONObject =
        Http.call("${m.base}/api/v1/sessions/$sid/git/diff" + (path?.let { "?path=${enc(it)}" } ?: ""), readMs = 30000)
    fun files(m: Machine, sid: String, path: String): JSONObject =
        Http.call("${m.base}/api/v1/sessions/$sid/files?path=${enc(path)}")
    fun file(m: Machine, sid: String, path: String): JSONObject =
        Http.call("${m.base}/api/v1/sessions/$sid/file?path=${enc(path)}", readMs = 20000)
    fun ports(m: Machine): JSONObject = Http.call("${m.base}/api/v1/ports", readMs = 20000)
    fun raw(m: Machine, sid: String, path: String): ByteArray {
        val c = URL("${m.base}/api/v1/sessions/$sid/file/raw?path=${enc(path)}").openConnection() as HttpURLConnection
        c.connectTimeout = 6000; c.readTimeout = 30000
        try {
            if (c.responseCode !in 200..299) throw kr.joonlab.core.ApiError("HTTP ${c.responseCode}", c.responseCode)
            return c.inputStream.use { it.readBytes() }
        } finally { c.disconnect() }
    }
    /** 에이전트 :8797 → 미리보기 :8795 (같은 호스트 이름). */
    fun previewBase(m: Machine) = m.base.replace(Regex(":\\d+$"), ":8795")
}

private val IMG_EXT = setOf("png", "jpg", "jpeg", "gif", "webp", "bmp")

/** 작업 확인 전체 화면 — 탭 셋. 뒤로 가기는 안쪽(파일 보기·미리보기)부터 닫는다. */
@Composable
fun WorkDialog(m: Machine, surfaceId: String, cwd: String?, onClose: () -> Unit) {
    var tab by remember { mutableStateOf("git") }
    Dialog(onDismissRequest = onClose, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Column(Modifier.fillMaxSize().background(C.bg)) {
            Row(Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 10.dp),
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Text("✕", color = C.text, fontSize = 20.sp, modifier = Modifier.clickable(onClick = onClose).padding(8.dp))
                Text("작업 확인", color = C.text, fontSize = 16.sp, fontWeight = FontWeight.Bold)
                Text(cwd ?: "", color = C.dim, fontSize = 11.5.sp, maxLines = 1, overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f))
            }
            Row(Modifier.fillMaxWidth().padding(horizontal = 12.dp), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                listOf("git" to "변경", "files" to "파일", "preview" to "미리보기").forEach { (k, lb) ->
                    val on = tab == k
                    Text(lb, color = if (on) C.onAccent else C.text, fontSize = 13.5.sp,
                        modifier = Modifier.background(if (on) C.accent else C.panel2, RoundedCornerShape(10.dp))
                            .clickable { tab = k }.padding(horizontal = 14.dp, vertical = 8.dp))
                }
            }
            Spacer(Modifier.size(8.dp))
            Box(Modifier.fillMaxWidth().size(1.dp).background(C.border))
            Box(Modifier.weight(1f).fillMaxWidth()) {
                when (tab) {
                    "git" -> GitPane(m, surfaceId)
                    "files" -> FilesPane(m, surfaceId)
                    else -> PreviewPane(m, cwd)
                }
            }
        }
    }
}

@Composable
private fun Err(msg: String) = Text(msg, color = C.red, fontSize = 13.sp, modifier = Modifier.padding(14.dp))

@Composable
private fun Loading() = Text("불러오는 중…", color = C.dim, fontSize = 13.sp, modifier = Modifier.padding(14.dp))

private fun statusName(x: String, y: String) = when {
    x == "?" -> "새 파일"
    x == "A" || y == "A" -> "추가"
    x == "D" || y == "D" -> "삭제"
    x == "R" -> "이름 바꿈"
    x == "U" || y == "U" -> "충돌"
    else -> "수정"
}

private fun statusTone(x: String, y: String): Color = when {
    x == "?" || x == "A" -> C.green
    x == "D" || y == "D" -> C.red
    x == "U" || y == "U" -> C.amber
    else -> C.accent
}

@Composable
private fun GitPane(m: Machine, sid: String) {
    var data by remember { mutableStateOf<JSONObject?>(null) }
    var err by remember { mutableStateOf<String?>(null) }
    var open by remember { mutableStateOf<String?>(null) }       // diff 를 볼 파일("" = 전체)
    var reload by remember { mutableStateOf(0) }
    LaunchedEffect(reload) {
        withContext(Dispatchers.IO) { runCatching { WorkApi.git(m, sid) } }
            .onSuccess { data = it; err = null }.onFailure { err = it.message }
    }
    open?.let { p -> DiffView(m, sid, p.ifEmpty { null }) { open = null }; return }
    val d = data ?: run { err?.let { Err(it) } ?: Loading(); return }
    if (!d.optBoolean("repo")) { Err("git 저장소가 아닙니다 — «파일» 탭에서 보세요"); return }
    val files = d.optJSONArray("files")
    Column(Modifier.fillMaxSize()) {
        Row(Modifier.fillMaxWidth().padding(12.dp), verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Text("⎇ ${d.str("branch") ?: "?"}", color = C.text, fontSize = 13.sp, fontFamily = FontFamily.Monospace,
                modifier = Modifier.weight(1f), maxLines = 2)
            Text("새로고침", color = C.accent, fontSize = 13.sp, modifier = Modifier.clickable { reload++ }.padding(6.dp))
            if ((files?.length() ?: 0) > 0)
                Text("전체 diff", color = C.accent, fontSize = 13.sp, modifier = Modifier.clickable { open = "" }.padding(6.dp))
        }
        d.str("shortstat")?.let { Text(it, color = C.dim, fontSize = 12.sp, modifier = Modifier.padding(horizontal = 12.dp)) }
        if ((files?.length() ?: 0) == 0) Text("변경 없음 — 작업 트리가 깨끗합니다", color = C.dim, fontSize = 13.sp,
            modifier = Modifier.padding(14.dp))
        LazyColumn(Modifier.weight(1f)) {
            items((0 until (files?.length() ?: 0)).map { files!!.getJSONObject(it) }) { f ->
                val x = f.optString("x"); val y = f.optString("y"); val path = f.optString("path")
                Row(Modifier.fillMaxWidth().clickable { open = path }.padding(horizontal = 12.dp, vertical = 9.dp),
                    verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    Text(statusName(x, y), color = statusTone(x, y), fontSize = 11.5.sp, fontWeight = FontWeight.SemiBold,
                        modifier = Modifier.width(56.dp))
                    Text(path, color = C.text, fontSize = 13.sp, fontFamily = FontFamily.Monospace, maxLines = 2,
                        overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
                }
            }
        }
    }
}

@Composable
private fun DiffView(m: Machine, sid: String, path: String?, onBack: () -> Unit) {
    BackHandler(onBack = onBack)
    var text by remember(path) { mutableStateOf<String?>(null) }
    var err by remember(path) { mutableStateOf<String?>(null) }
    var cut by remember(path) { mutableStateOf(false) }
    LaunchedEffect(path) {
        withContext(Dispatchers.IO) { runCatching { WorkApi.diff(m, sid, path) } }
            .onSuccess { text = it.optString("diff"); cut = it.optBoolean("truncated") }.onFailure { err = it.message }
    }
    Column(Modifier.fillMaxSize()) {
        Row(Modifier.fillMaxWidth().padding(10.dp), verticalAlignment = Alignment.CenterVertically) {
            Text("‹ 목록", color = C.accent, fontSize = 13.5.sp, modifier = Modifier.clickable(onClick = onBack).padding(6.dp))
            Text(path ?: "전체 diff", color = C.text, fontSize = 13.sp, fontFamily = FontFamily.Monospace, maxLines = 1,
                overflow = TextOverflow.Ellipsis, modifier = Modifier.padding(start = 6.dp))
        }
        when {
            err != null -> Err(err!!)
            text == null -> Loading()
            text!!.isEmpty() -> Text("차이 없음", color = C.dim, fontSize = 13.sp, modifier = Modifier.padding(14.dp))
            else -> CodeLines(text!!.lines() + if (cut) listOf("… (너무 길어 잘림)") else emptyList(), diff = true)
        }
    }
}

/** 고정폭 줄 목록 — diff 면 +/-/@@ 색. 가로로 밀어 긴 줄을 본다. */
@Composable
private fun CodeLines(lines: List<String>, diff: Boolean = false) {
    val h = rememberScrollState()
    SelectionContainer {
        LazyColumn(Modifier.fillMaxSize().horizontalScroll(h).padding(horizontal = 10.dp)) {
            items(lines.size) { i ->
                val ln = lines[i]
                val (fg, bg) = when {
                    !diff -> C.textCode to Color.Transparent
                    ln.startsWith("+++") || ln.startsWith("---") -> C.dim to Color.Transparent
                    ln.startsWith("+") -> C.green to C.green.copy(alpha = .10f)
                    ln.startsWith("-") -> C.red to C.red.copy(alpha = .10f)
                    ln.startsWith("@@") -> C.violet to Color.Transparent
                    ln.startsWith("diff --git") || ln.startsWith("새 파일") -> C.text to C.panel2
                    else -> C.textCode to Color.Transparent
                }
                Text(ln.ifEmpty { " " }, color = fg, fontSize = 12.sp, fontFamily = FontFamily.Monospace, softWrap = false,
                    modifier = Modifier.background(bg).padding(vertical = 1.dp))
            }
        }
    }
}

@Composable
private fun FilesPane(m: Machine, sid: String) {
    var path by remember { mutableStateOf("") }
    var data by remember { mutableStateOf<JSONObject?>(null) }
    var err by remember { mutableStateOf<String?>(null) }
    var openFile by remember { mutableStateOf<String?>(null) }
    LaunchedEffect(path) {
        data = null; err = null
        withContext(Dispatchers.IO) { runCatching { WorkApi.files(m, sid, path) } }
            .onSuccess { data = it }.onFailure { err = it.message }
    }
    openFile?.let { f -> FileView(m, sid, f) { openFile = null }; return }
    if (path.isNotEmpty()) BackHandler { path = path.substringBeforeLast('/', "") }
    Column(Modifier.fillMaxSize()) {
        Row(Modifier.fillMaxWidth().padding(10.dp), verticalAlignment = Alignment.CenterVertically) {
            if (path.isNotEmpty()) Text("‹ 위로", color = C.accent, fontSize = 13.5.sp,
                modifier = Modifier.clickable { path = path.substringBeforeLast('/', "") }.padding(6.dp))
            Text("/" + path, color = C.text, fontSize = 13.sp, fontFamily = FontFamily.Monospace, maxLines = 1,
                overflow = TextOverflow.Ellipsis, modifier = Modifier.padding(start = 6.dp))
        }
        val d = data
        when {
            err != null -> Err(err!!)
            d == null -> Loading()
            else -> {
                val es = d.optJSONArray("entries")
                LazyColumn(Modifier.weight(1f)) {
                    items((0 until (es?.length() ?: 0)).map { es!!.getJSONObject(it) }) { e ->
                        val name = e.optString("name"); val dir = e.optBoolean("dir")
                        val secret = e.optBoolean("secret"); val outside = e.optBoolean("outside")
                        val full = if (path.isEmpty()) name else "$path/$name"
                        Row(Modifier.fillMaxWidth().clickable(enabled = !outside && !(secret && !dir)) {
                            if (dir) path = full else openFile = full
                        }.padding(horizontal = 12.dp, vertical = 9.dp), verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                            Text(when { outside -> "↗"; dir -> "📁"; secret -> "🔒"; else -> "📄" }, fontSize = 15.sp)
                            Text(name, color = if (secret || outside) C.dim else C.text, fontSize = 13.5.sp, maxLines = 1,
                                overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
                            Text(when {
                                outside -> "밖을 가리킴"
                                secret && !dir -> "비밀 — 내용 안 보냄"
                                dir -> ""
                                else -> human(e.optLong("size"))
                            }, color = C.dim, fontSize = 11.5.sp)
                        }
                    }
                }
            }
        }
    }
}

private fun human(n: Long) = when {
    n >= 1 shl 20 -> "%.1fMB".format(n / 1048576.0)
    n >= 1024 -> "${n / 1024}KB"
    else -> "${n}B"
}

@Composable
private fun FileView(m: Machine, sid: String, path: String, onBack: () -> Unit) {
    BackHandler(onBack = onBack)
    val ext = path.substringAfterLast('.', "").lowercase()
    var text by remember(path) { mutableStateOf<String?>(null) }
    var img by remember(path) { mutableStateOf<android.graphics.Bitmap?>(null) }
    var note by remember(path) { mutableStateOf<String?>(null) }
    var err by remember(path) { mutableStateOf<String?>(null) }
    LaunchedEffect(path) {
        withContext(Dispatchers.IO) {
            runCatching {
                if (ext in IMG_EXT) {
                    val b = WorkApi.raw(m, sid, path)
                    img = BitmapFactory.decodeByteArray(b, 0, b.size) ?: throw IllegalStateException("그림을 못 읽었습니다")
                } else {
                    val j = WorkApi.file(m, sid, path)
                    if (j.optBoolean("binary")) note = "바이너리 파일 (${human(j.optLong("size"))}) — 내용 보기 없음"
                    else {
                        text = j.optString("text")
                        if (j.optBoolean("truncated")) note = "앞 512KB 만 보입니다 (전체 ${human(j.optLong("size"))})"
                    }
                }
            }.onFailure { err = it.message }
        }
    }
    Column(Modifier.fillMaxSize()) {
        Row(Modifier.fillMaxWidth().padding(10.dp), verticalAlignment = Alignment.CenterVertically) {
            Text("‹ 목록", color = C.accent, fontSize = 13.5.sp, modifier = Modifier.clickable(onClick = onBack).padding(6.dp))
            Text(path, color = C.text, fontSize = 13.sp, fontFamily = FontFamily.Monospace, maxLines = 1,
                overflow = TextOverflow.Ellipsis, modifier = Modifier.padding(start = 6.dp))
        }
        note?.let { Text(it, color = C.dim, fontSize = 12.sp, modifier = Modifier.padding(horizontal = 12.dp)) }
        when {
            err != null -> Err(err!!)
            img != null -> Box(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(10.dp)) {
                Image(img!!.asImageBitmap(), path, Modifier.fillMaxWidth())
            }
            text != null -> CodeLines(text!!.lines())
            note == null -> Loading()
        }
    }
}

@SuppressLint("SetJavaScriptEnabled")
@Composable
private fun PreviewPane(m: Machine, cwd: String?) {
    var data by remember { mutableStateOf<JSONObject?>(null) }
    var err by remember { mutableStateOf<String?>(null) }
    var url by remember { mutableStateOf<String?>(null) }
    var reload by remember { mutableStateOf(0) }
    LaunchedEffect(reload) {
        withContext(Dispatchers.IO) { runCatching { WorkApi.ports(m) } }
            .onSuccess { data = it; err = null }.onFailure { err = it.message }
    }
    url?.let { u ->
        var wv by remember { mutableStateOf<WebView?>(null) }
        BackHandler { if (wv?.canGoBack() == true) wv?.goBack() else url = null }
        Column(Modifier.fillMaxSize()) {
            Row(Modifier.fillMaxWidth().padding(8.dp), verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                Text("‹ 포트", color = C.accent, fontSize = 13.5.sp, modifier = Modifier.clickable { url = null }.padding(6.dp))
                Text("↻", color = C.accent, fontSize = 16.sp, modifier = Modifier.clickable { wv?.reload() }.padding(6.dp))
                Text(u.substringAfter("port=", ""), color = C.dim, fontSize = 12.sp)
            }
            AndroidView(factory = { ctx ->
                WebView(ctx).apply {
                    settings.javaScriptEnabled = true
                    settings.domStorageEnabled = true
                    settings.loadWithOverviewMode = true
                    settings.useWideViewPort = true
                    webViewClient = WebViewClient()
                    android.webkit.CookieManager.getInstance().setAcceptCookie(true)
                    // 모든 포트가 같은 주소라 앞 앱의 캐시가 남으면 그 앱이 뜬다(10-10 valley 고착) — 열 때마다 비운다
                    clearCache(true)
                    settings.cacheMode = android.webkit.WebSettings.LOAD_NO_CACHE
                    loadUrl(u)
                    wv = this
                }
            }, modifier = Modifier.fillMaxSize())
        }
        return
    }
    val d = data ?: run { err?.let { Err(it) } ?: Loading(); return }
    val ps = d.optJSONArray("ports")
    val all = (0 until (ps?.length() ?: 0)).map { ps!!.getJSONObject(it) }
    // 이 세션 폴더(또는 그 하위)에서 뜬 서버를 위로 — 보통 지금 만드는 앱이다
    fun mine(p: JSONObject) = cwd != null && p.str("cwd")?.let { it == cwd || it.startsWith("$cwd/") } == true
    val sorted = all.sortedWith(compareBy({ !mine(it) }, { it.optInt("port") }))
    Column(Modifier.fillMaxSize()) {
        Row(Modifier.fillMaxWidth().padding(12.dp), verticalAlignment = Alignment.CenterVertically) {
            Text("${m.label}에서 열려 있는 포트 — 누르면 폰에서 엽니다", color = C.dim, fontSize = 12.5.sp,
                modifier = Modifier.weight(1f))
            Text("새로고침", color = C.accent, fontSize = 13.sp, modifier = Modifier.clickable { reload++ }.padding(6.dp))
        }
        LazyColumn(Modifier.weight(1f)) {
            items(sorted) { p ->
                val port = p.optInt("port")
                Row(Modifier.fillMaxWidth().clickable { url = "${WorkApi.previewBase(m)}/__cmr/open?port=$port" }
                    .padding(horizontal = 12.dp, vertical = 10.dp), verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    Text(":$port", color = if (mine(p)) C.accent else C.text, fontSize = 15.sp,
                        fontFamily = FontFamily.Monospace, fontWeight = FontWeight.SemiBold, modifier = Modifier.width(72.dp))
                    Column(Modifier.weight(1f)) {
                        Text(p.optString("command"), color = C.text, fontSize = 13.sp)
                        Text(p.str("cwd") ?: "", color = C.dim, fontSize = 11.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    }
                    if (mine(p)) Text("이 세션", color = C.accent, fontSize = 11.sp,
                        modifier = Modifier.border(1.dp, C.accent, RoundedCornerShape(6.dp)).padding(horizontal = 6.dp, vertical = 1.dp))
                }
            }
        }
    }
}
