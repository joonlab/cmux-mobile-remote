"""상태가 바뀐 탭 — 폰 알림용 이벤트 피드(P1, 2026-10-08).

폰은 이 피드를 **롱폴**로 받는다(`GET /events?after=<커서>&wait=25`). 이벤트가 없으면 최대 wait 초 붙잡고 있다가
생기는 순간 돌려준다 → 폴링인데도 지연은 감지 주기(≈2초)뿐이고, 요청은 25초에 한 번이다.

왜 서버가 전이를 적나: 폰이 스냅숏만 비교하면 두 번 받는 사이 «작업 중 → 대기 → 작업 중»이 지나가 버린다
(턴 완료를 놓친다). 전이는 직전 상태를 들고 있어야만 알 수 있다 — nav 의 _PREV_STATUS 와 같은 이유.

⚠️ 프로세스 메모리다. 에이전트가 재시작하면 epoch 가 바뀌고, 폰은 reset 을 받아 스냅숏(tabs)부터 다시 맞춘다.
   그때 놓치는 건 재시작 사이에 지나간 전이뿐이다.
"""
import collections
import threading
import time
import uuid

BLOCKED = {"permission", "question"}
BUSY = {"running", "workflow", "background"}
QUIET = {"idle", "unknown"}             # 폰이 알림으로 띄울 일이 없는 상태
# 폰에 내보낼 탭 필드 — 알림 한 장에 필요한 것만
TAB_KEYS = ("surfaceId", "surfaceRef", "sessionId", "status", "statusLabel", "cleanTitle",
            "workspaceTitle", "askText", "lastPromptText", "sameSessionTabs")


def kind_of(prev, cur):
    """전이 → 알림 종류. None 이면 폰이 알 필요 없는 전이."""
    if cur == prev:
        return None
    if cur in BLOCKED:
        return "blocked"                     # 소리 — 사람이 답해야 풀린다
    if prev in BLOCKED and cur in BUSY:
        return "unblocked"                   # 답을 받아 다시 일한다 — 막힘 알림을 진행 알림으로 바꾼다
    if cur in BUSY and prev not in BUSY:
        return "started"
    if prev in BUSY | BLOCKED and cur not in BUSY | BLOCKED:
        return "done"                        # 조용히 — 턴이 끝났다(또는 사람이 답해 막힘이 풀린 뒤 끝났다)
    return "changed"


class Feed:
    def __init__(self, cap=500):
        self.epoch = uuid.uuid4().hex[:8]
        self.seq = 0
        self.buf = collections.deque(maxlen=cap)
        self.cond = threading.Condition()
        self.prev = {}          # surfaceId → status
        self.since = {}         # surfaceId → 그 상태가 된 시각
        self.tabs = []          # 마지막 관측(폰용으로 줄인 것)
        self.observed_at = None
        self.error = None

    def _emit(self, ev):
        self.seq += 1
        ev["seq"] = self.seq
        self.buf.append(ev)

    def observe(self, tabs, now=None, prompt_of=None):
        """nav.collect()["tabs"] 한 번 → 전이 이벤트 적립 + 스냅숏 갱신.
        prompt_of(tab) 는 권한 대기 탭의 화면 프롬프트(sig·선택지) — 알림 버튼에 필요하다."""
        now = now or time.time()
        snap = []
        with self.cond:
            first = self.observed_at is None
            alive = set()
            for t in tabs:
                sid = t.get("surfaceId")
                if not sid:
                    continue
                alive.add(sid)
                cur = t.get("status") or "unknown"
                prev = self.prev.get(sid)
                if prev != cur:
                    self.since[sid] = now
                    k = None if first else kind_of(prev, cur)   # 첫 관측은 전이가 아니다(이미 그랬다)
                    if k:
                        self._emit({"at": now, "kind": k, "from": prev, "to": cur, "surfaceId": sid,
                                    "sessionId": t.get("sessionId"), "title": t.get("cleanTitle")})
                    self.prev[sid] = cur
                row = {k: t.get(k) for k in TAB_KEYS}
                row["statusSince"] = self.since.get(sid)
                if cur == "permission" and prompt_of:
                    row["prompt"] = prompt_of(t)
                snap.append(row)
            for sid in [s for s in self.prev if s not in alive]:
                prev = self.prev.pop(sid)
                self.since.pop(sid, None)
                self._emit({"at": now, "kind": "gone", "from": prev, "to": None, "surfaceId": sid,
                            "sessionId": None, "title": None})
            self.tabs = snap
            self.observed_at = now
            self.error = None
            self.cond.notify_all()

    def fail(self, msg):
        with self.cond:
            self.error = msg
            self.cond.notify_all()

    def read(self, after=None, epoch=None, wait=0.0):
        """after 뒤의 이벤트. epoch 가 다르거나 커서가 버퍼 밖이면 reset=True(폰은 스냅숏으로 다시 맞춘다)."""
        deadline = time.time() + max(0.0, wait)
        with self.cond:
            while True:
                reset = (epoch is not None and epoch != self.epoch) or (
                    after is not None and self.buf and after < self.buf[0]["seq"] - 1) or (
                    after is not None and after > self.seq)
                cur = 0 if (after is None or reset) else after
                evs = [e for e in self.buf if e["seq"] > cur]
                left = deadline - time.time()
                # 처음 붙는 폰(after 없음)·reset 은 바로 돌려준다 — 스냅숏이 필요하다
                if evs or reset or after is None or left <= 0:
                    full = bool(reset or after is None)
                    # 스냅숏은 맞출 일이 있을 때만, 알림에 쓸 탭만 — 유휴 탭이 100개 넘게 쌓여 있다(실측 10-08)
                    tabs = ([t for t in self.tabs if t["status"] not in QUIET]
                            if full or evs else None)
                    return {"epoch": self.epoch, "cursor": self.seq, "reset": full,
                            "events": [] if after is None else evs, "tabs": tabs,
                            "observedAt": self.observed_at, "error": self.error}
                self.cond.wait(left)


def run_forever(feed, collect, prompt_of=None, every=2.0):
    while True:
        try:
            feed.observe(collect(), prompt_of=prompt_of)
        except Exception as e:                                 # noqa: BLE001
            feed.fail(f"탭 수집 실패: {e}")
        time.sleep(every)
