package kr.joonlab.cmuxremote

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.Uri
import android.os.Build
import android.os.IBinder
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kr.joonlab.core.ApiError
import kr.joonlab.core.MACHINES
import kr.joonlab.core.Machine
import kr.joonlab.core.dbl
import kr.joonlab.core.str
import org.json.JSONObject

/*
 * P1 알림(2026-10-08) — 폴링 FGS 경로.
 *
 * 포그라운드 서비스가 두 맥 에이전트의 /events 를 **롱폴**로 받는다(에이전트 events.py). 이벤트가 생기는 순간 응답이 오므로
 * 지연은 맥의 감지 주기(≈2초)뿐이고, 요청은 25초에 한 번이다.
 *
 * 원칙:
 *  1. 세션당 알림 하나 — 태그 = 맥:세션. 상태가 바뀌면 같은 알림을 갈아 끼운다(쌓지 않는다)
 *  2. 소리는 권한·질문만. 작업 중은 조용한 진행 알림(Live Update 요청 → 폴드 Now Bar 후보), 턴 완료도 조용히
 *  3. 알림에서는 작은 결정만 — 권한 1/2/3. 질문은 앱의 질문 시트로 연다
 *  4. 권한 버튼도 앱과 같은 answer/permission API — 에이전트가 누르기 직전 화면 sig 를 다시 대조한다(바뀌었으면 409)
 *     잠금화면에서 누르면 잠금 해제부터(setAuthenticationRequired) — 남의 터미널에 쓰는 버튼이다
 */

object Watch {
    /** 앱 화면이 보이는 중 — 막힘이 와도 소리를 내지 않는다(이미 보고 있다). */
    @Volatile var visible = false

    const val CH_WATCH = "watch"
    const val CH_BLOCKED = "blocked"
    const val CH_BLOCKED_QUIET = "blocked_quiet"   // 이미 알고 있는 막힘(앱을 보는 중·첫 동기화) — 프레임워크엔 setSilent 가 없다
    const val CH_PROGRESS = "progress"
    const val CH_DONE = "done"
    const val SUMMARY_ID = 1
    const val ACTION_ANSWER = "kr.joonlab.cmuxremote.ANSWER"
    const val ACTION_STOP = "kr.joonlab.cmuxremote.STOP_WATCH"

    fun channels(ctx: Context) {
        val nm = ctx.getSystemService(NotificationManager::class.java)
        nm.createNotificationChannel(NotificationChannel(CH_WATCH, "감시 중(상주)", NotificationManager.IMPORTANCE_MIN).apply {
            description = "두 맥을 지켜보는 동안 떠 있는 알림"
        })
        nm.createNotificationChannel(NotificationChannel(CH_BLOCKED, "권한·질문 대기", NotificationManager.IMPORTANCE_HIGH).apply {
            description = "claude 가 사람의 답을 기다릴 때 — 소리·진동"
        })
        nm.createNotificationChannel(NotificationChannel(CH_BLOCKED_QUIET, "권한·질문 대기(조용히)", NotificationManager.IMPORTANCE_LOW).apply {
            description = "앱을 보는 중이거나 이미 알린 막힘"
        })
        // Live Update(promoted ongoing)는 MIN 채널이면 승격되지 않는다 → DEFAULT 에 소리만 끈다
        nm.createNotificationChannel(NotificationChannel(CH_PROGRESS, "작업 중", NotificationManager.IMPORTANCE_DEFAULT).apply {
            description = "진행 중인 턴 — 조용히"
            setSound(null, null); enableVibration(false)
        })
        nm.createNotificationChannel(NotificationChannel(CH_DONE, "턴 완료", NotificationManager.IMPORTANCE_LOW).apply {
            description = "작업이 끝나 입력을 기다림 — 조용히"
        })
    }

    fun start(ctx: Context) {
        ctx.getSharedPreferences("ui", Context.MODE_PRIVATE).edit().putBoolean("watch", true).apply()
        ctx.startForegroundService(Intent(ctx, WatchService::class.java))
    }
}

