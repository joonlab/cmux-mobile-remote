import SwiftUI

@main
struct RemoteApp: App {
    @Environment(\.scenePhase) private var phase
    @StateObject private var store = Store.shared
    @AppStorage("ui.theme") private var theme = "system"     // system · light · dark

    init() { Watch.shared.setup() }

    var body: some Scene {
        WindowGroup {
            QAFrame { RootView(store: store) }
                .preferredColorScheme(theme == "light" ? .light : theme == "dark" ? .dark : nil)
                .onChange(of: phase, initial: true) { _, p in
                    switch p {
                    case .active, .inactive: store.start(); Watch.shared.enteredForeground()   // 시스템 알림 창이 떠 있는 동안(inactive)도 받는다
                    case .background: store.stop(); Watch.shared.enteredBackground()
                    default: break
                    }
                }
        }
        .commands { RemoteCommands() }
    }
}

struct RootView: View {
    @ObservedObject var store: Store
    @ObservedObject var nav = Nav.shared
    @Environment(\.horizontalSizeClass) private var hsc
    @State private var dialog: TreeAction? = nil
    @State private var dBusy = false
    @State private var dMsg: String? = nil
    @State private var resumeLink: (String, String?)? = nil

    /** 폰(좁은 창) — 목록 → 대화로 넘어가는 NavigationStack. 경로는 nav.sel 하나라서 넓은 창과 오가도 선택이 남는다. */
    private var path: Binding<[Sel]> {
        Binding(get: { nav.sel.map { [$0] } ?? [] }, set: { nav.sel = $0.last })
    }

    private func pick(_ s: Sel) {
        if store.deskMode, let m = machine(s.machineKey) { store.focusOnMac(m, s.surfaceId, store.tab(s)?.title ?? "") }
        else { open(s) }
    }

    private var list: some View {
        SessionList(store: store, onPick: pick, onLongPick: { open($0) }, onAction: onAction, onSettings: { nav.settings = true })
            .background(C.bg)
    }

    var body: some View {
        GeometryReader { g in
            let wide = hsc != .compact && g.size.width >= WIDE_W && g.size.height >= WIDE_MIN_H
            Group {
                if wide {
                    // 목록 | 바 | 대화 (안드로이드 펼친 화면 FlexSplit). 전체 화면이면 목록 대신 창 보드.
                    let blocked = MACHINES.reduce(0) { n, m in n + (store.states[m.key].map { st in st.tabs.filter { st.blocked.contains($0.status) }.count } ?? 0) }
                    FlexSplit(nav: nav, total: g.size.width, blocked: blocked) {
                        if nav.listFull {
                            BoardScreen(store: store, onPick: pick, onLongPick: { open($0) }, onAction: onAction)
                        } else { list }
                    } rest: {
                        if let s = nav.sel { detail(s, back: false) } else { EmptyDetail(nav: nav) }
                    }
                } else {
                    NavigationStack(path: path) {
                        list
                            .toolbar(.hidden, for: .navigationBar)
                            .navigationDestination(for: Sel.self) { s in detail(s, back: true) }
                    }
                }
            }
            .onAppear { nav.wide = wide }
            .onChange(of: wide) { nav.wide = wide }
        }
        .background(C.bg)
        .overlay(alignment: .bottom) {
            if let (msg, bad) = store.toast {
                Text(msg).font(pf(13.5, .semibold)).foregroundStyle(C.onAccent).lineLimit(2)
                    .padding(.horizontal, 16).padding(.vertical, 11).background(bad ? C.red : C.accent, in: RoundedRectangle(cornerRadius: 14))
                    .padding(.horizontal, 20).padding(.bottom, 28)
            }
        }
        .sheet(item: $dialog) { d in dialogView(d).presentationDetents([.large]) }
        .sheet(isPresented: Binding(get: { resumeLink != nil }, set: { if !$0 { resumeLink = nil } })) {
            if let r = resumeLink {
                ResumeSheet(sid: r.0, title: r.1, store: store) { s in resumeLink = nil; open(s) }
            }
        }
        .sheet(isPresented: $nav.settings) { SettingsView(store: store) }
        .onOpenURL { handle($0) }
        .onAppear {
            Watch.shared.onOpen = { handle($0) }
            // 개발·QA: `simctl launch … -openLink cmuxremote://tab/home/<id>` — openurl 의 «열기?» 확인 창 없이 같은 링크 처리
            let a = ProcessInfo.processInfo.arguments
            if let i = a.firstIndex(of: "-openLink"), i + 1 < a.count, let u = URL(string: a[i + 1]) {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { handle(u) }
            }
        }
        .onChange(of: store.states.mapValues { $0.tabs.count }) { autoChat() }
    }

    private func open(_ s: Sel) {
        if nav.sel == s { return }
        nav.sel = s
    }

    /** 이어가기로 띄운 셸 탭 — claude 가 올라와 목록에 잡히면 대화 화면으로. */
    private func autoChat() {
        guard let s = nav.sel, s.autoChat, s.kind == "shell", store.tab(s) != nil else { return }
        nav.sel = Sel(machineKey: s.machineKey, surfaceId: s.surfaceId)
    }

    private func handle(_ u: URL) {
        switch parseLink(u) {
        case .openTab(let m, let s): open(Sel(machineKey: m, surfaceId: s))
        case .resume(let sid, let t): resumeLink = (sid, t)
        case nil: break
        }
    }

