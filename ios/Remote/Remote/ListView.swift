import SwiftUI

/** 창별 보기·목록에서 누른 것. force = 맥 화면 따라가기 모드여도 폰에서 연다(길게 누르기). */
enum TreeAction: Identifiable {
    case openClaude(Machine, String, force: Bool)
    case openShell(Machine, String, String, force: Bool)
    case newWs(Machine, windowId: String?, groupId: String?)
    case wsMenu(Machine, Ws)
    var id: String {
        switch self {
        case .openClaude(let m, let s, _): return "c\(m.key)\(s)"
        case .openShell(let m, let s, _, _): return "s\(m.key)\(s)"
        case .newWs(let m, let w, let g): return "n\(m.key)\(w ?? "")\(g ?? "")"
        case .wsMenu(let m, let ws): return "w\(m.key)\(ws.id)"
        }
    }
}

struct SessionList: View {
    @ObservedObject var store: Store
    @ObservedObject var filter = ListFilter.shared
    @ObservedObject var nav = Nav.shared
    let onPick: (Sel) -> Void           // 짧게 누름(따라가기 켜져 있으면 맥으로)
    let onLongPick: (Sel) -> Void       // 길게 누름 = 폰에서 열기
    let onAction: (TreeAction) -> Void
    let onSettings: () -> Void
    @State private var showIdle: [String: Bool] = [:]

    private func idleOpen(_ k: String) -> Bool { showIdle[k] == true || !filter.query.isEmpty }

    var body: some View {
        let states = filter.states(store.states)
        let trees = filter.trees(store.trees, store.states)
        // 넓은 창이면 오른쪽 칸에 연 탭을 목록에서 강조한다(폰은 화면이 넘어가므로 따라가기 강조만)
        let sel = store.deskMode ? store.focused : (nav.wide ? nav.sel : nil)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                TopBar(states: states, onSettings: onSettings)
                FilterBar()
                StatsRow(states: states, store: store)
                WatchErrors()
                if !filter.query.isEmpty && states.values.reduce(0, { $0 + $1.tabs.count }) == 0 {
                    Text("‘\(filter.query.trimmingCharacters(in: .whitespaces))’와 맞는 탭이 없습니다").font(pf(13)).foregroundStyle(C.dim).padding(16)
                }
                if store.deskMode { DeskNote() }

                // ★나를 기다림 — 자물쇠(권한·질문 대기) 탭은 보기와 상관없이 맨 위로(맥 합쳐서)
                let waiting = filter.shown().flatMap { m -> [Tab] in
                    guard let st = states[m.key], st.error == nil else { return [] }
                    return st.tabs.filter { st.blocked.contains($0.status) }
                }.sorted { ($0.lastActivity ?? 0) > ($1.lastActivity ?? 0) }
                if !waiting.isEmpty {
                    HStack(spacing: 8) {
                        Lic(name: "lock-keyhole", color: C.amber, size: 16)
                        Text("나를 기다림").font(pf(14.5, .bold)).foregroundStyle(C.amberText)
                        Text("\(waiting.count)개").font(pf(12.5)).foregroundStyle(C.amberText)
                        Spacer()
                    }
                    .padding(.horizontal, 12).padding(.vertical, 10)
                    .pill(C.amber.opacity(0.10), C.amber.opacity(0.4), r: 10)
                    .padding(.horizontal, 14).padding(.top, 12)
                    ForEach(waiting) { t in card(t, sel: sel, showMachine: true).id(t.cellId("wait")) }
                }

                // ★진행 중 · 방금 끝남
                let now = Date().timeIntervalSince1970
                let live = filter.shown().flatMap { m -> [Tab] in
                    guard let st = states[m.key], st.error == nil else { return [] }
                    return st.tabs.filter { isLive($0, now) }
                }.sorted { a, b in liveRank(a) != liveRank(b) ? liveRank(a) < liveRank(b) : (a.lastActivity ?? 0) > (b.lastActivity ?? 0) }
                if !live.isEmpty {
                    let run = live.filter { $0.status == "running" }.count
                    let wf = live.filter { $0.status == "workflow" }.count
                    let bg = live.filter { $0.status == "background" }.count
                    let done = live.count - run - wf - bg
                    HStack(spacing: 8) {
                        StatusIcon(s: "running", size: 15)
                        Text("진행 중 · 방금 끝남").font(pf(14, .bold)).foregroundStyle(C.text)
                        Text([run > 0 ? "작업 중 \(run)" : nil, wf > 0 ? "워크플로 \(wf)" : nil, bg > 0 ? "뒤에서 \(bg)" : nil,
                              done > 0 ? "방금 끝남 \(done)" : nil].compactMap { $0 }.joined(separator: " · "))
                            .font(pf(12)).foregroundStyle(C.dim).lineLimit(1)
                    }.padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 4)
                    ForEach(live) { t in card(t, sel: sel, showMachine: true, justDone: t.status == "waiting").id(t.cellId("live")) }
                }

