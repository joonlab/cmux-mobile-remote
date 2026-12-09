import SwiftUI

/** 설정 키(UserDefaults). 값은 앱 설정 화면에서 바꾼다. 비밀값은 없다(인증 = Tailscale 망). */
enum Settings {
    /// 기본 주소는 비워 둔다 — 앱 설정 화면(⚙)에서 각 맥의 tailscale serve 주소(https://호스트:8797)를 넣는다.
    static let defaults: [String: String] = [:]
    static func urlKey(_ m: String) -> String { "machine.\(m).url" }
    static func base(_ m: String) -> String {
        let v = UserDefaults.standard.string(forKey: urlKey(m))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let s = v.isEmpty ? (defaults[m] ?? "") : v
        return s.hasSuffix("/") ? String(s.dropLast()) : s
    }
    /** 설정 화면이 쓰는 키 전부 — README 에 같은 목록. */
    static let allKeys = ["machine.laptop.url", "machine.home.url", "machine.work.url", "ui.theme", "ui.mode", "ui.deskMode",
                          "ui.machines", "ui.textScale", "ui.watch", "snippets.recent"]
}

struct Sel: Hashable {
    let machineKey: String
    let surfaceId: String
    var kind: String = "claude"     // claude · shell
    var title: String = ""
    var autoChat = false            // 이어가기로 띄운 셸 탭 — claude 가 목록에 잡히면 대화로 넘어간다
}

/** 앱 전체 상태 — 맥마다 따로 폴링한다(한쪽 타임아웃이 다른 쪽을 밀지 않게). */
@MainActor
final class Store: ObservableObject {
    static let shared = Store()
    @Published var states: [String: MachineState] = [:]
    @Published var trees: [String: TreeState] = [:]
    @Published var active = false
    @Published var mode = UserDefaults.standard.string(forKey: "ui.mode") ?? "window" { didSet { UserDefaults.standard.set(mode, forKey: "ui.mode") } }  // window(창별) · status(상태별)
    @Published var deskMode = UserDefaults.standard.bool(forKey: "ui.deskMode") { didSet { UserDefaults.standard.set(deskMode, forKey: "ui.deskMode") } }  // 맥 화면 따라가기
    @Published var toast: (String, Bool)? = nil
    @Published var focused: Sel? = nil

    private var tasks: [Task<Void, Never>] = []

    func start() {
        guard !active else { return }
        active = true
        for m in MACHINES {
            tasks.append(Task { [weak self] in
                while !Task.isCancelled {
                    let r: Result<MachineState, Error>
                    do { r = .success(try await Api.sessions(m)) } catch { r = .failure(error) }
                    guard let self else { return }
                    switch r {
                    case .success(let st): self.states[m.key] = st
                    case .failure(let e):
                        // 실패해도 직전 목록은 남긴다 — 화면에서 흐리게 «지금 상태 모름»으로
                        var p = self.states[m.key] ?? MachineState()
                        p.error = e.localizedDescription
                        self.states[m.key] = p
                    }
                    try? await Task.sleep(for: .seconds(5))
                }
            })
            tasks.append(Task { [weak self] in
                while !Task.isCancelled {
                    if self?.mode == "window", let t = try? await Api.tree(m) { self?.trees[m.key] = t }
                    try? await Task.sleep(for: .seconds(5))
                }
            })
        }
        tasks.append(Task { await SnippetStore.shared.loadLoop() })
    }

    func stop() {
        active = false
        tasks.forEach { $0.cancel() }
        tasks = []
    }

    func refreshTree(_ m: Machine) {
        Task { if let t = try? await Api.tree(m) { trees[m.key] = t } }
    }

    func tab(_ s: Sel?) -> Tab? {
        guard let s else { return nil }
        return states[s.machineKey]?.tabs.first { $0.surfaceId == s.surfaceId }
    }

