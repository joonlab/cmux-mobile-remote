import SwiftUI

/*
 * 넓은 창(iPad) 레이아웃 — 안드로이드 폴드 펼침 화면을 그대로 옮긴 것.
 *   MainActivity.kt App() 의 BoxWithConstraints(wide) → RootView 의 GeometryReader
 *   FlexSplit.kt(목록 | 바 | 대화, 끌어서 비율·왼쪽 끝 접기·오른쪽 끝 전체 화면) → FlexSplit
 *   Board.kt(전체 화면 창별 보드, 창 하나 = 세로 한 열, 가로 자세 3열·세로 자세 2열) → BoardScreen
 * 분기는 기기 종류가 아니라 실제 창 폭으로 한다(Stage Manager·Split View 로 iPad 창도 좁아진다).
 */

/** 넓은 창 판정 — 가로 크기 등급이 compact 가 아니고, 창 폭 710pt 이상, 높이 480pt 이상(가로로 눕힌 iPhone 은 1단 그대로).
 *  710 = 목록 최소 300 + 바 30 + 대화 최소 380. 이보다 좁은 창에서 2단을 만들면 두 칸 중 하나가 최소 폭 밑으로 내려간다. */
let WIDE_W: CGFloat = 710
let WIDE_MIN_H: CGFloat = 480
/** 대화 본문 글줄 최대 폭 — 목록을 접어 대화가 1300pt 넘게 넓어져도 글줄이 끝까지 늘어나지 않게. */
let READ_W: CGFloat = 820

/** 화면 배치 상태 — 회전·창 크기 변화에도 남아야 하는 것(선택·접힘·비율·전체 화면)을 뷰 밖에 둔다. 단축키 메뉴도 이걸 만진다. */
@MainActor
final class Nav: ObservableObject {
    static let shared = Nav()
    /** 지금 연 탭(폰: 대화 화면, 넓은 창: 오른쪽 칸). 폰에서 탭을 열면 전체 화면을 푼다(안드로이드 LaunchedEffect(sel)). */
    @Published var sel: Sel? = nil { didSet { if sel != nil && listFull { listFull = false } } }
    @Published var wide = false
    @Published var listFull = UserDefaults.standard.bool(forKey: "ui.listFull") { didSet { UserDefaults.standard.set(listFull, forKey: "ui.listFull") } }
    @Published var folded = UserDefaults.standard.bool(forKey: "ui.listFolded") { didSet { UserDefaults.standard.set(folded, forKey: "ui.listFolded") } }
    @Published var ratio: Double = {
        let r = UserDefaults.standard.double(forKey: "ui.listR")
        return r == 0 ? 0.42 : r
    }() { didSet { UserDefaults.standard.set(ratio, forKey: "ui.listR") } }
    /** 끄는 중의 목록 폭(pt). nil 이면 안 끄는 중. */
    @Published var dragW: CGFloat? = nil
    @Published var settings = false
    /** ⌘F — 값이 바뀌면 검색칸이 포커스를 가져간다. */
    @Published var searchFocus = 0

    init() {
        #if DEBUG
        let a = ProcessInfo.processInfo.arguments
        if a.contains("-qaFull") { listFull = true }
        if a.contains("-qaFold") { folded = true; listFull = false }
        if a.contains("-qaSplit") { folded = false; listFull = false }
        // `-qaListY <pt>` — 목록을 그 높이만큼 내린 채로 시작(창 폭 전환 때 목록 자리가 남는지 확인)
        if let y = qaArg("-qaListY") { ScrollMemo.y["list"] = y }
        #endif
    }

    func toggleFold() { if listFull { listFull = false } else { folded.toggle() } }
    func toggleFull() { listFull.toggle(); if listFull { folded = false } }

