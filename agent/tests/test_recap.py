"""※ recap(system/away_summary) 이 폰 대화에 «recap» 항목으로 실리는지(10-12 신고: 대화 모드에서 통째로 빠짐)."""
import json
import os
import sys
import tempfile

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

import transcript  # noqa: E402


def test_away_summary_becomes_recap_item_and_other_system_lines_stay_hidden():
    rows = [
        {"type": "user", "uuid": "u1", "promptSource": "typed", "message": {"content": "고쳐 줘"},
         "timestamp": "2026-10-11T10:00:00Z"},
        {"type": "assistant", "uuid": "a1", "message": {"content": [{"type": "text", "text": "고쳤습니다"}]},
         "timestamp": "2026-10-11T10:01:00Z"},
        {"type": "system", "subtype": "turn_duration", "uuid": "s1", "durationMs": 60000,
         "timestamp": "2026-10-11T10:01:01Z"},
        {"parentUuid": "a1", "isSidechain": False, "type": "system", "subtype": "away_summary", "uuid": "s2",
         "content": "카운트다운 409 를 고쳐 배포했습니다. 다음은 폰 확인입니다.", "timestamp": "2026-10-11T10:30:00Z"},
    ]
    p = os.path.join(tempfile.mkdtemp(), "s.jsonl")
    with open(p, "w") as f:
        f.write("\n".join(json.dumps(r, ensure_ascii=False) for r in rows) + "\n")
    items = transcript.read_page(p)["items"]
    assert [i["kind"] for i in items] == ["user", "assistant", "recap"]
    assert items[-1]["text"].startswith("카운트다운 409") and items[-1]["id"] == "s2"
