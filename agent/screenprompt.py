"""터미널 화면(read-screen) → «지금 사람의 답을 기다리는 프롬프트».

권한 요청은 transcript 로는 못 잡는다. 실측(2026-09-25): 권한을 묻던 것이 **백그라운드 서브에이전트**의
Bash 였고, 그 tool_use 는 `subagents/*.jsonl` 에만 있어 메인 transcript 끝에는 없었다. 그래서 정본은 화면이다.

화면 모양(Claude Code 2.1.28x 실측 — tests/fixtures/):

  권한      ─────── (마지막 가로줄)
            제목 줄 («Create file», «Bash command» …) · 본문(명령·diff·훅 메시지)
            Do you want to …?
            ❯ 1. Yes / 2. … / 3. No
            Esc to cancel · Tab to amend

  질문      ←  ☐ Color  ☐ Fruit  ✔ Submit  →      (질문이 하나·단일 선택이면 « ☐ Pet » 만)
            Which color?
            ❯ 1. Red  (다음 줄 들여쓰기 = 설명)   다중 선택이면 «1. [ ] Apple»
              n. Type something.                    다중 선택 끝엔 번호 없는 «Submit» 줄(마지막이 아닌 질문이면 «Next» — 2026-09-25 실측)
            ───────
              n+1. Chat about this
            Enter to select · … · Esc to cancel

  검토      Review your answers / ● 질문 / → 답 … / ❯ 1. Submit answers / 2. Cancel

sig 는 «같은 프롬프트인가»를 가리는 지문이다. 폰이 본 화면과 보내기 직전 화면의 sig 가 다르면 보내지 않는다.
"""
import hashlib
import re

_RULE = re.compile(r"^\s*[─━]{12,}\s*$")
_DASH = re.compile(r"^\s*╌{12,}\s*$")
_OPT = re.compile(r"^(?P<pre>\s*)(?P<cur>❯)?\s*(?P<n>\d{1,2})\.\s+(?:\[(?P<box>[ ✔✓xX])\]\s*)?(?P<label>.*?)\s*$")
_SUBMIT_ROW = re.compile(r"^\s*(?P<cur>❯)?\s+(?:Submit|Next)\s*$")   # 마지막 아닌 다중 선택 질문은 «Next»
_TABS = re.compile(r"^\s*(?:←\s+)?(?:[☐☒✔]\s*\S.*?\s*){1,}(?:→)?\s*$")
_GUTTER = re.compile(r"^\s*│\s?")
_OTHER = re.compile(r"^Type something(?: else)?\.?$")   # 2.1.339~ «Type something else»
# ── 2.1.339(12-08) 새 질문 UI ─────────────────────────────────────────────────────────────
#   탭 줄    «Ask · 좋아하는 동물»(질문 1개) / «Ask  좋아하는 색 ✔   좋아하는 계절   Submit»(여럿, 답한 탭에 ✔)
#   선택지   «❯ 1. 빨강» … «4. Type something else», 다중 선택은 «1. [✔] 봄» + 번호 없는 «Next»
#   안내 줄  «↑/↓ to navigate · ←/→ to switch · Enter to select · Esc to cancel»(다중 «Space to toggle»,
#            기타 입력 중 «Enter to submit/confirm»). 가로줄 아래 «Chat about this» 칸은 없어졌다.
#   검토     따로 화면이 아니라 «Submit» 탭: «좋아하는 색:    파랑» / «좋아하는 계절:  Not answered» + «1. Submit answers / 2. Cancel»
#            — 질문 본문이 아니라 **탭 이름(header)**이 찍힌다.
#   권한 안내 줄도 «Tab to amend · ctrl+x r to report unwanted prompt · Esc to cancel» 로 바뀌었다.
_Q_FOOTER = ("↑/↓", "Enter to select")
_ASK_TABS = re.compile(r"^\s*Ask(?:\s+·\s+(?P<one>\S.*?)|\s{2,}(?P<many>\S.*?))\s*$")
_REVIEW_ROW = re.compile(r"^\s*(?P<q>\S.*?):\s{2,}(?P<a>.*?)\s*$")
# 미리보기가 붙은 질문(AskUserQuestion preview)은 선택지 오른쪽에 상자(┌ │ └)가 같은 줄로 그려진다(실측).
# 두 칸 이상 띄우고 시작하는 상자 테두리부터 줄 끝까지는 미리보기라 잘라 낸다. 이 모양에는 «Type something» 칸이 없다.
_BOX_COL = re.compile(r"\s{2,}[┌│└├].*$")


