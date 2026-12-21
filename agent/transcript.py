"""Claude Code 세션 .jsonl → 폰에서 읽을 채팅 항목.

화면 덤프(read-screen)가 아니라 transcript 가 «이전 메시지를 편하게 읽는» 정본이다.
구조가 있어서 사람 말·Claude 답·도구 호출을 갈라 그릴 수 있다.

실측(2026-09-25, 이 세션 파일): assistant 는 **블록 하나가 한 줄**이다(text · tool_use · thinking
이 각각 다른 줄). tool_result 는 type=user 줄의 content 리스트에 실려 온다. 사람이 친 프롬프트는
content 가 문자열이고 promptSource 가 붙는다(cmux 대시보드와 같은 판정).

파일이 수 MB 라 통째로 읽지 않는다. **뒤에서부터** 청크로 읽어 항목을 limit 개 모으고,
더 옛날로 갈 때 쓸 커서(바이트 오프셋)를 돌려준다.
"""
import json
import os
import re
import time
import unicodedata
from datetime import datetime

import textclean as nav  # 원래는 cmux 대시보드의 nav — 필요한 정규식만 옮겼다

CHUNK = 256 * 1024
MAX_TEXT = 20_000          # 한 항목의 본문 상한 — 거대한 붙여넣기 하나가 화면을 막지 않게
_CMD_NAME = re.compile(r"<command-name>\s*(.*?)\s*</command-name>", re.S)
_CMD_ARGS = re.compile(r"<command-args>\s*(.*?)\s*</command-args>", re.S)
_TAGS = re.compile(r"<[^>]+>")

# ── 웹 v2 인덱서(~/.claude/update-index.py, 2026-10-04)와 같은 규칙 ──
# ! 명령: 입력(<bash-input>)은 사람이 친 명령, 출력(<bash-stdout>/<bash-stderr>)은 도구 출력이다.
_BASH_INPUT = re.compile(r"<bash-input>(.*?)</bash-input>", re.S)
# 에이전트 팀 팀메이트·다른 Claude 세션의 메시지는 type:'user' 줄로 들어온다 — 사람이 친 말이 아니다.
# update-index.py 의 TEAMMATE_BLOCK_RE · PEER_PREAMBLE_RE · PEER_WARNING_RE · unwrap_teammate_text 를 그대로 옮겼다.
_TEAMMATE_BLOCK = re.compile(
    r"<(teammate-message|agent-message|cross-session-message)\b[^>]*>(.*?)</\1>", re.S)
_PEER_PREAMBLE = re.compile(r"^\s*Another Claude session sent a message[^\n]{0,80}:\s*")
_PEER_WARNING = re.compile(
    r"(?:IMPORTANT: This is NOT from your user|This came from another Claude session).*$", re.S)
_PEER_FROM = re.compile(r"<(?:teammate-message|agent-message|cross-session-message)\b[^>]*?"
                        r"\b(?:teammate_id|from)=\"([^\"]+)\"")
COMPACT_HEAD = "This session is being continued"
PEER_TEXT = 2000           # peer 칩 본문 상한 — 칩은 펼쳐도 30줄이다
SUMMARY_TEXT = 4000        # compact 요약 칩에 싣는 본문 상한
PEEK_BYTES = 512 * 1024    # 옛 페이지에서 enqueue 중복을 가리려고 앞(더 새 쪽)을 들여다보는 양


def unwrap_teammate_text(text):
    """팀메이트/피어 메시지에서 사람이 읽는 본문만 뽑아낸다(update-index.py 와 같은 규칙).

    JSON 페이로드 블록(idle/shutdown 같은 라이프사이클 알림)은 통째로 버리고, 텍스트 본문만 이어붙인다.
    팀메이트 블록이 없으면 원문을 그대로 돌려준다."""
    if "<teammate-message" not in text and "<agent-message" not in text \
            and "<cross-session-message" not in text:
        return text
    bodies = []
    for _tag, body in _TEAMMATE_BLOCK.findall(text):
        body = body.strip()
        if body.startswith("{"):
            continue          # 프로토콜 JSON — 사람이 읽을 내용 없음
        if body:
            bodies.append(body)
    leftover = _PEER_WARNING.sub(
        "", _PEER_PREAMBLE.sub("", _TEAMMATE_BLOCK.sub("", text))).strip()
    if leftover:
        bodies.append(leftover)
    return "\n\n".join(bodies)


