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
    monkeypatch.setattr(preview, "PREVIEW_PORTS", preview.parse_ports(preview.DEFAULT_PREVIEW_PORTS))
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


# ── CMR_PREVIEW_PORTS 허용 목록(12-16) ──────────────────────────────────────────


def test_parse_ports_ranges_and_bad_tokens():
    assert preview.parse_ports("3000-3999, 4173 ,5173-5199") == [(3000, 3999), (4173, 4173), (5173, 5199)]
    # 거꾸로 된 범위·숫자 아닌 것·0·65535 초과는 건너뛴다(통째로 열리지 않게)
    assert preview.parse_ports("9000-8000,abc,0,70000,22-,8080") == [(8080, 8080)]
    assert preview.parse_ports("") == []


def test_default_allowlist_covers_common_dev_ports_only():
    default = preview.parse_ports(preview.DEFAULT_PREVIEW_PORTS)
    inside = lambda p: any(lo <= p <= hi for lo, hi in default)  # noqa: E731
    for p in (3000, 3001, 4173, 5173, 5180, 8000, 8080):
        assert inside(p), p
    for p in (22, 5432, 6379, 7795, 7797, 8765, 8787, 8788, 8795, 8797, 27017):
        assert not inside(p), p


@pytest.fixture
def mine_everywhere(monkeypatch):
    # 내 uid 로 LISTEN 중인 포트가 5173(허용)과 6379·8787(목록 밖) 셋이라고 친다
    rows = [{"port": n, "pid": 1, "command": "x", "addr": f"127.0.0.1:{n}", "loopback": True, "cwd": None}
            for n in (5173, 6379, 8787)]
    monkeypatch.setattr(preview, "listening_ports", lambda ttl=5.0: rows)
    monkeypatch.setattr(preview, "PREVIEW_PORTS", preview.parse_ports(preview.DEFAULT_PREVIEW_PORTS))
    return TestClient(preview.app, base_url="https://testserver")


@pytest.mark.parametrize("port", ["6379", "8787"])
def test_own_listening_port_outside_allowlist_is_rejected(mine_everywhere, port):
    c = mine_everywhere
    assert c.get(f"/__cmr/open?port={port}", follow_redirects=False).status_code == 403
    assert c.get("/", headers={"x-cmr-port": port}).status_code == 403
    c.cookies.set(preview.COOKIE, port)
    assert c.get("/x").status_code == 403


def test_ws_outside_allowlist_is_closed(mine_everywhere):
    from starlette.websockets import WebSocketDisconnect
    with pytest.raises(WebSocketDisconnect) as e:
        with mine_everywhere.websocket_connect("/hmr", headers={"x-cmr-port": "6379"}):
            pass
    assert e.value.code == 4403


def test_index_and_preview_ports_list_only_allowed(mine_everywhere):
    assert [p["port"] for p in preview.preview_ports()] == [5173]
    page = mine_everywhere.get("/__cmr/").text
    assert ":5173" in page and ":6379" not in page and ":8787" not in page


def test_allowed_port_still_opens(mine_everywhere):
    r = mine_everywhere.get("/__cmr/open?port=5173", follow_redirects=False)
    assert r.status_code == 302


def test_empty_allowlist_closes_everything(mine_everywhere, monkeypatch):
    monkeypatch.setattr(preview, "PREVIEW_PORTS", preview.parse_ports(""))
    assert mine_everywhere.get("/__cmr/open?port=5173", follow_redirects=False).status_code == 403
    assert preview.preview_ports() == []


def test_self_ports_stay_closed_even_if_listed(mine_everywhere, monkeypatch):
    monkeypatch.setattr(preview, "PREVIEW_PORTS", preview.parse_ports("7795,7797,5173"))
    assert not preview.in_allowlist(7795) and not preview.in_allowlist(7797) and preview.in_allowlist(5173)
