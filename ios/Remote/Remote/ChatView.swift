import SwiftUI

/** 화면에 그릴 줄. 이어진 도구 호출들은 한 줄로 접는다. */
enum Row2: Identifiable {
    case one(Item, String)
    case tools([Item], String)
    var id: String { switch self { case .one(_, let k), .tools(_, let k): return k } }
}

func group(_ items: [Item]) -> [Row2] {
    var out: [Row2] = []
    var run: [Item] = []
    var seen = Set<String>()
    func key(_ base: String) -> String {
        var k = base, n = 1
        while seen.contains(k) { n += 1; k = "\(base)#\(n)" }
        seen.insert(k); return k
    }
    for it in items {
        if it.kind == "tool" { run.append(it); continue }
        if !run.isEmpty { out.append(.tools(run, key("t" + run[0].id))); run = [] }
        out.append(.one(it, key(it.id)))
    }
    if !run.isEmpty { out.append(.tools(run, key("t" + run[0].id))) }
    return out
}

/** 글자 배율을 거는 읽는 영역 — 두 손가락 핀치 + 가운데 «글자 120%» 배지. */
struct ScaledArea<Content: View>: View {
    @ObservedObject var ts = TextScale.shared
    @State private var start: Double? = nil
    @ViewBuilder let content: () -> Content
    var body: some View {
        ZStack {
            content().environment(\.textScale, ts.v)
            if ts.pinching {
                Text("글자 \(ts.pct)%").font(pf(14, .semibold)).foregroundStyle(C.onAccent)
                    .padding(.horizontal, 16).padding(.vertical, 9).background(C.accent.opacity(0.92), in: RoundedRectangle(cornerRadius: 18))
            }
        }
        .simultaneousGesture(MagnifyGesture()
            .onChanged { g in
                if start == nil { start = ts.v }
                ts.pinching = true
                ts.v = min(max(start! * g.magnification, TextScale.MIN), TextScale.MAX)
            }
            .onEnded { _ in
                ts.set(ts.v); start = nil
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { ts.pinching = false }
            })
    }
}

/** 머리의 «가» 버튼 → 가− · 110% · 가+ · 기본. 누를 때마다 10%. */
struct TextSizeButton: View {
    @ObservedObject var ts = TextScale.shared
    @State private var open = false
    var body: some View {
        Button { open = true } label: {
            Text("가").font(pf(15, .bold)).foregroundStyle(C.text).frame(width: 36, height: 34)
                .background(ts.v != 1 ? C.accentTint : C.bg, in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(C.border, lineWidth: 1))
        }
        .popover(isPresented: $open) {
            VStack(spacing: 8) {
                HStack(spacing: 6) {
                    step("가", 13, ts.v > TextScale.MIN + 0.001) { ts.set(ts.v - 0.1) }
                    Text("\(ts.pct)%").font(pf(15, .semibold)).foregroundStyle(C.text).frame(width: 58)
                    step("가", 20, ts.v < TextScale.MAX - 0.001) { ts.set(ts.v + 0.1) }
                    Button("기본") { ts.set(1) }.font(pf(13)).foregroundStyle(ts.v != 1 ? C.accent : C.dim).padding(10).disabled(ts.v == 1)
                }
                Text("대화 영역에서 두 손가락으로 벌리거나 오므려도 됩니다").font(pf(11.5)).foregroundStyle(C.dim)
            }.padding(12).presentationCompactAdaptation(.popover)
        }
    }
    private func step(_ l: String, _ size: CGFloat, _ en: Bool, _ a: @escaping () -> Void) -> some View {
        Button(action: a) {
            Text(l).font(pf(size, .bold)).foregroundStyle(en ? C.text : C.dim).frame(width: 48, height: 48)
                .pill(en ? C.panel2 : C.panel, C.border, r: 12)
        }.disabled(!en)
    }
}