def is_peer_text(text):
    return bool(_TEAMMATE_BLOCK.search(text) or _PEER_PREAMBLE.match(text))


def _dkey(text):
    """중복 판정 키 — NFC + 공백 제거, 앞 200자(인덱서의 sys_prompts 키와 같다)."""
    return re.sub(r"\s+", "", unicodedata.normalize("NFC", text or ""))[:200]


# 실측(2026-09-25): 4.0GB 세션 하나의 끝 50MB 에 줄이 53개뿐이었다 — 한 줄이 평균 1MB, 대부분 `progress`.
# 40개를 모으려고 수백 MB 를 거슬러 올라가며 거대한 줄을 통째로 모으고 json.loads 하다가 pm2 메모리 상한(512M)에
# 걸려 에이전트가 재시작됐다. 그래서 ① 한 줄이 LINE_CAP 을 넘으면 모으지 않는다(머리만 본다)
# ② 한 페이지가 훑는 **시간**을 SCAN_SEC 로 자른다(못 채우면 거기까지 + 이어서 읽을 커서).
#   바이트(64MB)로 자르면 progress 만 수백 MB 이어지는 구간에서 빈 페이지가 연달아 나왔다 — 큰 줄은 머리만 읽어
#   64MB 를 46ms 에 넘기므로 시간으로 자른다. 메모리는 ① 이 지킨다.
LINE_CAP = 4 * 1024 * 1024
SCAN_SEC = 1.5
HEAD = 4096
_HEAD_TYPE = re.compile(rb'"type"\s*:\s*"([a-z_-]+)"')


def _lines_backward(path, end, line_cap=LINE_CAP):
    """[0, end) 안의 줄을 **뒤에서부터** (시작 오프셋, bytes 또는 None, 길이) 로 낸다. 빈 줄은 건너뛴다.
    line_cap 을 넘는 줄은 내용을 모으지 않고 None 으로 낸다(메모리를 지키려고) — 호출자가 머리만 따로 읽는다."""
    with open(path, "rb") as f:
        pos, tail, tail_len, big, tail_end = end, [], 0, False, end   # tail = 아직 앞이 안 끝난 줄의 조각들(뒤→앞)
        while pos > 0:
            start = max(0, pos - CHUNK)
            f.seek(start)
            chunk = f.read(pos - start)
            pos = start
            idx = len(chunk)
            while True:
                nl = chunk.rfind(b"\n", 0, idx)
                if nl < 0:                              # 이 조각 앞부분은 아직 줄의 중간이다
                    if not big:
                        tail.append(chunk[:idx])
                        tail_len += idx
                        if tail_len > line_cap:
                            big, tail, tail_len = True, [], 0
                    break
                lstart = start + nl + 1
                n = tail_end - lstart
                if big or n > line_cap:                 # 조각 하나 안에 통째로 든 큰 줄도 같은 규칙
                    yield lstart, None, n
                else:
                    tail.append(chunk[nl + 1:idx])
                    line = b"".join(reversed(tail))
                    if line.strip():
                        yield lstart, line, n
                tail, tail_len, big, tail_end = [], 0, False, lstart - 1
                idx = nl
        if big or tail_end > line_cap:
            yield 0, None, tail_end
        elif tail:
            line = b"".join(reversed(tail))
            if line.strip():
                yield 0, line, len(line)


