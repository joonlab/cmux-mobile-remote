import Foundation

// 안드로이드 core/Agent.kt + app/Api.kt 를 옮긴 것. 인증은 Tailscale 망만 믿는다(토큰 없음) — README 결정 ④.

typealias J = [String: Any]

extension Dictionary where Key == String, Value == Any {
    func s(_ k: String) -> String? {
        if let v = self[k] as? String { return v }
        if let n = self[k] as? NSNumber { return n.stringValue }
        return nil
    }
    func d(_ k: String) -> Double? { (self[k] as? NSNumber)?.doubleValue }
    func i(_ k: String) -> Int? { (self[k] as? NSNumber)?.intValue }
    func b(_ k: String, _ def: Bool = false) -> Bool { (self[k] as? NSNumber)?.boolValue ?? def }
    func o(_ k: String) -> J? { self[k] as? J }
    func a(_ k: String) -> [J] { self[k] as? [J] ?? [] }
    func strs(_ k: String) -> [String] { (self[k] as? [Any])?.compactMap { $0 as? String } ?? [] }
}

/** 맥 한 대 = 에이전트 하나. 앱이 셋 다 직접 붙는다(허브 없음). 주소는 설정 화면(UserDefaults)에서 바꾼다. */
struct Machine: Hashable, Identifiable {
    let key: String
    let label: String
    var id: String { key }
    var base: String { Settings.base(key) }
}

let MACHINES: [Machine] = [
    Machine(key: "laptop", label: "노트북"),
    Machine(key: "home", label: "홈맥"),
    Machine(key: "work", label: "업무 맥"),
]

func machine(_ key: String) -> Machine? { MACHINES.first { $0.key == key } }

struct ApiError: LocalizedError {
    let msg: String
    var code: Int = 0
    var errorDescription: String? { msg }
}

enum Http {
    static let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 12
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.waitsForConnectivity = false
        return URLSession(configuration: c)
    }()

    /** 에이전트 한 번 부르기 — post 가 있으면 POST(JSON). 2xx 가 아니면 detail 에 실린 이유로 ApiError. */
    static func call(_ url: String, post: J? = nil, timeout: TimeInterval = 12) async throws -> J {
        guard let u = URL(string: url) else { throw ApiError(msg: "주소가 잘못됐습니다: \(url)") }
        var r = URLRequest(url: u, timeoutInterval: timeout)
        if let post {
            r.httpMethod = "POST"
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.httpBody = try JSONSerialization.data(withJSONObject: post)
        }
        let (data, resp) = try await session.data(for: r)
        return try parse(data, resp)
    }

    static func parse(_ data: Data, _ resp: URLResponse) throws -> J {
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        let j = (try? JSONSerialization.jsonObject(with: data)) as? J
        if !(200...299).contains(code) {
            let det = j?["detail"]
            let msg: String
            if let o = det as? J { msg = o.s("reason") ?? "" }
            else if let s = det as? String { msg = s }
            else { msg = String((String(data: data, encoding: .utf8) ?? "").prefix(200)) }
            throw ApiError(msg: "HTTP \(code) \(msg)", code: code)
        }
        guard let j else { throw ApiError(msg: "JSON 이 아닌 응답") }
        return j
    }
}

func enc(_ s: String) -> String {
    s.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-._~"))) ?? s
}

// MARK: - 모델

struct Ctx: Hashable { let pct: Int?; let used: Int?; let window: Int?; let source: String? }
struct Win5: Hashable { let pct: Int; let resetsAt: Double?; let expired: Bool }
struct Acct: Hashable { let account: String; let at: Double; let fiveHour: Win5?; let sevenDay: Win5? }
struct BgAgent: Hashable { let description: String?; let agentType: String?; let startedAt: Double? }
struct Wf: Hashable {
    let runId: String; let name: String?; let phase: String?
    let agentsRunning: Int; let agentsTotal: Int; let labels: [String]; let startedAt: Double?; let runsLive: Int
}