struct HeadButton: View {
    let label: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(label).font(pf(13)).foregroundStyle(C.text).padding(.horizontal, 9).padding(.vertical, 8).pill(.clear, C.border, r: 10)
        }.hoverEffect(.highlight)
    }
}

/** 스크롤 안에서 반 이상 보이는 첫 줄의 id 를 알려 준다(scrollTargetLayout 안의 String id). */
struct TopVisible: ViewModifier {
    let onChange: (String?) -> Void
    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.onScrollTargetVisibilityChange(idType: String.self, threshold: 0.5) { ids in onChange(ids.first) }
        } else { content }
    }
}

struct ChatScreen: View {
    let m: Machine
    let surfaceId: String
    @ObservedObject var store: Store
    var showBack = true            // 넓은 창 오른쪽 칸에서는 뒤로 대신 ⌘[ (안드로이드 showBack = false)
    let onBack: () -> Void

    @State private var items: [Item] = []
    @State private var before: Int? = nil
    @State private var err: String? = nil
    @State private var loadingOlder = false
    @State private var olderFailed = false
    @State private var screenMode = false
    @State private var workOpen = false
    @State private var prompt: Prompt? = nil
    @State private var follow = true
    @State private var unseen = 0
    @State private var landed = false
    @State private var loaded = false
    @State private var lastDrag = Date.distantPast
    @State private var busy = false
    @State private var actMsg: String? = nil
    @State private var scrollReq = 0
    @State private var keepTop: String? = nil
    @State private var topSeen = false
    /** 맨 위에 보이는 줄 id — 1단 ↔ 2단 전환 뒤 그 줄부터 다시 보이게 ScrollMemo 에 적는다. */
    @State private var posId: String? = nil
    /** ScrollMemo 에서 읽던 자리를 이어받았으면 첫 폴링에서 맨 아래로 내리지 않는다. */
    @State private var restored = false

    private var memoKey: String { "\(m.key)-\(surfaceId)" }