def nows(s):
    """공백을 전부 뺀 비교용 문자열. 터미널은 폭에 맞춰 단어 중간에서도 줄을 접는다(«veri/fy»)."""
    return re.sub(r"\s+", "", s or "")


def _sig(*parts):
    return hashlib.sha256("\x1f".join(parts).encode()).hexdigest()[:16]


def _nonblank(lines):
    return [(i, ln) for i, ln in enumerate(lines) if ln.strip()]


def _options(lines, start, stop):
    """[start, stop) 에서 번호 선택지를 모은다. 들여쓴 비번호 줄은 앞 선택지의 설명(또는 접힌 꼬리)."""
    opts, cursor, submit_row = [], None, None
    for i in range(start, stop):
        ln = lines[i]
        if not ln.strip():
            continue
        m = _OPT.match(ln)
        if m:
            o = {"n": int(m["n"]), "label": m["label"], "desc": "",
                 "checked": None if m["box"] is None else m["box"] != " "}
            if m["cur"]:
                cursor = o["n"]
            opts.append(o)
            continue
        s = _SUBMIT_ROW.match(ln)
        if s:
            submit_row = True
            if s["cur"]:
                cursor = "submit"
            continue
        if opts:
            o = opts[-1]
            o["desc"] = (o["desc"] + " " + ln.strip()).strip()
    return opts, cursor, submit_row


def _ungutter(lines):
    """긴 질문은 «│» 세로줄을 달고 접혀 나온다(실측 2026-09-25 폰에서 답한 질문 — 검토 화면에서 멈춤 사고).
    질문·검토 화면에서는 세로줄을 벗기고 읽는다. 선택지 줄에는 세로줄이 없다."""
    return [_GUTTER.sub("", ln) if _GUTTER.match(ln) else ln for ln in lines]


def _parse_question(lines, footer_i):
    # 상자 자르기가 먼저다 — 세로줄 벗기기(_ungutter)가 상자 안쪽 줄의 «│»까지 벗겨 미리보기 글이 선택지 설명에 붙는다
    preview = any("┌" in ln for ln in lines[max(0, footer_i - 120):footer_i])
    if preview:
        lines = ["" if ln.strip().startswith("Notes:") else _BOX_COL.sub("", ln) for ln in lines]
    lines = _ungutter(lines)
    # 선택지 영역은 footer 위의 마지막 가로줄 «위»에 있다(가로줄 아래는 «Chat about this»)
    rule_below = next((i for i in range(footer_i - 1, -1, -1) if _RULE.match(lines[i])), None)
    tabs_i = next((i for i in range(footer_i - 1, -1, -1) if _TABS.match(lines[i])
                   and ("☐" in lines[i] or "☒" in lines[i])), None)
    if tabs_i is None:
        return None
    end = rule_below if (rule_below is not None and rule_below > tabs_i) else footer_i
    tabline = lines[tabs_i].strip().strip("←→").strip()
    tabs = [{"label": t.strip(), "done": mark == "☒"}
            for mark, t in re.findall(r"([☐☒])\s*([^☐☒✔]+)", tabline)]
    # 질문은 탭 줄 아래부터 첫 선택지 전까지 — 좁은 창에선 여러 줄로 접힌다
    first_opt = next((i for i in range(tabs_i + 1, end) if _OPT.match(lines[i])), None)
    if first_opt is None:
        return None
    question = " ".join(ln.strip() for ln in lines[tabs_i + 1:first_opt] if ln.strip())
    if not question:
        return None
    opts, cursor, submit_row = _options(lines, first_opt, end)
    if not opts:
        return None
    multi = any(o["checked"] is not None for o in opts)
    # «기타» 칸은 AskUserQuestion 이 늘 **가로줄 위 마지막 번호**로 붙인다. 글을 치면 label 이 그 글로
    # 바뀌므로(«Type something.» → «앵무새 한 마리») 이름이 아니라 자리로 찾는다(실측: 이름으로 찾다가
    # 단일 선택에서 기타 칸을 잃고 엉뚱한 글을 보냈다).
    other = opts[-1] if len(opts) >= 2 and not preview else None
    labels = [o["label"] for o in opts if o is not other]
    active = next((k for k, t in enumerate(tabs) if not t["done"]), None)
    return {
        "kind": "question", "question": question, "multi": multi,
        "options": opts, "otherN": other["n"] if other else None,
        "otherText": (other["label"] if other and not _OTHER.match(other["label"])
                      and other["label"] != "Type something" else None),
        "cursor": cursor, "hasSubmitRow": bool(submit_row), "tabs": tabs, "activeTab": active, "preview": preview,
        "sig": _sig("q", nows(question), *[nows(x) for x in labels]),
    }


