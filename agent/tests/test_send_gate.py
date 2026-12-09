"""쓰기 문(CMR_SEND·CMR_SEND_ALLOW·CMR_SEND_SPAWN) — 새 워크스페이스·이어가기가 allowlist 를 우회하지 않는지.

server.py 는 import 할 때 환경변수를 읽고 vendor 관제실 모듈(dash)을 들여온다. 그래서 모드마다
**새 파이썬 프로세스**에서 가짜 dash(가짜 cmux_client·nav)를 끼운 뒤 server 를 불러 요청을 보낸다.
진짜 cmux·진짜 ~/.claude 는 건드리지 않는다(임시 데이터 폴더, 가짜 new_workspace 는 호출만 기록).
"""
import json
import os
import subprocess
import sys
import tempfile
import textwrap

import pytest

pytest.importorskip("fastapi")
pytest.importorskip("httpx")

AGENT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SID = "aaaaaaaa-1111-2222-3333-444444444444"

RUNNER = textwrap.dedent(r'''
    import json, os, sys, types
    sys.path.insert(0, os.environ["T_AGENT"])
    calls = []

    class CmuxError(Exception):
        pass

    def new_workspace(**kw):
        calls.append(kw)
        return "OK workspace:9", "workspace:9"

    def workspace_tree(ref):
        return {"windows": [{"workspaces": [{"ref": ref, "id": "bbbbbbbb-0000-0000-0000-000000000009",
                                             "panes": [{"surfaces": [{"id": "cccccccc-0000-0000-0000-000000000009"}]}]}]}]}

    cmux = types.SimpleNamespace(CmuxError=CmuxError, new_workspace=new_workspace,
                                 workspace_tree=workspace_tree, _run=lambda *a, **k: "")
    nav = types.SimpleNamespace(collect=lambda: {"tabs": []})
    dash = types.ModuleType("dash")
    dash.nav, dash.cmux_client, dash.claude_index = nav, cmux, None
    dash.VENDOR = dash.REPO_DIR = os.environ["T_DATA"]
    dash.DATA_DIR = os.environ["T_DATA"]
    sys.modules["dash"] = dash

    import server
    # 이어가기 판정은 resume.py 몫(test_resume 이 본다) — 여기서는 «새로 띄울 수 있는 세션»으로 고정한다.
    server._resume_state = lambda sid: {"sessionId": sid, "action": "resume", "reason": "", "live": None,
                                        "name": "t", "cwd": os.environ["T_DATA"]}
    server._tree = lambda: {"windows": []}
    from fastapi.testclient import TestClient
    c = TestClient(server.app)
    out = {"mode": server.SEND_MODE}
    r = c.post("/api/v1/workspaces", json={"name": "t"})
    out["ws"] = r.status_code
    sid = os.environ["T_SID"]
    r = c.post(f"/api/v1/history/sessions/{sid}/resume", json={})
    out["resume"] = r.status_code
    r = c.post(f"/api/v1/history/sessions/{sid}/resume", json={"skipPermissions": True})
    out["resume_skip"] = r.status_code
    out["calls"] = len(calls)
    print("RESULT " + json.dumps(out))
''')


def run(env):
    data = tempfile.mkdtemp(prefix="cmr-gate-test-")
    e = {k: v for k, v in os.environ.items() if not k.startswith(("CMR_", "CMUX_"))}
    e.update({"T_AGENT": AGENT, "T_DATA": data, "T_SID": SID, "CMR_DATA": data,
              "CMR_CLAUDE_DIR": data, "CMR_MACHINE": "test", "CMR_SCREENLOG": "off"})
    e.update(env)
    p = subprocess.run([sys.executable, "-c", RUNNER], env=e, capture_output=True, text=True, timeout=60)
    line = next((x for x in p.stdout.splitlines() if x.startswith("RESULT ")), None)
    assert line, p.stdout + p.stderr
    return json.loads(line[7:])


def test_off_blocks_everything():
    r = run({"CMR_SEND": "off"})
    assert (r["ws"], r["resume"], r["resume_skip"], r["calls"]) == (403, 403, 403, 0)


def test_unknown_mode_is_off():
    r = run({"CMR_SEND": "allowList-typo"})
    assert r["mode"] == "off"
    assert (r["ws"], r["resume"], r["calls"]) == (403, 403, 0)


def test_allowlist_blocks_spawn_by_default():
    # 허용 목록에 surface 가 있어도 새 셸을 띄우는 길은 닫혀 있어야 한다
    r = run({"CMR_SEND": "allowlist", "CMR_SEND_ALLOW": "dddddddd-0000-0000-0000-000000000001"})
    assert (r["ws"], r["resume"], r["resume_skip"], r["calls"]) == (403, 403, 403, 0)


def test_allowlist_resume_needs_session_in_list():
    r = run({"CMR_SEND": "allowlist", "CMR_SEND_ALLOW": SID})
    assert r["ws"] == 403                       # 새 워크스페이스는 여전히 막힘
    assert r["resume"] == 200                   # 목록에 있는 세션만 이어간다
    assert r["resume_skip"] == 403              # 권한 건너뛰기는 allowlist 에서 늘 막힘
    assert r["calls"] == 1


def test_allowlist_spawn_opt_in():
    r = run({"CMR_SEND": "allowlist", "CMR_SEND_SPAWN": "on"})
    assert (r["ws"], r["resume"], r["resume_skip"], r["calls"]) == (200, 200, 403, 2)


def test_on_allows_spawn():
    r = run({"CMR_SEND": "on"})
    assert (r["ws"], r["resume"], r["resume_skip"], r["calls"]) == (200, 200, 200, 3)
