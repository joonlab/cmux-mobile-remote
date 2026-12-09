#!/usr/bin/env python3
"""에이전트 무응답 감시 — 살아 있는데(pm2 online) 답을 못 하는 앱을 살린다.

왜: 오래 돈 대시보드가 CPU 190%·/api/nav 60초 무응답이 된 일이 있었다. pm2 는 online 으로 보여 아무도
손대지 않았고, 재시작하자 바로 0.01초로 돌아왔다.

하는 일(launchd·cron 으로 5분마다): 이 맥에 떠 있는 앱마다 실제 요청을 보낸다. 30초 안에 답이 없는 일이 2회 연속이면
  ① SIGUSR1 — 앱이 faulthandler 로 모든 스레드 파이썬 스택을 자기 pm2 오류 로그에 남긴다(원인 추적용)
  ② pm2 restart
기록은 ~/.cmux-hang-watch.log. 홈 경로는 박지 않는다(~ 로 푼다). pm2 위치는 CMR_PM2 로 바꿀 수 있다.
"""
import json
import os
import subprocess
import sys
import time
import urllib.request

HOME = os.path.expanduser("~")
PM2 = os.environ.get("CMR_PM2", "/opt/homebrew/bin/pm2")
STATE = f"{HOME}/.cmux-hang-watch.state.json"
LOG = f"{HOME}/.cmux-hang-watch.log"
TIMEOUT = 30
GRACE = 2
# 무거운 경로를 일부러 고른다 — /health 는 수집을 안 돌려 멈춰도 답한다
PROBES = {
    "cmux-dashboard": "http://127.0.0.1:7788/api/nav",
    "cmux-mobile-agent": "http://127.0.0.1:7797/api/v1/sessions",
}
ENV = dict(os.environ, PATH=f"/opt/homebrew/bin:{os.environ.get('PATH', '/usr/bin:/bin')}")


def log(msg):
    try:
        if os.path.getsize(LOG) > 500_000:
            os.replace(LOG, LOG + ".1")
    except OSError:
        pass
    with open(LOG, "a") as f:
        f.write(f"{time.strftime('%Y-%m-%dT%H:%M:%S')} {msg}\n")


def pm2(*args):
    return subprocess.run([PM2, *args], capture_output=True, env=ENV, timeout=60)


def apps():
    r = pm2("jlist")
    return {p["name"]: p for p in json.loads(r.stdout.decode("utf-8", "replace") or "[]")}


def check(probes, cur, st, timeout=TIMEOUT, grace=GRACE, restart=lambda n: pm2("restart", n)):
    """한 회차. 재시작한 앱 이름 목록을 돌려준다(시험에서 restart 를 바꿔 끼운다)."""
    hang = st.setdefault("hang", {})
    done = []
    for name, url in probes.items():
        p = cur.get(name)
        if not p or p["pm2_env"]["status"] != "online":
            hang.pop(name, None)
            continue
        t0 = time.time()
        try:
            urllib.request.urlopen(url, timeout=timeout).read()
            hang.pop(name, None)
            continue
        except Exception as e:  # noqa: BLE001
            err = f"{type(e).__name__}: {e}"[:120]
        n = hang[name] = hang.get(name, 0) + 1
        log(f"응답 없음 {name} {n}/{grace} ({time.time() - t0:.0f}s) {err}")
        if n < grace:
            continue
        if p.get("pid"):
            try:
                os.kill(p["pid"], 10)  # SIGUSR1
                time.sleep(2)
            except OSError:
                pass
        restart(name)
        hang.pop(name, None)
        log(f"재시작 {name} — 스택은 그 앱의 pm2 오류 로그 끝에")
        done.append(name)
    return done


def main():
    try:
        st = json.load(open(STATE))
    except (OSError, ValueError):
        st = {}
    try:
        cur = apps()
    except Exception as e:  # noqa: BLE001
        log(f"pm2 목록 실패: {e}")
        return 1
    done = check(PROBES, cur, st)
    with open(STATE + ".tmp", "w") as f:
        json.dump(st, f)
    os.replace(STATE + ".tmp", STATE)
    if not done and "-v" in sys.argv:
        print("정상:", [n for n in PROBES if n in cur])
    return 0


if __name__ == "__main__":
    sys.exit(main())