def _ask_tabs(lines, footer_i):
    """새 UI 의 탭 줄 위치와 탭 목록. 없으면 (None, None)."""
    for i in range(footer_i - 1, max(-1, footer_i - 120), -1):
        if _RULE.match(lines[i]):
            break                                   # 탭 줄은 질문 칸 맨 위 가로줄 바로 아래다 — 더 올라가지 않는다
        m = _ASK_TABS.match(lines[i])
        if not m:
            continue
        parts = [m["one"]] if m["one"] else re.split(r"\s{2,}", m["many"].strip())
        if not m["one"] and parts and parts[-1] == "Submit":
            parts = parts[:-1]
        tabs = [{"label": t[:-1].strip() if t.endswith("✔") else t, "done": t.endswith("✔")} for t in parts]
        return i, tabs
    return None, None


def _parse_question339(lines, footer_i):
    tabs_i, tabs = _ask_tabs(lines, footer_i)
    if tabs_i is None:
        return None
    preview = any("┌" in ln for ln in lines[tabs_i:footer_i])
    if preview:
        lines = ["" if ln.strip().startswith("Notes:") else _BOX_COL.sub("", ln) for ln in lines]
    lines = _ungutter(lines)
    first_opt = next((i for i in range(tabs_i + 1, footer_i) if _OPT.match(lines[i])), None)
    if first_opt is None:
        return None
    opts, cursor, submit_row = _options(lines, first_opt, footer_i)
    if not opts:
        return None
    head = [ln for ln in lines[tabs_i + 1:first_opt] if ln.strip()]
    if any(o["label"] == "Submit answers" for o in opts):
        # Submit 탭 = 검토. 줄마다 «탭 이름:  답», 답이 접히면 다음 줄에 이어진다
        answers = []
        for ln in head:
            m = _REVIEW_ROW.match(ln)
            if m:
                answers.append({"question": m["q"].strip(), "answer": m["a"].strip()})
            elif answers:
                answers[-1]["answer"] = (answers[-1]["answer"] + " " + ln.strip()).strip()
        for a in answers:
            if a["answer"] == "Not answered":
                a["answer"], a["unanswered"] = "", True
        return {"kind": "review", "answers": answers, "options": opts, "cursor": cursor, "byHeader": True,
                "sig": _sig("r", *[a["question"] + "=" + a["answer"] for a in answers])}
    question = " ".join(ln.strip() for ln in head)
    if not question:
        return None
    multi = any(o["checked"] is not None for o in opts)
    other = opts[-1] if len(opts) >= 2 and not preview else None
    labels = [o["label"] for o in opts if o is not other]
    # 지금 보는 탭은 색으로만 칠해져 글자로는 알 수 없다(질문 2를 보는데 질문 1이 미답일 수 있다) → 질문 1개일 때만 0
    active = 0 if len(tabs) == 1 else None
    return {
        "kind": "question", "question": question, "multi": multi,
        "options": opts, "otherN": other["n"] if other else None,
        "otherText": (other["label"] if other and not _OTHER.match(other["label"]) else None),
        "cursor": cursor, "hasSubmitRow": bool(submit_row), "tabs": tabs, "activeTab": active, "preview": preview,
        "sig": _sig("q", nows(question), *[nows(x) for x in labels]),
    }


