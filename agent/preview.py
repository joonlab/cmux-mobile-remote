"""dev 서버 미리보기 프록시(P4, 2026-10-09) — 127.0.0.1:7795, tailnet 노출은 `tailscale serve --https=8795`.

왜 따로 띄우나: vite·next 같은 dev 서버는 기본이 localhost 바인딩이라 폰에서 안 닿는다. 그리고 경로 접두사
(/preview/5173/…) 아래로 중계하면 `/assets/…` 같은 절대경로가 깨진다 → **루트 그대로** 중계하는 전용 포트를 둔다.
대상 포트는 쿠키(cmr_port)로 고른다: 폰 WebView 가 `/__cmr/open?port=5173` 을 열면 쿠키를 심고 `/` 로 보낸다.

중계: HTTP 는 원본 바이트 그대로(압축 포함) 흘려 보내고, Location 의 localhost 주소는 상대경로로 바꾼다.
     웹소켓(HMR)도 양방향으로 잇는다.
막는 것: ① CMR_PREVIEW_PORTS 허용 목록 안의 포트이고 ② 이 맥에서 지금 LISTEN 중이며 **내 uid 소유**인 포트만 연다(lsof).
     관제실 자신(7797·7795)은 목록에 넣어도 뺀다. 내 uid 소유라도 목록 밖이면 거부한다 — 같은 사용자로 도는
     데이터베이스·관리 화면·다른 에이전트 포트가 tailnet 으로 새지 않게.
     CMR_PREVIEW_PORTS 형식: "3000-3999,4173,5173-5199,8000-8099"(쉼표로 나눈 포트·범위). 없으면 이 기본값,
     빈 문자열이면 아무 포트도 열지 않는다. 읽을 수 없는 조각은 건너뛰고 stderr 에 알린다.
⚠️ tailnet 안에서는 인증이 없다 — 관제실 에이전트(:8797)와 같은 신뢰 경계다.
"""
import asyncio
import html
import os
import subprocess
import sys
import time

import httpx
import websockets
from starlette.applications import Starlette
from starlette.requests import Request
from starlette.responses import HTMLResponse, RedirectResponse, Response, StreamingResponse
from starlette.routing import Route, WebSocketRoute
from starlette.websockets import WebSocket, WebSocketDisconnect

SELF_PORTS = {7797, 7795}
COOKIE = "cmr_port"
HOP = {"connection", "keep-alive", "proxy-authenticate", "proxy-authorization", "te", "trailer",
       "transfer-encoding", "upgrade", "host"}
# ⚠️ 모든 포트가 **같은 주소**(…:8795/)로 보인다. 그래서 캐시가 남으면 다른 포트를 골라도 앞 앱이 뜬다
#    (실측 10-10: valley 대시보드가 Cache-Control 없이 Last-Modified 만 줌 → WebView 가 «/»를 ~9일 휴리스틱 캐시 →
#     포트를 바꿔도 valley 만). 중계 응답은 캐시를 금지하고, 검증용 헤더도 걷는다.
NO_CACHE_DROP = {"cache-control", "expires", "etag", "last-modified", "age", "pragma"}
_PORTS = {"at": 0.0, "val": []}
DEFAULT_PREVIEW_PORTS = "3000-3999,4173,5173-5199,8000-8099"   # vite·next·astro·django·uvicorn 같은 흔한 dev 포트


def parse_ports(spec):
    """"3000-3999,4173" → [(3000, 3999), (4173, 4173)]. 범위를 벗어나거나 읽을 수 없는 조각은 건너뛴다."""
    out = []
    for raw in (spec or "").split(","):
        tok = raw.strip()
        if not tok:
            continue
        lo, sep, hi = tok.partition("-")
        lo, hi = lo.strip(), (hi.strip() if sep else lo.strip())
        if not (lo.isdigit() and hi.isdigit()) or not (1 <= int(lo) <= int(hi) <= 65535):
            print(f"CMR_PREVIEW_PORTS 의 {tok!r} 는 읽을 수 없어 건너뜁니다(예: 5173 또는 3000-3999)", file=sys.stderr)
            continue
        out.append((int(lo), int(hi)))
    return out


_env_ports = os.environ.get("CMR_PREVIEW_PORTS")
PREVIEW_PORTS = parse_ports(DEFAULT_PREVIEW_PORTS if _env_ports is None else _env_ports)


def in_allowlist(port):
    """CMR_PREVIEW_PORTS 안이고 관제실 자신이 아닌 포트인가(LISTEN 여부는 따로 본다)."""
    return port not in SELF_PORTS and any(lo <= port <= hi for lo, hi in PREVIEW_PORTS)