def _wanted(raw):
    """해석할 가치가 있는 줄인가 — 머리 HEAD 바이트만 본다. parse_line 은 user·assistant 만 쓴다.

    머리에서 **처음** 나오는 "type" 값으로 가른다. 실측(2026-09-25, 이 세션 전 줄): user 줄은 `user`,
    assistant 줄은 `message`(키 순서가 message 먼저라 안쪽 type 이 먼저 잡힌다 — 383/384) 또는 `assistant`,
    progress·attachment 등 나머지는 자기 이름이 먼저 나온다. ⚠️ `assistant` 만 받으면 Claude 답이 전부 사라진다."""
    head = raw[:HEAD]
    if b'"isSidechain":true' in head:
        return False
    m = _HEAD_TYPE.search(head)
    # 작업 도중 보낸 사람 메시지(queued_prompt). 키 순서상 안쪽 "type":"queued_command" 가 먼저 잡힌다(실측)
    if m and m.group(1) in (b"attachment", b"queued_command"):
        return b'"queued_command"' in head
    # 작업 도중 보낸 말이 queue-operation(enqueue) 줄에만 남는 경우(실측 2026-10-04, 5731cca6:3243)
    # popAll = 줄 선 말을 입력창으로 되돌림(고쳐서 다시 보낸다) — 되돌린 enqueue 를 가리는 데만 쓴다
    if m and m.group(1) == b"queue-operation":
        return b'"enqueue"' in head or b'"popAll"' in head
    # /loop·예약 작업 발화(scheduled_task_fire) — 화면엔 안 그리고 enqueue 가 «시스템 프롬프트»인지 가리는 데만 쓴다
    if m and m.group(1) == b"system":
        return b"scheduled_task_fire" in head or b'"away_summary"' in head
    return m is None or m.group(1) in (b"user", b"assistant", b"message")


def queued_prompt(o):
    """작업 도중 보낸 사람 메시지면 그 본문(문자열 또는 content 블록 목록), 아니면 None.

    Claude 가 일하는 중에 입력한 말은 `user` 줄이 아니라 **첨부로** 남는다(실측 2026-09-30, 세션 bd6beedf
    «참고로 이 노트북 네트워크는 10분 있으면 끊어질거야»):
        {"type":"attachment","attachment":{"type":"queued_command","commandMode":"prompt",
         "origin":{"kind":"human"},"prompt":"…"}}
    `user` 줄만 읽으면 이 말이 통째로 빠진다. 전 세션 대조에서 흡수된(absorbed_mid_turn) 사람 발화는
    전부 이 첨부나 user 줄로 남아 있었다(빠진 것 0). 같은 모양의 `origin.kind:"peer"`(에이전트끼리 보낸 말)와
    `commandMode:"task-notification"`(백그라운드 완료 알림)은 사람 말이 아니라 뺀다. origin 이 없는 건 옛 버전의 사람 말이다.
    """
    if o.get("type") != "attachment":
        return None
    a = o.get("attachment") or {}
    if a.get("type") != "queued_command" or a.get("commandMode") != "prompt":
        return None
    if (a.get("origin") or {}).get("kind") not in (None, "human"):
        return None
    return a.get("prompt")


def _big_line_item(f, off, length):
    """모으지 않은 거대한 줄 → 사람·Claude 메시지면 «생략» 칩, 그 밖(progress 등)은 None."""
    f.seek(off)
    head = f.read(HEAD)
    if b'"isSidechain":true' in head:
        return None
    m = _HEAD_TYPE.search(head)
    typ = m.group(1).decode() if m else "?"
    if typ not in ("user", "assistant"):
        return None
    u = re.search(rb'"uuid"\s*:\s*"([0-9a-fA-F-]+)"', head)
    return {"id": u.group(1).decode() if u else f"big-{off}", "ts": None, "kind": "system",
            "text": f"[{'사람' if typ == 'user' else 'Claude'} 메시지 {length / 1048576:.1f}MB — 너무 커서 생략]"}


def _ts(o):
    s = o.get("timestamp")
    if not s:
        return None
    try:
        return datetime.fromisoformat(s.replace("Z", "+00:00")).timestamp()
    except ValueError:
        return None


def _clip(t):
    return t if len(t) <= MAX_TEXT else t[:MAX_TEXT] + f"\n… ({len(t) - MAX_TEXT}자 생략)"