    @ViewBuilder private func detail(_ s: Sel, back: Bool) -> some View {
        if let m = machine(s.machineKey) {
            if s.kind == "shell" {
                TermScreen(m: m, surfaceId: s.surfaceId, title: s.title, store: store,
                           onOpenChat: { nav.sel = Sel(machineKey: s.machineKey, surfaceId: s.surfaceId) }, showBack: back) { nav.sel = nil }
                    .id(s)
            } else {
                ChatScreen(m: m, surfaceId: s.surfaceId, store: store, showBack: back) { nav.sel = nil }.id(s)
            }
        }
    }

    private func onAction(_ a: TreeAction) {
        switch a {
        case .openClaude(let m, let s, let force):
            if store.deskMode && !force { store.focusOnMac(m, s, "") } else { open(Sel(machineKey: m.key, surfaceId: s)) }
        case .openShell(let m, let s, let title, let force):
            if store.deskMode && !force { store.focusOnMac(m, s, title) } else { open(Sel(machineKey: m.key, surfaceId: s, kind: "shell", title: title)) }
        default:
            dMsg = nil; dialog = a
        }
    }

    private func run(_ m: Machine, _ block: @escaping () async throws -> J, ok: @escaping (J) -> Void) {
        dBusy = true; dMsg = nil
        Task {
            do { let r = try await block(); ok(r); dialog = nil; store.refreshTree(m) } catch { dMsg = error.localizedDescription }
            dBusy = false
        }
    }

    @ViewBuilder private func dialogView(_ d: TreeAction) -> some View {
        switch d {
        case .newWs(let m, let w, let g):
            if let t = store.trees[m.key] {
                NewWsSheet(tree: t, windowId: w, groupId: g, busy: dBusy, msg: dMsg, onDismiss: { dialog = nil }) { name, cwd, cmd, win, grp in
                    run(m, { try await Api.newWorkspace(m, name: name, cwd: cwd, command: cmd, windowId: win, groupId: grp) }) { r in
                        if let sf = (r["surfaces"] as? [Any])?.first as? String, !sf.isEmpty {
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { open(Sel(machineKey: m.key, surfaceId: sf, kind: "shell", title: name)) }
                        }
                    }
                }
            }
        case .wsMenu(let m, let ws):
            WsMenuSheet(ws: ws, sendMode: store.trees[m.key]?.sendMode, busy: dBusy, msg: dMsg, onDismiss: { dialog = nil },
                        onRename: { t in run(m, { try await Api.renameWorkspace(m, ws.id, title: t) }) { _ in } },
                        onClose: { n in run(m, { try await Api.closeWorkspace(m, ws.id, confirmTitle: ws.title, claudeCount: n) }) { _ in
                            if ws.tabs.contains(where: { $0.surfaceId == nav.sel?.surfaceId }) { nav.sel = nil }
                        } })
        default: EmptyView()
        }
    }
}

/** 설정 — 맥 주소(UserDefaults)·알림. 비밀값 없음(인증은 Tailscale 망). */
struct SettingsView: View {
    @ObservedObject var store: Store
    @ObservedObject var watch = Watch.shared
    @Environment(\.dismiss) private var dismiss
    @State private var urls: [String: String] = [:]
    @State private var health: [String: String] = [:]
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(MACHINES) { m in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(m.label).font(pf(14, .bold))
                            TextField(Settings.defaults[m.key] ?? "", text: Binding(get: { urls[m.key] ?? "" }, set: { urls[m.key] = $0 }))
                                .font(mono(12)).textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                            if let h = health[m.key] { Text(h).font(pf(11.5)).foregroundStyle(h.hasPrefix("✓") ? C.green : C.red) }
                        }
                    }
                    Button("연결 확인(health)") { Task { await check() } }
                    Button("기본 주소로") { for m in MACHINES { urls[m.key] = "" } }
                } header: { Text("맥 에이전트 주소 — 비우면 기본값") } footer: {
                    Text("각 맥의 cmux-mobile-agent(tailscale serve :8797). 폰이 같은 Tailscale 망에 있어야 닿습니다.")
                }
                Section { Toggle("권한·질문 대기 알림", isOn: $watch.enabled) } footer: {
                    Text("앱이 떠 있는 동안은 실시간(롱폴), 백그라운드에서는 iOS 가 허락하는 주기로만 확인합니다.")
                }
                Section("정보") {
                    LabeledContent("빌드", value: BUILD_TIME)
                    ForEach(MACHINES) { m in
                        LabeledContent(m.label, value: store.states[m.key].map { "\($0.version ?? "?") · 보내기 \($0.sendMode ?? "?")" } ?? "확인 중")
                    }
                }
            }
            .navigationTitle("설정").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("저장") { save(); dismiss() } }
                ToolbarItem(placement: .cancellationAction) { Button("닫기") { dismiss() } }
            }
            .onAppear { for m in MACHINES { urls[m.key] = UserDefaults.standard.string(forKey: Settings.urlKey(m.key)) ?? "" } }
        }
    }
    private func save() {
        for m in MACHINES {
            let v = (urls[m.key] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if v.isEmpty { UserDefaults.standard.removeObject(forKey: Settings.urlKey(m.key)) }
            else { UserDefaults.standard.set(v, forKey: Settings.urlKey(m.key)) }
        }
    }
    private func check() async {
        save()
        for m in MACHINES {
            health[m.key] = "확인 중…"
            do { let h = try await Api.health(m); health[m.key] = "✓ \(h.s("host") ?? "") · 보내기 \(h.s("send") ?? "?")" }
            catch { health[m.key] = "✗ \(error.localizedDescription)" }
        }
    }
}
