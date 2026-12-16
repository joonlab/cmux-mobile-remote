package kr.joonlab.cmuxremote

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.speech.RecognizerIntent
import androidx.compose.runtime.getValue
import androidx.compose.runtime.setValue
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.input.TextFieldValue
import kr.joonlab.core.ApiError
import kr.joonlab.core.Machine
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL

/*
 * P3 입력(2026-10-09) — 파일 올리기 · 음성 받아쓰기.
 *
 * 둘 다 **입력칸을 채울 뿐 보내지 않는다.** 사람이 읽고 ↑ 를 눌러야 나간다(핸드오프 P3: 자동 전송 금지).
 * 파일: 사진 선택기 또는 파일 선택기(여러 개) → 맥 에이전트 /upload(쓰기 게이트·이름 정리·500MB) →
 *       맥의 올리기 폴더(에이전트 CMR_UPLOAD_DIR, 기본 ~/Downloads/cmux-mobile)에 원래 이름으로 → 맥 경로를 입력칸에 넣는다.
 *       claude 는 프롬프트 속 경로를 Read 로 연다.
 * 음성: 안드로이드 음성 인식(RecognizerIntent, 오프라인 우선) → 받아쓴 글을 커서 자리에 넣는다.
 */

/** 폰이 고른 항목의 표시 이름·크기 — 맥에 이 이름으로 저장된다. */
fun nameAndSize(ctx: Context, uri: Uri): Pair<String, Long> {
    var name: String? = null
    var size = -1L
    ctx.contentResolver.query(uri, arrayOf(android.provider.OpenableColumns.DISPLAY_NAME,
        android.provider.OpenableColumns.SIZE), null, null, null)?.use { c ->
        if (c.moveToFirst()) {
            name = c.getString(0)
            if (!c.isNull(1)) size = c.getLong(1)
        }
    }
    if (name.isNullOrBlank()) {
        val ext = android.webkit.MimeTypeMap.getSingleton().getExtensionFromMimeType(ctx.contentResolver.getType(uri))
        name = "phone_" + java.text.SimpleDateFormat("yyyyMMdd_HHmmss", java.util.Locale.US).format(java.util.Date()) +
            (ext?.let { ".$it" } ?: "")
    }
    return name.orEmpty() to size
}

/**
 * 폰 파일 → 맥 올리기 폴더(원래 이름, 겹치면 « (2)»). 메모리에 통째로 올리지 않고 흘려 보낸다.
 * 돌려받는 것은 맥 경로.
 */
fun uploadUri(ctx: Context, m: Machine, surfaceId: String, uri: Uri): Pair<String, Long> {
    val (name, size) = nameAndSize(ctx, uri)
    val q = java.net.URLEncoder.encode(name, "UTF-8").replace("+", "%20")
    val c = (URL("${m.base}/api/v1/sessions/$surfaceId/upload?name=$q").openConnection() as HttpURLConnection).apply {
        connectTimeout = 6000; readTimeout = 120000
        requestMethod = "POST"; doOutput = true
        setRequestProperty("Content-Type", "application/octet-stream")
        if (size >= 0) setFixedLengthStreamingMode(size) else setChunkedStreamingMode(256 * 1024)
    }
    try {
        val ins = ctx.contentResolver.openInputStream(uri) ?: throw IllegalStateException("파일을 못 읽었습니다: $name")
        var sent = 0L
        ins.use { i -> c.outputStream.use { o -> sent = i.copyTo(o, 256 * 1024) } }
        val code = c.responseCode
        val body = (if (code in 200..299) c.inputStream else c.errorStream)?.bufferedReader()?.use { it.readText() } ?: ""
        val j = runCatching { JSONObject(body) }.getOrNull()
        if (code !in 200..299) throw ApiError("HTTP $code ${j?.optString("detail") ?: body.take(200)}", code)
        val path = j?.optString("path")?.takeIf { it.isNotBlank() } ?: throw ApiError("경로가 없는 응답")
        return path to sent
    } finally {
        c.disconnect()
    }
}

