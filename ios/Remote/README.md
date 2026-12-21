# cmux 관제실 iOS (`kr.joonlab.cmuxremote`)

안드로이드 앱 **cmux 관제실**(`android/app` + `android/core`)을 SwiftUI 로 옮긴 것입니다. 여러 맥(기본 이름표 노트북·홈맥·업무 맥)의 cmux 에이전트(`:8797`)에 폰이 직접 붙어 claude 탭을 보고, 대화를 읽고, 보내고, 권한·질문에 답합니다.
SwiftUI, iOS 17 이상, 외부 패키지 없음, 프로젝트 파일은 xcodegen 으로 만듭니다. iPhone·iPad 겸용(`TARGETED_DEVICE_FAMILY "1,2"`, 아래 "iPad 레이아웃")입니다.

## 빌드

```bash
I="$(pwd)/ios/Remote"          # 저장소 맨 위에서
xcodegen generate --spec "$I/project.yml" --project "$I"
# 시뮬레이터(서명 없음)
xcodebuild -project "$I/Remote.xcodeproj" -scheme Remote -destination 'generic/platform=iOS Simulator' -derivedDataPath "$I/build" CODE_SIGNING_ALLOWED=NO build
# 실기기 서명 빌드: 팀 ID 는 ios/Local.xcconfig 에 적는다(아래). 저장소에는 넣지 않는다
xcodebuild -project "$I/Remote.xcodeproj" -scheme Remote -destination 'generic/platform=iOS' -derivedDataPath "$I/build" -allowProvisioningUpdates build
```

팀 ID: `ios/Local.xcconfig`(`ios/.gitignore` 에 들어 있어 커밋되지 않는다)에 `DEVELOPMENT_TEAM = XXXXXXXXXX` 한 줄을 적는다. `project.yml` 의 `configFiles` 가 `Config.xcconfig` 를 붙이고, `Config.xcconfig` 가 `#include? "../Local.xcconfig"` 로 그 파일을 있으면 읽는다. 파일이 없으면 팀 ID 가 비어 시뮬레이터·서명 없는 빌드만 된다. 한 번만 다른 팀으로 빌드할 때는 지금처럼 명령 끝에 `DEVELOPMENT_TEAM=<팀 ID>` 를 붙여도 된다.

QA 용 실행 인자(누르지 않고 읽기 화면을 열 때만 쓴다):
`xcrun simctl launch <udid> kr.joonlab.cmuxremote -openLink cmuxremote://tab/home/<surfaceId> [-qaScreen] [-qaWork] [-qaNoAuth]`
(`-qaNoAuth` 는 알림 허용 창을 띄우지 않는다 — 시뮬레이터에서 `ui.watch` 를 켜고 화면을 찍을 때.)
(`simctl openurl` 은 "열기?" 확인 창이 떠서 손으로 눌러야 한다.)

## 구조

| 파일 | 내용 | 안드로이드 원본 |
|---|---|---|
| `Api.swift` | JSON 헬퍼, `Machine`, 모델, 에이전트 API 전부, `WorkApi` | `core/Agent.kt`, `Api.kt`, `Work.kt`(API) |
| `Store.swift` | 설정 키, 맥별 5초 폴링, 창 트리 폴링, 목록 거르기(검색·보이는 맥), 앱 사이 링크 | `MainActivity.kt` App, `Filter.kt`, `Resume.kt`(Link) |
| `Theme.swift` | Emerald Noir 색(라이트·다크 동적), 상태 색·아이콘(lucide → SF Symbol), Pretendard, 글자 배율, 카드·태그·링 | `Ui.kt`, `core/Theme.kt`, `core/TextSize.kt`, `core/Icons.kt` |
| `ListView.swift` | 머리(연결·테마·설정), 계정 한도 링, 검색칸, 통계 줄, 나를 기다림, 진행 중·방금 끝남, 상태별 구역, 탭 카드 | `MainActivity.kt` SessionList 등, `Ui.kt` TabCard |
| `TreeView.swift` | 창별 보기(창 → 그룹 → 워크스페이스 → 탭), 새 워크스페이스·워크스페이스 메뉴 | `Tree.kt` |
| `ChatView.swift` | 대화 화면(4초 꼬리 갱신, 위로 올리면 이전 대화, 따라가기·새 메시지 n), 화면 보기(screenlog), 셸 탭 | `MainActivity.kt` ChatScreen, `ScreenLog.kt`, `Tree.kt` TermScreen |
| `Sheets.swift` | 권한·검토·질문·질문 보드 시트(답하던 상태 보존), 웹뷰, 입력창(키 줄·스니펫·📎·🎤) | `Answer.kt`, `Attach.kt`(업로드) |
| `Snippets.swift` | Raycast 스니펫 자동 펼치기·되돌리기·`{cursor}{clipboard}{date}{argument}`·최근 칩·검색 목록, 커서를 아는 입력칸(UITextView) | `Snippets.kt` |
| `Dictation.swift` | 받아쓰기(Speech, ko-KR, 기기 안 인식 우선, 덩어리마다 다시 듣기) | `Attach.kt` Dictation |
| `WorkView.swift` | 작업 확인: git 변경·diff, 파일 탐색·보기(그림 포함), 포트 미리보기(:8795 웹뷰) | `Work.kt` |
| `ResumeView.swift` | 기록 앱 → 이어가기(맥 직접 고르기, 한 맥에서 돌면 막기) | `Resume.kt` |
| `Watch.swift` | 알림(롱폴 `/events`, 권한 버튼, 백그라운드 새로고침, 맥별 연결 실패) | `Notify.kt` |
| `RemoteApp.swift` | 앱 진입, 창 폭에 따라 1단(NavigationStack)·2단(FlexSplit) 고르기, 링크 처리, 대화상자, 설정 화면 | `MainActivity.kt` |
| `Layout.swift` | 넓은 창: 배치 상태(`Nav`), 목록 \| 바 \| 대화(`FlexSplit`), 전체 화면 보드(`BoardScreen`), 단축키 메뉴, 입력 중인 글 보관(`TextDrafts`), QA 실행 인자(`QAFrame`) | `FlexSplit.kt`, `Board.kt`, `MainActivity.kt` wide 분기 |

