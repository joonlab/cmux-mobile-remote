"""상태 판정 회귀(10-10 신고 3건) — vendor nav.decide_status / transcript_info. cmux 를 부르지 않는다."""
import json
import os
import sys
import tempfile

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from dash import nav  # noqa: E402

NOW = 1_800_000_000.0
H = 3600


def q_notif(at):
    return {"kind": "question", "at": at, "subtitle": "", "title": "Claude question", "body": ""}


def test_old_unanswered_question_stays_blocked_when_screen_shows_it():
    # 35시간 전 질문 — 알림은 6시간 시효로 낡았지만 화면에 선택지가 떠 있다
    st, src = nav.decide_status("asd", q_notif(NOW - 35 * H), NOW - 35 * H, NOW, "알림",
                                ("assistant", "tool_use"), pending=[{"name": "AskUserQuestion", "at": NOW - 35 * H}],
                                screen="question")
    assert st == "question", src


def test_declined_question_is_not_blocked():
    # Esc 로 거절 — 기록엔 결과 없는 호출이 남지만 화면엔 선택지가 없다
    st, _ = nav.decide_status("자비스", None, NOW - 300 * H, NOW, "대화", ("assistant", "tool_use"),
                              pending=[{"name": "AskUserQuestion", "at": NOW - 300 * H}], screen=None)
    assert st != "question"


def test_unreadable_screen_falls_back_to_notif_after_call():
    st, _ = nav.decide_status("x", q_notif(NOW - 10 * H), NOW - 10 * H, NOW, "알림", ("assistant", "tool_use"),
                              pending=[{"name": "AskUserQuestion", "at": NOW - 10 * H - 1}], screen="unread")
    assert st == "question"


def test_screen_spinner_beats_waiting_and_background():
    st, src = nav.decide_status("t", None, NOW - 60, NOW, "대화", ("assistant", "end_turn"), bg=1, busy=True)
    assert st == "running" and "화면 스피너" in src


def test_async_workflow_with_working_main_is_running_sync_is_workflow():
    wf_async = {"async": True, "lastActivity": NOW - 5}
    wf_sync = {"async": False, "lastActivity": NOW - 5}
    st, _ = nav.decide_status("t", None, NOW - 10, NOW, "대화", ("user", None), wf=wf_async)
    assert st == "running"
    st, _ = nav.decide_status("t", None, NOW - 10, NOW, "대화", ("assistant", "tool_use"), wf=wf_sync)
    assert st == "workflow"


def test_queued_command_attachment_starts_a_turn(monkeypatch):
    d = tempfile.mkdtemp()
    p = os.path.join(d, "s.jsonl")
    rows = [
        {"type": "user", "promptSource": "typed", "message": {"content": "해 줘"}, "timestamp": "2026-10-10T05:00:00Z", "cwd": "/x"},
        {"type": "assistant", "message": {"stop_reason": "end_turn", "content": [{"type": "text", "text": "끝"}]},
         "timestamp": "2026-10-10T05:00:10Z"},
        {"type": "attachment", "attachment": {"type": "queued_command", "commandMode": "task-notification",
                                              "origin": {"kind": "task-notification"}, "prompt": "<task-notification>"},
         "timestamp": "2026-10-10T05:05:00Z"},
    ]
    open(p, "w").write("\n".join(json.dumps(r, ensure_ascii=False) for r in rows) + "\n")
    monkeypatch.setattr(nav, "transcript_path", lambda sid: p)
    nav._INFO_CACHE.pop("sid-q", None)
    info = nav.transcript_info("sid-q")
    assert info["lastRole"] == "user" and info["pendingTools"] == []