    /** ⌘J — 나를 기다리는 탭을 차례로 연다(폰에서 연다 = 읽기만, 맥 화면은 안 건드린다). */
    func nextWaiting() {
        let f = ListFilter.shared
        let states = f.states(Store.shared.states)
        let waiting = f.shown().flatMap { m -> [Tab] in
            guard let st = states[m.key], st.error == nil else { return [] }
            return st.tabs.filter { st.blocked.contains($0.status) }
        }.sorted { ($0.lastActivity ?? 0) > ($1.lastActivity ?? 0) }
        guard !waiting.isEmpty else { Store.shared.showToast("나를 기다리는 탭이 없습니다"); return }
        let i = waiting.firstIndex { $0.surfaceId == sel?.surfaceId && $0.machine.key == sel?.machineKey }
        let t = waiting[i.map { ($0 + 1) % waiting.count } ?? 0]
        sel = Sel(machineKey: t.machine.key, surfaceId: t.surfaceId)
    }
}

/** 입력 중인 글 — 회전·창 크기 변화·시트 전환으로 입력창이 새로 만들어져도 남게(탭별, 앱이 떠 있는 동안). */
@MainActor
enum TextDrafts {
    static var v: [String: String] = [:]
    static var qaUsed = false
}

/**
 * 스크롤 위치·대화 내용 — 1단(NavigationStack) ↔ 2단(FlexSplit)은 뷰 트리가 달라 화면이 새로 만들어진다.
 * 그때 목록은 맨 위로, 대화는 맨 아래로 돌아가지 않게 여기 적어 두고 새 화면이 이어받는다(앱이 떠 있는 동안).
 */
@MainActor
enum ScrollMemo {
    /** 목록 스크롤 — 내용 위끝에서 잰 y(pt). */
    static var y: [String: CGFloat] = [:]
    struct Chat {
        var items: [Item]
        var before: Int?
        /** 맨 위에 보이던 줄 id. follow 면 무시(맨 아래로). */
        var anchor: String?
        var follow: Bool
        var screenMode: Bool
    }
    static var chat: [String: Chat] = [:]
}

/** 목록 스크롤 위치를 ScrollMemo.y[key] 에 적고, 새로 만들어지면 그 자리로(iOS 18 이상 — 17 은 위치를 못 읽어 그대로 맨 위). */
struct KeepScroll: ViewModifier {
    let key: String
    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) { content.modifier(KeepScroll18(key: key)) } else { content }
    }
}

@available(iOS 18.0, *)
private struct KeepScroll18: ViewModifier {
    let key: String
    @State private var pos = ScrollPosition(edge: .top)
    /** 되돌릴 y — 목록 내용이 그만큼 길어지면(데이터가 늦게 와도) 그때 옮긴다. */
    @State private var pending: CGFloat? = nil
    /** 되돌리기 전에 처음 0 이 적혀 저장값을 지우지 않게. */
    @State private var ready = false
    func body(content: Content) -> some View {
        content
            .scrollPosition($pos)
            .onScrollGeometryChange(for: [CGFloat].self, of: { g in
                [g.contentOffset.y + g.contentInsets.top, g.contentSize.height - g.containerSize.height + g.contentInsets.top + g.contentInsets.bottom]
            }) { _, v in
                if let p = pending {
                    guard v[1] >= p - 1 else { return }
                    pending = nil
                    pos.scrollTo(y: p)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { ready = true }
                } else if ready { ScrollMemo.y[key] = max(0, v[0]) }
            }
            .onAppear {
                guard let y = ScrollMemo.y[key], y > 1 else { ready = true; return }
                pending = y
                // 3초 안에 그만큼 안 길어지면(목록이 줄었으면) 포기하고 지금 자리부터 적는다
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) { if pending != nil { pending = nil; ready = true } }
            }
    }
}

// MARK: - 목록 | 바 | 대화 (FlexSplit.kt)

private let FOLD_W: CGFloat = 180      // 놓을 때 목록이 이보다 좁으면 접기
private let FULL_W: CGFloat = 220      // 놓을 때 대화 칸이 이보다 좁으면 목록 전체 화면
private let MIN_LIST: CGFloat = 300
private let MIN_REST: CGFloat = 380
private let RAIL: CGFloat = 30

private enum Zone { case fold, split, full }

private func zoneOf(_ w: CGFloat, _ avail: CGFloat) -> Zone {
    if w < FOLD_W { return .fold }
    if avail - w < FULL_W { return .full }
    return .split
}