    var tab: Tab? { store.states[m.key]?.tabs.first { $0.surfaceId == surfaceId } }
    var sendMode: String? { store.states[m.key]?.sendMode }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider1()
            ScaledArea {
                VStack(spacing: 0) {
                    if let err { Note("대화를 못 읽었습니다: \(err)", color: C.red).padding(12) }
                    if screenMode { ScreenLogView(m: m, surfaceId: surfaceId, active: store.active) }
                    else { chatList }
                    bottom
                }
            }
        }
        .background(C.bg)
        .toolbar(.hidden, for: .navigationBar)
        .sheet(isPresented: $workOpen) { WorkView(m: m, surfaceId: surfaceId, cwd: tab?.cwd) }
        .onAppear {
            // 창 폭이 바뀌어 1단 ↔ 2단으로 다시 만들어졌으면 받아 둔 대화·읽던 자리·화면 보기를 이어받는다
            if let c = ScrollMemo.chat[memoKey], items.isEmpty {
                items = c.items; before = c.before; loaded = true; screenMode = c.screenMode
                follow = c.follow || c.anchor == nil
                restored = true
                // 읽던 자리로 옮긴 다음에 landed — 먼저 켜면 맨 위가 잠깐 보이는 것만으로 이전 대화를 불러 자리가 바뀐다
                if follow { scrollReq += 1 } else { keepTop = c.anchor }
            }
            // 개발·QA 전용 실행 인자 — 누르지 않고 화면을 확인할 때(읽기 화면만)
            let a = ProcessInfo.processInfo.arguments
            if a.contains("-qaScreen") { screenMode = true }
            if a.contains("-qaWork") { DispatchQueue.main.asyncAfter(deadline: .now() + 2) { workOpen = true } }
        }
        .onChange(of: screenMode) { memo() }
        .onChange(of: follow) { memo() }
        .onChange(of: posId) { memo() }
        .task(id: "\(surfaceId)-\(store.active)") { await pollMessages() }
        .task(id: "p\(surfaceId)-\(store.active)") { await pollPrompt() }
    }

    private var header: some View {
        HStack(spacing: 6) {
            if showBack {
                Button(action: onBack) { Image(systemName: "chevron.left").font(.system(size: 20, weight: .semibold)).foregroundStyle(C.text).padding(.horizontal, 10).padding(.vertical, 6) }
                    .hoverEffect(.highlight)
            } else { Spacer().frame(width: 10) }
            VStack(alignment: .leading, spacing: 1) {
                Text(tab?.title ?? "(목록에서 사라짐)").font(pf(15, .semibold)).foregroundStyle(C.text).lineLimit(1)
                Text([tab?.statusLabel ?? "상태 모름", m.label, tab.map { "\($0.windowLabel) › \($0.workspaceTitle)" }].compactMap { $0 }.joined(separator: " · "))
                    .font(pf(12)).foregroundStyle(statusColor(tab?.status ?? "unknown")).lineLimit(1)
            }
            Spacer(minLength: 4)
            if let sid = tab?.sessionId, Links.historyInstalled, let u = Links.historyURL(sid) {
                HeadButton(label: "전체 기록") { UIApplication.shared.open(u) }
            }
            HeadButton(label: "작업") { workOpen = true }.keyboardShortcut("g", modifiers: [.command, .shift])
            TextSizeButton()
            HeadButton(label: screenMode ? "대화" : "화면") { screenMode.toggle() }.keyboardShortcut("s", modifiers: [.command, .shift])
        }.padding(.trailing, 8).padding(.vertical, 6)
        // 넓은 창 — 머리도 본문·입력칸과 같은 READ_W 기둥에 맞춘다(제목은 본문 왼쪽 끝, 버튼은 본문 오른쪽 끝)
        .frame(maxWidth: READ_W).frame(maxWidth: .infinity)
    }

    private var chatList: some View {
        let rows = group(items)
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    Group {
                        if before == nil && !items.isEmpty { Text("대화의 처음입니다").font(pf(12)).foregroundStyle(C.dim) }
                        else if before == nil && err == nil && loaded {
                            Text("새 세션입니다 — 첫 메시지를 보내면 대화가 여기에 보입니다").font(pf(12.5)).foregroundStyle(C.dim).padding(.top, 24)
                        } else if before != nil {
                            Button(loadingOlder ? "불러오는 중…" : "이전 대화 불러오기") { olderFailed = false; loadOlder(proxy, rows) }
                                .font(pf(12)).foregroundStyle(C.dim).padding(.horizontal, 14).padding(.vertical, 7)
                                .overlay(Capsule().stroke(C.border, lineWidth: 1)).disabled(loadingOlder)
                        } else if !loaded { Text("불러오는 중…").font(pf(12)).foregroundStyle(C.dim) }
                    }
                    .frame(maxWidth: .infinity).padding(.top, 10).id("top")
                    .onAppear {
                        // 처음 열 때 머리가 잠깐 보이는 것만으로 부르지 않는다 — 맨 아래에 내려앉은 뒤부터
                        topSeen = true
                        if landed && !olderFailed && before != nil { loadOlder(proxy, rows) }
                    }
                    .onDisappear { topSeen = false }
                    ForEach(rows) { r in ChatRow(r: r).id(r.id) }
                    Color.clear.frame(height: 8).id("bottom")
                        // 읽던 자리를 이어받는 중엔 무시 — 지연 스택은 화면 밖 끝줄도 미리 그려 onAppear 가 온다
                        .onAppear { if landed || !restored { follow = true; unseen = 0 } }
                        .onDisappear { if Date().timeIntervalSince(lastDrag) < 2 { follow = false } }
                }
                .scrollTargetLayout()
                // 넓은 창 — 본문 글줄은 READ_W 까지만, 가운데에
                .frame(maxWidth: READ_W).frame(maxWidth: .infinity)
            }
            // 맨 위에 반 이상 보이는 줄 — 손으로 밀든 scrollTo 로 옮기든 잡힌다(iOS 18+, 17 은 위치를 못 남기고 맨 아래로)
            .modifier(TopVisible { posId = $0 })
            .scrollDismissesKeyboard(.interactively)
            .simultaneousGesture(DragGesture(minimumDistance: 8).onChanged { _ in lastDrag = Date() })
            .overlay(alignment: .bottom) {
                if !follow && unseen > 0 {
                    Button { follow = true; unseen = 0; withAnimation { proxy.scrollTo("bottom", anchor: .bottom) } } label: {
                        Text("새 메시지 \(unseen) ↓").font(pf(13, .semibold)).foregroundStyle(C.onAccent)
                            .padding(.horizontal, 14).padding(.vertical, 7).background(C.accent, in: Capsule())
                    }.padding(.bottom, 6)
                }
            }
            .onChange(of: scrollReq) {
                DispatchQueue.main.async { proxy.scrollTo("bottom", anchor: .bottom); landed = true }
            }
            // 대화가 한 화면에 다 들어가 머리가 계속 보이면 onAppear 가 다시 안 온다 — 내려앉은 뒤·한 쪽 불러온 뒤에도
            // 머리가 보이는지 다시 보고 이어서 부른다(안드로이드 snapshotFlow firstVisibleItemIndex<=2)
            .onChange(of: landed) {
                autoOlder(proxy)
                #if DEBUG
                // `-qaChatUp` — 내려앉은 뒤 넷째 줄로 올려 «읽는 중» 상태를 만든다(창 폭 전환 QA)
                if landed && !restored && ProcessInfo.processInfo.arguments.contains("-qaChatUp") {
                    let rs = group(items)
                    if rs.count > 4 { DispatchQueue.main.asyncAfter(deadline: .now() + 1) { follow = false; proxy.scrollTo(rs[3].id, anchor: .top) } }
                }
                #endif
            }
            .onChange(of: loadingOlder) { autoOlder(proxy) }
            .onChange(of: keepTop) {
                if let k = keepTop { DispatchQueue.main.async { proxy.scrollTo(k, anchor: .top); keepTop = nil; landed = true } }
            }
        }
    }

    @ViewBuilder private var bottom: some View {
        if let p = prompt {
            switch p.kind {
            case "permission":
                PermissionSheet(p: p, sendMode: sendMode, busy: busy, msg: actMsg) { n in
                    act({ try await Api.answerPermission(m, surfaceId, sig: p.sig, n: n) }) { r in
                        if !r.b("ok") { actMsg = "보냈지만 화면의 요청이 그대로입니다 — 화면 원문을 확인하세요" }
                    }
                }
            case "question":
                // 정본은 transcript 의 답 대기 질문. 없으면(서브에이전트 등) 화면에서 읽은 현재 질문 하나로.
                let pending = items.last { $0.kind == "question" && $0.status == "pending" }
                let norm = { (s: String) in s.replacingOccurrences(of: #"\s+"#, with: "", options: .regularExpression) }
                let specs0 = specsFromTranscript(pending?.questions)
                let specs = specs0.isEmpty || !specs0.contains(where: { norm($0.question).hasPrefix(String(norm(p.question ?? "").prefix(20))) }) ? nil : specs0
                QuestionSheet(specs: specs ?? [specFromScreen(p)], fromScreen: specs == nil, sendMode: sendMode, busy: busy, msg: actMsg,
                              screenQuestions: p.questionCount) { ans in
                    act({ try await Api.answerQuestion(m, surfaceId, sig: p.sig, answers: ans) })
                }
            case "board": BoardSheet(p: p, m: m)
            case "review":
                ReviewSheet(p: p, sendMode: sendMode, busy: busy, msg: actMsg) { n in
                    act({ try await Api.answerReview(m, surfaceId, sig: p.sig, n: n) }) { r in
                        if !r.b("ok") { actMsg = "보냈지만 검토 화면이 그대로입니다 — 화면 원문을 확인하세요" }
                    }
                }
            default: composer
            }
        } else { composer }
    }

    private var composer: some View {
        Composer(sendMode: sendMode, busy: busy, msg: actMsg, draftKey: "c-\(m.key)-\(surfaceId)",
                 upload: { name, url in try await Api.upload(m, surfaceId, name: name, file: url) },
                 onSend: { text, done in act({ try await Api.send(m, surfaceId, text: text) }, done: done) },
                 onKey: { k in act({ try await Api.key(m, surfaceId, key: k) }) })
    }

    private func act(_ block: @escaping () async throws -> J, after: @escaping (J) -> Void = { _ in }, done: @escaping (Bool) -> Void = { _ in }) {
        busy = true; actMsg = nil
        Task {
            var ok = false
            do { after(try await block()); ok = true } catch { actMsg = error.localizedDescription }
            // 답한 뒤에는 바로 화면을 다시 읽어 시트를 닫거나 다음 요청으로 바꾼다
            if let p = try? await Api.prompt(m, surfaceId) { prompt = p } else { prompt = nil }
            busy = false
            done(ok)
        }
    }

    private func pollPrompt() async {
        while store.active && !Task.isCancelled {
            if !busy {
                do {
                    let p = try await Api.prompt(m, surfaceId)
                    if p?.sig != prompt?.sig { actMsg = nil }
                    prompt = p
                } catch {}
            }
            try? await Task.sleep(for: .seconds(3))
        }
    }

    /** 최신 페이지를 4초마다 다시 받아 꼬리만 갈아 끼운다. 이어 붙일 자리를 못 찾으면 통째로(틈을 조용히 메우지 않는다). */
    private func pollMessages() async {
        var first = true
        while store.active && !Task.isCancelled {
            do {
                let p = try await Api.messages(m, surfaceId)
                err = nil
                let old = items
                let at = p.items.first.flatMap { h in old.firstIndex { $0.rid == h.rid && $0.kind == h.kind && h.rid != nil } }
                if old.isEmpty || at == nil { items = p.items; before = p.before }
                else { items = Array(old[..<at!]) + p.items }
                loaded = true
                let grown = group(items).count - group(old).count
                if (first && !restored) || follow { scrollReq += 1; unseen = 0 } else if grown > 0 { unseen += grown }
                first = false
                memo()
            } catch { err = error.localizedDescription }
            try? await Task.sleep(for: .seconds(4))
        }
    }

    private func memo() {
        guard loaded else { return }
        ScrollMemo.chat[memoKey] = .init(items: items, before: before, anchor: posId, follow: follow, screenMode: screenMode)
    }

    private func autoOlder(_ proxy: ScrollViewProxy) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            if topSeen && landed && !loadingOlder && !olderFailed && before != nil { loadOlder(proxy, group(items)) }
        }
    }

    private func loadOlder(_ proxy: ScrollViewProxy, _ rows: [Row2]) {
        guard let b = before, !loadingOlder else { return }
        loadingOlder = true
        let anchor = rows.first?.id
        Task {
            do {
                let p = try await Api.messages(m, surfaceId, before: b, limit: 120)
                if before == b {
                    items = p.items + items; before = p.before
                    if let anchor { keepTop = anchor }
                    memo()
                }
            } catch { err = error.localizedDescription; olderFailed = true }
            loadingOlder = false
        }
    }
}