                if store.mode == "window" {
                    ForEach(filter.shown()) { m in
                        MachineHeader(m: m, st: states[m.key], collapsedIdle: 0) {}
                        if let tr = trees[m.key] {
                            ForEach(sortWindows(tr.windows) { $0 }) { w in WinPanel(m: m, w: w, sel: sel, act: onAction) }
                        } else {
                            Text("창 목록을 불러오는 중…").font(pf(13)).foregroundStyle(C.dim).padding(16)
                        }
                    }
                } else {
                    ForEach(filter.shown()) { m in statusSection(m, states[m.key], sel: sel) }
                }
                Spacer().frame(height: 40)
            }
        }
        .scrollDismissesKeyboard(.interactively)
        // 1단 ↔ 2단 전환으로 목록이 새로 만들어져도 보던 자리에서(ScrollMemo)
        .modifier(KeepScroll(key: "list"))
        .refreshable { for m in MACHINES { store.refreshTree(m) } }
        // 서버 검색 — 검색어가 멈추면(0.3초) 보이는 맥마다 묻고, 검색 중엔 10초마다 다시
        .task(id: "\(filter.query)|\(filter.machines)|\(store.active)") {
            let q = ListFilter.normQ(filter.query)
            if q.isEmpty { filter.server = nil; return }
            try? await Task.sleep(for: .milliseconds(300))
            while store.active && !Task.isCancelled {
                var got: [String: [String: String]] = [:]
                for m in filter.shown() { got[m.key] = (try? await Api.search(m, q)) ?? [:] }
                if Task.isCancelled { return }
                if ListFilter.normQ(filter.query) == q { filter.server = (q, got) }
                try? await Task.sleep(for: .seconds(10))
            }
        }
    }

    @ViewBuilder private func card(_ t: Tab, sel: Sel?, showMachine: Bool = false, justDone: Bool = false, stale: Bool = false) -> some View {
        TabCardButton(t: t, sel: sel, showMachine: showMachine, justDone: justDone, stale: stale, onPick: onPick, onLongPick: onLongPick)
    }

    @ViewBuilder private func statusSection(_ m: Machine, _ st: MachineState?, sel: Sel?) -> some View {
        StatusSection(m: m, st: st, sel: sel,
                      showIdle: Binding(get: { showIdle[m.key] ?? false }, set: { showIdle[m.key] = $0 }),
                      onPick: onPick, onLongPick: onLongPick)
    }
}

/** 탭 카드 + 누르기(짧게 = onPick, 길게 = 폰에서 열기). 목록·보드가 같이 쓴다. */
struct TabCardButton: View {
    let t: Tab
    let sel: Sel?
    var showMachine = false
    var justDone = false
    var stale = false
    let onPick: (Sel) -> Void
    let onLongPick: (Sel) -> Void
    var body: some View {
        let s = Sel(machineKey: t.machine.key, surfaceId: t.surfaceId)
        TabCard(t: t, stale: stale, selected: sel?.machineKey == s.machineKey && sel?.surfaceId == s.surfaceId,
                showMachine: showMachine, justDone: justDone)
            .onTapGesture { onPick(s) }
            .onLongPressGesture { onLongPick(s) }
    }
}

/** 상태별 구역(맥 하나) — 목록과 상태별 보드의 한 열. */
struct StatusSection: View {
    let m: Machine
    let st: MachineState?
    let sel: Sel?
    @Binding var showIdle: Bool
    let onPick: (Sel) -> Void
    let onLongPick: (Sel) -> Void
    @ObservedObject var filter = ListFilter.shared

    private static let ORDER = ["permission", "question", "running", "workflow", "background", "waiting", "idle", "unknown"]
    private func idleOpen(_ k: String) -> Bool { showIdle || !filter.query.isEmpty }
    private func card(_ t: Tab, sel: Sel?, stale: Bool) -> some View {
        TabCardButton(t: t, sel: sel, stale: stale, onPick: onPick, onLongPick: onLongPick)
    }

