# cmux 모바일 관제실 (cmux-mobile-remote)

폰에서 여러 맥의 cmux(Claude Code 세션 수십 개가 도는 터미널)를 보고, 권한 요청·질문에 답하고, 메시지를 보내는 안드로이드 앱과 맥 에이전트입니다. 같은 기능의 iOS(iPhone·iPad) 판 소스도 `ios/Remote` 에 있습니다.

> **English** — A native Android app plus a small per-Mac FastAPI agent that lets me watch and drive every Claude Code session running in cmux on two Macs from a Galaxy Z Fold8.
> It lists all claude tabs by state (waiting on me, running, background agents, idle), shows the transcript as a chat and the raw screen, and answers permission prompts and AskUserQuestion from the phone with a re-read-the-screen-every-key loop.
> Each Mac runs its own agent bound to 127.0.0.1 and exposed only inside a Tailscale tailnet via `tailscale serve`; there is no hub, so one Mac going to sleep does not take the other down.

동작 확인: Galaxy Z Fold8 (Android 17) · macOS 26

## 왜 만들었나

저는 10년 가까이 아이폰을 쓰다가 갤럭시 Z 폴드8로 바꿨습니다. 맥과 이어지는 기능이 아쉬워서, 필요한 연동을 Claude Code 와 함께 하나씩 직접 만들고 있습니다. 이 저장소는 그중 하나입니다.

평소 노트북과 집에 있는 맥, 두 대에서 cmux 를 띄워 두고 Claude Code 세션을 여러 개 돌립니다. 자리를 비우면 어느 탭이 권한을 기다리는지, 어느 세션이 질문을 던지고 멈춰 있는지 알 수가 없었습니다. Claude Code 의 Remote Control 은 세션 하나를 다루는 도구라서, 저는 "cmux 전체"를 폰에서 쥐고 싶었습니다. 그래서 맥마다 작은 에이전트를 붙이고, 폰 앱이 두 맥에 직접 붙어 탭 목록·대화·화면을 보고 답까지 하도록 만들었습니다.

제 폰과 제 맥 두 대에서 매일 쓰는 개인 도구이고, 범용 제품은 아닙니다.

## 실제로 이렇게 씁니다

![맥 옆에 펼쳐 세운 폴드8에서 질문 대기 탭을 누르자 맥 cmux 가 그 탭으로 넘어온 장면](docs/images/scenes/01-follow.jpg)
맥 옆에 폰을 세워 두고 **나를 기다림** 탭을 누르면 → 맥 cmux 가 그 탭으로 넘어오고, 질문에는 폰에서 바로 답합니다.

![노트북으로 다른 작업을 하는 동안 폴드8에 뜬 홈맥 세션의 Bash 권한 요청](docs/images/scenes/02-permission.jpg)
노트북으로 다른 일을 하는 중에 홈맥 세션이 권한을 기다리면 → 자리를 옮기지 않고 폰에서 1 번(Yes)으로 답합니다.

![접은 폴드8 커버 화면에 두 맥의 claude 탭이 상태별로 보이는 장면](docs/images/scenes/03-cover.jpg)
폰을 접어 스탠드에 두면 → 커버 화면에서 두 맥 중 어느 탭이 멈춰 있는지 한눈에 봅니다.

책상 사진은 AI로 만든 배경이고, 화면은 설명용 목업을 합성했습니다.

## 스크린샷

![폴드8 펼친 화면·커버 화면과 두 맥의 cmux](docs/images/hero.png)
화면은 설명용 목업입니다.

![권한 요청·질문에 폰에서 답하고, 맥 화면의 검토와 대조한 뒤 제출](docs/images/answer.png)
화면은 설명용 목업입니다.

![창별 보기, 새 워크스페이스 만들기, 맥 화면 따라가기](docs/images/workspace.png)
화면은 설명용 목업입니다.

![대화 보기, 화면 보기(적립된 화면 + 지금 화면), 여러 줄 보내기](docs/images/screen.png)
화면은 설명용 목업입니다.

<!-- VIDEO:START -->
### 홍보 영상