/** 입력칸에 넣을 경로 — 공백이 있으면 따옴표로 감싼다(claude 가 한 경로로 읽게). */
fun quotePath(p: String) = if (p.any { it.isWhitespace() }) "\"$p\"" else p

fun speechIntent(): Intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH)
    .putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
    .putExtra(RecognizerIntent.EXTRA_LANGUAGE, "ko-KR")
    .putExtra(RecognizerIntent.EXTRA_PREFER_OFFLINE, true)
    .putExtra(RecognizerIntent.EXTRA_PROMPT, "말하세요 — 받아쓴 글은 입력칸에 들어가고, 보내기는 직접 누릅니다")

/** 커서 자리에 끼운다 — 앞뒤가 글자면 공백 하나씩. */
fun insertAtCursor(v: TextFieldValue, piece: String): TextFieldValue {
    val a = v.selection.min; val b = v.selection.max
    val pre = if (a > 0 && !v.text[a - 1].isWhitespace()) " " else ""
    val post = if (b < v.text.length && !v.text[b].isWhitespace()) " " else ""
    val ins = pre + piece + post
    return TextFieldValue(v.text.substring(0, a) + ins + v.text.substring(b), TextRange(a + ins.length))
}

/**
 * 누르고-말하고-다시 누르기 받아쓰기(뜸 들여도 끊기지 않게).
 *
 * 안드로이드 인식기는 침묵이 몇 초 이어지면 한 덩어리를 끝낸다. 그래서 켜져 있는 동안은 덩어리가 끝날 때마다
 * 그 글을 [done] 에 모으고 **곧바로 다시 듣는다**(침묵·못 알아들음 오류도 다시 듣기). 사람이 멈춤을 누르면
 * 마지막 덩어리까지 받아 [done] 전체를 한 번에 돌려준다. 보내지는 않는다.
 */
/** 중간 결과가 새 덩어리로 바뀌었나 — 이전 것의 절반 미만으로 짧아졌고 앞 두 글자가 다르면. 고쳐 쓰기(앞 단어 수정)와 가른다. */
fun isNewUtterance(old: String, new: String): Boolean {
    if (old.isBlank() || new.isBlank()) return false
    if (new.startsWith(old.take(2))) return false
    return new.length < old.length / 2 || !old.take(2).equals(new.take(2), ignoreCase = true) && new.length <= 6
}

class Dictation(private val ctx: Context, private val onFinish: (String) -> Unit) {
    var active by androidx.compose.runtime.mutableStateOf(false); private set
    /** 지금까지 확정된 덩어리들 + 지금 듣는 중인 덩어리(화면 미리보기용). */
    var preview by androidx.compose.runtime.mutableStateOf(""); private set
    var error by androidx.compose.runtime.mutableStateOf<String?>(null)

    private val done = mutableListOf<String>()
    private var partial = ""
    private var stopping = false
    private var rec: android.speech.SpeechRecognizer? = null
    private val main = android.os.Handler(android.os.Looper.getMainLooper())