    func showToast(_ msg: String, bad: Bool = false, for sec: Double = 3.5) {
        toast = (msg, bad)
        Task { try? await Task.sleep(for: .seconds(sec)); if toast?.0 == msg { toast = nil } }
    }

    /** 맥 화면 따라가기 — 그 맥의 cmux 를 이 탭으로(쓰기: 에이전트 CMR_SEND 필요). */
    func focusOnMac(_ m: Machine, _ surfaceId: String, _ label: String) {
        focused = Sel(machineKey: m.key, surfaceId: surfaceId)
        toast = ("\(m.label) cmux 로 넘기는 중… \(label)", false)
        Task {
            do {
                let r = try await Api.focus(m, surfaceId)
                showToast(r.b("verified", true) ? "\(m.label) cmux → \(r.s("where") ?? "")"
                          : "\(m.label) cmux 로 보냈지만 활성 탭 확인이 안 됐습니다 — \(r.s("where") ?? "")")
            } catch { showToast("맥으로 못 넘겼습니다: \(error.localizedDescription)", bad: true) }
        }
    }
}

/** 보내기가 열려 있는가. allowlist 는 테스트 surface 전용이라 실제 탭엔 늘 403 → «닫힘». */
func sendOpen(_ mode: String?) -> Bool { mode == "on" }

func sendClosedReason(_ mode: String?) -> String {
    switch mode {
    case nil: return "보내기 상태를 아직 모릅니다"
    case "allowlist": return "보내기는 테스트 탭에만 열려 있습니다(CMR_SEND=allowlist)"
    default: return "보내기가 닫혀 있습니다(CMR_SEND=\(mode!)) — 맥에서 열어야 답할 수 있습니다"
    }
}

// MARK: - 목록 거르기(Filter.kt)

/** 웹 대시보드와 같은 검색(공백으로 나눈 낱말 모두 포함, 대소문자 무시) + 보이는 맥. 화면에 넘기기 직전에만 거른다. */
@MainActor
final class ListFilter: ObservableObject {
    static let shared = ListFilter()
    @Published var machines = UserDefaults.standard.string(forKey: "ui.machines") ?? "all" { didSet { UserDefaults.standard.set(machines, forKey: "ui.machines") } }
    @Published var query = ""
    /** 서버 판정(/search — 사람이 한 말 전부). (검색어, 맥 → surfaceId → 걸린 조각) */
    @Published var server: (String, [String: [String: String]])? = nil

    static func normQ(_ q: String) -> String { q.precomposedStringWithCanonicalMapping.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }

    func shown() -> [Machine] { machines == "all" ? MACHINES : MACHINES.filter { $0.key == machines } }

    private var words: [String] { Self.normQ(query).split(whereSeparator: { $0.isWhitespace }).map(String.init) }

    private func serverHits(_ mk: String) -> [String: String]? {
        guard let s = server, s.0 == Self.normQ(query) else { return nil }
        return s.1[mk]
    }

    func snippet(_ t: Tab) -> String? {
        guard let v = serverHits(t.machine.key)?[t.surfaceId], !v.isEmpty else { return nil }
        return v
    }

    static func tabHay(_ t: Tab) -> String {
        [t.title, t.workspaceTitle, t.windowLabel, tabRef(t.surfaceRef), t.surfaceRef, t.sessionId, t.cwd, t.lastPromptText,
         t.statusLabel, t.groupName, t.askText, t.machine.label].compactMap { $0 }.joined(separator: " ")
            .precomposedStringWithCanonicalMapping.lowercased()
    }

    private func hit(_ hay: String, _ ws: [String]) -> Bool { ws.allSatisfy { hay.contains($0) } }

    func match(_ t: Tab) -> Bool {
        let ws = words
        return ws.isEmpty || serverHits(t.machine.key)?[t.surfaceId] != nil || hit(Self.tabHay(t), ws)
    }

