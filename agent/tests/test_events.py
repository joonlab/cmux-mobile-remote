"""알림 이벤트 피드(events.py) — cmux 를 부르지 않는다."""
import os
import sys
import threading
import time

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

import events as ev  # noqa: E402

A = "AAAAAAAA-1111-2222-3333-444444444444"
B = "BBBBBBBB-1111-2222-3333-444444444444"


def tab(sid, status, **kw):
    return {"surfaceId": sid, "status": status, "sessionId": "s-" + sid[:4], "cleanTitle": "제목", **kw}


def test_kind_of():
    assert ev.kind_of("running", "permission") == "blocked"
    assert ev.kind_of("waiting", "question") == "blocked"
    assert ev.kind_of("waiting", "running") == "started"
    assert ev.kind_of("running", "waiting") == "done"
    assert ev.kind_of("background", "idle") == "done"
    assert ev.kind_of("permission", "waiting") == "done"
    assert ev.kind_of("permission", "running") == "unblocked"
    assert ev.kind_of("running", "workflow") == "changed"
    assert ev.kind_of("waiting", "waiting") is None


def test_first_observation_is_not_a_transition():
    f = ev.Feed()
    f.observe([tab(A, "permission")], now=100)
    r = f.read(after=None)
    assert r["reset"] and r["events"] == [] and r["cursor"] == 0
    assert r["tabs"][0]["statusSince"] == 100


def test_transitions_and_cursor():
    f = ev.Feed()
    f.observe([tab(A, "waiting")], now=1)
    f.observe([tab(A, "running")], now=2)
    f.observe([tab(A, "waiting")], now=3)       # 폰이 그 사이 안 받아도 «완료»는 남는다
    r = f.read(after=0, epoch=f.epoch)
    assert [e["kind"] for e in r["events"]] == ["started", "done"]
    assert not r["reset"] and r["cursor"] == 2
    assert f.read(after=2, epoch=f.epoch, wait=0)["events"] == []


def test_gone_and_prompt_snapshot():
    f = ev.Feed()
    f.observe([tab(A, "running"), tab(B, "waiting")], now=1)
    f.observe([tab(A, "permission")], now=2, prompt_of=lambda t: {"sig": "x", "options": [{"n": 1}]})
    r = f.read(after=0, epoch=f.epoch)
    assert [(e["kind"], e["surfaceId"]) for e in r["events"]] == [("blocked", A), ("gone", B)]
    assert r["tabs"][0]["prompt"]["sig"] == "x"


def test_epoch_change_resets():
    f = ev.Feed()
    f.observe([tab(A, "waiting")], now=1)
    r = f.read(after=5, epoch="deadbeef")
    assert r["reset"] and r["events"] == []
    # 커서가 서버보다 앞이어도(재시작 뒤 같은 epoch 일 리는 없지만) reset
    assert f.read(after=99, epoch=f.epoch)["reset"]


def test_buffer_overflow_resets():
    f = ev.Feed(cap=3)
    f.observe([tab(A, "waiting")], now=0)
    for i in range(1, 9):
        f.observe([tab(A, "running" if i % 2 else "waiting")], now=i)
    assert f.read(after=1, epoch=f.epoch)["reset"]


def test_long_poll_wakes_on_event():
    f = ev.Feed()
    f.observe([tab(A, "waiting")], now=1)
    threading.Timer(0.2, lambda: f.observe([tab(A, "question")])).start()
    t0 = time.time()
    r = f.read(after=0, epoch=f.epoch, wait=5)
    assert time.time() - t0 < 2
    assert [e["kind"] for e in r["events"]] == ["blocked"]


def test_long_poll_times_out_empty():
    f = ev.Feed()
    f.observe([tab(A, "waiting")], now=1)
    t0 = time.time()
    r = f.read(after=0, epoch=f.epoch, wait=0.3)
    assert 0.25 < time.time() - t0 < 2 and r["events"] == [] and not r["reset"]


def test_snapshot_only_when_needed_and_without_idle():
    f = ev.Feed()
    f.observe([tab(A, "waiting"), tab(B, "idle")], now=1)
    assert [t["surfaceId"] for t in f.read(after=None)["tabs"]] == [A]
    assert f.read(after=0, epoch=f.epoch, wait=0)["tabs"] is None
