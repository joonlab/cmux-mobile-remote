import SwiftUI

/*
 * 창 → 그룹 → 워크스페이스 → 탭(안드로이드 Tree.kt). 대시보드 창별 보드를 세로 목록으로.
 * 순서: 창 = 가장 급한 상태 → 그 상태 안 최근 활동 → 배치순. 묶음 = 고정 그룹 먼저 → 같은 규칙.
 */
private let URGENT: [String: Int] = ["permission": 0, "question": 0, "running": 1, "workflow": 2, "background": 3]
func urgency(_ s: String?) -> Int { URGENT[s ?? ""] ?? 9 }

private func rank(_ tabs: [TreeTab]) -> (Int, Double) {
    let u = tabs.map { urgency($0.status) }.min() ?? 9
    return (u, tabs.filter { urgency($0.status) == u }.map { $0.lastActivity ?? 0 }.max() ?? 0)
}

func byRank<T>(_ list: [T], _ tabsOf: (T) -> [TreeTab]) -> [T] {
    let keyed: [(Int, T, Int, Double)] = list.enumerated().map { e in
        let r = rank(tabsOf(e.element))
        return (e.offset, e.element, r.0, r.1)
    }
    let sorted = keyed.sorted { (a: (Int, T, Int, Double), b: (Int, T, Int, Double)) -> Bool in
        if a.2 != b.2 { return a.2 < b.2 }
        if a.3 != b.3 { return a.3 > b.3 }
        return a.0 < b.0
    }
    return sorted.map { $0.1 }
}

func sortWindows<T>(_ wins: [T], _ winOf: (T) -> Win) -> [T] { byRank(wins) { winOf($0).workspaces.flatMap(\.tabs) } }

private let HEAD_ORDER = ["permission", "question", "running", "background", "waiting", "idle"]

struct WinPanel: View {
    let m: Machine
    let w: Win
    let sel: Sel?
    let act: (TreeAction) -> Void
    var body: some View {
        let claudeTabs = w.workspaces.flatMap(\.tabs).filter(\.isClaude)
        // 같은 그룹은 한 묶음(배치상 떨어져 있어도), 그룹 밖은 워크스페이스 하나가 한 묶음
        var order: [String] = []
        var byKey: [String: (Grp?, [Ws])] = [:]
        for ws in w.workspaces {
            let g = w.groups.first { $0.id == ws.groupId }
            let k = g?.id ?? "ws:\(ws.id)"
            if byKey[k] == nil { order.append(k); byKey[k] = (g, []) }
            byKey[k]!.1.append(ws)
        }
        let ranked = byRank(order.map { byKey[$0]! }) { $0.1.flatMap(\.tabs) }
        let runs = (ranked.filter { $0.0?.pinned == true } + ranked.filter { $0.0?.pinned != true }).map { g, l in
            (g, byRank(l) { $0.tabs }.map { ws -> Ws in var x = ws; x.tabs = byRank(ws.tabs) { [$0] }; return x })
        }
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Lic(name: "app-window", color: C.text, size: 15)
                Text(w.label).font(pf(15, .bold)).foregroundStyle(C.text)
                if w.active {
                    Text("활성").font(pf(11, .semibold)).foregroundStyle(C.accent).padding(.horizontal, 5).padding(.vertical, 1)
                        .pill(C.accentTint, C.accent.opacity(0.4), r: 5)
                }
                ForEach(HEAD_ORDER, id: \.self) { s in
                    let n = claudeTabs.filter { $0.status == s }.count
                    if n > 0 { HStack(spacing: 2) { StatusIcon(s: s, size: 12); Text("\(n)").font(pf(12)).foregroundStyle(C.dim) } }
                }
                Spacer()
                Text("\(claudeTabs.count)").font(pf(12)).foregroundStyle(C.dim)
                Button { act(.newWs(m, windowId: w.id, groupId: nil)) } label: {
                    HStack(spacing: 2) { Lic(name: "plus", color: C.accent, size: 13); Text("새로").font(pf(13, .semibold)).foregroundStyle(C.accent) }
                        .padding(.horizontal, 6).padding(.vertical, 4)
                }
            }.padding(.bottom, 6)
            Divider1().padding(.bottom, 8)
            ForEach(Array(runs.enumerated()), id: \.offset) { _, run in
                let (g, list) = run
                let shown = list.filter { !($0.isAnchor && !$0.tabs.contains { $0.isClaude }) }
                if let g {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 5) {
                            Text("▾").font(pf(10)).foregroundStyle(C.dim)
                            GroupIcon(symbol: g.icon, color: C.dim, size: 13)
                            Text(g.name).font(pf(13, .semibold)).foregroundStyle(C.text).lineLimit(1)
                            if g.pinned { Lic(name: "pin", color: C.gold, size: 12) }
                            Spacer()
                            Text("\(shown.reduce(0) { $0 + $1.tabs.filter(\.isClaude).count })").font(pf(12)).foregroundStyle(C.dim)
                            Button { act(.newWs(m, windowId: w.id, groupId: g.id)) } label: { Lic(name: "plus", color: C.accent, size: 15).padding(2) }
                        }.padding(.bottom, 4)
                        ForEach(shown) { WsBlock(m: m, ws: $0, sel: sel, act: act) }
                    }
                    .padding(.leading, 10)
                    .background(alignment: .leading) { hex(g.color).frame(width: 3) }
                    .padding(.bottom, 9)
                } else {
                    VStack(spacing: 5) { ForEach(shown) { WsBlock(m: m, ws: $0, sel: sel, act: act) } }.padding(.bottom, 9)
                }
            }
        }
        .padding(.horizontal, 9).padding(.top, 9).padding(.bottom, 6)
        .background(C.panel, in: RoundedRectangle(cornerRadius: 11))
        .overlay(RoundedRectangle(cornerRadius: 11).stroke(w.active ? C.accent.opacity(0.5) : C.border, lineWidth: 1))
        .padding(.horizontal, 12).padding(.vertical, 6)
    }
}