    var body: some View {
        let stale = st?.error != nil
        let tabs = (st?.tabs ?? []).sorted { a, b in
            let ia = Self.ORDER.firstIndex(of: a.status) ?? 99, ib = Self.ORDER.firstIndex(of: b.status) ?? 99
            return ia != ib ? ia < ib : (a.lastActivity ?? 0) > (b.lastActivity ?? 0)
        }
        let idle = tabs.filter { $0.status == "idle" }.count
        VStack(alignment: .leading, spacing: 0) {
        MachineHeader(m: m, st: st, collapsedIdle: idleOpen(m.key) ? 0 : idle) { showIdle.toggle() }
        ForEach(Self.ORDER, id: \.self) { s in
            let skip = (st?.blocked.contains(s) ?? false) && st?.error == nil      // 맨 위 «나를 기다림»에 있다
            let group = tabs.filter { $0.status == s && !isLive($0) }
            if !skip && !group.isEmpty {
                let hideIdle = s == "idle" && !idleOpen(m.key)
                StatusHead(s: s, n: group.count, trailing: s == "idle" ? (hideIdle ? "펼치기" : "접기") : nil)
                    .contentShape(Rectangle())
                    .onTapGesture { if s == "idle" { showIdle.toggle() } }
                if !hideIdle { ForEach(group) { t in card(t, sel: sel, stale: stale).id(t.cellId("sec")) } }
            }
        }
        if let st, tabs.isEmpty, st.connected {
            Text("살아 있는 claude 탭 없음").font(pf(13)).foregroundStyle(C.dim).padding(.horizontal, 16).padding(.vertical, 8)
        }
        }
    }
}

/** 머리 — 로고 · cmux 관제실 · 연결 · 테마(시스템 → 밝게 → 어둡게) · 설정. */
struct TopBar: View {
    let states: [String: MachineState]
    let onSettings: () -> Void
    @AppStorage("ui.theme") private var theme = "system"
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 9) {
                Image("CmuxMark").resizable().frame(width: 22, height: 22)
                Text("cmux 관제실").font(pf(20, .bold)).foregroundStyle(C.text)
                let shown = ListFilter.shared.shown()
                let up = shown.filter { states[$0.key]?.connected == true }.count
                Dot(color: up > 0 ? C.green : C.red)
                Text(up == shown.count ? "소켓 제어 가능" : "연결 \(up)/\(shown.count)").font(pf(12.5)).foregroundStyle(C.dim).lineLimit(1)
                Spacer()
                Button {
                    theme = theme == "system" ? "light" : theme == "light" ? "dark" : "system"
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: scheme == .dark ? "moon" : "sun.max").font(.system(size: 14)).foregroundStyle(C.text)
                        if theme == "system" { Text("자동").font(pf(11)).foregroundStyle(C.dim) }
                    }.padding(.horizontal, 9).padding(.vertical, 7).pill(.clear, C.border)
                }
                Button(action: onSettings) {
                    Image(systemName: "gearshape").font(.system(size: 15)).foregroundStyle(C.text)
                        .padding(.horizontal, 8).padding(.vertical, 6).pill(.clear, C.border)
                }
            }.padding(.leading, 14).padding(.trailing, 10).padding(.top, 12).padding(.bottom, 8)
            let modes = MACHINES.compactMap { m in states[m.key]?.sendMode.map { (m.label, $0) } }
            let note: String = {
                if modes.isEmpty { return "" }
                if modes.allSatisfy({ sendOpen($0.1) }) { return " · 보내기 열림" }
                if !modes.contains(where: { sendOpen($0.1) }) { return " · 읽기 전용" }
                return " · 보내기 " + modes.map { "\($0.0) \(sendOpen($0.1) ? "열림" : "닫힘")" }.joined(separator: " ")
            }()
            Text("빌드 \(BUILD_TIME)\(note)").font(pf(11.5)).foregroundStyle(C.dim).padding(.leading, 45).padding(.bottom, 8)
            AccountRings(states: states)
            Divider1()
        }.background(C.bg)
    }
}

let BUILD_TIME: String = {
    guard let exe = Bundle.main.executableURL,
          let d = (try? FileManager.default.attributesOfItem(atPath: exe.path))?[.modificationDate] as? Date else { return "?" }
    let f = DateFormatter(); f.dateFormat = "MM-dd HH:mm"; f.timeZone = TimeZone(identifier: "Asia/Seoul")
    return f.string(from: d)
}()