struct ChatRow: View {
    let r: Row2
    var body: some View {
        switch r {
        case .tools(let t, _): ToolGroup(tools: t)
        case .one(let it, _):
            switch it.kind {
            case "user":
                HStack {
                    Spacer(minLength: 40)
                    T(it.text ?? "", 14.5).textSelection(.enabled).lineSpacing(4)
                        .padding(.horizontal, 14).padding(.vertical, 10)
                        .background(C.me, in: UnevenRoundedRectangle(topLeadingRadius: 18, bottomLeadingRadius: 18, bottomTrailingRadius: 6, topTrailingRadius: 18))
                }.padding(.horizontal, 16)
            case "assistant":
                T(it.text ?? "", 14.5).textSelection(.enabled).lineSpacing(5).padding(.horizontal, 16)
                    .frame(maxWidth: .infinity, alignment: .leading)
            case "question": QuestionCard(it: it)
            case "recap":
                T("※ recap  " + (it.text ?? ""), 13.5, color: C.dim, italic: true).textSelection(.enabled).padding(.horizontal, 16)
            default:
                T((it.kind == "command" ? "⌘ " : "· ") + (it.text ?? ""), 12, color: C.dim).lineLimit(2).padding(.horizontal, 20)
            }
        }
    }
}

struct ToolGroup: View {
    let tools: [Item]
    @State private var open = false
    var body: some View {
        var counts: [(String, Int)] = []
        for t in tools {
            let n = t.name ?? "?"
            if let i = counts.firstIndex(where: { $0.0 == n }) { counts[i].1 += 1 } else { counts.append((n, 1)) }
        }
        let names = counts.map { $0.1 > 1 ? "\($0.0) ×\($0.1)" : $0.0 }.joined(separator: ", ")
        let pending = tools.contains { $0.status == "pending" }
        return VStack(alignment: .leading, spacing: 6) {
            T((open ? "▾ " : "▸ ") + "도구 \(tools.count)개 · \(names)" + (pending ? " · 실행 중" : ""), 12.5, color: pending ? C.green : C.dim)
                .lineLimit(open ? 3 : 1)
            if open {
                ForEach(Array(tools.enumerated()), id: \.offset) { _, t in
                    let mark = t.status == "done" ? "✓" : t.status == "error" ? "✗" : t.status == "pending" ? "…" : "?"
                    HStack(alignment: .top, spacing: 8) {
                        T("\(mark) \(t.name ?? "")", 12, color: t.status == "error" ? C.red : C.textCode, mono: true)
                        T(t.summary ?? "", 12, color: C.dim, mono: true)
                    }
                }
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 9).frame(maxWidth: .infinity, alignment: .leading)
        .background(C.panel, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(pending ? C.accent : C.panel2, lineWidth: 1))
        .contentShape(Rectangle()).onTapGesture { open.toggle() }
        .padding(.horizontal, 16)
    }
}

struct QuestionCard: View {
    let it: Item
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            T(it.status == "done" ? "질문 — 답함" : "질문 — 답 대기", 12, .semibold, color: C.amber)
            ForEach(Array((it.questions ?? []).enumerated()), id: \.offset) { _, q in
                T(q.s("question") ?? "", 14.5, .semibold)
                ForEach(Array(q.a("options").enumerated()), id: \.offset) { j, o in
                    T("\(j + 1). \(o.s("label") ?? "")", 13.5, color: C.amberText)
                    if let d = o.s("description"), !d.isEmpty { T(d, 12, color: C.dim).lineLimit(3).padding(.leading, 16) }
                }
            }
            if let a = it.answer { T("→ \(a)", 12, color: C.dim).lineLimit(4) }
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background(C.amberTint, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(C.amberLine, lineWidth: 1))
        .padding(.horizontal, 16)
    }
}