/** 워크스페이스 — 탭이 여럿이면 점선 상자, 하나면 카드만. */
struct WsBlock: View {
    let m: Machine
    let ws: Ws
    let sel: Sel?
    let act: (TreeAction) -> Void
    var body: some View {
        if ws.tabs.count <= 1 {
            if let t = ws.tabs.first { TreeCard(m: m, ws: ws, t: t, sel: sel, single: true, act: act) }
            else {
                HStack {
                    Text(ws.title + " (탭 없음)").font(pf(13)).foregroundStyle(C.dim)
                    Spacer()
                    Text("⋯").font(pf(16)).foregroundStyle(C.dim)
                }
                .padding(.leading, 11).padding(.trailing, 8).padding(.vertical, 8)
                .card(hex(ws.color), .clear, C.panel2, radius: 8)
                .contentShape(Rectangle()).onTapGesture { act(.wsMenu(m, ws)) }
            }
        } else {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 5) {
                    Lic(name: "layers", color: C.dim, size: 12)
                    Text(ws.title).font(pf(12.5, .medium)).foregroundStyle(C.text).lineLimit(1)
                    Spacer()
                    Text("\(ws.tabs.count)").font(pf(11.5)).foregroundStyle(C.dim)
                    Button { act(.wsMenu(m, ws)) } label: { Text("⋯").font(pf(16)).foregroundStyle(C.dim).padding(.horizontal, 8) }
                }.padding(.leading, 3)
                ForEach(ws.tabs, id: \.surfaceId) { TreeCard(m: m, ws: ws, t: $0, sel: sel, single: false, act: act) }
            }
            .padding(5)
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(C.border, style: StrokeStyle(lineWidth: 1, dash: [6, 5])))
        }
    }
}