    private fun intent() = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH)
        .putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
        .putExtra(RecognizerIntent.EXTRA_LANGUAGE, "ko-KR")
        .putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true)
        .putExtra(RecognizerIntent.EXTRA_PREFER_OFFLINE, true)
        // 인식기가 받아 주면 침묵 허용을 늘린다(무시하는 엔진이 많다 — 그래서 아래 재시작이 본체다)
        .putExtra(RecognizerIntent.EXTRA_SPEECH_INPUT_COMPLETE_SILENCE_LENGTH_MILLIS, 6000L)
        .putExtra(RecognizerIntent.EXTRA_SPEECH_INPUT_POSSIBLY_COMPLETE_SILENCE_LENGTH_MILLIS, 6000L)

    private fun L(m: String) { android.util.Log.d("Dictation", m) }

    private fun show() { preview = (done + listOf(partial)).filter { it.isNotBlank() }.joinToString(" ") }

    private fun create(): android.speech.SpeechRecognizer {
        val r = if (android.speech.SpeechRecognizer.isOnDeviceRecognitionAvailable(ctx))
            android.speech.SpeechRecognizer.createOnDeviceSpeechRecognizer(ctx)
        else android.speech.SpeechRecognizer.createSpeechRecognizer(ctx)
        r.setRecognitionListener(object : android.speech.RecognitionListener {
            override fun onReadyForSpeech(p: android.os.Bundle?) {}
            override fun onBeginningOfSpeech() {}
            override fun onRmsChanged(v: Float) {}
            override fun onBufferReceived(b: ByteArray?) {}
            override fun onEndOfSpeech() {}
            override fun onEvent(t: Int, p: android.os.Bundle?) {}
            override fun onPartialResults(b: android.os.Bundle?) {
                val p = b?.getStringArrayList(android.speech.SpeechRecognizer.RESULTS_RECOGNITION)?.firstOrNull() ?: return
                // 실측(폴드8 10-09): 기기 안 인식기는 뜸을 들여도 세션을 안 끝내고, 다음 말부터 중간 결과를 **처음부터 다시** 보낸다.
                // 덩어리 끝 콜백이 없으니 «갑자기 짧아지고 앞이 달라지면 새 덩어리»로 보고 이전 것을 확정한다.
                if (isNewUtterance(partial, p)) { done += partial; L("partial reset → commit «$partial»") }
                partial = p; show()
            }
            override fun onSegmentResults(b: android.os.Bundle) {
                val s = b.getStringArrayList(android.speech.SpeechRecognizer.RESULTS_RECOGNITION)?.firstOrNull() ?: partial
                L("segment «$s»")
                if (s.isNotBlank()) done += s
                partial = ""; show()
            }
            override fun onEndOfSegmentedSession() { L("end of segmented session"); next() }
            override fun onResults(b: android.os.Bundle?) {
                val s = b?.getStringArrayList(android.speech.SpeechRecognizer.RESULTS_RECOGNITION)?.firstOrNull()
                    ?: partial
                L("results «$s»")
                if (s.isNotBlank()) done += s
                partial = ""; show()
                next()
            }
            override fun onError(code: Int) {
                L("error $code")
                // 침묵(SPEECH_TIMEOUT)·못 알아들음(NO_MATCH)은 뜸 들인 것 — 듣던 조각은 살리고 다시 듣는다
                if (partial.isNotBlank()) { done += partial; partial = ""; show() }
                when (code) {
                    android.speech.SpeechRecognizer.ERROR_INSUFFICIENT_PERMISSIONS -> { error = "마이크 권한이 없습니다"; finish() }
                    android.speech.SpeechRecognizer.ERROR_SPEECH_TIMEOUT,
                    android.speech.SpeechRecognizer.ERROR_NO_MATCH,
                    android.speech.SpeechRecognizer.ERROR_CLIENT -> next()
                    else -> { if (!stopping) main.postDelayed({ next() }, 400) else finish() }
                }
            }
        })
        return r
    }

    private fun next() {
        if (stopping || !active) { finish(); return }
        runCatching { rec?.startListening(intent()) }.onFailure { error = "듣기 실패: ${it.message}"; finish() }
    }

    fun start() {
        if (active) return
        if (!android.speech.SpeechRecognizer.isRecognitionAvailable(ctx)) { error = "이 폰에 음성 인식기가 없습니다"; return }
        done.clear(); partial = ""; stopping = false; error = null; preview = ""
        rec = create()
        active = true
        next()
    }

    /** 멈춤 — 듣던 덩어리의 결과(onResults)를 받고 끝낸다. 1.5초 안에 안 오면 들은 데까지로 끝낸다. */
    fun stop() {
        if (!active || stopping) return
        stopping = true
        runCatching { rec?.stopListening() }
        main.postDelayed({ finish() }, 1500)
    }

    private fun finish() {
        if (!active) return
        active = false
        main.removeCallbacksAndMessages(null)
        if (partial.isNotBlank()) { done += partial; partial = "" }
        runCatching { rec?.destroy() }; rec = null
        val text = done.joinToString(" ").trim()
        preview = ""
        if (text.isNotEmpty()) onFinish(text)
    }

    fun release() { stopping = true; finish() }
}