/** 계정 한도 링 — 계정마다 «5h ◔ 8% · 7d ◑ 54%». 여러 맥이 같은 계정을 보면 더 최근 값. */
struct AccountRings: View {
    let states: [String: MachineState]
    var body: some View {
        var best: [String: Acct] = [:]
        for a in states.values.flatMap(\.accounts) where (best[a.account]?.at ?? -1) < a.at { best[a.account] = a }
        let accts = best.values.sorted { ($0.account == "default" ? "" : $0.account) < ($1.account == "default" ? "" : $1.account) }
        return Group {
            if !accts.isEmpty {
                FlowLayout(h: 14, v: 4) {
                    ForEach(accts, id: \.account) { a in
                        HStack(spacing: 5) {
                            Text(a.account == "default" ? "기본" : a.account).font(pf(12, .semibold)).foregroundStyle(C.text)
                            ForEach([("5h", a.fiveHour), ("7d", a.sevenDay)], id: \.0) { k, w in
                                if let w {
                                    Text(k).font(pf(11)).foregroundStyle(C.dim)
                                    if w.expired { Text("리셋됨").font(pf(11)).foregroundStyle(C.dim) }
                                    else { Ring(pct: w.pct, size: 13); Text("\(w.pct)%").font(pf(11)).foregroundStyle(w.pct >= 80 ? C.amberText : C.dim) }
                                }
                            }
                            if let w = a.sevenDay, w.pct >= 80, !w.expired, let r = w.resetsAt {
                                Text("· \(Self.fmt.string(from: Date(timeIntervalSince1970: r))) 리셋").font(pf(11)).foregroundStyle(C.dim)
                            }
                        }
                    }
                }.padding(.leading, 45).padding(.trailing, 12).padding(.bottom, 8)
            }
        }
    }
    static let fmt: DateFormatter = { let f = DateFormatter(); f.dateFormat = "M/d HH:mm"; return f }()
}

/** 검색칸 + 맥 고르기 칩. */
struct FilterBar: View {
    @ObservedObject var f = ListFilter.shared
    @ObservedObject var nav = Nav.shared
    @FocusState private var focused: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Lic(name: "search", color: C.dim, size: 16)
                TextField("", text: $f.query, prompt: Text("탭·워크스페이스·그룹·창·세션·프롬프트 검색").foregroundStyle(C.dim))
                    .font(pf(13.5)).foregroundStyle(C.text).tint(C.accent).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .focused($focused)
                    .onChange(of: nav.searchFocus) { focused = true }
                    .onKeyPress(.escape) { if f.query.isEmpty { focused = false } else { f.query = "" }; return .handled }
                if !f.query.isEmpty {
                    Button { f.query = "" } label: { Text("✕").font(pf(14)).foregroundStyle(C.dim).padding(.horizontal, 4) }
                }
            }.padding(.horizontal, 10).padding(.vertical, 9).pill(C.panel2, C.border, r: 10)
            .frame(maxWidth: 640, alignment: .leading)      // 보드(넓은 칸)에서 검색칸이 끝까지 늘어나지 않게
            HStack(spacing: 6) {
                Text("보이는 맥").font(pf(12.5)).foregroundStyle(C.dim)
                ForEach([("all", "전체")] + MACHINES.map { ($0.key, $0.label) }, id: \.0) { k, lb in
                    let on = f.machines == k
                    Button { f.machines = k } label: {
                        Text(lb).font(pf(12.5)).foregroundStyle(on ? C.onAccent : C.text)
                            .padding(.horizontal, 11).padding(.vertical, 6).pill(on ? C.accent : C.panel2, on ? C.accent : C.border)
                    }.hoverEffect(.highlight)
                }
            }
        }.padding(.horizontal, 14).padding(.top, 10)
    }
}