def clean_user_text(txt):
    """사람 발화에서 주입된 꼬리(system-reminder·훅 출력·스킬 라우터)만 떼고 **본문은 전부** 남긴다.
    대시보드 nav.clean_prompt 는 미리보기용이라 180자로 자르고 공백을 뭉갠다 — 여기선 쓰지 않는다."""
    t = nav._SYSREM.sub("", txt or "")
    t = nav._HOOK_TAIL.sub("", t)
    t = nav._LINE_NOISE.sub("", t)
    return t.strip()


def tool_summary(name, inp):
    """도구 호출 한 줄 요약. 폰에서는 접힌 칩 한 줄로 보인다."""
    inp = inp if isinstance(inp, dict) else {}
    key = {
        "Bash": "command", "Read": "file_path", "Edit": "file_path", "Write": "file_path",
        "NotebookEdit": "notebook_path", "Grep": "pattern", "Glob": "pattern",
        "Agent": "description", "Skill": "skill", "WebSearch": "query", "WebFetch": "url",
        "ToolSearch": "query", "Artifact": "action",
    }.get(name)
    val = inp.get(key) if key else None
    if val is None:
        val = next((v for v in inp.values() if isinstance(v, str) and v.strip()), "")
    val = str(val).strip().splitlines()[0] if str(val).strip() else ""
    return val[:200]


def _result_text(block):
    c = block.get("content")
    if isinstance(c, str):
        return c
    if isinstance(c, list):
        return "\n".join(x.get("text", "") for x in c if isinstance(x, dict) and x.get("type") == "text")
    return ""


def _peer_item(base, text):
    """팀메이트·다른 세션 메시지 → 껍데기를 벗긴 peer 칩. 라이프사이클 JSON 뿐이면 None(버린다)."""
    body = re.sub(r"\n{3,}", "\n\n", unwrap_teammate_text(nav._SYSREM.sub("", text))).strip()
    if not body:
        return None
    m = _PEER_FROM.search(text)
    who = m.group(1) if m else "다른 세션"
    head = f"{who}: "
    return {**base, "kind": "peer", "from": who,
            "text": head + (body if len(body) <= PEER_TEXT else body[:PEER_TEXT] + f"… ({len(body) - PEER_TEXT}자 생략)")}


def _special_user_item(base, text):
    """사람 말풍선이 아닌 user 줄 — (처리했는가, 항목 또는 None). 웹 v2 인덱서와 같은 판정이다.
      - <bash-stdout>/<bash-stderr>: ! 명령의 출력 → system 칩
      - <bash-input>: ! 명령의 입력 → command 칩 «! 본문»
      - 팀메이트/다른 세션 메시지 → peer 칩(라이프사이클 JSON 은 버림)"""
    s = text.lstrip()
    if s.startswith(("<bash-stdout", "<bash-stderr")):
        t = re.sub(r"\s+", " ", _TAGS.sub(" ", s)).strip()
        return True, ({**base, "kind": "system", "text": t[:240]} if t else None)
    bi = _BASH_INPUT.search(text)
    if bi:
        t = bi.group(1).strip()
        return True, ({**base, "kind": "command", "text": "! " + t} if t else None)
    if is_peer_text(text):
        return True, _peer_item(base, text)
    # 중단 표시·Caveat·로컬 명령 stderr — Claude Code 가 넣는 줄이지 사람 말이 아니다(검증 2026-10-04: 앱만 막고 있었다)
    if s.startswith(("[Request interrupted", "Caveat:", "<local-command-stderr", "<local-command-stdout")):
        t = re.sub(r"\s+", " ", _TAGS.sub(" ", s)).strip()
        return True, ({**base, "kind": "system", "text": t[:240]} if t else None)
    return False, None


def _compact_item(base, text):
    """compact 요약(«This session is being continued…») → 접힌 system 칩. 첫 줄만 보이고 펼치면 본문이 나온다."""
    body = (text or "").strip()
    clipped = body if len(body) <= SUMMARY_TEXT else body[:SUMMARY_TEXT] + f"\n… ({len(body) - SUMMARY_TEXT}자 생략)"
    return {**base, "kind": "system", "compact": True,
            "text": f"이전 대화 요약 ({len(body):,}자) — 눌러서 펼치기\n{clipped}"}