/**
 * «화면» 보기 — 에이전트가 적립한 지난 화면(screenlog) + 지금 화면. 아래가 지금, 위로 올리면 과거.
 * claude 는 alt-screen 이라 터미널이 지난 출력을 안 들고 있어 에이전트가 찍어 쌓아 둔 것을 이어 붙인다.
 */
struct ScreenLogView: View {
    let m: Machine
    let surfaceId: String
    let active: Bool
    @State private var screen = ""
    @State private var chunks: [(Int, String)] = []
    @State private var start: Int? = nil
    @State private var end = 0
    @State private var enabled = true
    @State private var loadingOlder = false
    @State private var olderFailed = false
    @State private var logErr: String? = nil
    @State private var keep: Int? = nil
    @State private var landed = false

    private static func split(_ text: String, _ start: Int) -> [(Int, String)] {
        guard !text.isEmpty else { return [] }
        var out: [(Int, String)] = []
        var off = start
        let lines = (text.hasSuffix("\n") ? String(text.dropLast()) : text).components(separatedBy: "\n")
        stride(from: 0, to: lines.count, by: 80).forEach { i in
            let t = lines[i..<min(i + 80, lines.count)].joined(separator: "\n")
            out.append((off, t))
            off += (t + "\n").utf8.count
        }
        return out
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    head.frame(maxWidth: .infinity).padding(.vertical, 12).id("head")
                        .onAppear { if landed && !olderFailed { loadOlder() } }
                    ForEach(chunks, id: \.0) { c in
                        T(c.1, 11, color: C.dim, mono: true).textSelection(.enabled).padding(.horizontal, 12).id(c.0)
                    }
                    T("── 지금 화면 ──", 11, color: C.dim).padding(.horizontal, 12).padding(.vertical, 6)
                    T(screen.isEmpty ? "읽는 중…" : screen, 11, color: C.textCode, mono: true).textSelection(.enabled)
                        .padding(.horizontal, 12).padding(.bottom, 12)
                    Color.clear.frame(height: 1).id("now")
                }
            }
            .onChange(of: keep) { if let k = keep { DispatchQueue.main.async { proxy.scrollTo(k, anchor: .top); keep = nil } } }
            .task(id: "\(surfaceId)\(active)") {
                var first = true
                while active && !Task.isCancelled {
                    do { screen = try await Api.screen(m, surfaceId) } catch { screen = "화면을 못 읽었습니다: \(error.localizedDescription)" }
                    do {
                        if start == nil { try await loadTail() }
                        else {
                            let p = try await Api.screenlog(m, surfaceId, after: end)
                            if p.reset { try await loadTail() }
                            else if !p.text.isEmpty { chunks += Self.split(p.text, p.start); end = p.end }
                        }
                        logErr = nil
                    } catch { logErr = error.localizedDescription }
                    if first {
                        first = false
                        try? await Task.sleep(for: .milliseconds(300))
                        proxy.scrollTo("now", anchor: .bottom)
                        try? await Task.sleep(for: .milliseconds(500))
                        landed = true
                    }
                    try? await Task.sleep(for: .seconds(3))
                }
            }
        }
    }

    private func loadTail() async throws {
        let p = try await Api.screenlog(m, surfaceId)
        chunks = Self.split(p.text, p.start); start = p.start; end = p.end; enabled = p.enabled
    }

    private func loadOlder() {
        guard let s = start, s > 0, !loadingOlder else { return }
        loadingOlder = true
        let anchor = chunks.first?.0
        Task {
            do {
                let p = try await Api.screenlog(m, surfaceId, before: s)
                if start == s { chunks = Self.split(p.text, p.start) + chunks; start = p.start; keep = anchor }
            } catch { olderFailed = true }
            loadingOlder = false
        }
    }

    @ViewBuilder private var head: some View {
        if !enabled { Note("이 맥 에이전트는 화면 적립이 꺼져 있습니다(CMR_SCREENLOG=off)") }
        else if start == nil, let e = logErr { Note("지난 화면을 못 읽었습니다 — 이 맥 에이전트가 화면 적립 전 버전일 수 있습니다\n(\(e))").padding(.horizontal, 16) }
        else if start == nil { Note("지난 화면 읽는 중…") }
        else if start == 0 && chunks.isEmpty {
            Note("아직 쌓인 지난 화면이 없습니다 — 에이전트가 이 탭을 찍기 시작한 뒤부터 쌓입니다.\n그 전 내용은 «대화» 보기에서 처음까지 볼 수 있습니다.").padding(.horizontal, 16)
        } else if start == 0 { Note("적립된 화면의 처음입니다 — 그 전은 «대화» 보기에서") }
        else {
            Button(loadingOlder ? "불러오는 중…" : "이전 화면 불러오기") { olderFailed = false; loadOlder() }
                .font(pf(12)).foregroundStyle(C.dim).padding(.horizontal, 14).padding(.vertical, 7)
                .overlay(Capsule().stroke(C.border, lineWidth: 1))
        }
    }
}

