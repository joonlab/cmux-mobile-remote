"""작업 도중 보낸 사람 메시지(queued_command 첨부)가 대화에 잡히는지 — 실측 2026-09-30 세션 bd6beedf."""
import json
import os
import sys
import tempfile

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

import transcript  # noqa: E402


def att(prompt, kind="human", mode="prompt"):
    a = {"type": "queued_command", "prompt": prompt, "commandMode": mode}
    if kind is not None:
        a["origin"] = {"kind": kind}
    # 실제 기록처럼 attachment 객체가 top-level type 보다 먼저 나온다
    return {"parentUuid": "p", "isSidechain": False, "attachment": a, "type": "attachment",
            "uuid": f"u-{prompt[:5]}", "timestamp": "2026-09-30T04:07:15.405Z"}


def page(lines):
    fd, p = tempfile.mkstemp(suffix=".jsonl")
    with os.fdopen(fd, "w", encoding="utf-8") as f:
        for o in lines:
            f.write(json.dumps(o, ensure_ascii=False) + "\n")
    return transcript.read_page(p, limit=50)["items"]


def test_human_mid_turn_message_is_user():
    items = page([att("참고로 이 노트북 네트워크는 10분 있으면 끊어질거야")])
    assert [(i["kind"], i["text"], i.get("queued")) for i in items] == \
        [("user", "참고로 이 노트북 네트워크는 10분 있으면 끊어질거야", True)]


def test_old_version_without_origin_is_human():
    assert [i["text"] for i in page([att("옛 버전 메시지", kind=None)])] == ["옛 버전 메시지"]


def test_image_blocks():
    items = page([att([{"type": "text", "text": "이거 봐"}, {"type": "image", "source": {}}])])
    assert items[0]["text"] == "이거 봐\n[이미지]"


def test_peer_and_task_notification_are_not_human():
    assert page([att("<agent-message from=x>hi</agent-message>", kind="peer"),
                 att("<task-notification>…</task-notification>", kind=None, mode="task-notification")]) == []