    func states(_ all: [String: MachineState]) -> [String: MachineState] {
        let ws = words
        var out: [String: MachineState] = [:]
        for m in shown() {
            guard var st = all[m.key] else { continue }
            if !ws.isEmpty { st.tabs = st.tabs.filter { match($0) } }
            out[m.key] = st
        }
        return out
    }

    func trees(_ all: [String: TreeState], _ states: [String: MachineState]) -> [String: TreeState] {
        let ws = words
        var out: [String: TreeState] = [:]
        for m in shown() {
            guard var tr = all[m.key] else { continue }
            if ws.isEmpty { out[m.key] = tr; continue }
            var claude: [String: Tab] = [:]
            for t in states[m.key]?.tabs ?? [] { claude[t.surfaceId.uppercased()] = t }
            tr.windows = tr.windows.compactMap { w in
                var w = w
                w.workspaces = w.workspaces.compactMap { x in
                    let grp = w.groups.first { $0.id == x.groupId }?.name
                    let wsHay = [x.title, grp, w.label, x.cwd, m.label].compactMap { $0 }.joined(separator: " ").lowercased()
                    if hit(wsHay, ws) { return x }
                    var x = x
                    x.tabs = x.tabs.filter { t in
                        let c = claude[t.surfaceId.uppercased()]
                        if let c, serverHits(m.key)?[c.surfaceId] != nil { return true }
                        let h = [t.title, t.claudeTitle, t.ref, tabRef(t.ref), c.map { Self.tabHay($0) }, x.title, grp, w.label]
                            .compactMap { $0 }.joined(separator: " ").lowercased()
                        return hit(h, ws)
                    }
                    return x.tabs.isEmpty ? nil : x
                }
                return w.workspaces.isEmpty ? nil : w
            }
            out[m.key] = tr
        }
        return out
    }
}

/** «방금 끝남» — 턴이 끝나 입력 대기로 바뀐 지 이 초 이내. */
let JUST_DONE_SEC = 600.0

func isLive(_ t: Tab, _ now: Double = Date().timeIntervalSince1970) -> Bool {
    t.status == "running" || t.status == "workflow" || t.status == "background" ||
        (t.status == "waiting" && t.lastActivity != nil && now - t.lastActivity! < JUST_DONE_SEC)
}

func liveRank(_ t: Tab) -> Int {
    switch t.status { case "running": return 0; case "workflow": return 1; case "background": return 2; default: return 3 }
}

// MARK: - 앱 사이 링크(DESIGN D7)

enum Link: Equatable {
    case openTab(String, String)
    case resume(String, String?)
}

func parseLink(_ u: URL) -> Link? {
    guard u.scheme == "cmuxremote" else { return nil }
    let p = u.pathComponents.filter { $0 != "/" }
    let sidOK = { (s: String) in s.range(of: "^[0-9a-fA-F-]{8,64}$", options: .regularExpression) != nil }
    switch u.host {
    case "tab":
        guard let m = p.first, machine(m) != nil, p.count > 1, sidOK(p[1]) else { return nil }
        return .openTab(m, p[1].uppercased())
    case "resume":
        guard let s = p.first, sidOK(s) else { return nil }
        let title = URLComponents(url: u, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "title" }?.value
        return .resume(s.lowercased(), title)
    default: return nil
    }
}

enum Links {
    static func historyURL(_ sid: String) -> URL? { URL(string: "cchistory://session/\(sid)") }
    /** 기록 앱이 깔려 있나 — 없으면 버튼을 숨긴다. Info.plist LSApplicationQueriesSchemes 필요. */
    @MainActor static var historyInstalled: Bool {
        historyURL("00000000-0000-0000-0000-000000000000").map { UIApplication.shared.canOpenURL($0) } ?? false
    }
}

func machineOfHand(_ host: String?) -> Machine? {
    switch host {
    case "laptop": return machine("laptop")
    case "homemac", "home": return machine("home")
    case "work": return machine("work")
    default: return nil
    }
}