/** 카드 한 장(.bcard). claude 탭이 아니면(셸·브라우저) 흐리게. 브라우저 탭은 열 수 없다. */
struct TreeCard: View {
    let m: Machine
    let ws: Ws
    let t: TreeTab
    let sel: Sel?
    let single: Bool
    let act: (TreeAction) -> Void
    var body: some View {
        let picked = sel?.surfaceId == t.surfaceId && sel?.machineKey == m.key
        let fade: Double = !t.isClaude ? 0.85 : t.status == "idle" ? 0.8 : 1
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 7) {
                if t.isClaude { StatusIcon(s: t.status, size: 15) }
                else if t.type == "browser" { Lic(name: "globe", color: C.dim, size: 14) }
                else { Lic(name: "square-terminal", color: C.dim, size: 14) }
                Text(t.claudeTitle ?? t.title).font(pf(14, t.isClaude ? .semibold : .regular)).foregroundStyle(C.text).lineLimit(1)
                Spacer(minLength: 0)
                if t.isClaude { Text(ago(t.lastActivity)).font(pf(11.5)).foregroundStyle(t.status == "running" ? C.green : C.dim) }
                if single {
                    Button { act(.wsMenu(m, ws)) } label: { Text("⋯").font(pf(16)).foregroundStyle(C.dim).padding(.horizontal, 8) }
                }
            }
            HStack(spacing: 5) {
                if let r = tabRef(t.ref) { Tag(text: r) }
                if ws.selected && t.isClaude { Tag(text: "보임", on: true) }
                if single && !ws.title.isEmpty && ws.title != (t.claudeTitle ?? t.title) { Tag(text: ws.title) }
            }.padding(.leading, 22)
        }
        .opacity(fade)
        .padding(.leading, 11).padding(.trailing, 6).padding(.vertical, 7)
        .card(hex(ws.color), statusTint(t.status), C.panel2, radius: 8, outline: picked ? C.accent.opacity(0.6) : nil)
        .contentShape(Rectangle())
        .contentShape(.hoverEffect, RoundedRectangle(cornerRadius: 8))
        .hoverEffect(.highlight)
        .onTapGesture {
            guard t.type == "terminal" else { return }
            act(t.isClaude ? .openClaude(m, t.surfaceId, force: false) : .openShell(m, t.surfaceId, t.title, force: false))
        }
        .onLongPressGesture {
            guard t.type == "terminal" else { return }
            act(t.isClaude ? .openClaude(m, t.surfaceId, force: true) : .openShell(m, t.surfaceId, t.title, force: true))
        }
    }
}

// MARK: - 대화상자(새 워크스페이스 · 워크스페이스 메뉴) — 쓰기 동작, 에이전트 CMR_SEND 필요

struct Note: View {
    let text: String
    var color: Color = C.dim
    init(_ t: String, color: Color = C.dim) { text = t; self.color = color }
    @Environment(\.textScale) private var k
    var body: some View { Text(text).font(pf(12 * k)).foregroundStyle(color).fixedSize(horizontal: false, vertical: true) }
}

struct OkButtons: View {
    let okLabel: String
    var okColor: Color = C.accent
    let enabled: Bool
    let busy: Bool
    let onCancel: () -> Void
    let onOk: () -> Void
    var body: some View {
        HStack(spacing: 8) {
            Button("취소", action: onCancel).font(pf(14)).foregroundStyle(C.dim).padding(12)
            Button(action: onOk) {
                Text(busy ? "보내는 중…" : okLabel).font(pf(14.5, .bold)).foregroundStyle(enabled && !busy ? C.onAccent : C.dim)
                    .frame(maxWidth: .infinity).padding(13).background(enabled && !busy ? okColor : C.panel2, in: RoundedRectangle(cornerRadius: 12))
            }.disabled(!enabled || busy)
        }
    }
}