def listening_ports(ttl=5.0):
    """[{port, pid, command, addr, cwd, loopback}] — 내 uid 의 TCP LISTEN. 같은 포트(IPv4·IPv6)는 하나로."""
    if time.time() - _PORTS["at"] < ttl:
        return _PORTS["val"]
    try:
        out = subprocess.run(["lsof", "-nP", "-iTCP", "-sTCP:LISTEN", "-a", "-u", str(os.getuid()), "-Fpcn"],
                             capture_output=True, timeout=8).stdout.decode("utf-8", "replace")
    except (OSError, subprocess.TimeoutExpired):
        return _PORTS["val"]
    rows, pid, cmd = {}, None, None
    for ln in out.splitlines():
        if not ln:
            continue
        k, v = ln[0], ln[1:]
        if k == "p":
            pid = int(v)
        elif k == "c":
            cmd = v
        elif k == "n" and ":" in v:
            addr, _, port = v.rpartition(":")
            if not port.isdigit():
                continue
            port = int(port)
            if port in SELF_PORTS:
                continue
            r = rows.setdefault(port, {"port": port, "pid": pid, "command": cmd, "addrs": set()})
            r["addrs"].add(addr)
    pids = sorted({r["pid"] for r in rows.values() if r["pid"]})
    cwds = {}
    if pids:
        try:
            o2 = subprocess.run(["lsof", "-a", "-d", "cwd", "-p", ",".join(map(str, pids)), "-Fpn"],
                                capture_output=True, timeout=8).stdout.decode("utf-8", "replace")
            cur = None
            for ln in o2.splitlines():
                if ln.startswith("p"):
                    cur = int(ln[1:])
                elif ln.startswith("n") and cur:
                    cwds[cur] = ln[1:]
        except (OSError, subprocess.TimeoutExpired):
            pass
    val = []
    for r in sorted(rows.values(), key=lambda x: x["port"]):
        addrs = sorted(r.pop("addrs"))
        val.append({**r, "addr": addrs[0], "loopback": all(a in ("127.0.0.1", "[::1]", "localhost") for a in addrs),
                    "cwd": cwds.get(r["pid"])})
    _PORTS.update(at=time.time(), val=val)
    return val


def preview_ports(ttl=5.0):
    """미리보기로 열 수 있는 포트만 — 내 uid 의 LISTEN 포트 중 허용 목록 안의 것."""
    return [p for p in listening_ports(ttl) if in_allowlist(p["port"])]


def _allowed(port):
    # 허용 목록을 먼저 본다 — 목록 밖이면 lsof 도 부르지 않고 거부
    return in_allowlist(port) and any(p["port"] == port for p in listening_ports())


def _port_of(req):
    v = req.cookies.get(COOKIE) or req.headers.get("x-cmr-port")
    return int(v) if v and v.isdigit() else None


async def index(req: Request):
    cur = _port_of(req)
    items = "".join(
        f'<li><a href="/__cmr/open?port={p["port"]}">:{p["port"]}</a> · {html.escape(p["command"] or "")}'
        f' <small>{html.escape(p["cwd"] or "")}</small></li>' for p in preview_ports(ttl=0))
    return HTMLResponse(f"<!doctype html><meta name=viewport content='width=device-width'>"
                        f"<title>미리보기</title><h3>미리보기 — 열 포트를 고르세요</h3>"
                        f"<p>지금: {cur or '없음'}</p><ul>{items}</ul>"
                        f"<p><small>열 수 있는 포트: CMR_PREVIEW_PORTS 안이고 이 맥에서 LISTEN 중인 내 포트</small></p>")


async def open_port(req: Request):
    q = req.query_params.get("port", "")
    if not q.isdigit() or not _allowed(int(q)):
        listening_ports(ttl=0)                        # 방금 뜬 서버일 수 있다 — 한 번 새로 본다
        if not q.isdigit() or not _allowed(int(q)):
            return HTMLResponse(f"열 수 없는 포트입니다: {html.escape(q)} — 허용 목록(CMR_PREVIEW_PORTS) 안에서 LISTEN 중인 내 포트만", 403)
    nxt = req.query_params.get("path") or "/"
    if not nxt.startswith("/") or nxt.startswith("//") or "\\" in nxt:
        nxt = "/"                                     # 다른 사이트로 보내는 열린 리다이렉트가 되지 않게 같은 주소 안 경로만
    r = RedirectResponse(nxt, 302)
    r.set_cookie(COOKIE, q, path="/", samesite="lax", secure=True, httponly=True)
    # 포트를 바꾸면 앞 앱의 캐시·저장소(서비스 워커 포함)를 비운다 — 같은 주소를 여러 앱이 돌려 쓰기 때문
    r.headers["Clear-Site-Data"] = '"cache", "storage"'
    r.headers["Cache-Control"] = "no-store"
    return r