/** 에이전트 /events 의 탭 한 줄(유휴 탭은 오지 않는다). */
data class WTab(val surfaceId: String, val sessionId: String?, val status: String, val statusLabel: String,
                val title: String, val askText: String?, val since: Double?, val prompt: JSONObject?)

class WatchService : Service() {
    private var scope: CoroutineScope? = null
    private val nm by lazy { getSystemService(NotificationManager::class.java) }
    /** 맥별 마지막 스냅숏·연결 상태. */
    private val snaps = java.util.concurrent.ConcurrentHashMap<String, List<WTab>>()
    private val errors = java.util.concurrent.ConcurrentHashMap<String, String>()       // 맥 → 마지막 실패(붙으면 지운다)
    /** 태그 → 지금 떠 있는 알림 종류(blocked·progress·done). 상태 비교의 기준이다. */
    private val shown = HashMap<String, String>()
    /** 태그 → 막힘 알림을 만든 sig(권한 화면이 바뀌면 버튼을 새로 단다). */
    private val shownSig = HashMap<String, String?>()

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == Watch.ACTION_STOP) {
            getSharedPreferences("ui", MODE_PRIVATE).edit().putBoolean("watch", false).apply()
            stopForeground(STOP_FOREGROUND_REMOVE); stopSelf()
            return START_NOT_STICKY
        }
        Watch.channels(this)
        startForeground(Watch.SUMMARY_ID, summary(), ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE)
        if (scope == null) {
            scope = CoroutineScope(SupervisorJob() + Dispatchers.IO).also { s ->
                MACHINES.forEach { m -> s.launch { poll(m) } }
            }
        }
        return START_STICKY
    }

    override fun onDestroy() { scope?.cancel(); scope = null; super.onDestroy() }

    private suspend fun poll(m: Machine) {
        var epoch: String? = null
        var cursor: Long? = null
        var backoff = 5_000L
        while (scope?.isActive == true) {
            try {
                val d = Api.events(m, cursor, epoch, wait = 25)
                val tabs = d.optJSONArray("tabs")
                if (d.optBoolean("reset") || tabs != null) {
                    val first = epoch == null
                    snaps[m.key] = (0 until (tabs?.length() ?: 0)).map { i -> wtab(tabs!!.getJSONObject(i)) }
                    synchronized(this) { apply(m, quiet = first) }
                }
                val goneIds = d.optJSONArray("events")?.let { a ->
                    (0 until a.length()).map { a.getJSONObject(it) }.filter { it.optString("kind") == "gone" }
                        .mapNotNull { it.str("surfaceId") }
                }.orEmpty()
                if (goneIds.isNotEmpty()) synchronized(this) { forgetGone(m, goneIds) }
                epoch = d.str("epoch"); cursor = d.optLong("cursor")
                if (errors.remove(m.key) != null) refreshSummary()
                backoff = 5_000L
            } catch (e: Exception) {
                if (scope?.isActive != true) break
                errors[m.key] = e.message ?: e.javaClass.simpleName
                refreshSummary()
                delay(backoff)
                backoff = (backoff * 2).coerceAtMost(60_000L)
            }
        }
    }

    private fun wtab(t: JSONObject) = WTab(
        surfaceId = t.getString("surfaceId"), sessionId = t.str("sessionId"),
        status = t.optString("status", "unknown"), statusLabel = t.optString("statusLabel", ""),
        title = t.str("cleanTitle") ?: "(제목 없음)", askText = t.str("askText"),
        since = t.dbl("statusSince"), prompt = t.optJSONObject("prompt"),
    )

    /** 태그 = 맥:세션(세션을 모르면 탭). 같은 세션이 탭 둘에 열려 있어도 알림은 하나다. */
    private fun tagOf(m: Machine, t: WTab) = "${m.key}:${t.sessionId ?: t.surfaceId}"

    private fun rank(s: String) = when (s) {
        "permission", "question" -> 0; "running" -> 1; "workflow" -> 2; "background" -> 3; else -> 9
    }

    private fun apply(m: Machine, quiet: Boolean) {
        val tabs = snaps[m.key].orEmpty()
        val bySession = tabs.groupBy { tagOf(m, it) }.mapValues { (_, g) -> g.minBy { rank(it.status) } }
        for ((tag, t) in bySession) {
            when (t.status) {
                "permission", "question" -> {
                    val sig = t.prompt?.str("sig")
                    if (shown[tag] != "blocked" || shownSig[tag] != sig) {
                        // 다른 종류가 떠 있으면 지운다 — 같은 태그로 갈아 끼우면 onlyAlertOnce 로 소리가 안 난다
                        val fresh = shown[tag] != "blocked"
                        if (fresh) nm.cancel(tag, 0)
                        nm.notify(tag, 0, blocked(m, t, silent = quiet || Watch.visible || !fresh))
                        shown[tag] = "blocked"; shownSig[tag] = sig
                    }
                }
                "running", "workflow", "background" -> {
                    nm.notify(tag, 0, progress(m, t))           // 상태 문구가 바뀌어도 조용히 갈아 끼운다
                    shown[tag] = "progress"; shownSig.remove(tag)
                }
                else -> {                                        // waiting — 진행·막힘이 떠 있었으면 «완료»로
                    if (shown[tag] == "progress" || shown[tag] == "blocked") {
                        nm.notify(tag, 0, done(m, t)); shown[tag] = "done"; shownSig.remove(tag)
                    }
                }
            }
        }
        // 스냅숏에서 빠진 세션(유휴로 내려감) — 진행·막힘 알림은 낡았다 → 완료로 바꾸지 않고 지운다
        val mine = shown.keys.filter { it.startsWith("${m.key}:") && it !in bySession }
        for (tag in mine) if (shown[tag] != "done") { nm.cancel(tag, 0); shown.remove(tag); shownSig.remove(tag) }
        refreshSummary()
    }

    private fun forgetGone(m: Machine, surfaceIds: List<String>) {
        // 탭이 닫혔다 — 세션 태그를 모르면(세션 id 없는 탭) 탭 태그로 지운다
        for (sid in surfaceIds) {
            val tag = "${m.key}:$sid"
            if (shown.remove(tag) != null) { nm.cancel(tag, 0); shownSig.remove(tag) }
        }
    }

    // ───────────── 알림 만들기 ─────────────

    private fun openTab(m: Machine, t: WTab): PendingIntent {
        val i = Intent(Intent.ACTION_VIEW, Uri.parse("cmuxremote://tab/${m.key}/${t.surfaceId}"))
            .setPackage(packageName).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        return PendingIntent.getActivity(this, tagOf(m, t).hashCode(), i,
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
    }

    private fun base(ch: String, m: Machine, t: WTab) = Notification.Builder(this, ch)
        .setSmallIcon(R.mipmap.ic_launcher)
        .setContentTitle(t.title)
        .setSubText(m.label)
        .setContentIntent(openTab(m, t))
        .setCategory(Notification.CATEGORY_STATUS)
        .setVisibility(Notification.VISIBILITY_PRIVATE)
        .setOnlyAlertOnce(true)

    private fun blocked(m: Machine, t: WTab, silent: Boolean): Notification {
        val p = t.prompt
        val isPerm = t.status == "permission"
        val text = if (isPerm) {
            listOfNotNull(p?.str("title"), p?.str("line")?.takeIf { it.isNotBlank() }).joinToString(" · ")
                .ifBlank { p?.str("question") ?: "권한을 기다립니다" }
        } else t.askText ?: "질문에 답해 주세요"
        val opts = p?.optJSONArray("options")
        val all = (0 until (opts?.length() ?: 0)).map { opts!!.getJSONObject(it) }
        // 펼친 본문 — 명령 전체 + 선택지 전부(버튼 글자는 잘리므로 여기서 무엇을 누르는지 확인한다)
        val big = if (isPerm) buildString {
            append(listOfNotNull(p?.str("title"), p?.str("body")?.takeIf { it.isNotBlank() }).joinToString("\n"))
            p?.str("question")?.let { append("\n").append(it) }
            all.forEach { append("\n").append(it.optInt("n")).append(". ").append(it.optString("label")) }
        } else text
        val b = base(if (silent) Watch.CH_BLOCKED_QUIET else Watch.CH_BLOCKED, m, t)
            .setContentText(text)
            .setStyle(Notification.BigTextStyle().bigText(big))
            .setCategory(Notification.CATEGORY_MESSAGE)
            .setColor(0xFFE5484D.toInt())
            .setPublicVersion(Notification.Builder(this, Watch.CH_BLOCKED).setSmallIcon(R.mipmap.ic_launcher)
                .setContentTitle(if (isPerm) "권한 대기" else "질문 대기").setSubText(m.label).build())
        if (isPerm && p != null) {
            val sig = p.str("sig")
            if (sig != null && all.isNotEmpty()) {
                for (o in permButtons(all)) {
                    val n = o.getInt("n")
                    val label = o.optString("label").let { if (it.length > 18) it.take(17) + "…" else it }
                    val pi = PendingIntent.getBroadcast(this, (tagOf(m, t) + n).hashCode(),
                        Intent(this, AnswerReceiver::class.java).setAction(Watch.ACTION_ANSWER)
                            .putExtra("machine", m.key).putExtra("surfaceId", t.surfaceId)
                            .putExtra("sig", sig).putExtra("n", n).putExtra("label", o.optString("label"))
                            .putExtra("tag", tagOf(m, t)).putExtra("title", t.title),
                        PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
                    b.addAction(Notification.Action.Builder(null, "$n. $label", pi)
                        .setAuthenticationRequired(true).build())
                }
            }
        } else if (!isPerm) {
            b.addAction(Notification.Action.Builder(null, "답하러 가기", openTab(m, t)).build())
        }
        return b.build()
    }

    /**
     * 알림 버튼은 셋까지다. 앞에서 셋을 자르면 «No» 가 빠지고 «auto mode 로 전환»이 올라온다(실측 10-08: Yes · 항상 허용 ·
     * auto 전환 · No). 그래서 1번 · (2번이 모드 전환이 아니면 2번) · 마지막 «No» 로 고른다. 모드 전환은 앱에서만.
     */
    private fun permButtons(all: List<JSONObject>): List<JSONObject> {
        fun lbl(o: JSONObject) = o.optString("label").lowercase()
        val no = all.lastOrNull { lbl(it).startsWith("no") }
        val yes = all.filter { it !== no && "mode" !in lbl(it) }
        return (yes.take(if (no != null) 2 else 3) + listOfNotNull(no))
    }

    private fun progress(m: Machine, t: WTab): Notification {
        val b = base(Watch.CH_PROGRESS, m, t)
            .setContentText(t.statusLabel)
            .setOngoing(true)
            .setUsesChronometer(t.since != null)
            .setShowWhen(t.since != null)
            .setWhen(((t.since ?: 0.0) * 1000).toLong().takeIf { it > 0 } ?: System.currentTimeMillis())
        if (Build.VERSION.SDK_INT >= 36) {
            // Live Update — 상태 표시줄 칩·잠금화면 위쪽. 폴드8 Now Bar 에 뜨는지는 실기기로 확인(핸드오프 P1)
            b.setStyle(Notification.ProgressStyle().setProgressIndeterminate(true))
            // compileSdk 36 jar 엔 setRequestPromotedOngoing 이 없다(36.1) — NotificationCompat 과 같은 extra 키로 요청
            b.addExtras(android.os.Bundle().apply { putBoolean("android.requestPromotedOngoing", true) })
            b.setShortCriticalText(t.statusLabel.take(7))
        }
        return b.build()
    }

    private fun done(m: Machine, t: WTab): Notification =
        base(Watch.CH_DONE, m, t)
            .setContentText("턴 완료 — 입력을 기다립니다")
            .setAutoCancel(true)
            .setTimeoutAfter(60 * 60 * 1000L)
            .build()

    private fun summary(): Notification {
        val all = snaps.values.flatten()
        val blockedN = all.count { it.status == "permission" || it.status == "question" }
        val busyN = all.count { it.status == "running" || it.status == "workflow" || it.status == "background" }
        val down = MACHINES.filter { errors.containsKey(it.key) }.map { it.label }
        val text = buildString {
            append("막힘 $blockedN · 작업 중 $busyN")
            if (down.isNotEmpty()) append(" · ${down.joinToString()} 연결 안 됨")
        }
        val stop = PendingIntent.getService(this, 2, Intent(this, WatchService::class.java).setAction(Watch.ACTION_STOP),
            PendingIntent.FLAG_IMMUTABLE)
        val open = PendingIntent.getActivity(this, 1, Intent(this, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE)
        return Notification.Builder(this, Watch.CH_WATCH)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle("관제실 감시 중")
            .setContentText(text)
            .setContentIntent(open)
            .setOngoing(true)
            .addAction(Notification.Action.Builder(null, "끄기(앱을 열면 다시 켜짐)", stop).build())
            .build()
    }

    @Synchronized private fun refreshSummary() { nm.notify(Watch.SUMMARY_ID, summary()) }
}

/** 알림의 권한 버튼 — 앱 시트와 같은 API. 화면이 바뀌었으면(409) 누르지 않고 그렇게 알린다. */
class AnswerReceiver : BroadcastReceiver() {
    override fun onReceive(ctx: Context, intent: Intent) {
        if (intent.action != Watch.ACTION_ANSWER) return
        val m = MACHINES.firstOrNull { it.key == intent.getStringExtra("machine") } ?: return
        val sid = intent.getStringExtra("surfaceId") ?: return
        val sig = intent.getStringExtra("sig") ?: return
        val n = intent.getIntExtra("n", -1)
        val tag = intent.getStringExtra("tag") ?: return
        val title = intent.getStringExtra("title") ?: ""
        val label = intent.getStringExtra("label") ?: "$n"
        val pending = goAsync()
        val nm = ctx.getSystemService(NotificationManager::class.java)
        Thread {
            val msg = try {
                val r = Api.answerPermission(m, sid, sig, n)
                if (r.optBoolean("ok")) "답함 — $n. $label" else "눌렀지만 화면이 그대로입니다 — 앱에서 확인하세요"
            } catch (e: ApiError) {
                if (e.code == 409) "화면이 바뀌어 누르지 않았습니다 — 눌러서 앱에서 보기" else "실패: ${e.message}"
            } catch (e: Exception) {
                "연결 실패: ${e.message}"
            }
            val open = PendingIntent.getActivity(ctx, tag.hashCode(),
                Intent(Intent.ACTION_VIEW, Uri.parse("cmuxremote://tab/${m.key}/$sid")).setPackage(ctx.packageName)
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
            // 같은 태그로 덮는다 — 다음 감지에서 진행·완료 알림으로 다시 바뀐다
            nm.notify(tag, 0, Notification.Builder(ctx, Watch.CH_DONE).setSmallIcon(R.mipmap.ic_launcher)
                .setContentTitle(title).setSubText(m.label).setContentText(msg).setContentIntent(open)
                .setAutoCancel(true).setTimeoutAfter(10 * 60 * 1000L).build())
            pending.finish()
        }.start()
    }
}

/** 재부팅 뒤 — 꺼 두지 않았으면 다시 감시. */
class BootReceiver : BroadcastReceiver() {
    override fun onReceive(ctx: Context, intent: Intent) {
        if (intent.action != Intent.ACTION_BOOT_COMPLETED) return
        if (ctx.getSharedPreferences("ui", Context.MODE_PRIVATE).getBoolean("watch", false)) {
            runCatching { ctx.startForegroundService(Intent(ctx, WatchService::class.java)) }
        }
    }
}