/** 통계 줄 + 보기 전환 — «☑ 창별 보기 · Claude 탭 50개 · 막힘 0 · …». */
/** 알림 롱폴(/events)이 계속 실패하는 맥 — 안드로이드 상주 알림의 «… 연결 안 됨» 자리. 알림을 끄면 안 보인다. */
struct WatchErrors: View {
    @ObservedObject var watch = Watch.shared
    var body: some View {
        let down = MACHINES.compactMap { m in watch.errors[m.key].map { (m.label, $0) } }
        if watch.enabled && !down.isEmpty {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "bell.slash").font(.system(size: 13, weight: .semibold)).foregroundStyle(C.red)
                VStack(alignment: .leading, spacing: 2) {
                    Text("알림 감시 — \(down.map(\.0).joined(separator: ", ")) 연결 안 됨").font(pf(12.5, .semibold)).foregroundStyle(C.red)
                    ForEach(down, id: \.0) { d in
                        Text("\(d.0): \(d.1)").font(pf(11.5)).foregroundStyle(C.dim).lineLimit(2)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .pill(C.red.opacity(0.08), C.red.opacity(0.35), r: 10)
            .padding(.horizontal, 14).padding(.top, 8)
        }
    }
}

struct StatsRow: View {
    let states: [String: MachineState]
    @ObservedObject var store: Store
    @ObservedObject var nav = Nav.shared
    var body: some View {
        let all = ListFilter.shared.shown().flatMap { states[$0.key]?.tabs ?? [] }
        let cnt = { (s: String) in all.filter { $0.status == s }.count }
        let blocked = all.filter { $0.status == "permission" || $0.status == "question" }.count
        FlowLayout(h: 8, v: 8) {
            CheckChip(label: "창별 보기", on: store.mode == "window") { store.mode = store.mode == "window" ? "status" : "window" }
            DeskChip(on: store.deskMode) { store.deskMode.toggle() }
            // 넓은 창에서만 — 대화 칸을 숨기고 목록(창별이면 창 보드)만(안드로이드 «전체 화면» 칩)
            if nav.wide { CheckChip(label: "전체 화면", on: nav.listFull) { nav.toggleFull() } }
            HStack(spacing: 5) {
                Text("Claude 탭").font(pf(13)).foregroundStyle(C.dim)
                Text("\(all.count)개").font(pf(13, .bold)).foregroundStyle(C.text)
            }
            let items: [(String, String, Int)] = [("permission", "막힘", blocked), ("running", "작업중", cnt("running"))]
                + (cnt("workflow") > 0 ? [("workflow", "워크플로", cnt("workflow"))] : [])
                + (cnt("background") > 0 ? [("background", "뒤에서", cnt("background"))] : [])
                + [("waiting", "대기", cnt("waiting")), ("idle", "유휴", cnt("idle"))]
            ForEach(items, id: \.0) { s, lb, n in
                HStack(spacing: 3) {
                    StatusIcon(s: s, size: 13)
                    Text("\(lb) \(n)").font(pf(13, s == "permission" && n > 0 ? .bold : .regular))
                        .foregroundStyle(s == "permission" && n > 0 ? C.amber : C.dim).lineLimit(1)
                }
            }
        }.padding(.horizontal, 14).padding(.top, 10)
    }
}

struct CheckChip: View {
    let label: String
    let on: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 4).fill(on ? C.accent : C.raised)
                    RoundedRectangle(cornerRadius: 4).stroke(on ? C.accent : C.border, lineWidth: 1)
                    if on { Text("✓").font(pf(12, .bold)).foregroundStyle(C.onAccent) }
                }.frame(width: 17, height: 17)
                Text(label).font(pf(13.5)).foregroundStyle(C.text)
            }.padding(.horizontal, 11).padding(.vertical, 8).pill(C.panel, C.border)
        }.buttonStyle(.plain).hoverEffect(.highlight)
    }
}

/** 맥 화면 따라가기 전환 — 켜지면 에메랄드로 채운다(누르면 맥이 움직인다는 걸 한눈에). */
struct DeskChip: View {
    let on: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Lic(name: "app-window", color: on ? C.onAccent : C.text, size: 15)
                Text(on ? "맥 화면 따라가기 켜짐" : "맥 화면 따라가기").font(pf(13.5, on ? .semibold : .regular)).foregroundStyle(on ? C.onAccent : C.text)
            }.padding(.horizontal, 11).padding(.vertical, 8).pill(on ? C.accent : C.panel, on ? C.accent : C.border)
        }.buttonStyle(.plain).hoverEffect(.highlight)
    }
}

struct DeskNote: View {
    var body: some View {
        HStack(spacing: 8) {
            Lic(name: "app-window", color: C.accent, size: 15)
            Text("맥 화면 따라가기 — 탭을 누르면 맥의 cmux 가 그 탭으로 넘어갑니다 · 길게 누르면 폰에서 열기")
                .font(pf(12.5)).foregroundStyle(C.accent)
        }.padding(.horizontal, 12).padding(.vertical, 9).frame(maxWidth: .infinity, alignment: .leading)
            .pill(C.accentTint, C.accent.opacity(0.4), r: 10).padding(.horizontal, 14).padding(.top, 10)
    }
}

