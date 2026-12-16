"""작업 확인 읽기 문(CMR_READ) — off 면 /git·/files·/file·/file/raw·/ports 가 모두 403 인지.

server.py 는 import 할 때 환경변수를 읽으므로 test_send_gate 처럼 값마다 **새 파이썬 프로세스**에서
가짜 dash 를 끼운 뒤 불러 요청을 보낸다. 탭의 작업 폴더는 임시 git 저장소, 포트 목록은 가짜다.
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
SURF = "AAAAAAAA-1111-2222-3333-555555555555"

RUNNER = textwrap.dedent(r'''
    import json, os, sys, types
    sys.path.insert(0, os.environ["T_AGENT"])

    class CmuxError(Exception):
        pass

    tab = {"surfaceId": os.environ["T_SURF"], "cwd": os.environ["T_REPO"], "status": "idle"}
    cmux = types.SimpleNamespace(CmuxError=CmuxError, _run=lambda *a, **k: "", ping=lambda: True)
    nav = types.SimpleNamespace(collect=lambda: {"tabs": [tab]})
    dash = types.ModuleType("dash")
    dash.nav, dash.cmux_client, dash.claude_index = nav, cmux, None
    dash.VENDOR = dash.REPO_DIR = os.environ["T_DATA"]
    dash.DATA_DIR = os.environ["T_DATA"]
    sys.modules["dash"] = dash

    import server
    import preview
    preview.listening_ports = lambda ttl=5.0: [{"port": 5173, "pid": 1, "command": "node", "addr": "127.0.0.1",
                                                "loopback": True, "cwd": None}]
    from fastapi.testclient import TestClient
    c = TestClient(server.app)
    s = os.environ["T_SURF"]
    out = {"mode": server.READ_MODE}
    for key, url in (("git", f"/api/v1/sessions/{s}/git"), ("diff", f"/api/v1/sessions/{s}/git/diff"),
                     ("files", f"/api/v1/sessions/{s}/files"), ("file", f"/api/v1/sessions/{s}/file?path=a.txt"),
                     ("raw", f"/api/v1/sessions/{s}/file/raw?path=a.txt"), ("ports", "/api/v1/ports"),
                     ("secret", f"/api/v1/sessions/{s}/file?path=.git/config")):
        out[key] = c.get(url).status_code
    print("RESULT " + json.dumps(out))
''')


def run(env):
    data = tempfile.mkdtemp(prefix="cmr-read-test-")
    repo = os.path.realpath(tempfile.mkdtemp(prefix="cmr-read-repo-"))
    subprocess.run(["git", "-C", repo, "init", "-q"], check=True)
    open(os.path.join(repo, "a.txt"), "w").write("one\n")
    e = {k: v for k, v in os.environ.items() if not k.startswith(("CMR_", "CMUX_"))}
    e.update({"T_AGENT": AGENT, "T_DATA": data, "T_REPO": repo, "T_SURF": SURF, "CMR_DATA": data,
              "CMR_CLAUDE_DIR": data, "CMR_MACHINE": "test", "CMR_SCREENLOG": "off"})
    e.update(env)
    p = subprocess.run([sys.executable, "-c", RUNNER], env=e, capture_output=True, text=True, timeout=60)
    line = next((x for x in p.stdout.splitlines() if x.startswith("RESULT ")), None)
    assert line, p.stdout + p.stderr
    return json.loads(line[7:])


KEYS = ("git", "diff", "files", "file", "raw", "ports")


def test_default_is_on():
    r = run({})
    assert r["mode"] == "on"
    assert all(r[k] == 200 for k in KEYS), r
    assert r["secret"] == 403                    # 켜져 있어도 비밀 파일은 막힌다


def test_off_blocks_all_read_apis():
    r = run({"CMR_READ": "off"})
    assert r["mode"] == "off"
    assert all(r[k] == 403 for k in KEYS), r


def test_unknown_value_is_off():
    r = run({"CMR_READ": "of"})
    assert r["mode"] == "off"
    assert all(r[k] == 403 for k in KEYS), r
