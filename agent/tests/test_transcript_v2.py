"""대화 변환을 웹 v2 인덱서(~/.claude/update-index.py, 2026-10-04) 규칙과 맞춘 것 — 감사 agent-api-2~5."""
import json
import os
import sys
import tempfile

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

import transcript  # noqa: E402

TS = "2026-10-04T01:00:00.000Z"


def user(content, uuid="u1", **kw):
    return {"parentUuid": "p", "isSidechain": False, "type": "user",
            "message": {"role": "user", "content": content}, "uuid": uuid, "timestamp": TS, **kw}


def enq(content, ts=TS):
    return {"type": "queue-operation", "operation": "enqueue", "timestamp": ts, "sessionId": "s", "content": content}


def att(prompt, uuid="a1"):
    return {"parentUuid": "p", "isSidechain": False,
            "attachment": {"type": "queued_command", "prompt": prompt, "commandMode": "prompt", "origin": {"kind": "human"}},
            "type": "attachment", "uuid": uuid, "timestamp": TS}


def write(lines):
    fd, p = tempfile.mkstemp(suffix=".jsonl")
    with os.fdopen(fd, "w", encoding="utf-8") as f:
        for o in lines:
            f.write(json.dumps(o, ensure_ascii=False) + "\n")
    return p


def page(lines, **kw):
    return transcript.read_page(write(lines), limit=kw.pop("limit", 50), **kw)["items"]


def kt(items):
    return [(i["kind"], i["text"]) for i in items]


# ── agent-api-2: queue-operation enqueue ──

def test_enqueue_only_message_becomes_queued_user():
    items = page([user("시작"), enq("그럼 그냥 내가 줄게 기다려")])
    assert kt(items) == [("user", "시작"), ("user", "그럼 그냥 내가 줄게 기다려")]
    assert items[1]["queued"] is True and "_enq" not in items[1] and items[1]["id"].startswith("enq-")


def test_enqueue_duplicated_by_later_attachment_or_user_line_is_dropped():
    assert kt(page([enq("잘 진행하고 있어?"), att("잘 진행하고 있어?")])) == [("user", "잘 진행하고 있어?")]
    assert kt(page([enq("다음 거 해"), {"type": "queue-operation", "operation": "dequeue"},
                    user("다음 거 해", uuid="u2")])) == [("user", "다음 거 해")]


def test_enqueue_earlier_same_text_human_line_does_not_hide_it():
    # 앞(옛)에 같은 말을 한 적이 있어도 이번 enqueue 는 따로 보인다 — 중복은 «뒤» 줄로만 판정
    assert kt(page([user("계속"), enq("계속")])) == [("user", "계속"), ("user", "계속")]


def test_system_enqueue_loop_and_schedulewakeup_are_not_human():
    loop = [enq("repo workflow 상태 확인 후 이어서 진행"),
            {"type": "system", "subtype": "scheduled_task_fire", "isSidechain": False, "uuid": "s1",
             "prompt": "repo workflow 상태 확인 후 이어서 진행", "content": "Claude resuming /loop wakeup"},
            user("repo workflow 상태 확인 후 이어서 진행", uuid="m1", isMeta=True, promptSource="system")]
    assert page(loop) == []
    # ScheduleWakeup 호출(enqueue 보다 앞)의 prompt 와 같은 본문 → 뺀다
    wake = [{"type": "assistant", "isSidechain": False, "uuid": "a9", "timestamp": TS,
             "message": {"role": "assistant", "content": [
                 {"type": "tool_use", "id": "t1", "name": "ScheduleWakeup", "input": {"prompt": "깨어나서 빌드 확인"}}]}},
            enq("깨어나서 빌드 확인")]
    assert [i["kind"] for i in page(wake)] == ["tool"]


def test_enqueue_task_notification_and_peer_are_skipped():
    assert page([enq("<task-notification>x</task-notification>"),
                 enq('Another Claude session sent a message:\n<teammate-message teammate_id="w">{"type":"idle_notification"}</teammate-message>')]) == []


def test_enqueue_dedup_across_page_boundary():
    # 짝(첨부)이 더 새 페이지에 있으면 옛 페이지는 경계 너머를 들여다봐 enqueue 를 뺀다
    p = write([user("처음", uuid="u0"), enq("페이지 경계 말"), att("페이지 경계 말")])
    newest = transcript.read_page(p, limit=1)
    assert kt(newest["items"]) == [("user", "페이지 경계 말")]
    older = transcript.read_page(p, before=newest["before"], limit=50)
    assert kt(older["items"]) == [("user", "처음")]


# ── agent-api-3: 팀메이트/다른 세션 메시지 ──