struct FlexSplit<Pane: View, Rest: View>: View {
    @ObservedObject var nav: Nav
    let total: CGFloat
    let blocked: Int
    @ViewBuilder let pane: () -> Pane
    @ViewBuilder let rest: () -> Rest
    @State private var dragStart: CGFloat? = nil
    /** 끄는 중 마지막 구역 — 구역이 바뀔 때만 햅틱(안드로이드 z != last). 끌기 시작·놓기에는 울리지 않는다. */
    @State private var lastZone: Zone? = nil
    @State private var hapticTick = 0

    var body: some View {
        let avail = total - RAIL
        let settled: CGFloat = nav.listFull ? avail : nav.folded ? 0
            : min(max(nav.ratio * avail, MIN_LIST), max(MIN_LIST, avail - MIN_REST))
        let w = min(max(nav.dragW ?? settled, 0), avail)
        let dragging = nav.dragW != nil
        let zone: Zone = dragging ? zoneOf(w, avail) : nav.listFull ? .full : nav.folded ? .fold : .split
        HStack(spacing: 0) {
            if w > 1 {
                ZStack {
                    pane()
                    if dragging && zone == .fold { DropHint(text: "놓으면 목록을 접습니다") }
                }.frame(width: w).clipped()
            }
            rail(avail: avail, settled: settled, zone: zone, dragging: dragging)
            if avail - w > 1 {
                ZStack {
                    if dragging && zone == .full { DropHint(text: "놓으면 목록 전체 화면") }
                    else { rest() }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .sensoryFeedback(.selection, trigger: hapticTick)
    }

    private func rail(avail: CGFloat, settled: CGFloat, zone: Zone, dragging: Bool) -> some View {
        VStack(spacing: 0) {
            Spacer().frame(height: 14)
            Text(zone == .fold ? "›" : zone == .full ? "‹" : "‹›").font(.system(size: 18, weight: .bold)).foregroundStyle(C.accent)
            if zone == .fold && !dragging && blocked > 0 {
                Spacer().frame(height: 14)
                Lic(name: "lock-keyhole", color: C.amber, size: 15)
                Text("\(blocked)").font(pf(12, .bold)).foregroundStyle(C.amber)
            }
            Spacer()
            VStack(spacing: 4) {
                ForEach(0..<5, id: \.self) { _ in Circle().fill(dragging ? C.accent : C.dim.opacity(0.5)).frame(width: 4, height: 4) }
            }
            if dragging, let d = nav.dragW {
                Text("\(Int(d / avail * 100))%").font(pf(10)).foregroundStyle(C.accent).padding(.top, 6)
            }
            Spacer()
        }
        .frame(width: RAIL).frame(maxHeight: .infinity)
        .background(dragging ? C.accentTint : C.panel)
        .contentShape(Rectangle())
        .hoverEffect(.highlight)
        .onTapGesture { nav.toggleFold() }
        .gesture(DragGesture(minimumDistance: 3, coordinateSpace: .global)
            .onChanged { g in
                if dragStart == nil { dragStart = settled }
                let x = min(max(dragStart! + g.translation.width, 0), avail)
                nav.dragW = x
                let z = zoneOf(x, avail)
                if let lz = lastZone, lz != z { hapticTick += 1 }
                lastZone = z
            }
            .onEnded { _ in
                let x = nav.dragW ?? settled
                nav.dragW = nil; dragStart = nil; lastZone = nil
                switch zoneOf(x, avail) {
                case .fold: nav.folded = true; nav.listFull = false
                case .full: nav.folded = false; nav.listFull = true
                case .split:
                    nav.folded = false
                    nav.ratio = Double(min(max(min(max(x, MIN_LIST), avail - MIN_REST) / avail, 0.1), 0.9))
                    nav.listFull = false
                }
            })
        .accessibilityLabel("목록 폭 조절 바 — 누르면 목록 접기·펼치기")
    }
}

private struct DropHint: View {
    let text: String
    var body: some View {
        Text(text).font(pf(14, .semibold)).foregroundStyle(C.onAccent).multilineTextAlignment(.center)
            .padding(.horizontal, 14).padding(.vertical, 10).background(C.accent, in: RoundedRectangle(cornerRadius: 12)).padding(12)
    }
}

/** 오른쪽 칸이 비었을 때. */
struct EmptyDetail: View {
    @ObservedObject var nav: Nav
    var body: some View {
        VStack(spacing: 10) {
            Text(nav.folded ? "› 를 누르거나 바를 오른쪽으로 끌어 목록을 펼치세요" : "왼쪽에서 탭을 고르세요")
                .font(pf(14)).foregroundStyle(C.dim)
            Text("⌘J 나를 기다리는 탭 · ⌘F 검색 · ⌘\\ 목록 접기 · ⌘⇧B 전체 화면").font(pf(12)).foregroundStyle(C.dim.opacity(0.8))
        }.frame(maxWidth: .infinity, maxHeight: .infinity).background(C.bg)
    }
}

// MARK: - 전체 화면 보드 (Board.kt)

private struct BoardCol: Identifiable {
    let m: Machine
    let w: Win?          // 상태별 보드는 맥 하나 = 한 열(창 없음)
    var id: String { "bc-\(m.key)-\(w?.id ?? "machine")" }
}

/**
 * 창별이면 창 하나 = 세로 한 열(열마다 따로 위아래 스크롤), 상태별이면 맥 하나 = 한 열.
 * 한 화면에 가로 자세 3열 · 세로 자세 2열, 옆으로 밀면 열 단위로 맞춰 넘어온다.
 * «나를 기다림»은 보드 위 가로 줄로 남긴다.
 */
struct BoardScreen: View {
    @ObservedObject var store: Store
    @ObservedObject var filter = ListFilter.shared
    @ObservedObject var nav = Nav.shared
    let onPick: (Sel) -> Void
    let onLongPick: (Sel) -> Void
    let onAction: (TreeAction) -> Void
    @State private var showIdle: [String: Bool] = [:]

    var body: some View {
        let states = filter.states(store.states)
        let trees = filter.trees(store.trees, store.states)
        let sel = store.deskMode ? store.focused : nav.sel
        GeometryReader { g in
            let cols: CGFloat = g.size.width > g.size.height ? 3 : 2
            let gutter: CGFloat = 8
            let colW = max(260, (g.size.width - gutter * (cols + 1)) / cols)
            VStack(alignment: .leading, spacing: 0) {
                TopBar(states: states, onSettings: { nav.settings = true })
                FilterBar()
                StatsRow(states: states, store: store)
                WatchErrors()
                if store.deskMode { DeskNote() }
                let waiting = filter.shown().flatMap { m -> [Tab] in
                    guard let st = states[m.key], st.error == nil else { return [] }
                    return st.tabs.filter { st.blocked.contains($0.status) }
                }.sorted { ($0.lastActivity ?? 0) > ($1.lastActivity ?? 0) }
                if !waiting.isEmpty {
                    HStack(spacing: 6) {
                        Lic(name: "lock-keyhole", color: C.amber, size: 15)
                        Text("나를 기다림").font(pf(13.5, .bold)).foregroundStyle(C.amberText)
                        Text("\(waiting.count)개").font(pf(12)).foregroundStyle(C.amberText)
                    }.padding(.leading, 16).padding(.top, 10)
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(alignment: .top, spacing: 0) {
                            ForEach(waiting) { t in
                                TabCardButton(t: t, sel: sel, showMachine: true, onPick: onPick, onLongPick: onLongPick)
                                    .frame(width: colW + gutter)
                                    .id(t.cellId("wait"))
                            }
                        }.padding(.horizontal, gutter / 2)
                    }.fixedSize(horizontal: false, vertical: true)
                }
                if store.mode == "window" {
                    let wins = sortWindows(filter.shown().flatMap { m in (trees[m.key]?.windows ?? []).map { BoardCol(m: m, w: $0) } }) { $0.w! }
                    if wins.isEmpty {
                        Text("창 목록을 불러오는 중…").font(pf(13)).foregroundStyle(C.dim).padding(16)
                        Spacer(minLength: 0)
                    } else {
                        columns(wins, colW: colW, gutter: gutter) { c in
                            colHead(c.m, states[c.m.key])
                            WinPanel(m: c.m, w: c.w!, sel: sel, act: onAction)
                        }
                    }
                } else {
                    // 상태별 열은 진행 중·방금 끝남을 빼고 보여 준다(목록과 같다) → 보드 위 가로 줄로
                    let now = Date().timeIntervalSince1970
                    let live = filter.shown().flatMap { m -> [Tab] in
                        guard let st = states[m.key], st.error == nil else { return [] }
                        return st.tabs.filter { isLive($0, now) }
                    }.sorted { a, b in liveRank(a) != liveRank(b) ? liveRank(a) < liveRank(b) : (a.lastActivity ?? 0) > (b.lastActivity ?? 0) }
                    if !live.isEmpty {
                        HStack(spacing: 6) {
                            StatusIcon(s: "running", size: 14)
                            Text("진행 중 · 방금 끝남").font(pf(13.5, .bold)).foregroundStyle(C.text)
                            Text("\(live.count)개").font(pf(12)).foregroundStyle(C.dim)
                        }.padding(.leading, 16).padding(.top, 10)
                        ScrollView(.horizontal, showsIndicators: false) {
                            LazyHStack(alignment: .top, spacing: 0) {
                                ForEach(live) { t in
                                    TabCardButton(t: t, sel: sel, showMachine: true, justDone: t.status == "waiting", onPick: onPick, onLongPick: onLongPick)
                                        .frame(width: colW + gutter)
                                        .id(t.cellId("live"))
                                }
                            }.padding(.horizontal, gutter / 2)
                        }.fixedSize(horizontal: false, vertical: true)
                    }
                    columns(filter.shown().map { BoardCol(m: $0, w: nil) }, colW: colW, gutter: gutter) { c in
                        StatusSection(m: c.m, st: states[c.m.key], sel: sel,
                                      showIdle: Binding(get: { showIdle[c.m.key] ?? false }, set: { showIdle[c.m.key] = $0 }),
                                      onPick: onPick, onLongPick: onLongPick)
                    }
                }
            }
        }
        .background(C.bg)
    }

    private func columns<V: View>(_ list: [BoardCol], colW: CGFloat, gutter: CGFloat, @ViewBuilder _ body: @escaping (BoardCol) -> V) -> some View {
        ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: gutter) {
                ForEach(list) { c in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            body(c)
                            Spacer().frame(height: 40)
                        }
                    }
                    .frame(width: colW)
                    .background(C.panel.opacity(0.35), in: RoundedRectangle(cornerRadius: 12))
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.viewAligned)
        .contentMargins(.horizontal, gutter, for: .scrollContent)
        .padding(.top, 8)
    }