struct Tab: Identifiable, Hashable {
    let machine: Machine
    let surfaceId: String
    let sessionId: String?
    let status: String
    let statusLabel: String
    let statusSource: String
    let title: String
    let windowLabel: String
    let workspaceTitle: String
    let lastActivity: Double?
    let lastPromptText: String?
    let askText: String?
    let promptLine: String?
    var surfaceRef: String? = nil
    var workspaceColor: String? = nil
    var groupName: String? = nil
    var groupIcon: String? = nil
    var groupColor: String? = nil
    var workflow: Wf? = nil
    var bgAgents: [BgAgent] = []
    var sameSessionTabs: [String] = []
    var context: Ctx? = nil
    var cwd: String? = nil
    var id: String { machine.key + ":" + surfaceId }
    /// 목록 칸(나를 기다림·진행 중·상태별)마다 다른 화면 id. 같은 `id` 를 쓰면 LazyVStack 이 탭이 칸을 옮겨도
    /// 예전 카드를 다시 써서, 질문 대기로 바뀐 탭이 «나를 기다림»에 초록(작업 중) 카드로 남았다(2026-11-15).
    /// 상태도 넣어 상태가 바뀌면 카드를 새로 그린다.
    func cellId(_ section: String) -> String { section + "|" + id + "|" + status }
}

struct MachineState {
    var tabs: [Tab] = []
    var error: String? = nil
    var okAt: Date? = nil
    var version: String? = nil
    var warnings: [String] = []
    var blocked: Set<String> = ["permission", "question"]
    var sendMode: String? = nil
    var accounts: [Acct] = []
    var connected: Bool { error == nil && okAt != nil }
}

struct Item: Identifiable, Hashable {
    let kind: String
    let rid: String?
    let ts: Double?
    let text: String?
    let name: String?
    let summary: String?
    let status: String?
    let questions: [J]?
    let answer: String?
    let seq: Int
    var id: String { (rid ?? "x\(seq)") + kind }
    static func == (a: Item, b: Item) -> Bool { a.id == b.id && a.status == b.status && a.text == b.text && a.answer == b.answer }
    func hash(into h: inout Hasher) { h.combine(id) }
}

struct Page { let items: [Item]; let before: Int?; let status: String? }
struct LogPage { let text: String; let start: Int; let end: Int; let reset: Bool; let enabled: Bool }

struct Opt: Hashable { let n: Int; let label: String; let desc: String; let checked: Bool? }

struct Prompt: Equatable {
    let kind: String
    let sig: String
    let title: String?
    let question: String?
    let body: String?
    let truncatedTop: Bool
    let options: [Opt]
    let multi: Bool
    let otherN: Int?
    let answers: [(String, String)]
    let questionCount: Int
    let autoDenySec: Int?
    let boardPath: String?
    let boardPort: Int?

    static func == (a: Prompt, b: Prompt) -> Bool { a.sig == b.sig && a.kind == b.kind }

    static func of(_ o: J?) -> Prompt? {
        guard let o else { return nil }
        return Prompt(
            kind: o.s("kind") ?? "", sig: o.s("sig") ?? "", title: o.s("title"), question: o.s("question"),
            body: o.s("body"), truncatedTop: o.b("truncatedTop"),
            options: o.a("options").map { Opt(n: $0.i("n") ?? 0, label: $0.s("label") ?? "", desc: $0.s("desc") ?? "",
                                              checked: $0["checked"] is NSNumber ? $0.b("checked") : nil) },
            multi: o.b("multi"), otherN: o.i("otherN"),
            answers: o.a("answers").map { ($0.s("question") ?? "", $0.s("answer") ?? "") },
            questionCount: (o["tabs"] as? [Any])?.count ?? 0,
            autoDenySec: o.i("autoDenySec"), boardPath: o.s("boardPath"), boardPort: o.i("boardPort"))
    }
}

struct TreeTab: Hashable {
    let surfaceId: String; let type: String; let title: String
    let status: String?; let statusLabel: String?; let claudeTitle: String?; let lastActivity: Double?
    let ref: String?
    var isClaude: Bool { status != nil }
}
struct Ws: Hashable, Identifiable {
    let id: String; let title: String; let color: String?; let cwd: String?; let groupId: String?
    let isAnchor: Bool; let selected: Bool; var tabs: [TreeTab]
}
struct Grp: Hashable { let id: String; let name: String; let color: String?; let anchor: String; let icon: String?; let pinned: Bool }
struct Win: Hashable, Identifiable { let id: String; let label: String; let active: Bool; let groups: [Grp]; var workspaces: [Ws] }
struct TreeState { var windows: [Win]; let sendMode: String? }

struct Snippet: Hashable, Identifiable { let keyword: String?; let name: String; let text: String; var id: String { (keyword ?? "") + "|" + name } }
struct QAns { let question: String; let picks: [String]; let other: String? }

func tabRef(_ ref: String?) -> String? { ref?.replacingOccurrences(of: "surface:", with: "tab:") }

// MARK: - API