struct NewWsSheet: View {
    let tree: TreeState
    let windowId: String?
    let groupId: String?
    let busy: Bool
    let msg: String?
    let onDismiss: () -> Void
    let onCreate: (String, String?, String?, String?, String?) -> Void
    @State private var name = ""
    @State private var cwd = "~"
    @State private var win: String? = nil
    @State private var grp: String? = nil
    @StateObject private var cmd = SnippetFieldState()
    var body: some View {
        let cwds: [String] = {
            var cnt: [String: Int] = [:]
            for w in tree.windows { for x in w.workspaces { if let c = x.cwd, shortPath(c) != "~" { cnt[c, default: 0] += 1 } } }
            return Array(cnt.sorted { $0.value > $1.value }.map(\.key).prefix(8))
        }()
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text("새 워크스페이스").font(pf(16, .bold)).foregroundStyle(C.text)
                Note("이름")
                PlainField(text: $name, hint: "예: 수금 API S5 재안내")
                Note("폴더(cwd)")
                PlainField(text: $cwd, hint: "~ 또는 절대경로")
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(["~"] + cwds.map { shortPath($0) }, id: \.self) { c in PickChip(label: String(c.suffix(40)), on: cwd == c) { cwd = c } }
                    }
                }
                Note("시작 명령 — 비우면 빈 셸. 스니펫 그대로 됩니다(;cc → claude --dangerously-skip-permissions)")
                SnippetBar(st: cmd)
                SnippetField(st: cmd, hint: "예: claude", singleLine: true, mono: true)
                Note("창")
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(tree.windows) { w in PickChip(label: w.label + (w.active ? " ·활성" : ""), on: win == w.id) { win = w.id; grp = nil } }
                    }
                }
                let groups = tree.windows.first { $0.id == win }?.groups ?? []
                if !groups.isEmpty {
                    Note("그룹")
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            PickChip(label: "없음", on: grp == nil) { grp = nil }
                            ForEach(groups, id: \.id) { g in PickChip(label: g.name, on: grp == g.id) { grp = g.id } }
                        }
                    }
                }
                if let msg { Note(msg, color: C.red) }
                OkButtons(okLabel: "만들기", enabled: !name.trimmingCharacters(in: .whitespaces).isEmpty && sendOpen(tree.sendMode), busy: busy,
                          onCancel: onDismiss) {
                    let c = cwd.trimmingCharacters(in: .whitespaces)
                    let cc: String? = (c == "~" || c.isEmpty) ? nil : c   // «~» 는 에이전트가 그 맥의 홈으로 푼다(expanduser)
                    let command = cmd.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    onCreate(name.trimmingCharacters(in: .whitespaces), cc, command.isEmpty ? nil : command, win, grp)
                }
                if !sendOpen(tree.sendMode) { Note(sendClosedReason(tree.sendMode)) }
            }.padding(18)
        }
        .background(C.raised)
        .onAppear {
            win = windowId ?? tree.windows.first { $0.active }?.id ?? tree.windows.first?.id
            grp = groupId
        }
    }
}

struct WsMenuSheet: View {
    let ws: Ws
    let sendMode: String?
    let busy: Bool
    let msg: String?
    let onDismiss: () -> Void
    let onRename: (String) -> Void
    let onClose: (Int) -> Void
    @State private var title = ""
    @State private var confirmClose = false
    var body: some View {
        let claude = ws.tabs.filter(\.isClaude).count
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text(ws.title).font(pf(16, .bold)).foregroundStyle(C.text)
                if let c = ws.cwd { Note(shortPath(c)) }
                Note("이름 바꾸기")
                PlainField(text: $title, hint: "새 이름")
                OkButtons(okLabel: "이름 바꾸기", enabled: sendOpen(sendMode) && !title.trimmingCharacters(in: .whitespaces).isEmpty && title != ws.title,
                          busy: busy, onCancel: onDismiss) { onRename(title.trimmingCharacters(in: .whitespaces)) }
                C.panel2.frame(height: 1)
                if ws.isAnchor { Note("그룹 머리(앵커) 워크스페이스라 닫을 수 없습니다") }
                else if !confirmClose {
                    Button("워크스페이스 닫기…") { confirmClose = true }.font(pf(14)).foregroundStyle(C.red).padding(.vertical, 8)
                        .disabled(!sendOpen(sendMode))
                } else {
                    Text(claude > 0 ? "claude 탭 \(claude)개가 함께 종료됩니다. 되돌릴 수 없습니다." : "탭 \(ws.tabs.count)개가 닫힙니다. 되돌릴 수 없습니다.")
                        .font(pf(13.5, .semibold)).foregroundStyle(C.red)
                    ForEach(ws.tabs, id: \.surfaceId) { t in
                        Note("· " + (t.claudeTitle ?? t.title) + (t.isClaude ? " (claude \(t.statusLabel ?? ""))" : ""))
                    }
                    OkButtons(okLabel: "정말 닫기", okColor: C.red, enabled: true, busy: busy, onCancel: { confirmClose = false }) { onClose(claude) }
                }
                if let msg { Note(msg, color: C.red) }
                if !sendOpen(sendMode) { Note(sendClosedReason(sendMode)) }
            }.padding(18)
        }
        .background(C.raised)
        .onAppear { title = ws.title }
    }
}