    /** 세 맥 모두 «창 1»이 있다 → 열 머리에 맥 이름. */
    private func colHead(_ m: Machine, _ st: MachineState?) -> some View {
        HStack(spacing: 6) {
            Lic(name: m.key == "home" ? "house" : "app-window", color: C.dim, size: 13)
            Text(m.label).font(pf(12.5, .semibold)).foregroundStyle(C.dim)
            if st?.error != nil {
                Text("연결 끊김 — 직전 상태").font(pf(11.5)).foregroundStyle(C.red).padding(.horizontal, 5)
                    .pill(C.red.opacity(0.08), C.red.opacity(0.3), r: 5)
            }
        }.padding(.leading, 14).padding(.top, 8).padding(.bottom, 2)
    }
}

// MARK: - 단축키 메뉴(하드웨어 키보드) — iPadOS 메뉴 막대·⌘ 길게 누르기 목록에 뜬다

struct RemoteCommands: Commands {
    @ObservedObject var nav = Nav.shared
    @ObservedObject var store = Store.shared
    @ObservedObject var filter = ListFilter.shared
    @ObservedObject var ts = TextScale.shared

    var body: some Commands {
        CommandMenu("관제실") {
            Button("검색") { nav.searchFocus += 1 }.keyboardShortcut("f")
            Button("나를 기다리는 다음 탭 열기") { nav.nextWaiting() }.keyboardShortcut("j")
            Button("대화 닫기") { nav.sel = nil }.keyboardShortcut("[").disabled(nav.sel == nil)
            Divider()
            Button(nav.folded ? "목록 펼치기" : "목록 접기") { nav.toggleFold() }.keyboardShortcut("\\").disabled(!nav.wide)
            Button(nav.listFull ? "전체 화면 풀기" : "목록 전체 화면(보드)") { nav.toggleFull() }
                .keyboardShortcut("b", modifiers: [.command, .shift]).disabled(!nav.wide)
            Button(store.mode == "window" ? "상태별 보기로" : "창별 보기로") { store.mode = store.mode == "window" ? "status" : "window" }
                .keyboardShortcut("v", modifiers: [.command, .shift])
            Button("창 목록 새로고침") { for m in MACHINES { store.refreshTree(m) } }.keyboardShortcut("r")
            Divider()
            Button("보이는 맥: 전체") { filter.machines = "all" }.keyboardShortcut("0")
            ForEach(Array(MACHINES.enumerated()), id: \.offset) { i, m in
                Button("보이는 맥: \(m.label)") { filter.machines = m.key }.keyboardShortcut(KeyEquivalent(Character("\(i + 1)")))
            }
            Divider()
            Button("글자 크게") { ts.set(ts.v + 0.1) }.keyboardShortcut("=")
            Button("글자 작게") { ts.set(ts.v - 0.1) }.keyboardShortcut("-")
            Button("설정") { nav.settings = true }.keyboardShortcut(",")
        }
    }
}