/** 셸 탭 — 화면 원문이 곧 화면이다. 명령은 줄마다 Enter. */
struct TermScreen: View {
    let m: Machine
    let surfaceId: String
    let title: String
    @ObservedObject var store: Store
    let onOpenChat: () -> Void
    var showBack = true
    let onBack: () -> Void
    @State private var text = ""
    @State private var err: String? = nil
    @State private var busy = false
    @State private var msg: String? = nil

    var claudeNow: Bool { store.states[m.key]?.tabs.contains { $0.surfaceId == surfaceId } == true }
    var sendMode: String? { store.states[m.key]?.sendMode }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                if showBack {
                    Button(action: onBack) { Image(systemName: "chevron.left").font(.system(size: 20, weight: .semibold)).foregroundStyle(C.text).padding(.horizontal, 10).padding(.vertical, 6) }
                        .hoverEffect(.highlight)
                } else { Spacer().frame(width: 10) }
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(pf(15, .semibold)).foregroundStyle(C.text).lineLimit(1)
                    Text("셸 · \(m.label)").font(pf(12)).foregroundStyle(C.dim)
                }
                Spacer()
                TextSizeButton()
                if claudeNow { HeadButton(label: "대화로 보기", action: onOpenChat) }
            }.padding(.trailing, 8).padding(.vertical, 6)
            Divider1()
            ScaledArea {
                VStack(spacing: 0) {
                    if let err { Note("화면을 못 읽었습니다: \(err)", color: C.red).padding(12) }
                    ScrollViewReader { proxy in
                        ScrollView([.vertical]) {
                            T(text.isEmpty ? "읽는 중…" : text, 11, color: C.textCode, mono: true).textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading).padding(12).id("t")
                            Color.clear.frame(height: 1).id("end")
                        }
                        .onChange(of: text) { proxy.scrollTo("end", anchor: .bottom) }
                    }
                    Composer(sendMode: sendMode, busy: busy, msg: msg, keys: SHELL_KEYS, hint: "명령 — 줄마다 Enter", isMono: true,
                             draftKey: "s-\(m.key)-\(surfaceId)", upload: nil,
                             onSend: { t, done in act({ try await Api.send(m, surfaceId, text: t) }, done) },
                             onKey: { k in act({ try await Api.key(m, surfaceId, key: k) }) })
                }
            }
        }
        .background(C.bg)
        .toolbar(.hidden, for: .navigationBar)
        .task(id: "\(surfaceId)\(store.active)") {
            while store.active && !Task.isCancelled {
                do {
                    let s = try await Api.screen(m, surfaceId, lines: 200)
                    text = s.replacingOccurrences(of: #"\s+$"#, with: "", options: .regularExpression); err = nil
                } catch { err = error.localizedDescription }
                try? await Task.sleep(for: .seconds(1.5))
            }
        }
    }

    private func act(_ block: @escaping () async throws -> J, _ done: @escaping (Bool) -> Void = { _ in }) {
        busy = true; msg = nil
        Task {
            var ok = false
            do { _ = try await block(); ok = true } catch { msg = error.localizedDescription }
            try? await Task.sleep(for: .milliseconds(300))
            if let s = try? await Api.screen(m, surfaceId, lines: 200) { text = s }
            busy = false; done(ok)
        }
    }
}