def _parse_question_any(lines, footer_i):
    if _ask_tabs(lines, footer_i)[0] is not None:
        return _parse_question339(lines, footer_i)
    return _parse_question(lines, footer_i)


def _parse_review(lines, idx):
    lines = _ungutter(lines)
    answers, cur_q = [], None
    i = idx + 1
    while i < len(lines):
        s = lines[i].strip()
        if s.startswith("●"):
            cur_q = s.lstrip("●").strip()
        elif s.startswith("→") and cur_q is not None:
            answers.append({"question": cur_q, "answer": s.lstrip("→").strip()})
            cur_q = None
        elif s.startswith("Ready to submit"):
            break
        elif s and answers and cur_q is None:          # 접힌 답의 꼬리
            answers[-1]["answer"] += " " + s
        elif s and cur_q is not None:                  # 접힌 질문의 꼬리
            cur_q += " " + s
        i += 1
    opts, cursor, _ = _options(lines, i + 1, len(lines))
    if not any(o["label"].startswith("Submit") for o in opts):
        return None
    return {"kind": "review", "answers": answers, "options": opts, "cursor": cursor,
            "sig": _sig("r", *[a["question"] + "=" + a["answer"] for a in answers])}


# 무인 세션 권한 요청에 붙는 카운트다운 — «⚠ Claude Code will automatically deny this request in 1:19, to avoid
# blocking progress on an unattended session». 숫자가 **매초** 바뀌어 sig 에 들어가면 폰이 본 지문이 1초 만에 낡아
# 버튼이 언제나 409 였다(신고 10-11). 문단째(줄바꿈 포함) 본문·sig 에서 빼고, 남은 초만 따로 싣는다.
_AUTODENY = re.compile(r"automatically\s+deny\s+this\s+request\s+in\s+(?:(\d+):)?(\d+)(?::(\d{2}))?", re.I)


def _strip_autodeny(block):
    """block(줄 목록)에서 자동 거절 경고 문단을 빼고 (남은 줄, 남은 초 또는 None)."""
    for i, ln in enumerate(block):
        if "automatically deny" not in ln and "will automatically" not in ln:
            continue
        j = i
        while j + 1 < len(block) and block[j + 1].strip():      # 접힌 다음 줄까지 문단 끝
            j += 1
        para = " ".join(x.strip() for x in block[i:j + 1])
        m = _AUTODENY.search(para)
        secs = None
        if m:
            a, b, c = m.groups()
            secs = int(a) * 3600 + int(b) * 60 + int(c) if c else (int(a or 0) * 60 + int(b))
        return block[:i] + block[j + 1:], secs
    return block, None


def _parse_permission(lines, footer_i):
    # footer 위로 올라가며 선택지 묶음 → 그 위 첫 비어있지 않은 줄 = 질문
    j = footer_i - 1
    while j >= 0 and not lines[j].strip():
        j -= 1
    last_opt = j
    while j >= 0 and lines[j].strip() and (_OPT.match(lines[j]) or lines[j].startswith("     ")):
        j -= 1
    first_opt = j + 1
    opts, cursor, _ = _options(lines, first_opt, last_opt + 1)
    if len(opts) < 2 or opts[0]["n"] != 1:
        return None
    while j >= 0 and not lines[j].strip():
        j -= 1
    if j < 0:
        return None
    question = lines[j].strip()
    rule = next((i for i in range(j - 1, -1, -1) if _RULE.match(lines[i])), -1)
    block = [ln for ln in lines[rule + 1:j] if not _DASH.match(ln)]
    block, auto_deny = _strip_autodeny(block)
    # 제목 = 가로줄 바로 아래 첫 줄. 화면 위로 잘려 가로줄이 안 보이면(좁은 창) 모른다 → None
    nb = [ln for ln in block if ln.strip()]
    title = nb[0].strip() if (nb and rule >= 0) else None
    body = "\n".join(_GUTTER.sub("", ln).rstrip() for ln in (block[1:] if title else block)).strip("\n")
    return {"kind": "permission", "title": title, "question": question, "body": body[-4000:],
            "truncatedTop": rule < 0, "options": opts, "cursor": cursor, "autoDenySec": auto_deny,
            "sig": _sig("p", title or "", nows(body), question, *[o["label"] for o in opts])}