/** 입력창 키 줄의 하드웨어 키 — «⌃⌥ + 그 키»(입력칸의 화살표·Esc·Tab 동작과 안 겹치게). */
func keyRowShortcut(_ k: String) -> KeyboardShortcut? {
    let mod: EventModifiers = [.control, .option]
    switch k {
    case "escape": return KeyboardShortcut(.escape, modifiers: mod)
    case "enter": return KeyboardShortcut(.return, modifiers: mod)
    case "shift+tab": return KeyboardShortcut(.tab, modifiers: mod.union(.shift))
    case "tab": return KeyboardShortcut(.tab, modifiers: mod)
    case "up": return KeyboardShortcut(.upArrow, modifiers: mod)
    case "down": return KeyboardShortcut(.downArrow, modifiers: mod)
    case "ctrl+c": return KeyboardShortcut("c", modifiers: mod)
    default: return nil
    }
}

// MARK: - QA 전용 실행 인자(DEBUG)

#if DEBUG
func qaArg(_ name: String) -> CGFloat? {
    let a = ProcessInfo.processInfo.arguments
    guard let i = a.firstIndex(of: name), i + 1 < a.count, let v = Double(a[i + 1]) else { return nil }
    return CGFloat(v)
}
#endif

/**
 * `-qaWidth <pt> [-qaHeight <pt>]` — 루트 뷰를 그 크기로 그린다(시뮬레이터를 GUI 로 돌리지 않고 가로·좁은 창을 보려고).
 * 화면보다 크면(1366 가로 전체를 세로 iPad 에) 화면에 맞게 줄여 그린다. 700pt 미만이면 가로 크기 등급도 compact 로.
 * 릴리스 빌드에서는 아무것도 하지 않는다.
 */
struct QAFrame<Content: View>: View {
    @ViewBuilder let content: () -> Content
    #if DEBUG
    /** `-qaResize <pt>` — 6초 뒤 폭을 바꾼다(창 크기 변화 때 선택·입력 중 글이 남는지 확인). */
    @State private var resized: CGFloat? = nil
    #endif
    var body: some View {
        #if DEBUG
        if let w = resized ?? qaArg("-qaWidth") {
            GeometryReader { g in
                let h = qaArg("-qaHeight") ?? g.size.height
                let s = min(1, g.size.width / w, g.size.height / h)
                content()
                    .environment(\.horizontalSizeClass, w < WIDE_W ? .compact : .regular)
                    .frame(width: w, height: h)
                    .overlay(Rectangle().stroke(Color.red.opacity(0.6), lineWidth: 1 / s))
                    .scaleEffect(s, anchor: .topLeading)
                    .frame(width: g.size.width, height: g.size.height, alignment: .topLeading)
            }
            .background(Color.gray.opacity(0.25))
            .task {
                guard let r = qaArg("-qaResize") else { return }
                try? await Task.sleep(for: .seconds(6))
                resized = r
            }
        } else { content() }
        #else
        content()
        #endif
    }
}