## 설정 키(UserDefaults)

| 키 | 뜻 | 기본값 |
|---|---|---|
| `machine.laptop.url` | 노트북 에이전트 주소 | 비어 있음 |
| `machine.home.url` | 홈맥 에이전트 주소 | 비어 있음 |
| `machine.work.url` | 업무 맥 에이전트 주소 | 비어 있음 |
| `ui.theme` | `system` · `light` · `dark` | `system` |
| `ui.mode` | `window`(창별) · `status`(상태별) | `window` |
| `ui.deskMode` | 맥 화면 따라가기 | `false` |
| `ui.machines` | 보이는 맥 `all` · `laptop` · `home` · `work` | `all` |
| `ui.textScale` | 대화 글자 배율 0.85~1.6 | `1` |
| `ui.watch` | 권한·질문 알림 켜기 | `true` |
| `ui.listR` · `ui.listFolded` · `ui.listFull` | 넓은 창: 목록 폭 비율 · 목록 접힘 · 목록 전체 화면(보드) | `0.42` · `false` · `false` |
| `snippets.recent` | 최근 쓴 스니펫(칩 줄) | `;cc ;auq ;work` |
| `watch.shown` · `watch.sig` | 알림 상태(앱이 다시 떠도 같은 알림을 소리 내며 다시 올리지 않게). 앱이 쓰는 값 | — |

토큰은 없다. 안드로이드와 같이 인증은 Tailscale 망만 믿는다(저장소 README "보안 모델"). 주소는 앱 머리의 ⚙ 설정 화면에서 `https://호스트:8797` 꼴로 넣는다. 주소를 비운 맥은 목록에 "주소가 잘못됐습니다"로 보인다. 시뮬레이터에서는 `xcrun simctl spawn <udid> defaults write kr.joonlab.cmuxremote <키> <값>` 으로 넣는다.

## 옮긴 기능