[![홍보 영상 미리보기 — 누르면 전체 영상(가로 16:9, 64초)이 재생됩니다](docs/images/video-preview.webp)](https://pub-81d14e6ebfb841109968e9c0ee057d1b.r2.dev/android-mac-lab/videos/cmux-mobile-remote/cmux-mobile-remote_16x9.mp4)

▶ [가로 16:9 · 64초](https://pub-81d14e6ebfb841109968e9c0ee057d1b.r2.dev/android-mac-lab/videos/cmux-mobile-remote/cmux-mobile-remote_16x9.mp4) · ▶ [세로 9:16 · 62초](https://pub-81d14e6ebfb841109968e9c0ee057d1b.r2.dev/android-mac-lab/videos/cmux-mobile-remote/cmux-mobile-remote_9x16.mp4) — 영상 속 화면은 설명용 목업이고, 책상 사진은 AI로 만든 배경입니다.
<!-- VIDEO:END -->

## 기능

- **두 맥의 claude 탭을 한 화면에** — 상태별로 묶어 보여 줍니다: 권한 대기 · 질문 대기(자물쇠) → 작업 중 · 워크플로 · 뒤에서 에이전트 진행 · 방금 끝남(10분) → 입력 대기 · 유휴. **나를 기다림**은 두 맥을 합쳐 맨 위에 둡니다.
- **대화 보기** — `.jsonl` 대화 기록을 채팅처럼 읽습니다. 위로 밀면 이전 120개씩 자동으로 이어 붙어 대화의 처음까지 갑니다.
- **화면 보기 + 화면 적립** — Claude Code 는 alt-screen 이라 터미널 스크롤백이 없습니다. 에이전트가 claude 탭 화면을 계속 읽어 위로 밀려난 줄만 파일에 쌓고, 폰은 "적립된 화면 + 지금 화면"을 이어 보여 줍니다. 놓친 구간은 "사이 내용이 빠졌을 수 있습니다"로 드러냅니다.
- **권한 요청·AskUserQuestion 에 폰에서 답하기** — 권한 요청의 정본은 화면이라(서브에이전트의 요청은 대화 기록에 안 남습니다) 화면을 파싱합니다. 키 하나 보낼 때마다 화면을 다시 읽고, 마지막 검토 화면의 답이 폰에서 고른 답과 같을 때만 제출합니다. 다르면 멈추고 화면을 그대로 보여 줍니다.
- **메시지 보내기** — 여러 줄 메시지는 줄 사이에 `shift+enter` 를 끼워 한 메시지로 들어가게 합니다. 허용한 키(esc·enter·방향키·tab 등)만 보낼 수 있습니다.
- **창별 보기 · 워크스페이스** — 창 › 워크스페이스 › 탭 트리를 보고, 폰에서 워크스페이스를 만들고(이름·폴더·시작 명령·창·그룹) 이름을 바꾸거나 닫습니다. 닫을 때는 함께 종료되는 claude 탭 목록을 먼저 보여 줍니다. 셸 탭에도 명령을 보낼 수 있습니다.
- **스니펫** — Raycast 스니펫 내보내기 파일을 에이전트에 두면 폰 입력칸에서 키워드(`;cc` 등)가 자동으로 펼쳐집니다.
- **맥 화면 따라가기** — 켜 두면 폰에서 탭을 누를 때 그 맥의 cmux 가 해당 탭으로 넘어갑니다. 데스크톱에서 일하면서 폰을 리모컨처럼 쓸 때 씁니다.
- **이어가기** — 세션 id 로 `claude --resume` 을 새 워크스페이스에서 띄웁니다. 이 맥·상대 맥에서 이미 돌고 있으면 막습니다. 기록 앱([fold-claude-history](https://github.com/joonlab/fold-claude-history))과 딥링크(`cmuxremote://`, `cchistory://`)로 이어집니다.
- **폴드 화면** — 펼치면 목록|대화 두 칸, 가운데 바를 끌어 폭 조절·접기, 오른쪽 끝까지 끌면 목록 전체 화면(창별 보드), 핀치로 글자 크기, 질문 시트 접기, 테마 3단(자동·라이트·다크).
- **알림** — 앱이 포그라운드 서비스로 에이전트의 상태 전이 피드(`/events`, 롱폴)를 받아, 권한·질문 대기와 작업 끝남을 알림으로 띄웁니다. 권한 알림에는 선택지 버튼이 붙어 알림에서 바로 답합니다(누르기 직전 화면 지문을 다시 확인합니다).
- **컨텍스트 링·계정 사용량** — 탭 카드에 컨텍스트 사용률 링, 목록 머리에 계정별 5시간·7일 사용량을 보입니다. 원천은 Claude Code 상태줄 입력을 파일로 남기는 `agent/statusline-sidecar.sh` 이고, 없으면 대화 기록으로 추정합니다.
- **파일 올리기·받아쓰기** — 입력칸의 📎 로 사진·파일을 맥에 올리면 맥 경로가 입력칸에 들어갑니다(보내지는 않습니다). 🎤 받아쓰기도 입력칸에만 넣습니다.
- **작업 확인** — 세션 작업 폴더의 git 변경·diff·파일 트리·파일 내용을 폰에서 읽습니다(읽기 전용, 홈 폴더 전체·비밀 파일은 막습니다). 맥에서 도는 dev 서버(vite 등)를 폰 WebView 로 여는 미리보기 프록시도 있습니다.
- **검색·맥 고르기** — 웹 대시보드와 같은 낱말 AND 검색으로 탭 정보와 그 세션에서 사람이 한 말 전부를 찾고, 보이는 맥을 고릅니다.
- **질문 보드** — 질문을 웹 보드로 돌리는 훅(ask-board)을 쓰는 경우, 그 보드를 폰 WebView 로 열어 답합니다. 훅이 없으면 이 기능은 보이지 않습니다.

## 구조

```mermaid
flowchart LR
  subgraph Phone["Galaxy Z Fold8"]
    App["Android 앱<br/>(:app + :core, Compose)"]
  end
  subgraph MacA["맥 A (노트북)"]
    AgentA["agent/ FastAPI<br/>127.0.0.1:7797"]
    DashA["vendor/cmux-dash<br/>nav.py · cmux_client"]
    CmuxA["cmux 소켓<br/>+ ~/.claude/projects/*.jsonl"]
    AgentA --> DashA --> CmuxA
  end
  subgraph MacB["맥 B (홈맥)"]
    AgentB["agent/ FastAPI<br/>127.0.0.1:7797"]
    DashB["vendor/cmux-dash"]
    CmuxB["cmux 소켓<br/>+ ~/.claude/projects/*.jsonl"]
    AgentB --> DashB --> CmuxB
  end
  App -- "HTTPS (tailscale serve :8797)" --> AgentA
  App -- "HTTPS (tailscale serve :8797)" --> AgentB
  AgentA -. "이어가기 전 /history/live" .-> AgentB
```

- 허브가 없습니다. 앱이 두 맥의 에이전트에 각각 직접 붙어서, 노트북이 덮여도 홈맥 쪽은 그대로 보입니다. 두 에이전트의 버전이 어긋나면 같은 화면이 다르게 보일 수 있어서 모든 응답에 `machine`·`version` 을 싣습니다.
- 세션↔탭 조인과 상태 판정은 제 다른 저장소인 웹 대시보드 [joonlab/cmux-state-dashboard](https://github.com/joonlab/cmux-state-dashboard) 의 `nav.py` 를 그대로 import 해서 씁니다(`agent/dash.py` 가 유일한 입구). 이 저장소에는 그 코드를 넣지 않았습니다.

| 폴더 | 내용 |
|---|---|
| `agent/server.py` | API — 목록·대화·화면·프롬프트 읽기, 보내기·키·답하기·워크스페이스·따라가기·이어가기 |
| `agent/transcript.py` | `.jsonl` → 채팅 항목. 뒤에서부터 조각으로 읽고 바이트 커서로 페이지를 나눔 |
| `agent/screenprompt.py` | 화면에서 권한·질문·검토 프롬프트를 파싱하고 지문(`sig`)을 만듦 |
| `agent/screenlog.py` | 화면 적립(프레임 겹침으로 밀려난 줄 수 계산, 탭당 4MB 상한) |
| `agent/tree.py` | 창 › 워크스페이스 › 탭 트리 |
| `agent/resume.py` | 이어가기 판정(이 맥·상대 맥에 살아 있나, 작업 폴더가 있나) |
| `agent/events.py` | 상태 전이 피드(알림용 롱폴) |
| `agent/usage.py` | 컨텍스트 링·계정 사용량(상태줄 사이드카, 없으면 대화 기록으로 추정) |
| `agent/uploads.py` | 폰 → 맥 파일 올리기(이름 정리·크기 상한·스트리밍 저장) |
| `agent/worktree.py` | 작업 확인 — git 변경·파일 보기, 울타리·비밀 파일 규칙 |
| `agent/preview.py` | dev 서버 미리보기 프록시(별도 프로세스, 127.0.0.1:7795) |
| `ops/cmux-hang-watch.py` | 무응답 감시 — 30초 무응답 2회면 스택을 남기고 pm2 재시작 |
| `android/core` | 연결·JSON·테마·글자 크기·분할 레일·아이콘·Pretendard |
| `android/app` | 관제실 앱 화면 |
| `ios/Remote` | 같은 앱의 iOS 판(SwiftUI). 빌드·구조는 [ios/Remote/README.md](ios/Remote/README.md) |

## 준비물

- macOS + [cmux](https://github.com/manaflow-ai/cmux) (소켓 제어를 password 모드로)
- Claude Code (cmux 탭 안에서 실행)
- Python 3.12 이상, pm2(선택, 상시 실행용)
- Tailscale — 폰과 맥이 같은 tailnet 에 있어야 합니다
- 안드로이드 폰(minSdk 30). 저는 폴드8에서만 확인했습니다
- 앱 빌드: JDK 21, Android SDK(compileSdk 36)
- 맥은 한 대여도 됩니다

## 설치

### 1. 맥 에이전트 (맥마다)

```bash
git clone https://github.com/joonlab/cmux-mobile-remote
cd cmux-mobile-remote

# 관제실 모듈(웹 대시보드 저장소)을 vendor/cmux-dash 에 받는다.
# 제가 확인한 커밋은 fix/restore-gates-and-question-status 브랜치의 599c0fc 입니다
# (Claude Code 2.1.339 의 새 질문·권한 화면을 읽으려면 이 커밋 이후가 필요합니다).
git clone -b fix/restore-gates-and-question-status \
  https://github.com/joonlab/cmux-state-dashboard vendor/cmux-dash

python3 -m venv agent/.venv
agent/.venv/bin/pip install -r agent/requirements.txt
agent/.venv/bin/pip install -r vendor/cmux-dash/requirements.txt   # 관제실 쪽 의존성

cp agent/.env.example agent/.env      # 값을 맥에 맞게 고친다
set -a; . agent/.env; set +a
pm2 start agent/ecosystem.config.js --update-env
# pm2 없이: agent/.venv/bin/python -m uvicorn server:app --app-dir agent --host 127.0.0.1 --port 7797

# tailnet 에만 HTTPS 로 내보낸다(카페 와이파이 같은 LAN 에는 안 열린다)
tailscale serve --bg --https=8797 http://127.0.0.1:7797
curl -s http://127.0.0.1:7797/api/v1/health

# 선택: dev 서버 미리보기(ecosystem.config.js 의 cmux-mobile-preview 가 127.0.0.1:7795 에 뜬다)
tailscale serve --bg --https=8795 http://127.0.0.1:7795

# 선택: 무응답 감시를 5분마다(launchd·cron 아무거나)
python3 ops/cmux-hang-watch.py -v
```

컨텍스트 링·계정 사용량을 보려면 Claude Code 상태줄 스크립트 앞부분에서 `agent/statusline-sidecar.sh` 를 부릅니다(스크립트 머리말에 예시). 부르지 않으면 링은 대화 기록으로 추정한 값만 보이고 계정 사용량은 비어 있습니다.

cmux 소켓 비밀번호는 관제실 모듈이 cmux 설정 파일에서 읽습니다. 코드나 환경변수에 적지 않습니다.

### 2. 안드로이드 앱

```bash
cp android/local.properties.example android/local.properties
# cmr.machines 에 맥 주소를 적는다: key|이름|https://MagicDNS-호스트명:8797 을 쉼표로
cd android && ./dev.sh run      # 빌드 → adb 설치 → 실행 (./dev.sh build 는 빌드만)
```

`cmr.machines` 는 `local.properties`, `-Pcmr.machines=…`, 환경변수 `CMR_MACHINES` 순서로 찾아 빌드 때 `BuildConfig` 에 들어갑니다. 앱 코드에는 주소가 없습니다.

## 설정

에이전트(`agent/.env.example`)

| 변수 | 기본값 | 뜻 |
|---|---|---|
| `CMR_MACHINE` | 호스트 이름 | 이 맥의 key. 앱 `cmr.machines` 의 key 와 맞춘다(`laptop`·`home`) |
| `CMR_SEND` | `off` | `off` 읽기 전용 · `allowlist` 허용 목록과 에이전트가 만든 워크스페이스만 · `on` 전부. 다른 값은 `off` 로 본다 |
| `CMR_SEND_ALLOW` | 비어 있음 | allowlist 모드에서 쓰기를 허용할 surface UUID(쉼표). 이어가기를 허용할 세션 UUID 도 여기에 적는다 |
| `CMR_SEND_SPAWN` | `off` | allowlist 모드에서 새 워크스페이스·이어가기를 열지(`on`). 끄면 목록에 적은 세션의 이어가기만 된다 |
| `CMR_PEER_URL` / `CMR_PEER_NAME` | 비어 있음 / `다른 맥` | 상대 맥 에이전트 주소·이름. 이어가기 전에 "저쪽에서 돌고 있나"를 묻는다 |
| `CMR_SCREENLOG` | `on` | 화면 적립 켜기/끄기 |
| `CMR_READ` | `on` | 작업 확인 읽기 API(git 변경·diff·파일 목록·파일 내용·포트 목록)를 열지. `off` 면 모두 403. `on` 이 아닌 값은 `off` 로 본다 |
| `CMR_PREVIEW_PORTS` | `3000-3999,4173,5173-5199,8000-8099` | 미리보기 프록시가 열 수 있는 포트(쉼표로 나눈 포트·범위). 목록 밖 포트는 내 사용자 소유라도 거부한다. 빈 값이면 아무 포트도 열지 않는다 |
| `CMR_DATA` | `agent/data` | 감사 로그·화면 적립·스니펫 폴더(git 에 안 올라감) |
| `CMR_CLAUDE_DIR` | `~/.claude` | Claude Code 설정 폴더 |
| `CMR_HAND_LIB` | 비어 있음 | 선택. 두 맥 사이 세션 소유 확인용 개인 도구 경로. 비어 있거나 파일이 없으면 그 검사만 건너뜁니다(`agent/resume.py` 머리말 참고) |
| `CMR_NAMES_FILE` | `session-names.json` | 선택. `CMR_CLAUDE_DIR` 안의 세션 이름표 파일 |
| `CMR_UPLOAD_DIR` | `~/Downloads/cmux-mobile` | 폰에서 올린 파일을 둘 폴더 |
| `CMR_STATUSLINE_DIR` | `~/Library/Caches/cmr-statusline` | 상태줄 사이드카 폴더(`agent/statusline-sidecar.sh` 와 같게) |

스니펫: Raycast 에서 **Export Snippets** 한 JSON 을 `agent/data/snippets.json` 에 두면 됩니다. 비밀값이 든 스니펫이 있으면 그대로 폰에 실리니, 싣기 싫은 건 파일에서 빼 두세요.

## 보안 모델

이 앱은 남의 터미널에 글을 쓰는 도구입니다. 에이전트에는 로그인이 없고, 누가 붙을 수 있는지는 네트워크로 정합니다. 아래 네 가지를 함께 지켜야 안전합니다.

### tailnet 을 믿는다

에이전트는 요청을 보낸 사람이 누구인지 확인하지 않습니다. 내 Tailscale tailnet 에 들어온 기기라면 모두 같은 권한을 가진다고 봅니다. 그래서 tailnet 에 다른 사람의 기기나 공용 기기를 넣었다면 그 기기도 이 맥의 탭을 읽고, 쓰기가 열려 있으면 글을 보낼 수 있습니다. tailnet 을 남과 나눠 쓴다면 Tailscale ACL 로 이 맥의 8797·8795 포트를 내 기기에만 열어 두세요.

### 127.0.0.1 에만 바인딩한다

에이전트(7797)와 미리보기 프록시(7795)는 `127.0.0.1` 에만 띄웁니다(`agent/ecosystem.config.js`·README "설치"의 명령이 그렇게 되어 있습니다). 이러면 같은 와이파이에 있는 다른 기기도 직접 붙을 수 없습니다. `--host 0.0.0.0` 으로 띄우면 카페나 회사 LAN 의 누구나 인증 없이 붙을 수 있으니 그렇게 하지 마세요.

### tailscale serve 로 HTTPS 만 내보낸다

폰은 `tailscale serve --https=8797` 이 만든 HTTPS 주소(MagicDNS 이름)로만 들어옵니다. 인증서는 Tailscale 이 발급하고, 바깥 인터넷에는 열리지 않습니다. `tailscale funnel` 은 공개 인터넷에 여는 명령이라 이 에이전트에는 쓰면 안 됩니다.

### 쓰기 모드와 allowlist 의 뜻

쓰기는 `CMR_SEND` 로 정하고 기본은 `off` 입니다. 모르는 값도 `off` 로 봅니다.

| 모드 | 할 수 있는 일 |
|---|---|
| `off` | 읽기만 합니다. 보내기·키·답하기·파일 올리기·워크스페이스 바꾸기·이어가기 모두 403 |
| `allowlist` | `CMR_SEND_ALLOW` 에 적은 surface UUID 와 이 에이전트 프로세스가 만든 워크스페이스에만 씁니다. 새 워크스페이스와 이어가기는 막혀 있고, `CMR_SEND_SPAWN=on` 이면 열립니다. 이어가기는 그 세션 UUID 가 `CMR_SEND_ALLOW` 에 있어도 됩니다. 권한 확인을 건너뛰는 이어가기(`--dangerously-skip-permissions`)는 늘 막힙니다 |
| `on` | 살아 있는 claude 탭과 터미널 탭 모두에 씁니다. 폰에서 셸 명령을 보내거나 `claude --dangerously-skip-permissions` 로 새 세션을 띄울 수 있습니다. tailnet 에 들어온 기기라면 누구든 그렇게 할 수 있다는 뜻입니다 |

`allowlist` 는 테스트용 탭 몇 개에만 써 보려고 만든 모드입니다. 새 워크스페이스는 그 자체로 아무 명령이나 돌릴 수 있는 셸이라, 이 모드에서 새 셸을 띄우는 길은 기본으로 닫아 두었습니다.

### 그 밖의 안전장치

- **표적은 UUID 로만.** 빈 surface 는 거부합니다(비어 있으면 cmux 가 호출자 자신의 탭으로 보내기 때문). 대상은 지금 살아 있는 claude 탭이나 트리에 있는 터미널 탭이어야 하고, 브라우저 탭은 안 됩니다.
- **모든 쓰기는 `agent/data/audit.jsonl` 에 남깁니다**(보낸 글은 앞 80자 미리보기와 해시).
- `ctrl+c` 는 셸 탭에만 보낼 수 있습니다(claude 탭에서 두 번이면 종료되므로).
- **파일 올리기도 쓰기입니다.** 보내기가 닫힌 맥(`CMR_SEND=off`)에는 올릴 수 없습니다. 이름은 마지막 조각만 쓰고(폴더 밖으로 못 나갑니다) 크기 상한은 500MB, 실행 권한은 주지 않습니다.
- **작업 확인은 읽기 전용입니다.** 세션 작업 폴더가 홈 폴더 자체면 거절하고, 비밀 파일은 목록에 이름만 보이고 내용·diff 는 보내지 않습니다. 비밀 파일로 보는 것: `.env`·`.netrc`·`.npmrc`·`.pypirc` 같은 설정, `*.pem`·`*.p12`·`*.p8`·`id_rsa*` 같은 키·인증서, 이름에 `token`·`secret` 이 든 파일, `*.sqlite`·`*.db` 데이터베이스, `*.keychain*`, 그리고 `.git/config`·`.git/credentials`·`.ssh/` 아래처럼 경로로 정하는 파일(`agent/worktree.py` 의 `SECRET_GLOBS`·`SECRET_PATH_GLOBS`). 링크는 링크 이름과 실제 대상을 둘 다 봅니다.
- **미리보기 프록시(:8795)에도 인증이 없습니다.** `CMR_PREVIEW_PORTS` 허용 목록 안에 있고, 이 맥에서 지금 열려 있으며, 내 사용자 소유인 포트만 중계합니다. 그래도 tailnet 안의 기기는 그 dev 서버를 볼 수 있습니다. 필요 없으면 띄우지 마세요.

### 읽기와 미리보기를 좁히는 두 스위치

| 변수 | 기본값 | 끄거나 좁혔을 때 |
|---|---|---|
| `CMR_READ` | `on` | `off` 면 `/api/v1/sessions/{surface}/git`·`/git/diff`·`/files`·`/file`·`/file/raw` 와 `/api/v1/ports` 가 모두 403 입니다. 탭 목록·대화·화면 보기는 그대로입니다. 오타처럼 `on` 이 아닌 값은 `off` 로 봅니다 |
| `CMR_PREVIEW_PORTS` | `3000-3999,4173,5173-5199,8000-8099` | 미리보기가 열 수 있는 포트를 이 목록으로 줄입니다. 같은 사용자로 도는 데이터베이스나 다른 도구의 포트가 목록 밖이면 열리지 않습니다. 관제실 자신(7797·7795)은 목록에 넣어도 열지 않고, 빈 값이면 아무 포트도 열지 않습니다 |

맥 화면을 폰에서 읽기만 하고 파일·dev 서버는 보일 일이 없다면 `CMR_READ=off` 로 두고 미리보기 프록시는 띄우지 않는 것이 가장 좁습니다.

### iOS 서명용 팀 ID 는 저장소에 넣지 않는다

Apple 개발자 팀 ID 는 저장소에 넣지 않습니다. 실기기에 서명해 설치하려면 `ios/Local.xcconfig` 를 만들고 아래 한 줄을 적습니다. 이 파일은 `ios/.gitignore` 에 들어 있어 커밋되지 않습니다.

```
DEVELOPMENT_TEAM = XXXXXXXXXX
```

`ios/Remote/project.yml` 의 `configFiles` 가 `ios/Remote/Config.xcconfig` 를 Debug·Release 에 붙이고, `Config.xcconfig` 는 `#include? "../Local.xcconfig"` 로 이 파일을 읽습니다. `#include?` 는 파일이 없으면 건너뛰므로, `Local.xcconfig` 가 없어도 시뮬레이터 빌드와 서명 없는 빌드는 그대로 됩니다. 빌드 명령은 [ios/Remote/README.md](ios/Remote/README.md) 에 있습니다.

보안 문제는 GitHub 저장소의 Security 탭 → Report a vulnerability(비공개 제보)로 알려 주세요.

## 알려진 한계

- 알림은 원격 푸시가 아니라 앱의 포그라운드 서비스가 에이전트에 붙어 받는 방식입니다. iOS 판은 앱이 떠 있을 때와 백그라운드 새로고침 때만 확인합니다.
- 권한 요청 시트의 폰 화면은 실제 권한 대기 탭에서 끝까지 확인하지 못했습니다. 권한 답하기 API 는 테스트 세션에서, 질문 답하기는 테스트 세션과 실사용에서 확인했습니다.
- 화면 파서는 Claude Code 2.1.28x~2.1.339 의 화면 모양에 맞춰져 있습니다. TUI 문구나 배치가 바뀌면 깨질 수 있습니다(파서 회귀 테스트가 그 대비입니다).
- 화면 적립은 에이전트가 화면을 주기적으로 읽는 방식이라, 한 번에 많이 밀려나면 사이가 빕니다. 그 자리는 표시해서 드러냅니다.
- 상태 판정은 cmux-state-dashboard 에 의존합니다. 그쪽을 함께 받아야 동작하고, 그쪽 브랜치가 바뀌면 동작도 바뀝니다.
- 폴드8 외의 폰, 한 대짜리 구성은 제가 직접 써 보지 않았습니다.
- 저장소에 테스트는 에이전트(파이썬) 쪽만 있습니다. 앱은 폰에서 손으로 확인했습니다. iOS 판은 시뮬레이터 빌드까지만 이 저장소에서 확인했습니다.

## 만든 과정

Claude Code 와 함께 약 사흘 동안 만들었습니다. 첫날 저녁에 시작해 다음 날 새벽까지 커밋 25개쯤, 사흘째까지 39개였습니다(기록 앱으로 분리한 부분 포함). 설계 단계에서 네 가지를 먼저 정했습니다: 네이티브 안드로이드, 맥마다 에이전트(허브 없음), 웹 대시보드 코드 재사용, Tailscale 망 신뢰.

기억에 남는 삽질:

1. **여러 줄 메시지가 첫 줄에서 제출됐습니다.** cmux 로 보내는 글 안의 줄바꿈은 브래킷 페이스트로 감싸도, paste-buffer 로 붙여도 전부 Enter 로 바뀌었습니다. 방법 네 가지를 실측한 끝에, 줄마다 따로 보내고 줄 사이에 `shift+enter` 키를 끼우는 방식으로 풀었습니다.
2. **"화면 보기가 짧다".** 스크롤백을 늘리면 될 줄 알았는데, Claude Code 는 alt-screen TUI 라 스크롤백이 아예 없었습니다. 그래서 에이전트가 화면을 계속 찍고, 이전 프레임과 겹치는 부분을 찾아 위로 밀려난 줄만 적립하게 했습니다. 에이전트 CPU 는 0.3~0.4% 정도였습니다.
3. **자물쇠가 안 뜨던 이유는 두 겹이었습니다.** 권한을 묻던 쪽이 백그라운드 서브에이전트라 요청이 본 대화 기록에 없었고, 한편 `ps -E` 가 환경변수까지 명령줄에 붙이는 바람에 프로세스 236개 중 183개를 claude 로 잘못 세고 있었습니다(바로잡고 나니 53개). 그 뒤로 권한 요청은 화면을 정본으로 봅니다.
4. **같은 상태 표가 다섯 벌이었습니다.** 파이썬·JS·HTML·Swift(메뉴바)·Kotlin(폰)에 상태 순서가 따로 적혀 있어 한쪽만 고치면 조용히 어긋났습니다. 폰은 서버가 내려 주는 `statusOrder` 를 따르도록 바꿨습니다.

질문 답하기 테스트는 모두 따로 만든 테스트 워크스페이스와 테스트용 claude 세션에서만 했고, 실제로 쓰던 탭에는 보내지 않았습니다.

## 테스트

```bash
agent/.venv/bin/pip install pytest
agent/.venv/bin/python -m pytest agent/tests          # vendor/cmux-dash 가 있어야 돈다(상태 판정 테스트가 그쪽 모듈을 쓴다)
```

테스트용 화면 표본(`agent/tests/fixtures/`)은 실제 테스트 세션에서 뜬 화면 모양을 유지하되, 경로와 문구는 가상의 것으로 바꿨습니다.

### 기록 앱과 나눠 쓰는 코드

대화 읽기(`agent/transcript.py`·`agent/textclean.py`), 이어가기 판정(`agent/resume.py`), 안드로이드 `core` 모듈 일부는 [fold-claude-history](https://github.com/joonlab/fold-claude-history) 와 같은 파일입니다. 목록은 `scripts/shared-files.txt` 에 있습니다. 두 저장소는 가상 세션 표본 `fixtures/shared/` 와 그 기대값도 똑같이 가지고, `agent/tests/test_shared_fixtures.py` 가 각자의 파서로 같은 값을 내는지 봅니다.

```bash
scripts/check-shared.sh ../fold-claude-history   # 어긋난 파일이 있으면 diff 를 보여 주고 1 로 끝난다
```

## 관련 프로젝트

- 허브: https://github.com/joonlab/android-mac-lab
- 웹 대시보드(상태 판정 원본): https://github.com/joonlab/cmux-state-dashboard

## 라이선스

MIT — [LICENSE](LICENSE). 글꼴·아이콘 등 제3자 자료는 [THIRD_PARTY.md](THIRD_PARTY.md) 에 적었습니다.
