"""사용량·컨텍스트 링(usage.py) — 임시 폴더의 가짜 사이드카만 읽는다."""
import json
import os
import sys
import tempfile

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

import usage  # noqa: E402

NOW = 1_800_000_000


def side(d, sid, **kw):
    j = {"at": NOW - 10, "account": "default", "sessionId": sid, "model": "claude-opus-5-5", "window": 1_000_000,
         "usage": {"input_tokens": 2, "cache_creation_input_tokens": 1000, "cache_read_input_tokens": 219000},
         "usedPct": 22, "rate": {"five_hour": {"used_percentage": 8, "resets_at": NOW + 3600},
                                 "seven_day": {"used_percentage": 54, "resets_at": NOW + 86400}}}
    j.update(kw)
    with open(os.path.join(d, f"{sid}.json"), "w") as f:
        json.dump(j, f)


def test_context_reads_sidecar():
    d = tempfile.mkdtemp()
    side(d, "s1")
    c = usage.context("s1", d)
    assert c["pct"] == 22 and c["used"] == 220002 and c["window"] == 1_000_000


def test_context_missing_is_none_not_zero():
    d = tempfile.mkdtemp()
    assert usage.context("nope", d) is None
    assert usage.context(None, d) is None
    side(d, "s2", usedPct=None, usage=None, window=None)
    assert usage.context("s2", d) is None


def test_context_computes_pct_when_absent():
    d = tempfile.mkdtemp()
    side(d, "s3", usedPct=None, window=200_000)
    assert usage.context("s3", d)["pct"] == 110      # 넘쳐도 그대로 — 깎지 않는다


def test_accounts_newest_per_account():
    d = tempfile.mkdtemp()
    side(d, "a", at=NOW - 100)
    side(d, "b", at=NOW - 5, rate={"five_hour": {"used_percentage": 30, "resets_at": NOW + 10},
                                   "seven_day": {"used_percentage": 60, "resets_at": NOW + 10}})
    side(d, "c", account="e4netpj", rate={"five_hour": {"used_percentage": 1, "resets_at": NOW - 10},
                                          "seven_day": {"used_percentage": 87, "resets_at": NOW + 10}})
    side(d, "old", at=NOW - 8 * 86400, account="ghost")
    a = {x["account"]: x for x in usage.accounts(d, now=NOW)}
    assert set(a) == {"default", "e4netpj"}
    assert a["default"]["fiveHour"]["pct"] == 30
    assert a["e4netpj"]["fiveHour"]["expired"] and not a["e4netpj"]["sevenDay"]["expired"]


def test_transcript_fallback_uses_learned_window():
    d = tempfile.mkdtemp()
    side(d, "known")                                  # opus-5-5 → 1M 을 배운다
    tx = os.path.join(d, "t.jsonl")
    rows = [
        {"type": "assistant", "message": {"model": "claude-opus-5-5", "usage": {"input_tokens": 1, "cache_read_input_tokens": 99_999}}},
        {"type": "assistant", "isSidechain": True, "message": {"model": "claude-haiku-5-5", "usage": {"input_tokens": 5}}},
        {"type": "user", "message": {"content": "hi"}},
    ]
    with open(tx, "w") as f:
        f.write("\n".join(json.dumps(r) for r in rows))
    c = usage.context("other", d, transcript=tx)
    assert c["source"] == "transcript" and c["used"] == 100_000 and c["pct"] == 10
    # 창을 모르는 모델이면 퍼센트는 비운다(추측 금지)
    with open(tx, "a") as f:
        f.write("\n" + json.dumps({"type": "assistant", "message": {"model": "mystery", "usage": {"input_tokens": 7}}}))
    c = usage.context("other", d, transcript=tx)
    assert c["pct"] is None and c["used"] == 7