/** 상태별 목록의 카드 — 대시보드 «지금 어디» .nav-card 모양. */
struct TabCard: View {
    let t: Tab
    var stale = false
    var selected = false
    var showMachine = false
    var justDone = false
    var body: some View {
        let blocked = t.status == "permission" || t.status == "question"
        let fade: Double = stale ? 0.8 : t.status == "idle" ? 0.85 : 1
        HStack(alignment: .top, spacing: 12) {
            StatusIcon(s: stale ? "unknown" : t.status, size: 19).padding(.top, 2)
            VStack(alignment: .leading, spacing: 4) {
                Text(t.title).font(pf(15, .semibold)).foregroundStyle(C.text).lineLimit(2)
                FlowLayout(h: 6, v: 3) {
                    if showMachine { Text(t.machine.label).font(pf(12.5, .semibold)).foregroundStyle(C.accent) }
                    Text(t.windowLabel).font(pf(12.5, .semibold)).foregroundStyle(C.text)
                    ForEach([t.groupName, t.workspaceTitle.isEmpty ? nil : t.workspaceTitle].compactMap { $0 }, id: \.self) { s in
                        Text("›").font(pf(12.5)).foregroundStyle(C.dim.opacity(0.45))
                        Text(s).font(pf(12.5)).foregroundStyle(C.dim).lineLimit(1)
                    }
                    if let r = tabRef(t.surfaceRef) { Tag(text: r) }
                    if !t.sameSessionTabs.isEmpty {
                        Text("같은 세션 ×\(t.sameSessionTabs.count + 1) · \(t.sameSessionTabs.joined(separator: ", "))")
                            .font(pf(11)).foregroundStyle(C.amberText).lineLimit(1)
                            .padding(.horizontal, 6).padding(.vertical, 1).pill(.clear, C.amber.opacity(0.45), r: 5)
                    }
                }
                if let w = t.workflow {
                    let bits = [w.phase, w.agentsTotal > 0 ? "에이전트 \(w.agentsRunning)/\(w.agentsTotal)" : nil, dur(w.startedAt),
                                w.runsLive > 1 ? "워크플로 \(w.runsLive)개" : nil].compactMap { $0 }.joined(separator: " · ")
                    HStack(spacing: 5) {
                        Lic(name: "workflow", color: C.violet, size: 12)
                        Text([w.name ?? w.runId, bits.isEmpty ? nil : bits].compactMap { $0 }.joined(separator: " · "))
                            .font(pf(12)).foregroundStyle(C.violet).lineLimit(1)
                    }
                }
                if let a = t.bgAgents.first {
                    HStack(spacing: 5) {
                        Lic(name: "bot", color: C.lemon, size: 12)
                        Text([a.description ?? a.agentType ?? "에이전트", dur(a.startedAt), t.bgAgents.count > 1 ? "외 \(t.bgAgents.count - 1)개" : nil]
                            .compactMap { $0 }.joined(separator: " · ")).font(pf(12)).foregroundStyle(C.lemon).lineLimit(1)
                    }
                }
                if let p = t.context?.pct, p >= CTX_WARN {
                    Text("컨텍스트 \(p)% — 요약(/smart-handoff)하고 새 세션으로").font(pf(11.5)).foregroundStyle(C.amberText).lineLimit(1)
                }
                let snip = ListFilter.shared.snippet(t)
                let line: String? = snip.map { "🔎 \($0)" } ?? t.askText
                    ?? (t.status == "permission" ? (t.promptLine ?? "권한 요청 — 눌러서 확인") : nil)
                    ?? t.lastPromptText.map { "“\($0)”" }
                if let line {
                    let isMono = t.status == "permission" && t.promptLine != nil && snip == nil
                    Text(line).font(isMono ? mono(12.5) : pf(12.5)).foregroundStyle(blocked ? C.amberText : C.dim).lineLimit(2)
                        .padding(.horizontal, isMono ? 10 : 0).padding(.vertical, isMono ? 7 : 0)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(isMono ? C.sunken : .clear, in: RoundedRectangle(cornerRadius: 8))
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .trailing, spacing: 4) {
                Text(ago(t.lastActivity) + " 전").font(pf(12)).foregroundStyle(t.status == "running" ? C.green : C.dim)
                if let c = t.context { CtxBadge(c: c) }
                if justDone {
                    Text("방금 끝남").font(pf(11, .semibold)).foregroundStyle(C.claude).padding(.horizontal, 5).padding(.vertical, 1)
                        .background(C.claude.opacity(0.12), in: RoundedRectangle(cornerRadius: 5))
                }
            }
        }
        .opacity(fade)
        .padding(.leading, 15).padding(.trailing, 12).padding(.vertical, 12)
        .frame(minHeight: 48)
        .card(hex(t.workspaceColor), stale ? .clear : statusTint(t.status), C.panel, outline: selected ? C.accent.opacity(0.6) : nil)
        .contentShape(Rectangle())
        .contentShape(.hoverEffect, RoundedRectangle(cornerRadius: 12))
        .hoverEffect(.highlight)
        .padding(.horizontal, 14).padding(.vertical, 4)
    }
}

/** 상태 묶음 머리 — «◌ 작업 중 2개». */
struct StatusHead: View {
    let s: String
    let n: Int
    var trailing: String? = nil
    var body: some View {
        HStack(spacing: 8) {
            StatusIcon(s: s, size: 15)
            Text(STATUS_HEAD[s] ?? s).font(pf(14, .bold)).foregroundStyle(C.text)
            Text("\(n)개").font(pf(12)).foregroundStyle(C.dim)
            if let trailing { Spacer(); Text(trailing).font(pf(12)).foregroundStyle(C.accent) }
        }.padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 6)
    }
}