def test_pending_tools_detected(monkeypatch):
    d = tempfile.mkdtemp()
    p = os.path.join(d, "s.jsonl")
    rows = [
        {"type": "user", "promptSource": "typed", "message": {"content": "물어봐"}, "timestamp": "2026-10-10T05:00:00Z"},
        {"type": "assistant", "message": {"stop_reason": "tool_use", "content": [
            {"type": "tool_use", "id": "t1", "name": "AskUserQuestion", "input": {}}]}, "timestamp": "2026-10-10T05:00:05Z"},
    ]
    open(p, "w").write("\n".join(json.dumps(r, ensure_ascii=False) for r in rows) + "\n")
    monkeypatch.setattr(nav, "transcript_path", lambda sid: p)
    nav._INFO_CACHE.pop("sid-p", None)
    info = nav.transcript_info("sid-p")
    assert [x["name"] for x in info["pendingTools"]] == ["AskUserQuestion"]


def test_compact_summary_is_not_a_prompt(monkeypatch):
    # 유휴 중 자동 압축 — 기록 끝이 요약(type=user, isCompactSummary)이어도 턴은 이미 끝난 것이다(10-11 신고)
    d = tempfile.mkdtemp()
    p = os.path.join(d, "s.jsonl")
    rows = [
        {"type": "user", "promptSource": "typed", "message": {"content": "고쳐 줘"}, "timestamp": "2026-10-10T17:00:00Z", "cwd": "/x"},
        {"type": "assistant", "message": {"stop_reason": "end_turn", "content": [{"type": "text", "text": "끝"}]},
         "timestamp": "2026-10-10T17:06:00Z"},
        {"type": "system", "subtype": "compact_boundary", "timestamp": "2026-10-10T18:02:01Z"},
        {"type": "user", "isCompactSummary": True, "message": {"content": "This session is being continued…"},
         "timestamp": "2026-10-10T18:02:01Z"},
        {"type": "attachment", "attachment": {"type": "skill_listing"}, "timestamp": "2026-10-10T18:02:02Z"},
    ]
    open(p, "w").write("\n".join(json.dumps(r, ensure_ascii=False) for r in rows) + "\n")
    monkeypatch.setattr(nav, "transcript_path", lambda sid: p)
    nav._INFO_CACHE.pop("sid-c", None)
    info = nav.transcript_info("sid-c")
    assert (info["lastRole"], info["lastStop"]) == ("assistant", "end_turn")


def _wf_fixture(n_started, n_result, quiet_sec):
    d = tempfile.mkdtemp()
    sid = "s-wf"
    tpath = os.path.join(d, f"{sid}.jsonl")
    open(tpath, "w").write(json.dumps({"type": "user", "message": {"content": "x"}}) + "\n")
    w = os.path.join(d, sid, "subagents", "workflows", "wf_test")
    os.makedirs(w)
    rows = [{"type": "started", "agentId": f"a{i}", "label": f"L{i}", "phase": "Extract"} for i in range(n_started)]
    rows += [{"type": "result", "agentId": f"a{i}"} for i in range(n_result)]
    open(os.path.join(w, "journal.jsonl"), "w").write("\n".join(json.dumps(r) for r in rows) + "\n")
    a = os.path.join(w, "agent-a0.jsonl")
    open(a, "w").write("{}\n")
    t = nav.time.time() - quiet_sec
    os.utime(a, (t, t))
    os.utime(os.path.join(w, "journal.jsonl"), (t, t))
    nav._WF_CACHE["val"].pop(sid, None)
    return sid, tpath


def test_workflow_with_unfinished_agent_survives_long_quiet_generation():
    # 10-12 신고: 마지막 에이전트가 큰 결과를 만드는 10분 동안 기록이 조용 → 워크플로 표시가 사라졌다
    sid, tpath = _wf_fixture(15, 14, 10 * 60)
    wf = nav.workflow_for(sid, tpath, use_cache=False)
    assert wf and wf["agentsRunning"] == 1 and wf["agentsTotal"] == 15


def test_finished_or_long_dead_workflow_is_not_live():
    sid, tpath = _wf_fixture(15, 15, 10 * 60)      # 다 끝났고 조용 → 끝
    assert nav.workflow_for(sid, tpath, use_cache=False) is None
    sid, tpath = _wf_fixture(15, 14, 40 * 60)      # 결과 안 냈어도 40분 조용 → 죽은 것
    assert nav.workflow_for(sid, tpath, use_cache=False) is None