def enqueued_prompt(o):
    """queue-operation enqueue 줄의 사람 말 후보 — 문자열 본문, 아니면 None.
    '<' 로 시작하는 것(task-notification 등)과 팀메이트 메시지는 사람 말이 아니라 뺀다(인덱서와 같은 규칙).
    ScheduleWakeup·/loop 같은 시스템 enqueue 는 같은 본문의 isMeta·system 줄로 가린다(read_page)."""
    if o.get("type") != "queue-operation" or o.get("operation") != "enqueue":
        return None
    c = o.get("content")
    if not isinstance(c, str) or not c.strip() or c.lstrip().startswith("<") or is_peer_text(c):
        return None
    return c


def line_keys(o):
    """(키 집합, 시스템인가) — 이 줄이 enqueue 를 가리는 키들.
    - 사람 user 줄·queued_command 첨부: 같은 말이 이미 대화에 있다(중복) — enqueue **뒤** 줄일 때만 가린다
    - isMeta/promptSource=system user 줄·scheduled_task_fire·ScheduleWakeup/CronCreate 의 prompt: 시스템이 넣은
      프롬프트(인덱서의 sys_prompts) — 앞뒤 어디에 있든 가린다(시스템 True)."""
    keys = set()
    if o.get("isSidechain"):
        return keys, False
    typ = o.get("type")
    if typ == "queue-operation":
        c = o.get("content")
        if o.get("operation") == "popAll" and isinstance(c, str) and c.strip():
            keys.add(_dkey(clean_user_text(c)))   # 실측 5731cca6:1048-1050 — 61자 초안을 되돌려 283자로 고쳐 다시 보냈다
        return keys, False
    if typ == "system":
        for k in ("prompt", "content"):
            if isinstance(o.get(k), str) and o[k].strip():
                keys.add(_dkey(o[k]))
        keys.discard("")
        return keys, True
    sysline = typ == "assistant" or bool(o.get("isMeta")) or o.get("promptSource") == "system"
    q = queued_prompt(o)
    if isinstance(q, list):     # 이미지가 붙은 말은 블록 목록이다 — 글 블록만 이어 키로(enqueue 본문에 이미지 자리표시가 글로 들어 있다)
        q = "\n".join(b.get("text") or "" for b in q if isinstance(b, dict) and b.get("type") == "text")
    if isinstance(q, str):
        keys.add(_dkey(clean_user_text(q)))
    content = (o.get("message") or {}).get("content")
    if typ == "user":
        if isinstance(content, str):
            keys.add(_dkey(clean_user_text(content)))
        elif isinstance(content, list):
            t = "\n".join(b.get("text") or "" for b in content if isinstance(b, dict) and b.get("type") == "text")
            if t.strip():
                keys.add(_dkey(clean_user_text(t)))
    elif typ == "assistant" and isinstance(content, list):
        for b in content:
            if isinstance(b, dict) and b.get("type") == "tool_use" and b.get("name") in ("ScheduleWakeup", "CronCreate"):
                p = (b.get("input") or {}).get("prompt")
                if isinstance(p, str) and p.strip():
                    keys.add(_dkey(p))
    keys.discard("")
    return keys, sysline