struct MachineHeader: View {
    let m: Machine
    let st: MachineState?
    let collapsedIdle: Int
    let onToggleIdle: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Lic(name: m.key == "home" ? "house" : "app-window", color: C.text, size: 15)
                Text(m.label).font(pf(15, .bold)).foregroundStyle(C.text)
                if st == nil { Dot(color: C.dim, hollow: true); Text("확인 중…").font(pf(12.5)).foregroundStyle(C.dim) }
                else if st!.connected { Dot(color: C.green); Text("소켓 제어 가능 · claude \(st!.tabs.count)").font(pf(12.5)).foregroundStyle(C.dim) }
                else { Dot(color: C.red, hollow: true); Text("연결 안 됨").font(pf(12.5)).foregroundStyle(C.red) }
                Spacer()
                if collapsedIdle > 0 {
                    Button("유휴 \(collapsedIdle) 보기", action: onToggleIdle).font(pf(12)).foregroundStyle(C.accent).padding(8)
                }
            }
            if let st, let e = st.error {
                let last = st.okAt.map { "마지막 성공 \(ago($0.timeIntervalSince1970)) 전" } ?? "한 번도 연결된 적 없음"
                let hint = m.key == "laptop" ? "덮였거나 Tailscale 이 로그아웃됐을 수 있습니다." : "노트북·폰의 Tailscale 이 먼저 의심됩니다."
                Text("\(last) · \(hint)\n\(e)").font(pf(12)).foregroundStyle(C.red).padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading).pill(C.redTint, C.red.opacity(0.35), r: 10).padding(.top, 6)
            }
            ForEach(st?.warnings ?? [], id: \.self) { Text("⚠ \($0)").font(pf(11)).foregroundStyle(C.amberText).padding(.top, 4) }
        }.padding(.horizontal, 16).padding(.top, 18).padding(.bottom, 4)
    }
}

/** 줄바꿈 가로 배치(Compose FlowRow). */
struct FlowLayout: Layout {
    var h: CGFloat = 6
    var v: CGFloat = 4
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0, w: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.init(width: maxW, height: nil))
            if x > 0 && x + sz.width > maxW { y += row + v; x = 0; row = 0 }
            x += sz.width + h; row = max(row, sz.height); w = max(w, min(x - h, maxW))
        }
        return CGSize(width: proposal.width ?? w, height: y + row)
    }
    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = b.minX, y = b.minY, row: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.init(width: b.width, height: nil))
            if x > b.minX && x + sz.width > b.maxX { y += row + v; x = b.minX; row = 0 }
            s.place(at: CGPoint(x: x, y: y), proposal: .init(width: min(sz.width, b.width), height: sz.height))
            x += min(sz.width, b.width) + h; row = max(row, sz.height)
        }
    }
}