def test_esc_interrupt_ends_the_turn(monkeypatch):
    # 10-15 신고: Esc 로 중단한 탭 — 기록 끝이 «[Request interrupted by user]» user 줄이라 15분간 작업 중으로 보였다
    d = tempfile.mkdtemp()
    p = os.path.join(d, "s.jsonl")
    rows = [
        {"type": "user", "promptSource": "typed", "message": {"content": "배포하자"}, "timestamp": "2026-10-15T04:33:28Z", "cwd": "/x"},
        {"type": "assistant", "message": {"stop_reason": None, "content": [{"type": "thinking", "thinking": ""}]},
         "timestamp": "2026-10-15T04:33:35Z"},
        {"type": "user", "message": {"content": [{"type": "text", "text": "[Request interrupted by user]"}]},
         "timestamp": "2026-10-15T04:33:45Z"},
    ]
    open(p, "w").write("\n".join(json.dumps(r, ensure_ascii=False) for r in rows) + "\n")
    monkeypatch.setattr(nav, "transcript_path", lambda sid: p)
    nav._INFO_CACHE.pop("sid-i", None)
    info = nav.transcript_info("sid-i")
    assert info["lastRole"] == "assistant" and info["lastStop"] == "interrupted"
    st, _ = nav.decide_status("t", None, NOW - 60, NOW, "대화", (info["lastRole"], info["lastStop"]))
    assert st == "waiting"


def test_search_index_includes_claude_answers_not_tools_or_subagents():
    # 10-15 신고: «D-U-N-S» 는 Claude 답에만 있어 검색에 안 걸렸다
    import prompt_index as P  # vendor — dash 가 sys.path 에 넣어 둔다
    p = os.path.join(tempfile.mkdtemp(), "s.jsonl")
    rows = [
        {"type": "user", "promptSource": "typed", "message": {"content": "앱 출시 준비"}},
        {"type": "assistant", "message": {"content": [{"type": "text", "text": "D-U-N-S 번호 발급은 1~2주입니다."}]}},
        {"type": "assistant", "isSidechain": True, "message": {"content": [{"type": "text", "text": "subagent-only"}]}},
        {"type": "user", "message": {"content": [{"type": "tool_result", "content": "tool-only"}]}},
    ]
    open(p, "w").write("\n".join(json.dumps(r, ensure_ascii=False, separators=(",", ":")) for r in rows) + "\n")
    low = [x[0] for x in P.prompts_of(p)]
    assert any("d-u-n-s" in x for x in low) and any("앱 출시" in x for x in low)
    assert not any("subagent-only" in x or "tool-only" in x for x in low)


def test_resumed_workflow_uses_latest_task_id_and_drops_dead_agents():
    # 10-23 신고: 같은 runId 로 재개한 워크플로 — 첫 task 의 «stopped» 알림을 보고 재개한 런까지 끝난 것으로 봤다
    sid, tpath = _wf_fixture(2, 0, 10)             # 에이전트 a0(살아 있음)·a1(기록 파일 없음 → 막 띄운 것)
    w = os.path.join(os.path.dirname(tpath), sid, "subagents", "workflows", "wf_test")
    dead = os.path.join(w, "agent-old.jsonl")
    open(dead, "w").write("{}\n")
    t = nav.time.time() - 11 * 3600
    os.utime(dead, (t, t))
    with open(os.path.join(w, "journal.jsonl"), "a") as f:
        f.write(json.dumps({"type": "started", "agentId": "old", "label": "verify-old"}) + "\n")
    launch = '{"type":"user","message":{"content":[{"type":"tool_result","content":"{\\"status\\":\\"async_launched\\",\\"taskId\\":\\"%s\\",\\"taskType\\":\\"local_workflow\\",\\"runId\\":\\"wf_test\\"}"}]}}\n'
    with open(tpath, "a") as f:
        f.write(launch.replace('\\"', '"').replace('"{', '{').replace('}"', '}') % "old1")
        f.write(json.dumps({"type": "user", "message": {"content": "<task-notification><task-id>old1</task-id><status>stopped</status>"}}) + "\n")
        f.write(launch.replace('\\"', '"').replace('"{', '{').replace('}"', '}') % "new2")
    nav._WF_TASK_CACHE.clear()
    wf = nav.workflow_for(sid, tpath, use_cache=False)
    assert wf and wf["async"] and "verify-old" not in wf["labels"], wf