_SPIN = re.compile(r"^\S\s+\S[^\n]*…\s*\(\d+[hms]", re.M)   # «✶ Cooking… (6m 13s · …)» — 이 세션이 일하는 중


def parse(text):
    """화면 원문 → 프롬프트 dict 또는 None(사람을 기다리는 프롬프트 없음)."""
    lines = (text or "").replace("\r", "").split("\n")
    p = _parse(lines)
    # 안내 줄 아래에 작업 중 표시가 있으면 프롬프트가 아니다(진짜 프롬프트가 뜨면 Claude 는 멈춘다 — 실측 오탐)
    if p is not None and p.get("_at") is not None and _SPIN.search("\n".join(lines[p["_at"] + 1:])):
        return None
    if p is not None:
        p.pop("_at", None)
    return p


def _at(p, i):
    if p is not None:
        p["_at"] = i
    return p


def _parse(lines):
    # 화면 맨 아래부터 본다 — 스크롤백 위쪽에 남은 옛 프롬프트 흔적을 집지 않게.
    for i in range(len(lines) - 1, -1, -1):
        s = lines[i].strip()
        if not s:
            continue
        s = s[:1].upper() + s[1:]   # Claude Code 2.1.353 부터 안내 줄이 소문자로 시작(tab to amend · … · esc to cancel)
        # 진짜 안내 줄은 맨 앞(질문 0칸·권한 1칸)에서 시작한다. «⎿» 아래 도구 출력은 5칸 넘게 들여 써진다 —
        # 다른 Claude 의 질문 화면을 녹화·캡처하는 작업에서 그 글자를 진짜 질문으로 읽어 막힘 알림이 83번 깜빡였다(실측).
        if len(lines[i]) - len(lines[i].lstrip()) > 2 and s.startswith(
                ("Enter to select", "↑/↓", "Tab to amend", "Esc to cancel", "Review your answers",
                 "❯ 1. Submit answers", "2. Cancel")):
            return None
        if s.startswith(_Q_FOOTER):
            return _at(_parse_question_any(lines, i), i)
        if s.startswith("Tab to amend"):
            return _at(_parse_permission(lines, i), i)
        if s.startswith("Esc to cancel"):
            # 좁은 창에선 질문의 안내 줄(«Enter to select · … · Esc to cancel»)이 접혀 마지막 줄이 «Esc to cancel»로
            # 시작한다(실측 10-24: 질문인데 권한 요청으로 읽혀 폰에 답할 칸이 안 나왔다). 바로 위 줄들을 본다.
            above = [lines[k].strip() for k in range(i - 1, max(-1, i - 4), -1)]
            for a in above:
                if not a:
                    break
                if a.startswith(_Q_FOOTER):
                    return _at(_parse_question_any(lines, i), i)
            return _at(_parse_permission(lines, i), i)
        if s.startswith("Review your answers"):
            return _parse_review(lines, i)
        if s.startswith(("❯ 1. Submit answers", "2. Cancel")) or s.startswith("Ready to submit"):
            continue
        if _OPT.match(lines[i]):
            continue
        # 검토 화면은 footer 가 없다 — 위로 조금 더 올라가며 «Review your answers» 를 찾는다
        for k in range(i, max(-1, i - 30), -1):
            if lines[k].strip().startswith("Review your answers"):
                return _parse_review(lines, k)
        return None
    return None