목록: 맥마다 따로 폴링(한쪽이 죽어도 직전 목록을 흐리게 남김) · 나를 기다림(맥 합침) · 진행 중·방금 끝남(10분) · 창별/상태별 전환 · 유휴 접기 · 검색(탭 정보 + 서버 `/search` 10초 재조회) · 보이는 맥 고르기 · 계정 한도 링 · 컨텍스트 링·80% 경고 · 워크플로·백그라운드 에이전트 줄 · 같은 세션 경고 · 맥 화면 따라가기(`/focus`, 길게 누르면 폰에서 열기) · 테마 세 단계.
창별: 창 → 그룹(고정 먼저, 그룹 색 띠·아이콘) → 워크스페이스(여러 탭이면 점선 상자) → 탭, 급한 순 정렬 · 새 워크스페이스(이름·폴더·시작 명령 스니펫·창·그룹) · 이름 바꾸기 · 닫기(제목·claude 수 확인).
대화: 꼬리 갱신·이전 페이지 자동 불러오기·따라가기·도구 묶음·질문 카드·recap · 화면 보기(적립 화면 + 지금 화면) · 셸 탭(1.5초 갱신·^C 키 줄·**대화로 보기**) · 글자 크기(**가** 버튼, 두 손가락 핀치).
답하기: 권한 시트(자동 거절 카운트다운) · 질문 시트(대화 기록 정본, 화면 폴백, 여러 질문 페이지, 다중 선택, 직접 입력, 미리보기, 질문 수 불일치 시 보내기 막기) · 검토 시트 · 질문 보드(웹뷰) · 시트 접기 · 답하던 상태 보존.
입력: 키 줄(Esc·⏎·⇧Tab·↑·↓ / 셸 ^C·Tab) · 스니펫 · 📎 사진·파일 → 맥 올리기 폴더(에이전트 `CMR_UPLOAD_DIR`)에 업로드 후 경로를 입력칸에 · 🎤 받아쓰기(보내지 않고 입력칸에만).
기타: 작업 확인(git·diff·파일·그림·포트 미리보기) · 이어가기 링크 `cmuxremote://resume/{sid}` · 탭 링크 `cmuxremote://tab/{machine}/{surfaceId}` · **전체 기록** → `cchistory://session/{sid}`(기록 앱이 있을 때만 버튼).

## 빠지거나 바뀐 것

| 안드로이드 | iOS |
|---|---|
| 폴드 펼친 화면 2단(목록 \| 대화), 끌어서 폭 조절·접기(`FlexSplit`·`core/Split`) | iPhone·좁은 창은 1단 NavigationStack, 넓은 창(iPad)은 같은 2단(아래 "iPad 레이아웃") |
| 펼친 화면 전체 화면 창 보드(`Board.kt`, 열 단위 가로 넘김)·**전체 화면** 칩 | 넓은 창에서 같게 옮김. 상태별 보기일 때는 맥 하나 = 한 열(안드로이드는 목록을 넓게 폈다) |
| 상주 포그라운드 서비스 롱폴 알림·부팅 후 자동 시작 | 앱이 떠 있는 동안 롱폴 + 백그라운드 진입 직후 짧은 시간 + BGAppRefresh(iOS 가 정하는 주기)로 `/sessions` 확인. 원격 푸시가 없어 백그라운드 실시간 알림은 안 된다 |
| 작업 중 진행 알림(Live Update·Now Bar) | 뺌(Live Activity 는 위젯 확장이 필요해 이번 범위 밖) |
| 알림의 권한 버튼(잠금 해제 필요) | `UNNotificationAction` + `.authenticationRequired`, 같은 `answer/permission` API. 앱이 떠 있을 때(롱폴)와 백그라운드 새로고침 둘 다 `/events` 스냅숏(sig·선택지 포함)으로 만든다. 범주 이름은 sig 의 SHA-256 앞 16자이고, 앱이 다시 뜨면 아직 떠 있는 알림의 `userInfo.buttons` 로 범주를 되살린다 |
| 상주 알림의 "… 연결 안 됨" | 목록 머리(통계 줄 아래)에 "알림 감시 — 홈맥 연결 안 됨" 띠와 맥별 오류 문구. 알림을 끄면 안 보인다 |
| 배터리 최적화 예외 요청 | 해당 없음 |
| 안드로이드 SpeechRecognizer 받아쓰기 | Speech(`SFSpeechRecognizer` ko-KR, 기기 안 인식 우선). 마이크·음성 인식 권한 둘 다 묻는다 |
| 사진 선택기·문서 선택기 | `PhotosPicker`(최대 10개)·`fileImporter`. 사진 파일 이름은 `phone_yyyyMMdd_HHmmss[_n].확장자` |
| 질문 보드·미리보기 WebView 캐시 비우기 | WKWebView 디스크·메모리 캐시를 열 때마다 지움(쿠키는 남김) |
| lucide 아이콘(IconsGen.kt) | SF Symbol 로 대응. cmux 그룹 아이콘은 SF Symbol 이름이 그대로 맞는다 |
| 빌드 시각 `BuildConfig.BUILD_TIME` | 실행 파일 수정 시각 |

## iPad 레이아웃

기준 기기는 iPad Air 13-inch (M2)(세로 1024×1366pt, 가로 1366×1024pt). 네 방향 회전, Split View·Stage Manager 허용(`UIRequiresFullScreen` 없음). iPhone 은 회전 설정을 바꾸지 않았다.

### 폭 구간

배치는 기기 종류가 아니라 실제 창 크기로 정한다(`RemoteApp.swift` RootView 의 GeometryReader + `horizontalSizeClass`).