_client = httpx.AsyncClient(timeout=httpx.Timeout(60.0, read=None), follow_redirects=False)


async def proxy(req: Request):
    port = _port_of(req)
    if not port:
        return await index(req)
    if port in SELF_PORTS:
        return Response("관제실 자신은 미리보기로 열지 않습니다", 403)
    if not await asyncio.to_thread(_allowed, port):
        # 쿠키·x-cmr-port 는 클라이언트가 마음대로 정할 수 있다 → /__cmr/open 을 거치지 않은 요청도 매번 확인한다
        # (웹소켓 쪽 ws_proxy 와 같은 규칙: 허용 목록 안이고 지금 LISTEN 중인 내 uid 소유 포트만)
        return HTMLResponse(f"열 수 없는 포트입니다: {port} — 허용 목록(CMR_PREVIEW_PORTS) 안에서 LISTEN 중인 내 포트만"
                            f"<p><a href='/__cmr/'>다른 포트 고르기</a></p>", 403)
    if req.headers.get("service-worker") == "script":
        # 서비스 워커는 이 주소를 쓰는 **모든** 앱의 요청을 가로챈다 — 미리보기에선 등록을 막는다
        return Response("미리보기에서는 서비스 워커를 막습니다", 403)
    url = f"http://127.0.0.1:{port}{req.url.path}" + (f"?{req.url.query}" if req.url.query else "")
    headers = [(k, v) for k, v in req.headers.items() if k.lower() not in HOP and k.lower() != "content-length"]
    headers.append(("host", f"localhost:{port}"))
    body = await req.body()
    try:
        up = await _client.send(_client.build_request(req.method, url, headers=headers, content=body), stream=True)
    except httpx.HTTPError as e:
        return HTMLResponse(f"<p>:{port} 에 연결하지 못했습니다 — {html.escape(str(e))}</p>"
                            f"<p><a href='/__cmr/'>다른 포트 고르기</a></p>", 502)
    out = []
    for k, v in up.headers.multi_items():
        lk = k.lower()
        if lk in HOP or lk in NO_CACHE_DROP:
            continue
        if lk == "location":
            for pre in (f"http://localhost:{port}", f"http://127.0.0.1:{port}"):
                if v.startswith(pre):
                    v = v[len(pre):] or "/"
        out.append((k, v))
    out.append(("cache-control", "no-store"))

    async def body_iter():
        try:
            async for chunk in up.aiter_raw():      # 압축된 그대로 — content-encoding 과 맞는다
                yield chunk
        finally:
            await up.aclose()

    resp = StreamingResponse(body_iter(), status_code=up.status_code)
    resp.raw_headers = [(k.lower().encode("latin-1"), v.encode("latin-1", "replace")) for k, v in out]
    return resp


async def ws_proxy(ws: WebSocket):
    port = _port_of(ws)
    if not port or not await asyncio.to_thread(_allowed, port):
        await ws.close(code=4403)
        return
    path = ws.url.path + (f"?{ws.url.query}" if ws.url.query else "")
    protos = [p.strip() for p in (ws.headers.get("sec-websocket-protocol") or "").split(",") if p.strip()]
    try:
        up = await websockets.connect(f"ws://127.0.0.1:{port}{path}", subprotocols=protos or None,
                                      additional_headers={"Origin": f"http://localhost:{port}"}, max_size=None)
    except Exception:                                  # noqa: BLE001
        await ws.close(code=1011)
        return
    await ws.accept(subprotocol=up.subprotocol)

    async def a2b():
        try:
            while True:
                m = await ws.receive()
                if m["type"] == "websocket.disconnect":
                    break
                await up.send(m["bytes"] if m.get("bytes") is not None else m.get("text") or "")
        except (WebSocketDisconnect, websockets.ConnectionClosed):
            pass

    async def b2a():
        try:
            async for m in up:
                await (ws.send_bytes(m) if isinstance(m, bytes) else ws.send_text(m))
        except (WebSocketDisconnect, websockets.ConnectionClosed, RuntimeError):
            pass

    tasks = [asyncio.create_task(a2b()), asyncio.create_task(b2a())]
    await asyncio.wait(tasks, return_when=asyncio.FIRST_COMPLETED)
    for t in tasks:
        t.cancel()
    await up.close()
    try:
        await ws.close()
    except RuntimeError:
        pass


ALL = ["GET", "POST", "PUT", "PATCH", "DELETE", "HEAD", "OPTIONS"]
app = Starlette(routes=[
    Route("/__cmr/", index),
    Route("/__cmr/open", open_port),
    Route("/{path:path}", proxy, methods=ALL),
    WebSocketRoute("/{path:path}", ws_proxy),
])