enum Api {
    static func health(_ m: Machine) async throws -> J { try await Http.call("\(m.base)/api/v1/health", timeout: 8) }

    static func sessions(_ m: Machine) async throws -> MachineState {
        let d = try await Http.call("\(m.base)/api/v1/sessions")
        let tabs: [Tab] = d.a("tabs").map { t in
            var x = Tab(
                machine: m, surfaceId: t.s("surfaceId") ?? "", sessionId: t.s("sessionId"),
                status: t.s("status") ?? "unknown", statusLabel: t.s("statusLabel") ?? "?",
                statusSource: t.s("statusSource") ?? "", title: t.s("cleanTitle") ?? "(제목 없음)",
                windowLabel: t.s("windowLabel") ?? "", workspaceTitle: t.s("workspaceTitle") ?? "",
                lastActivity: t.d("lastActivity"), lastPromptText: t.s("lastPromptText"), askText: t.s("askText"),
                promptLine: t.o("prompt").flatMap { p in
                    let a = [p.s("title"), p.s("line").flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 }]
                        .compactMap { $0 }.joined(separator: " · ")
                    return a.isEmpty ? p.s("question") : a
                })
            x.surfaceRef = t.s("surfaceRef")
            x.workspaceColor = t.s("workspaceColor")
            x.groupName = t.o("group")?.s("name")
            x.groupIcon = t.o("group")?.s("icon")
            x.groupColor = t.o("group")?.s("color")
            x.workflow = t.o("workflow").map { w in
                Wf(runId: w.s("runId") ?? "", name: w.s("name"), phase: w.s("phase"),
                   agentsRunning: w.i("agentsRunning") ?? 0, agentsTotal: w.i("agentsTotal") ?? 0,
                   labels: w.strs("labels"), startedAt: w.d("startedAt"), runsLive: w.i("runsLive") ?? 1)
            }
            x.bgAgents = t.a("bgAgents").map { BgAgent(description: $0.s("description"), agentType: $0.s("agentType"), startedAt: $0.d("startedAt")) }
            x.sameSessionTabs = t.a("sameSessionTabs").compactMap { tabRef($0.s("surfaceRef")) }
            x.cwd = t.s("cwd")
            x.context = t.o("context").map { Ctx(pct: $0.i("pct"), used: $0.i("used"), window: $0.i("window"), source: $0.s("source")) }
            return x
        }
        let v = d.o("version")
        return MachineState(
            tabs: tabs, okAt: Date(),
            version: v.map { "\($0.s("agent") ?? "")/\($0.s("vendor") ?? "")" },
            warnings: d.strs("warnings"),
            blocked: Set(d["blockedStatuses"] == nil ? ["permission", "question"] : d.strs("blockedStatuses")),
            sendMode: d.s("send"),
            accounts: d.a("accounts").map { o in
                func w(_ k: String) -> Win5? { o.o(k).map { Win5(pct: $0.i("pct") ?? 0, resetsAt: $0.d("resetsAt"), expired: $0.b("expired")) } }
                return Acct(account: o.s("account") ?? "", at: o.d("at") ?? 0, fiveHour: w("fiveHour"), sevenDay: w("sevenDay"))
            })
    }

    static func messages(_ m: Machine, _ sid: String, before: Int? = nil, limit: Int = 40) async throws -> Page {
        var q = "?limit=\(limit)"
        if let before { q += "&before=\(before)" }
        let d = try await Http.call("\(m.base)/api/v1/sessions/\(sid)/messages\(q)", timeout: 20)
        let items = d.a("items").enumerated().map { (k, o) in
            Item(kind: o.s("kind") ?? "", rid: o.s("id") ?? o.s("toolUseId"), ts: o.d("ts"), text: o.s("text"),
                 name: o.s("name"), summary: o.s("summary"), status: o.s("status"), questions: o["questions"] as? [J],
                 answer: o.s("answer"), seq: k)
        }
        return Page(items: items, before: d.i("before"), status: d.s("status"))
    }

    static func screen(_ m: Machine, _ sid: String, lines: Int = 120) async throws -> String {
        try await Http.call("\(m.base)/api/v1/sessions/\(sid)/screen?lines=\(lines)").s("text") ?? ""
    }

    static func screenlog(_ m: Machine, _ sid: String, before: Int? = nil, after: Int? = nil) async throws -> LogPage {
        let q = after.map { "?after=\($0)" } ?? before.map { "?before=\($0)" } ?? ""
        let d = try await Http.call("\(m.base)/api/v1/sessions/\(sid)/screenlog\(q)")
        return LogPage(text: d.s("text") ?? "", start: d.i("start") ?? 0, end: d.i("end") ?? 0, reset: d.b("reset"),
                       enabled: d.b("enabled", true))
    }

    /** 알림 롱폴 — after 뒤 상태 전이를 wait 초까지 기다려 받는다(에이전트 events.py). */
    static func events(_ m: Machine, after: Int?, epoch: String?, wait: Int) async throws -> J {
        var q = "?wait=\(wait)"
        if let after { q += "&after=\(after)" }
        if let epoch { q += "&epoch=\(enc(epoch))" }
        return try await Http.call("\(m.base)/api/v1/events\(q)", timeout: TimeInterval(wait + 15))
    }

    static func search(_ m: Machine, _ q: String) async throws -> [String: String] {
        let d = try await Http.call("\(m.base)/api/v1/search?q=\(enc(q))", timeout: 20)
        guard let h = d.o("hits") else { return [:] }
        var out: [String: String] = [:]
        for (k, v) in h { out[k] = (v as? J)?.s("snippet") ?? "" }
        return out
    }

    static func prompt(_ m: Machine, _ sid: String) async throws -> Prompt? {
        Prompt.of(try await Http.call("\(m.base)/api/v1/sessions/\(sid)/prompt").o("prompt"))
    }

    // ── 쓰기(에이전트 CMR_SEND=on 일 때만 통과). 에이전트가 직전 화면 sig 를 다시 대조한다 ──
    static func answerPermission(_ m: Machine, _ sid: String, sig: String, n: Int) async throws -> J {
        try await Http.call("\(m.base)/api/v1/sessions/\(sid)/answer/permission", post: ["sig": sig, "n": n])
    }

    static func answerReview(_ m: Machine, _ sid: String, sig: String, n: Int) async throws -> J {
        try await Http.call("\(m.base)/api/v1/sessions/\(sid)/answer/review", post: ["sig": sig, "n": n])
    }

    static func answerQuestion(_ m: Machine, _ sid: String, sig: String, answers: [QAns]) async throws -> J {
        try await Http.call("\(m.base)/api/v1/sessions/\(sid)/answer/question", post: [
            "sig": sig,
            "answers": answers.map { a -> J in ["question": a.question, "picks": a.picks, "other": a.other ?? NSNull()] },
        ], timeout: 90)
    }

    static func tree(_ m: Machine) async throws -> TreeState {
        let d = try await Http.call("\(m.base)/api/v1/tree")
        return TreeState(windows: d.a("windows").map { w in
            Win(id: w.s("id") ?? "", label: w.s("label") ?? "", active: w.b("active"),
                groups: w.a("groups").map { g in
                    Grp(id: g.s("id") ?? "", name: g.s("name") ?? "", color: g.s("color"), anchor: g.s("anchor") ?? "",
                        icon: g.s("icon"), pinned: g.b("pinned"))
                },
                workspaces: w.a("workspaces").map { ws in
                    Ws(id: ws.s("id") ?? "", title: ws.s("title") ?? "", color: ws.s("color"), cwd: ws.s("cwd"),
                       groupId: ws.s("groupId"), isAnchor: ws.b("isAnchor"), selected: ws.b("selected"),
                       tabs: ws.a("tabs").map { t in
                           let c = t.o("claude")
                           return TreeTab(surfaceId: t.s("surfaceId") ?? "", type: t.s("type") ?? "", title: t.s("title") ?? "",
                                          status: c?.s("status"), statusLabel: c?.s("statusLabel"), claudeTitle: c?.s("cleanTitle"),
                                          lastActivity: c?.d("lastActivity"), ref: t.s("ref"))
                       })
                })
        }, sendMode: d.s("send"))
    }

    static func snippets(_ m: Machine) async throws -> [Snippet] {
        try await Http.call("\(m.base)/api/v1/snippets").a("snippets").map {
            let k = $0.s("keyword")
            return Snippet(keyword: (k?.isEmpty ?? true) ? nil : k, name: $0.s("name") ?? "", text: $0.s("text") ?? "")
        }
    }

    static func newWorkspace(_ m: Machine, name: String, cwd: String?, command: String?, windowId: String?, groupId: String?) async throws -> J {
        try await Http.call("\(m.base)/api/v1/workspaces", post: [
            "name": name, "cwd": cwd ?? NSNull(), "command": command ?? NSNull(),
            "windowId": windowId ?? NSNull(), "groupId": groupId ?? NSNull(),
        ], timeout: 40)
    }

    static func renameWorkspace(_ m: Machine, _ wsId: String, title: String) async throws -> J {
        try await Http.call("\(m.base)/api/v1/workspaces/\(wsId)/rename", post: ["title": title])
    }

    static func closeWorkspace(_ m: Machine, _ wsId: String, confirmTitle: String, claudeCount: Int) async throws -> J {
        try await Http.call("\(m.base)/api/v1/workspaces/\(wsId)/close", post: ["confirmTitle": confirmTitle, "claudeCount": claudeCount])
    }

    static func resumeCheck(_ m: Machine, _ sid: String) async throws -> J {
        try await Http.call("\(m.base)/api/v1/history/sessions/\(sid)/resume-check", timeout: 20)
    }

    static func resume(_ m: Machine, _ sid: String, force: Bool, skip: Bool) async throws -> J {
        try await Http.call("\(m.base)/api/v1/history/sessions/\(sid)/resume", post: ["force": force, "skipPermissions": skip], timeout: 40)
    }

    static func focus(_ m: Machine, _ sid: String) async throws -> J {
        try await Http.call("\(m.base)/api/v1/sessions/\(sid)/focus", post: ["activate": true])
    }

    static func send(_ m: Machine, _ sid: String, text: String) async throws -> J {
        try await Http.call("\(m.base)/api/v1/sessions/\(sid)/send", post: ["text": text, "submit": true], timeout: 30)
    }

    static func key(_ m: Machine, _ sid: String, key: String) async throws -> J {
        try await Http.call("\(m.base)/api/v1/sessions/\(sid)/key", post: ["key": key])
    }

    /** 폰 파일 → 맥 올리기 폴더(에이전트 CMR_UPLOAD_DIR, 원래 이름, 겹치면 « (2)»). 돌려받는 것은 맥 경로. */
    static func upload(_ m: Machine, _ sid: String, name: String, file: URL) async throws -> (String, Int) {
        guard let u = URL(string: "\(m.base)/api/v1/sessions/\(sid)/upload?name=\(enc(name))") else { throw ApiError(msg: "주소 오류") }
        var r = URLRequest(url: u, timeoutInterval: 120)
        r.httpMethod = "POST"
        r.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        let size = ((try? FileManager.default.attributesOfItem(atPath: file.path))?[.size] as? NSNumber)?.intValue ?? 0
        let (data, resp) = try await Http.session.upload(for: r, fromFile: file)
        let j = try Http.parse(data, resp)
        guard let p = j.s("path"), !p.isEmpty else { throw ApiError(msg: "경로가 없는 응답") }
        return (p, size)
    }
}