| 창 | 조건 | 구조 |
|---|---|---|
| 좁은 창 | 가로 크기 등급 compact, 또는 폭 < 710pt, 또는 높이 < 480pt | iPhone 과 같은 1단. 목록 → 대화 NavigationStack. iPhone 전체, iPad Split View 좁은 칸(약 507pt 이하), 가로로 눕힌 iPhone |
| 넓은 창 | 위가 아니면(폭 ≥ 710pt = 목록 최소 300 + 바 30 + 대화 최소 380) | 목록 \| 바(30pt) \| 대화. 안드로이드 `FlexSplit.kt` 와 같다. 세로 전체(1024)에서 목록 약 417pt, 가로 전체(1366)에서 약 560pt |
| 넓은 창 + 전체 화면 | **전체 화면** 칩 또는 바를 오른쪽 끝까지 | 대화 칸을 숨기고 보드. 창별이면 창 하나 = 세로 한 열, 상태별이면 맥 하나 = 한 열. 창이 가로로 길면 3열, 세로로 길면 2열, 옆으로 밀면 열 단위로 맞춰 멈춘다. 위에 **나를 기다림**(상태별이면 **진행 중 · 방금 끝남**도) 가로 줄 |

- 바: 끌면 목록 폭이 손가락을 따라가고 놓을 때 판정한다. 목록이 180pt 보다 좁으면 접기, 대화 칸이 220pt 보다 좁으면 전체 화면, 그 사이면 그 비율(목록 최소 300pt, 대화 최소 380pt). 구역 경계를 넘을 때만 햅틱 한 번(끌기 시작·놓기에는 안 울림, 안드로이드 `z != last` 와 같다)과 "놓으면 …" 안내. 바를 누르면 접기·펼치기, 전체 화면이면 풀기. 접혀 있으면 바에 막힌 탭 수.
- 넓은 창에서는 대화 화면의 뒤로 버튼이 없다(안드로이드 `showBack = false`). 닫기는 ⌘[.
- 대화 머리(제목·작업/가/화면 버튼)·본문·입력창은 모두 최대 820pt 폭으로 가운데에 둔다(목록을 접어 대화 칸이 1300pt 를 넘어도 글줄이 끝까지 늘어나지 않게). 보드의 검색칸은 최대 640pt. 보드 위 **나를 기다림**·**진행 중 · 방금 끝남** 가로 줄의 카드는 위 끝 맞춤(높이가 달라도 뜨지 않게).
- 연 탭·접힘·비율·전체 화면은 `Nav`(뷰 밖)에 있어 회전·창 크기 변화로 1단 ↔ 2단이 바뀌어도 남는다. 입력 중인 글은 탭별로 `TextDrafts` 에 두어 입력창이 새로 만들어져도 다시 채운다(앱이 떠 있는 동안만). 1단 ↔ 2단이 바뀌면 화면은 새로 만들어지지만 `ScrollMemo`(Layout.swift)가 이어 준다: 목록은 스크롤 y(`KeepScroll`), 대화는 받아 둔 메시지·이전 쪽·맨 위에 보이던 줄·맨 아래 따라가기 여부·화면 보기(`TopVisible` + `ChatScreen.onAppear`). 읽던 중이면 그 줄이 다시 맨 위에, 맨 아래를 따라가던 중이면 맨 아래로. iOS 18 이상 API(`onScrollGeometryChange`·`onScrollTargetVisibilityChange`)라서 iOS 17 에서는 이전처럼 목록 맨 위·대화 맨 아래로 돌아간다. 셸 탭(TermScreen)은 글이 바뀔 때마다 끝으로 가므로 따로 남기지 않는다.
- 포인터: 탭 카드·창별 카드·칩·머리 버튼·키 줄·바에 `.hoverEffect`.

### 하드웨어 키보드 단축키

⌘ 를 길게 누르면 iPadOS 가 목록을 보여 준다(메뉴 막대 **관제실** 메뉴에도 있다).

| 키 | 동작 |
|---|---|
| ⌘F | 검색칸으로(검색칸에서 Esc: 글이 있으면 지우고, 없으면 빠져나간다) |
| ⌘J | 나를 기다리는 탭을 차례로 연다(폰에서 연다 — 맥 화면 따라가기를 켜 두어도 맥은 안 움직인다) |
| ⌘[ | 대화 닫기 |
| ⌘\ | 목록 접기·펼치기(넓은 창) |
| ⌘⇧B | 목록 전체 화면(보드) 켜기·끄기(넓은 창) |
| ⌘⇧V | 창별 ↔ 상태별 보기 |
| ⌘R | 창 목록 새로고침 |
| ⌘0 · ⌘1 · ⌘2 · ⌘3 | 보이는 맥: 전체 · 노트북 · 홈맥 · 업무 맥 |
| ⌘= · ⌘- | 대화 글자 크게 · 작게 |
| ⌘, | 설정 |
| ⌘⇧S · ⌘⇧G | 대화 화면: 화면 보기 ↔ 대화 · 작업 확인 |
| ⌘↩ | 입력창: 보내기 |
| ⌃⌥ + 키 | 입력창 키 줄: ⌃⌥⎋ Esc · ⌃⌥↩ Enter · ⌃⌥⇧⇥ ⇧Tab · ⌃⌥↑ · ⌃⌥↓ · 셸 탭은 ⌃⌥C(^C) · ⌃⌥⇥(Tab) |

키 줄은 입력칸의 화살표·Esc·Tab 동작과 겹치지 않게 ⌃⌥ 를 붙였다. 키 줄·보내기 단축키는 화면의 버튼과 같아서 보내기가 닫혀 있거나(CMR_SEND) 보내는 중이면 같이 꺼진다.

### 시뮬레이터에서 넓은 창 보기 (`-qaWidth`, DEBUG 빌드만)

Simulator 앱을 띄워 돌리지 않고, 실행 인자로 루트 뷰 크기를 정해 그린다. 화면보다 크면 줄여 그리고 빨간 테두리로 범위를 표시한다. 700pt 미만이면 가로 크기 등급도 compact 로 둔다. 릴리스 빌드에는 들어가지 않는다.

```bash
U=<iPad 시뮬레이터 UDID>   # 예: xcrun simctl create ipad-cmuxremote com.apple.CoreSimulator.SimDeviceType.iPad-Air-13-inch-M2 com.apple.CoreSimulator.SimRuntime.iOS-26-5
L=cmuxremote://tab/home/<surfaceId>     # 읽기만 하는 탭
xcrun simctl launch $U kr.joonlab.cmuxremote -qaNoAuth -qaWidth 1366 -qaHeight 1024 -openLink $L   # 가로 전체
xcrun simctl launch $U kr.joonlab.cmuxremote -qaNoAuth -qaWidth 507                                # Split View 좁은 칸
xcrun simctl launch $U kr.joonlab.cmuxremote -qaNoAuth -qaFull -qaWidth 1366 -qaHeight 1024        # 보드
```

| 인자 | 뜻 |
|---|---|
| `-qaWidth <pt>` `-qaHeight <pt>` | 루트 뷰 크기 |
| `-qaResize <pt>` | 6초 뒤 폭을 바꾼다(창 크기 변화 때 선택·입력 중 글이 남는지) |
| `-qaDraft <글>` | 처음 뜨는 입력창에 글을 넣어 둔다. 보내지 않는다 |
| `-qaFull` · `-qaFold` · `-qaSplit` | 시작할 때 전체 화면 · 목록 접힘 · 2단 |
| `-qaListY <pt>` | 목록을 그 높이만큼 내린 채로 시작(창 폭 전환 때 목록 자리가 남는지) |
| `-qaChatUp` | 대화가 맨 아래에 내려앉은 뒤 넷째 줄로 올려 **읽는 중** 상태를 만든다(창 폭 전환 때 대화 자리가 남는지) |

### 못 한 것

- 실제 회전·Split View·Stage Manager 창 크기 조절, 바 끌기·햅틱, 포인터 hover, 하드웨어 키보드 단축키는 시뮬레이터 GUI 를 돌리지 않아 화면으로 확인하지 못했다(코드와 빌드로만). 실기기 iPad 에서 확인할 것: ⌃⌥ 키 줄 단축키가 입력칸 포커스 중에도 먹는지, ⌘, 가 시스템 메뉴와 겹치지 않는지.
- 스크롤 이어받기는 앱이 떠 있는 동안만이고 iOS 18 이상에서만 된다. 시뮬레이터에서는 프로그램으로 옮긴 스크롤(`-qaChatUp`·`-qaListY`)로 확인했다. 손가락으로 민 경우도 같은 API 로 잡히지만, 실기기에서 손으로는 아직 확인하지 않았다.
- 입력 중인 글은 앱이 떠 있는 동안만 남는다(앱을 껐다 켜면 사라진다).
- 3단(목록 | 대화 | 작업 확인 등)은 만들지 않았다. 안드로이드 원본에 없는 구조라서. 작업 확인은 iPad 에서 시트로 뜬다.