def test_parse_notification_list_when_feed_file_is_absent():
    # cmux 0.64.19 — 피드 파일이 없어 «알림 피드 읽기 실패». 본문에 «|»·줄바꿈이 있어도 칸이 밀리면 안 된다
    text = ("0:F679D990-D95E-41E4-8986-88AE759F765B|18C981BE-D69E-47AE-A6CD-0CD49448916D|79195714-11A4-460F-BE4A-0B26750CA7D2"
            "|read|Claude Code|Waiting|Claude is waiting for your input|2026-11-02T00:26:37Z|pct:AITOP-릴레이\n"
            "1:836F5530-3E45-4F93-886B-D846358CD383|8C51EA29-6003-4647-AA9C-53354E80B372|5FB26793-1665-44BE-B357-D18D5BC43F0F"
            "|unread|Claude question||고를까요? [A|B]\n둘째 줄|2026-11-02T00:26:15Z|\n")
    a, b = nav.parse_notification_list(text)
    assert a["surfaceId"] == "79195714-11A4-460F-BE4A-0B26750CA7D2" and a["isRead"] and a["subtitle"] == "Waiting"
    assert b["body"] == "고를까요? [A|B]\n둘째 줄" and not b["isRead"] and nav._notif_kind(b) == "question"
    assert a["createdAt"] - b["createdAt"] == 22                # 37초 − 15초, 피드 파일과 같은 기준의 시각


def test_started_at_parses_ps_etime():
    # 11-14: 같은 제목 세션을 프로세스 시작 시각으로 가리려고 ps etime 을 읽는다
    now = nav.time.time()
    assert abs((now - nav._started_at("04-00:38:22")) - (4 * 86400 + 38 * 60 + 22)) < 2
    assert abs((now - nav._started_at("05:07")) - 307) < 2
    assert abs((now - nav._started_at("1:02:03")) - 3723) < 2
    assert nav._started_at("?") is None


def test_screen_kind_ignores_question_text_in_tool_output(monkeypatch):
    # 실측: 도구 출력 속 «Enter to select» 를 질문 화면으로 읽어 막힘 알림이 83번 깜빡였다
    here = os.path.join(os.path.dirname(os.path.abspath(__file__)), "fixtures")
    busy = open(os.path.join(here, "busy_with_question_in_tool_output.txt"), encoding="utf-8").read()
    real = open(os.path.join(here, "ask_single_one.txt"), encoding="utf-8").read()
    for ref, text, want in (("surface:t1", busy, None), ("surface:t2", real, "question")):
        monkeypatch.setattr(nav.cmux_client, "_run", lambda *a, _t=text, **k: _t)
        nav._SCREEN_CACHE.pop(ref, None)
        assert nav.screen_prompt_kind(ref) == want, ref


def test_screen_kind_ignores_footer_with_spinner_below(monkeypatch):
    here = os.path.join(os.path.dirname(os.path.abspath(__file__)), "fixtures")
    raw = open(os.path.join(here, "busy_with_question_in_tool_output.txt"), encoding="utf-8").read()
    text = "\n".join(ln.lstrip() if "Enter to select" in ln else ln for ln in raw.split("\n"))
    monkeypatch.setattr(nav.cmux_client, "_run", lambda *a, **k: text)
    nav._SCREEN_CACHE.pop("surface:t3", None)
    assert nav.screen_prompt_kind("surface:t3") is None