def parse_line(o):
    """한 줄 → (화면 항목 목록, {tool_use_id: 결과}). 사이드체인(서브에이전트)은 버린다."""
    items, results = [], {}
    if o.get("isSidechain"):
        return items, results
    typ = o.get("type")
    msg = o.get("message") or {}
    content = msg.get("content")
    base = {"id": o.get("uuid"), "ts": _ts(o)}

    q = queued_prompt(o)
    if q is not None:
        if isinstance(q, list):
            q = "\n".join((b.get("text") or "") if b.get("type") == "text" else "[이미지]"
                          for b in q if isinstance(b, dict))
        t = clean_user_text(q if isinstance(q, str) else "")
        if t:
            items.append({**base, "kind": "user", "text": _clip(t), "queued": True})
        return items, results

    # 작업 중에 보낸 말이 queue-operation(enqueue) 줄에만 남은 경우. uuid 가 없어 시각으로 id 를 만든다.
    # 같은 말이 뒤의 queued_command 첨부·user 줄로도 있으면 read_page 가 이 항목을 뺀다(_enq 키로).
    e = enqueued_prompt(o)
    if e is not None:
        t = clean_user_text(e)
        if t:
            items.append({**base, "id": "enq-" + str(o.get("timestamp") or ""), "kind": "user",
                          "text": _clip(t), "queued": True, "_enq": _dkey(t)})
        return items, results

    # ※ recap — 자리를 비운 사이 Claude 가 남긴 요약(system/away_summary). 터미널엔 «※ recap:» 줄로 보이는데
    #   폰 대화에서는 통째로 빠졌다(10-12 신고). 다른 system 줄은 그리지 않는다.
    if typ == "system":
        c = o.get("content")
        if o.get("subtype") == "away_summary" and isinstance(c, str) and c.strip():
            items.append({**base, "kind": "recap", "text": _clip(c.strip())})
        return items, results

    if typ == "user":
        # compact 요약 — 사람이 쓴 말이 아니다. 16KB 짜리 말풍선 대신 접힌 칩 하나로
        if o.get("isCompactSummary"):
            if isinstance(content, list):
                content = "\n".join(b.get("text") or "" for b in content if isinstance(b, dict) and b.get("type") == "text")
            items.append(_compact_item(base, content if isinstance(content, str) else ""))
            return items, results
        if isinstance(content, str):
            if o.get("isMeta"):
                return items, results
            if content.lstrip().startswith(COMPACT_HEAD):
                items.append(_compact_item(base, content))
                return items, results
            m = _CMD_NAME.search(content)
            handled, special = (False, None) if m else _special_user_item(base, content)
            if handled:
                if special:
                    items.append(special)
            elif m:
                a = _CMD_ARGS.search(content)
                items.append({**base, "kind": "command",
                              "text": (m.group(1) + (" " + a.group(1) if a and a.group(1) else "")).strip()})
            elif o.get("promptSource") == "system" or nav._SKIP.search(content):
                t = re.sub(r"\s+", " ", _TAGS.sub(" ", nav._SYSREM.sub(" ", content))).strip()
                if t:
                    items.append({**base, "kind": "system", "text": t[:240]})
            else:
                t = clean_user_text(content)
                if t:
                    items.append({**base, "kind": "user", "text": _clip(t)})
        elif isinstance(content, list):
            texts = []
            for b in content:
                if not isinstance(b, dict):
                    continue
                if b.get("type") == "tool_result":
                    results[b.get("tool_use_id")] = {
                        "isError": bool(b.get("is_error")), "text": _result_text(b)[:4000]}
                elif b.get("type") == "text" and not o.get("isMeta"):
                    texts.append(b.get("text") or "")
                elif b.get("type") == "image" and not o.get("isMeta"):
                    texts.append("[이미지]")
            raw = "\n".join(texts)
            if raw.lstrip().startswith(COMPACT_HEAD):
                items.append(_compact_item(base, raw))
                return items, results
            handled, special = _special_user_item(base, raw)
            if handled:
                if special:
                    items.append(special)
                return items, results
            t = clean_user_text(raw)
            if t:
                items.append({**base, "kind": "user", "text": _clip(t)})

    elif typ == "assistant" and isinstance(content, list):
        for b in content:
            if not isinstance(b, dict):
                continue
            bt = b.get("type")
            if bt == "text" and (b.get("text") or "").strip():
                items.append({**base, "kind": "assistant", "text": _clip(b["text"].strip())})
            elif bt == "tool_use":
                name, inp = b.get("name") or "?", b.get("input") or {}
                if name == "AskUserQuestion":
                    items.append({**base, "kind": "question", "toolUseId": b.get("id"),
                                  "questions": inp.get("questions") or []})
                else:
                    items.append({**base, "kind": "tool", "toolUseId": b.get("id"),
                                  "name": name, "summary": tool_summary(name, inp)})
            # thinking 은 싣지 않는다 — 폰 화면의 소음이고, 내용도 대개 비어 온다
    return items, results


