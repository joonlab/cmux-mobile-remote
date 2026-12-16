"""사용량·컨텍스트 링(P2, 2026-10-09) — 상태줄 사이드카를 읽는다.

원천: `~/.claude/statusline.sh` 가 그릴 때마다 Claude Code 가 넘겨준 값을 `~/Library/Caches/cmr-statusline/<세션>.json` 에 쓴다
      {at, account, sessionId, model, window, usage, usedPct, rate{five_hour, seven_day}}.
      ~/.claude 는 Syncthing 이 나르므로 사이드카는 그 밖에 둔다(맥마다 따로).

왜 이 경로인가: 컨텍스트 창 크기(모델·1M 여부)와 그 세션 계정의 5h/7d 는 Claude Code 만 정확히 안다. transcript 로
               추정하면 창 크기를 맞혀야 하고, 계정 한도는 API 를 따로 불러야 한다(claude-as usage = haiku 요청).
한계: 상태줄이 한 번도 안 그려진 세션(이 기능 전부터 멈춰 있던 세션)은 사이드카가 없다 → None(«모름»). 0 으로 내지 않는다.
"""
import glob
import json
import os
import time

DIR = os.environ.get("CMR_STATUSLINE_DIR", os.path.expanduser("~/Library/Caches/cmr-statusline"))
ACCOUNT_MAX_AGE = 7 * 86400      # 이보다 오래된 사이드카의 계정 한도는 버린다


def _load(path):
    try:
        with open(path, encoding="utf-8") as f:
            return json.load(f)
    except (OSError, ValueError):
        return None


_TAIL = 512 * 1024
_TX_CACHE = {}                   # path → (mtime, size, 결과) — 목록은 5초마다 불린다


_WIN_CACHE = {"at": 0.0, "d": None, "val": {}}


def _windows(d):
    """사이드카에서 관측한 모델 → 컨텍스트 창 크기. transcript 엔 창 크기가 없다. 탭마다 불리므로 30초 캐시."""
    if _WIN_CACHE["d"] == d and time.time() - _WIN_CACHE["at"] < 30:
        return _WIN_CACHE["val"]
    w = {}
    for p in glob.glob(os.path.join(d, "*.json")):
        j = _load(p)
        if j and j.get("model") and j.get("window"):
            w[j["model"]] = max(w.get(j["model"], 0), j["window"])
    _WIN_CACHE.update(at=time.time(), d=d, val=w)
    return w


def from_transcript(path):
    """transcript 꼬리에서 마지막 본 세션 응답의 usage·모델. 서브에이전트(isSidechain) 줄은 뺀다."""
    try:
        st = os.stat(path)
    except OSError:
        return None
    hit = _TX_CACHE.get(path)
    if hit and hit[0] == st.st_mtime and hit[1] == st.st_size:
        return hit[2]
    out = None
    try:
        with open(path, "rb") as f:
            f.seek(max(0, st.st_size - _TAIL))
            lines = f.read().splitlines()
        for raw in reversed(lines):
            if b'"usage"' not in raw or b'"assistant"' not in raw:
                continue
            try:
                e = json.loads(raw)
            except ValueError:
                continue
            m = e.get("message") or {}
            if e.get("type") != "assistant" or e.get("isSidechain") or not m.get("usage"):
                continue
            if m.get("model") == "<synthetic>":
                continue
            u = m["usage"]
            out = {"used": sum(int(u.get(k) or 0) for k in
                               ("input_tokens", "cache_creation_input_tokens", "cache_read_input_tokens")),
                   "model": m.get("model")}
            break
    except OSError:
        out = None
    _TX_CACHE[path] = (st.st_mtime, st.st_size, out)
    if len(_TX_CACHE) > 500:
        _TX_CACHE.clear()
    return out


def context(session_id, d=DIR, transcript=None):
    """세션 하나의 컨텍스트 사용량. 사이드카가 없으면 transcript 로 추정(source=transcript). 둘 다 없으면 None."""
    if not session_id:
        return None
    j = _load(os.path.join(d, f"{session_id}.json"))
    if not j:
        t = from_transcript(transcript) if transcript else None
        if not t or not t["used"]:
            return None
        win = _windows(d).get(t["model"])
        return {"pct": round(t["used"] * 100 / win) if win else None, "used": t["used"], "window": win,
                "model": t["model"], "account": None, "at": None, "source": "transcript"}
    u = j.get("usage") or {}
    used = sum(int(u.get(k) or 0) for k in ("input_tokens", "cache_creation_input_tokens", "cache_read_input_tokens"))
    win = j.get("window")
    pct = j.get("usedPct")
    if pct is None and win and used:
        pct = round(used * 100 / win)
    if pct is None:
        return None
    return {"pct": pct, "used": used or None, "window": win, "model": j.get("model"),
            "account": j.get("account"), "at": j.get("at"), "source": "statusline"}


def _window(r, now):
    if not isinstance(r, dict) or r.get("used_percentage") is None:
        return None
    reset = r.get("resets_at")
    # 리셋 시각이 지났으면 그 값은 지난 창의 것이다 — 0 으로 바꾸지 않고 «지남»으로 드러낸다
    return {"pct": r["used_percentage"], "resetsAt": reset, "expired": bool(reset and reset < now)}


def accounts(d=DIR, now=None):
    """계정별 5h·7d — 계정마다 가장 최근 사이드카의 값."""
    now = now or time.time()
    best = {}
    for p in glob.glob(os.path.join(d, "*.json")):
        j = _load(p)
        if not j or not j.get("rate") or not j.get("at") or now - j["at"] > ACCOUNT_MAX_AGE:
            continue
        acct = j.get("account") or "default"
        if acct not in best or j["at"] > best[acct]["at"]:
            best[acct] = j
    out = []
    for acct, j in sorted(best.items()):
        r = j["rate"]
        out.append({"account": acct, "at": j["at"],
                    "fiveHour": _window(r.get("five_hour"), now),
                    "sevenDay": _window(r.get("seven_day"), now)})
    return out