def test_teammate_lifecycle_json_is_dropped_and_text_becomes_peer_chip():
    life = user('Another Claude session sent a message:\n<teammate-message teammate_id="reel-maker-9x16" color="blue">'
                '{"type":"idle_notification","from":"reel-maker-9x16"}</teammate-message>')
    talk = user('Another Claude session sent a message:\n<teammate-message teammate_id="official-researcher" '
                'summary="Task #1 완료">조사 끝났습니다. 결과는 a.md</teammate-message>\n'
                'IMPORTANT: This is NOT from your user.', uuid="u2")
    agent = user('<agent-message from="cli-dev">빌드 깨졌어요</agent-message>', uuid="u3")
    items = page([life, talk, agent])
    assert [(i["kind"], i["from"], i["text"]) for i in items] == [
        ("peer", "official-researcher", "official-researcher: 조사 끝났습니다. 결과는 a.md"),
        ("peer", "cli-dev", "cli-dev: 빌드 깨졌어요")]


# ── agent-api-4: ! 명령 ──

def test_bash_input_is_command_and_output_is_system_chip():
    items = page([user("<bash-input> python3 hermes-google/mint_google_token.py</bash-input>"),
                  user("<bash-stdout>Please visit this URL to authorize</bash-stdout><bash-stderr></bash-stderr>", uuid="u2"),
                  user("<bash-stderr>boom</bash-stderr>", uuid="u3")])
    assert kt(items) == [("command", "! python3 hermes-google/mint_google_token.py"),
                         ("system", "Please visit this URL to authorize"), ("system", "boom")]


def test_bash_tags_in_list_content():
    items = page([user([{"type": "text", "text": "<bash-input>ls</bash-input>"}])])
    assert kt(items) == [("command", "! ls")]


# ── agent-api-5: compact 요약 ──

def test_compact_summary_is_collapsed_system_chip():
    body = "This session is being continued from a previous conversation.\n" + "요약 " * 5000
    items = page([user(body, isCompactSummary=True, isVisibleInTranscriptOnly=True)])
    assert len(items) == 1 and items[0]["kind"] == "system" and items[0]["compact"] is True
    first, rest = items[0]["text"].split("\n", 1)
    assert first.startswith("이전 대화 요약 (") and "자)" in first
    assert len(items[0]["text"]) < transcript.SUMMARY_TEXT + 200
    # 플래그 없이 머리말만 있어도(옛 기록) 같은 칩
    assert page([user("This session is being continued from x")])[0]["kind"] == "system"


def test_plain_user_text_unchanged():
    assert kt(page([user("그냥 사람 말")])) == [("user", "그냥 사람 말")]


def test_enqueue_duplicated_by_image_attachment_is_dropped():
    # 실측 5b9c3138:1384/1390 — 첨부 prompt 가 [글, 이미지…] 블록 목록이어도 같은 말이면 enqueue 를 뺀다
    a = att([{"type": "text", "text": "폴드8 비율로 다시 [Image #15]"}, {"type": "image", "source": {}}])
    items = page([enq("폴드8 비율로 다시 [Image #15]"), a])
    assert kt(items) == [("user", "폴드8 비율로 다시 [Image #15]\n[이미지]")]


def test_reenqueued_after_popall_shows_once():
    # 실측 5731cca6:1048-1050 — enqueue → popAll(입력창으로 되돌림) → 같은 말 다시 enqueue
    pop = {"type": "queue-operation", "operation": "popAll", "content": "브라우저로도 확인해"}
    items = page([enq("브라우저로도 확인해", ts="2026-10-04T01:00:00Z"), pop, enq("브라우저로도 확인해", ts="2026-10-04T01:00:09Z")])
    assert kt(items) == [("user", "브라우저로도 확인해")] and items[0]["id"] == "enq-2026-10-04T01:00:09Z"


def test_popall_draft_is_dropped_edited_version_kept():
    # 실측 5731cca6:1048-1050 — 초안 enqueue → popAll(입력창으로 되돌림) → 고친 말 enqueue: 고친 말만 남긴다
    pop = {"type": "queue-operation", "operation": "popAll", "content": "브라우저로도"}
    items = page([enq("브라우저로도"), pop, enq("브라우저로도 실제로 접속해서 확인해")])
    assert kt(items) == [("user", "브라우저로도 실제로 접속해서 확인해")]


def test_interrupt_and_caveat_are_system():
    """[Request interrupted…·Caveat:·<local-command-stderr> 는 사람 말풍선이 아니라 system 칩(2026-10-04 검증 지적)."""
    import transcript as T
    base = {"id": "x", "ts": None}
    for text in ("[Request interrupted by user]", "Caveat: The messages below were generated by the user while running local commands.",
                 "<local-command-stderr>boom</local-command-stderr>"):
        done, item = T._special_user_item(base, text)
        assert done and item and item["kind"] == "system", text