def _peek_keys(path, start, size):
    """[start, start+PEEK_BYTES) 의 줄들(더 새 쪽)의 line_keys 합. 끝에 걸린 조각 줄과 거대한 줄은 건너뛴다."""
    keys = set()
    with open(path, "rb") as f:
        f.seek(start)
        buf = f.read(min(PEEK_BYTES, size - start))
    lines = buf.split(b"\n")
    if start + len(buf) < size:
        lines = lines[:-1]      # 창 끝에서 잘린 줄
    for raw in lines:
        if not raw.strip() or not _wanted(raw):
            continue
        try:
            o = json.loads(raw)
        except (json.JSONDecodeError, ValueError):
            continue
        keys |= line_keys(o)[0]
    return keys


def read_page(path, before=None, limit=40):
    """파일 끝(또는 before 오프셋)에서 거꾸로 읽어 항목을 limit 개 이상 모은다.

    반환 items 는 **옛것 → 새것** 순서다. before 가 None 이면 파일 처음까지 다 읽었다는 뜻이다.
    도구 상태(status)는 같은 창 안에 결과가 있을 때만 확정한다. 결과가 이 페이지보다 뒤에 있으면
    (옛 페이지의 끝자락) «모름»(None)으로 둔다 — 추측으로 «완료»를 채우지 않는다.
    """
    size = os.path.getsize(path)
    end = size if before is None else max(0, min(int(before), size))
    rows, results, n, earliest, capped = [], {}, 0, end, False
    # enqueue 중복 가리기: 뒤에서부터 읽으므로 «지금까지 본 키» = enqueue 보다 **뒤(새 쪽)** 줄들의 키다.
    # 옛 페이지면 경계 너머(더 새 쪽)를 PEEK_BYTES 만큼 들여다봐 채운다 — 짝이 바로 다음 페이지에 있을 수 있다.
    # 페이지 안의 더 옛 줄(예: ScheduleWakeup 호출)의 시스템 키는 끝에서 한 번 더 거른다(older_keys).
    newer_keys = _peek_keys(path, end, size) if end < size else set()
    older_keys, enqs = set(), []
    t0 = time.monotonic()
    with open(path, "rb") as fh:
        for off, raw, length in _lines_backward(path, end):
            earliest = off
            if raw is None:
                its, res = ([x] if (x := _big_line_item(fh, off, length)) else []), {}
            elif not _wanted(raw):
                continue                # progress·스냅샷·사이드체인 — 화면에 안 쓰는 줄은 해석하지 않는다
            else:
                try:
                    o = json.loads(raw)
                except (json.JSONDecodeError, ValueError):
                    continue            # 쓰는 중인 마지막 줄 등
                its, res = parse_line(o)
                if its and its[0].get("_enq") is not None:
                    if its[0]["_enq"] in newer_keys:
                        its = []        # 같은 말이 뒤에 첨부·user 줄로 이미 있다 / 시스템이 넣은 프롬프트다
                    else:
                        enqs.append(its[0])
                        newer_keys.add(its[0]["_enq"])   # popAll·remove 뒤 다시 enqueue 된 같은 말 — 더 옛 enqueue 는 뺀다
                else:
                    ks, sysline = line_keys(o)
                    newer_keys |= ks
                    if sysline:
                        older_keys |= ks
            results.update(res)
            if its:
                rows.append(its)
                n += len(its)
                if n >= limit:
                    break
            if time.monotonic() - t0 > SCAN_SEC:
                capped = True           # 못 채웠어도 여기서 끊는다 — before 로 이어 읽는다
                break
    drop = {id(e) for e in enqs if e["_enq"] in older_keys}
    items = [it for group in reversed(rows) for it in group if id(it) not in drop]
    for it in items:
        it.pop("_enq", None)
    newest_page = before is None
    for it in items:
        if it["kind"] in ("tool", "question"):
            r = results.get(it.get("toolUseId"))
            if r is not None:
                it["status"] = "error" if r["isError"] else "done"
                if it["kind"] == "question":
                    it["answer"] = r["text"][:1000]
            else:
                it["status"] = "pending" if newest_page else None
    return {"items": items, "before": earliest if earliest > 0 else None, "size": size, "scanCapped": capped}
