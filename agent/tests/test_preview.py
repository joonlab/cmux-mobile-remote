"""미리보기 프록시(preview.py)의 문 — 진짜 lsof·dev 서버 없이 포트 목록만 바꿔 끼워 확인한다."""
import os
import sys

import pytest

sys.path.insert(0, os.path.join(os.path.dirname(__file__), ".."))
pytest.importorskip("websockets")
pytest.importorskip("httpx")
from starlette.testclient import TestClient  # noqa: E402

import preview  # noqa: E402


@pytest.fixture
def client(monkeypatch):
    # 이 맥에서 «내 포트»는 5173 하나뿐이라고 친다
    monkeypatch.setattr(preview, "listening_ports",
                        lambda ttl=5.0: [{"port": 5173, "command": "node", "addr": "127.0.0.1:5173",
                                          "loopback": True, "cwd": None}])
    return TestClient(preview.app, base_url="https://testserver")


def test_proxy_rejects_unlisted_port_from_header(client):
    # /__cmr/open 을 거치지 않고 헤더로 다른 포트를 고르면 막혀야 한다(중계 시도 전에 403)
    r = client.get("/", headers={"x-cmr-port": "22"})
    assert r.status_code == 403


def test_proxy_rejects_unlisted_port_from_cookie(client):
    client.cookies.set(preview.COOKIE, "6379")
    r = client.get("/anything")
    assert r.status_code == 403


def test_proxy_rejects_self_port(client):
    r = client.get("/", headers={"x-cmr-port": "7797"})
    assert r.status_code == 403


def test_open_rejects_unlisted_port(client):
    r = client.get("/__cmr/open?port=22", follow_redirects=False)
    assert r.status_code == 403


@pytest.mark.parametrize("path,want", [
    ("/app/", "/app/"),
    ("https://example.com/", "/"),
    ("//example.com/", "/"),
    ("/\\example.com", "/"),
    ("", "/"),
])
def test_open_redirect_stays_on_same_host(client, path, want):
    r = client.get("/__cmr/open", params={"port": "5173", "path": path}, follow_redirects=False)
    assert r.status_code == 302
    assert r.headers["location"] == want