/** P4 작업 확인 — 읽기 전용(git·파일·포트). */
enum WorkApi {
    static func git(_ m: Machine, _ sid: String) async throws -> J { try await Http.call("\(m.base)/api/v1/sessions/\(sid)/git", timeout: 20) }
    static func diff(_ m: Machine, _ sid: String, _ path: String?) async throws -> J {
        try await Http.call("\(m.base)/api/v1/sessions/\(sid)/git/diff" + (path.map { "?path=\(enc($0))" } ?? ""), timeout: 30)
    }
    static func files(_ m: Machine, _ sid: String, _ path: String) async throws -> J {
        try await Http.call("\(m.base)/api/v1/sessions/\(sid)/files?path=\(enc(path))")
    }
    static func file(_ m: Machine, _ sid: String, _ path: String) async throws -> J {
        try await Http.call("\(m.base)/api/v1/sessions/\(sid)/file?path=\(enc(path))", timeout: 20)
    }
    static func ports(_ m: Machine) async throws -> J { try await Http.call("\(m.base)/api/v1/ports", timeout: 20) }
    static func raw(_ m: Machine, _ sid: String, _ path: String) async throws -> Data {
        guard let u = URL(string: "\(m.base)/api/v1/sessions/\(sid)/file/raw?path=\(enc(path))") else { throw ApiError(msg: "주소 오류") }
        let (data, resp) = try await Http.session.data(for: URLRequest(url: u, timeoutInterval: 30))
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if !(200...299).contains(code) { throw ApiError(msg: "HTTP \(code)", code: code) }
        return data
    }
    /** 에이전트 :8797 → 미리보기 :8795 (같은 호스트 이름). */
    static func previewBase(_ m: Machine) -> String {
        m.base.replacingOccurrences(of: #":\d+$"#, with: ":8795", options: .regularExpression)
    }
}
