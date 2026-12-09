import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import WebKit

/**
 * 사람의 답을 기다리는 시트의 틀(안드로이드 Answer.kt Sheet) — 본문은 스크롤, 버튼(footer)은 늘 바닥.
 * 높이는 읽는 영역의 78% 까지. 손잡이를 누르거나 아래로 끌면 한 줄로 접힌다(같은 프롬프트 동안).
 */
struct AskSheet<Content: View, Footer: View>: View {
    let key: String
    let summary: String
    /** 질문 페이지 — 바뀌면 본문을 맨 위로(안드로이드 remember(key, page){ScrollState(0)}). */
    var page: Int = 0
    @ViewBuilder let footer: () -> Footer
    @ViewBuilder let content: () -> Content
    @State private var folded: [String: Bool] = [:]
    @State private var contentH: CGFloat = 100
    @State private var footerH: CGFloat = 60
    @State private var bottomY: CGFloat = 0

    /** 시트 전체가 읽는 영역(머리 아래)의 78% 를 넘지 않게 — 본문 몫은 거기서 손잡이·버튼을 뺀 것. */
    private var cap: CGFloat {
        let reading = UIScreen.main.bounds.height - 150
        return max(120, reading * 0.78 - footerH - 44)
    }

    var body: some View {
        let isFolded = folded[key] == true
        let viewH = min(contentH, cap)
        let more = contentH > viewH + 4 && bottomY > viewH + 4
        VStack(spacing: 10) {
            VStack(spacing: 6) {
                Capsule().fill(C.border).frame(width: 40, height: 4)
                if isFolded {
                    HStack(spacing: 8) {
                        Lic(name: "lock-keyhole", color: C.amber, size: 15)
                        Text(summary).font(pf(13.5, .semibold)).foregroundStyle(C.amberText).lineLimit(1)
                        Spacer()
                        Text("펼치기").font(pf(13, .semibold)).foregroundStyle(C.accent)
                    }
                }
            }
            .padding(.top, 10).padding(.bottom, isFolded ? 8 : 0)
            .frame(maxWidth: .infinity).contentShape(Rectangle())
            .onTapGesture { folded[key] = !isFolded }
            .gesture(DragGesture(minimumDistance: 6).onEnded { g in folded[key] = g.translation.height > 0 })
            if !isFolded {
                ScrollViewReader { proxy in
                    VStack(spacing: 4) {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 10) { content() }.frame(maxWidth: .infinity, alignment: .leading)
                                .id("askTop")
                                .background(GeometryReader { g in
                                    Color.clear
                                        .onAppear { contentH = g.size.height; bottomY = g.frame(in: .named("askScroll")).maxY }
                                        .onChange(of: g.size.height) { contentH = g.size.height }
                                        .onChange(of: g.frame(in: .named("askScroll")).maxY) { _, y in bottomY = y }
                                })
                            Color.clear.frame(height: 1).id("askBottom")
                        }
                        .coordinateSpace(name: "askScroll")
                        .frame(height: viewH)
                        if more {
                            Button { withAnimation { proxy.scrollTo("askBottom", anchor: .bottom) } } label: {
                                Text("▼ 아래에 더 있습니다").font(pf(12)).foregroundStyle(C.accent).frame(maxWidth: .infinity)
                            }.padding(.vertical, 2)
                        }
                    }
                    .onChange(of: "\(key)#\(page)") { proxy.scrollTo("askTop", anchor: .top) }
                }
                VStack(alignment: .leading, spacing: 8) { footer() }
                    .background(GeometryReader { g in Color.clear.onAppear { footerH = g.size.height }
                        .onChange(of: g.size.height) { footerH = g.size.height } })
            }
        }
        .padding(.horizontal, 16).padding(.bottom, isFolded ? 4 : 12)
        .background(C.raised, in: UnevenRoundedRectangle(topLeadingRadius: 22, topTrailingRadius: 22))
        .overlay(UnevenRoundedRectangle(topLeadingRadius: 22, topTrailingRadius: 22).stroke(C.amberLine, lineWidth: 1))
    }
}

/** 답하던 중의 상태 — 시트 밖에 둔다(다른 세션을 보고 와도 고르던 게 남는다). */
@MainActor final class QDraft: ObservableObject {
    @Published var picks: [Int: [String]] = [:]
    @Published var others: [Int: String] = [:]
    @Published var page = 0
    @Published var pick: Int? = nil
}
@MainActor enum Drafts {
    private static var map: [String: QDraft] = [:]
    private static var order: [String] = []
    static func of(_ k: String) -> QDraft {
        if let d = map[k] { return d }
        let d = QDraft(); map[k] = d; order.append(k)
        if order.count > 40 { map.removeValue(forKey: order.removeFirst()) }
        return d
    }
}

struct PrimaryButton: View {
    let text: String
    let enabled: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(text).font(pf(15, .bold)).foregroundStyle(enabled ? C.onAccent : C.dim).frame(maxWidth: .infinity, minHeight: 50)
                .background(enabled ? C.amber : C.panel2, in: RoundedRectangle(cornerRadius: 14))
        }.disabled(!enabled)
    }
}

struct OptRow: View {
    let n: Int?
    let label: String
    let desc: String?
    let selected: Bool
    let multi: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                let mark = multi ? (selected ? "✔" : "") : n.map { "\($0)" } ?? (selected ? "●" : "")
                Text(mark).font(mono(13, .semibold)).foregroundStyle(selected ? C.onAccent : C.text).frame(width: 26, height: 26)
                    .background(selected ? C.amber : C.panel2, in: RoundedRectangle(cornerRadius: multi ? 6 : 8))
                VStack(alignment: .leading, spacing: 2) {
                    T(label, 14.5, .medium)
                    if let d = desc, !d.isEmpty { T(d, 12.5, color: C.dim) }
                }.frame(maxWidth: .infinity, alignment: .leading).multilineTextAlignment(.leading)
            }
            .padding(.horizontal, 14).padding(.vertical, 10).frame(minHeight: 52)
            .background(selected ? C.amberTint : C.raised, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(selected ? C.amber : C.border, lineWidth: 1))
        }.buttonStyle(.plain)
    }
}

/** 권한 요청 — 화면에서 읽은 선택지. 고른 뒤 «보내기»를 한 번 더 눌러야 간다(오터치 방지). */
struct PermissionSheet: View {
    let p: Prompt
    let sendMode: String?
    let busy: Bool
    let msg: String?
    let onAnswer: (Int) -> Void
    @State private var left: Int? = nil
    var body: some View {
        let d = Drafts.of("p:" + p.sig)
        let open = sendOpen(sendMode)
        DraftWatcher(d: d) {
            AskSheet(key: p.sig, summary: "권한 요청 · " + (p.question ?? "")) {
                PrimaryButton(text: busy ? "보내는 중…" : d.pick == nil ? "선택지를 고르세요" : "\(d.pick!)번 보내기",
                              enabled: open && d.pick != nil && !busy) { if let n = d.pick { onAnswer(n) } }
                Note(open ? "보내기 직전에 화면을 다시 읽어, 같은 요청일 때만 누릅니다" : sendClosedReason(sendMode))
                if let msg { Note(msg, color: C.red) }
            } content: {
                T(p.title ?? "권한 요청", 12, .semibold, color: C.amber)
                T(p.question ?? "", 16, .bold)
                if let s = p.autoDenySec {
                    let l = left ?? s
                    T(l > 0 ? "⏱ 자동 거절까지 \(l / 60):\(String(format: "%02d", l % 60)) — 그 전에 골라야 합니다" : "⏱ 자동 거절 시간이 지났습니다 — 다시 불러오세요",
                      12.5, .semibold, color: C.red)
                        .task(id: p.sig) { left = s; while (left ?? 0) > 0 { try? await Task.sleep(for: .seconds(1)); left = (left ?? 1) - 1 } }
                }
                if let b = p.body, !b.isEmpty {
                    ScrollView { T((p.truncatedTop ? "…\n" : "") + b, 12, color: C.textCode, mono: true).frame(maxWidth: .infinity, alignment: .leading).padding(10) }
                        .frame(maxHeight: 180).background(C.sunken, in: RoundedRectangle(cornerRadius: 10))
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(C.border, lineWidth: 1))
                }
                ForEach(p.options, id: \.n) { o in OptRow(n: o.n, label: o.label, desc: nil, selected: d.pick == o.n, multi: false) { d.pick = o.n } }
            }
        }
    }
}

/** 시트 밖 Draft 의 변화를 다시 그리게 한다. */
struct DraftWatcher<Content: View>: View {
    @ObservedObject var d: QDraft
    @ViewBuilder let content: () -> Content
    var body: some View { content() }
}

/** 질문 검토 화면(«Review your answers»). 자동 제출이 대조에 실패해 멈췄거나 맥에서 여기까지 온 경우의 출구. */
struct ReviewSheet: View {
    let p: Prompt
    let sendMode: String?
    let busy: Bool
    let msg: String?
    let onAnswer: (Int) -> Void
    var body: some View {
        let d = Drafts.of("r:" + p.sig)
        let open = sendOpen(sendMode)
        DraftWatcher(d: d) {
            AskSheet(key: p.sig, summary: "답 검토 — 제출 전 확인") {
                PrimaryButton(text: busy ? "보내는 중…" : d.pick == nil ? "선택지를 고르세요" : "\(d.pick!)번 보내기",
                              enabled: open && d.pick != nil && !busy) { if let n = d.pick { onAnswer(n) } }
                Note(open ? "보내기 직전에 화면을 다시 읽어, 같은 검토 화면일 때만 누릅니다" : sendClosedReason(sendMode))
                if let msg { Note(msg, color: C.red) }
            } content: {
                T("답 검토 — 제출 전 마지막 확인", 12, .semibold, color: C.amber)
                ForEach(Array(p.answers.enumerated()), id: \.offset) { _, qa in
                    VStack(alignment: .leading, spacing: 2) { T(qa.0, 13, color: C.dim); T("→ \(qa.1)", 14.5, .semibold) }
                }
                if p.answers.isEmpty { Note("답 목록을 화면에서 읽지 못했습니다 — «화면»으로 확인하세요") }
                ForEach(p.options, id: \.n) { o in
                    let label = o.label.hasPrefix("Submit") ? "이대로 제출" : o.label.hasPrefix("Cancel") ? "취소(질문을 닫음)" : o.label
                    OptRow(n: o.n, label: label, desc: nil, selected: d.pick == o.n, multi: false) { d.pick = o.n }
                }
            }
        }
        .onAppear { if d.pick == nil { d.pick = p.options.first { $0.label.hasPrefix("Submit") }?.n } }
    }
}

/** 질문(AskUserQuestion). 정본은 transcript 의 questions, 없으면 화면에서 읽은 현재 질문 하나. */
struct QSpec: Hashable {
    let question: String
    let header: String?
    let multi: Bool
    let labels: [(String, String)]
    var previews: [String: String] = [:]
    static func == (a: QSpec, b: QSpec) -> Bool { a.question == b.question }
    func hash(into h: inout Hasher) { h.combine(question) }
}

func specsFromTranscript(_ qs: [J]?) -> [QSpec] {
    (qs ?? []).map { q in
        let os = q.a("options")
        var pv: [String: String] = [:]
        for o in os { if let p = o.s("preview"), !p.isEmpty { pv[o.s("label") ?? ""] = p } }
        let h = q.s("header")
        return QSpec(question: q.s("question") ?? "", header: (h?.isEmpty ?? true) ? nil : h, multi: q.b("multiSelect"),
                     labels: os.map { ($0.s("label") ?? "", $0.s("description") ?? "") }, previews: pv)
    }
}

func specFromScreen(_ p: Prompt) -> QSpec {
    QSpec(question: p.question ?? "", header: nil, multi: p.multi, labels: p.options.filter { $0.n != p.otherN }.map { ($0.label, $0.desc) })
}

struct QuestionSheet: View {
    let specs: [QSpec]
    let fromScreen: Bool
    let sendMode: String?
    let busy: Bool
    let msg: String?
    var screenQuestions = 0
    let onAnswer: ([QAns]) -> Void
    var body: some View {
        let d = Drafts.of("q:" + specs.map(\.question).joined(separator: "\u{1f}"))
        DraftWatcher(d: d) { inner(d) }
    }

    @ViewBuilder private func inner(_ d: QDraft) -> some View {
        let partial = screenQuestions > specs.count
        let page = min(d.page, max(0, specs.count - 1))
        if specs.indices.contains(page) {
            let q = specs[page]
            let answered = { (i: Int) in !(d.picks[i] ?? []).isEmpty || !(d.others[i] ?? "").trimmingCharacters(in: .whitespaces).isEmpty }
            let last = page == specs.count - 1
            let open = sendOpen(sendMode)
            AskSheet(key: specs.map(\.question).joined(separator: "|"), summary: "질문 대기 · " + q.question, page: page) {
                HStack(spacing: 8) {
                    if page > 0 {
                        Button { d.page -= 1 } label: {
                            Text("이전").font(pf(14)).foregroundStyle(C.text).frame(width: 90, height: 50).pill(.clear, C.border, r: 14)
                        }
                    }
                    if !last { PrimaryButton(text: "다음", enabled: answered(page)) { d.page += 1 } }
                    else {
                        PrimaryButton(text: busy ? "보내는 중…" : "이 답 보내기",
                                      enabled: open && !busy && !partial && specs.indices.allSatisfy(answered)) {
                            onAnswer(specs.enumerated().map { i, s in
                                let chosen = d.picks[i] ?? []
                                let o = d.others[i]?.trimmingCharacters(in: .whitespaces)
                                return QAns(question: s.question, picks: s.labels.map(\.0).filter { chosen.contains($0) },
                                            other: (o?.isEmpty ?? true) ? nil : o)
                            })
                        }
                    }
                }
                Note(!open ? sendClosedReason(sendMode)
                     : partial ? "질문이 \(screenQuestions)개인데 아직 하나만 읽었습니다 — 대화 기록을 불러오는 중입니다(잠시 뒤 «질문 1 / \(screenQuestions)»로 바뀝니다)"
                     : fromScreen ? "질문을 터미널 화면에서 읽었습니다 — 설명이 잘렸을 수 있습니다"
                     : "질문과 선택지는 대화 기록의 AskUserQuestion 입력에서 읽었습니다")
                if let msg { Note(msg, color: C.red) }
            } content: {
                HStack(spacing: 8) {
                    if let h = q.header { Chip(text: h, color: C.amber, bg: C.amberTint) }
                    T("질문 \(page + 1) / \(specs.count) · \(q.multi ? "여러 개 고르기" : "하나 고르기")", 12, .semibold, color: C.amber)
                }
                T(q.question, 16, .bold).lineSpacing(4)
                ForEach(Array(q.labels.enumerated()), id: \.offset) { i, ld in
                    let cur = d.picks[page] ?? []
                    OptRow(n: i + 1, label: ld.0, desc: ld.1, selected: cur.contains(ld.0), multi: q.multi) {
                        if q.multi { d.picks[page] = cur.contains(ld.0) ? cur.filter { $0 != ld.0 } : cur + [ld.0] }
                        else { d.picks[page] = cur.contains(ld.0) ? [] : [ld.0]; d.others.removeValue(forKey: page) }
                    }
                }
                if !q.previews.isEmpty {
                    let chosen = (d.picks[page] ?? []).last { q.previews[$0] != nil } ?? q.labels.first { q.previews[$0.0] != nil }!.0
                    Note("미리보기 — \(chosen)" + ((d.picks[page] ?? []).isEmpty ? " (고르면 바뀝니다)" : ""))
                    ScrollView([.horizontal, .vertical]) { T(q.previews[chosen] ?? "", 12, color: C.textCode, mono: true).padding(10) }
                        .frame(maxHeight: 240).background(C.sunken, in: RoundedRectangle(cornerRadius: 10))
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(C.border, lineWidth: 1))
                } else {
                    Note("기타 — 직접 입력")
                    PlainField(text: Binding(get: { d.others[page] ?? "" }, set: { v in
                        d.others[page] = v.replacingOccurrences(of: "\n", with: " ")
                        if !q.multi && !v.isEmpty { d.picks[page] = [] }
                    }), hint: "선택지 대신 내 말로 답하기(한 줄)")
                }
            }
        }
    }
}

/**
 * 질문 보드(ask-board) — 복잡한 AskUserQuestion 을 훅이 맥의 보드(127.0.0.1:8772)로 돌린 경우.
 * 보드를 preview 프록시(:8795)로 웹뷰에 열어 노트북 브라우저와 같은 화면에서 답한다.
 */
struct BoardSheet: View {
    let p: Prompt
    let m: Machine
    @State private var open = false
    var body: some View {
        let url = "\(WorkApi.previewBase(m))/__cmr/open?port=\(p.boardPort ?? 8772)&path=\(enc(p.boardPath ?? "/"))"
        AskSheet(key: p.sig, summary: "질문 보드 · " + (p.question ?? "")) {
            PrimaryButton(text: "보드에서 답하기", enabled: true) { open = true }
            Note("보드에서 제출하면 Claude 가 이어서 진행합니다. 노트북 브라우저(127.0.0.1:\(p.boardPort ?? 8772))에서 답해도 됩니다")
        } content: {
            T("질문 보드", 12, .semibold, color: C.amber)
            T(p.question ?? "", 16, .bold)
            if let b = p.body, !b.isEmpty { Note(b) }
        }
        .fullScreenCover(isPresented: $open) { WebScreen(title: "질문 보드 · \(m.label)", url: url) { open = false } }
    }
}

/** 웹뷰 화면(미리보기 · 질문 보드). 모든 포트가 같은 주소라 앞 앱 캐시가 남으면 그 앱이 뜬다 — 열 때마다 캐시를 비운다. */
struct WebScreen: View {
    let title: String
    let url: String
    let onClose: () -> Void
    @State private var reload = 0
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Button("‹ 닫기", action: onClose).font(pf(14)).foregroundStyle(C.accent).padding(6)
                Button("↻") { reload += 1 }.font(pf(16)).foregroundStyle(C.accent).padding(6)
                Text(title).font(pf(12)).foregroundStyle(C.dim).lineLimit(1)
                Spacer()
            }.padding(8)
            WebView(url: url, reload: reload)
        }.background(C.bg)
    }
}

struct WebView: UIViewRepresentable {
    let url: String
    let reload: Int
    func makeUIView(context: Context) -> WKWebView {
        let w = WKWebView(frame: .zero, configuration: WKWebViewConfiguration())
        w.allowsBackForwardNavigationGestures = true
        let types: Set<String> = [WKWebsiteDataTypeDiskCache, WKWebsiteDataTypeMemoryCache]
        WKWebsiteDataStore.default().removeData(ofTypes: types, modifiedSince: .distantPast) {
            if let u = URL(string: url) { w.load(URLRequest(url: u, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData)) }
        }
        context.coordinator.rev = reload
        return w
    }
    func updateUIView(_ w: WKWebView, context: Context) {
        if context.coordinator.rev != reload { context.coordinator.rev = reload; w.reload() }
    }
    func makeCoordinator() -> Co { Co() }
    final class Co { var rev = 0 }
}

// MARK: - 입력창(Composer)

let CLAUDE_KEYS = [("Esc", "escape"), ("⏎", "enter"), ("⇧Tab", "shift+tab"), ("↑", "up"), ("↓", "down")]
let SHELL_KEYS = [("^C", "ctrl+c"), ("⏎", "enter"), ("↑", "up"), ("↓", "down"), ("Tab", "tab"), ("Esc", "escape")]

/**
 * 입력창 + 키 줄 + 스니펫 + 📎(사진·파일 → 맥 올리기 폴더) + 🎤 받아쓰기.
 * 파일·받아쓰기는 입력칸을 채울 뿐 보내지 않는다 — 사람이 ↑ 를 눌러야 나간다. 에이전트가 CMR_SEND=on 일 때만 보인다.
 */
struct Composer: View {
    let sendMode: String?
    let busy: Bool
    let msg: String?
    var keys = CLAUDE_KEYS
    var hint = "메시지 — 작업 중이면 대기열에 들어갑니다"
    var isMono = false
    /** 입력 중인 글을 남겨 둘 열쇠(탭별) — 회전·창 크기 변화로 입력창이 새로 만들어져도 글이 남는다. */
    var draftKey: String? = nil
    let upload: ((String, URL) async throws -> (String, Int))?
    let onSend: (String, @escaping (Bool) -> Void) -> Void
    let onKey: (String) -> Void

    @StateObject private var st = SnippetFieldState()
    @StateObject private var dict = Dictation()
    @State private var attachMsg: (String, Bool)? = nil
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var showPhotos = false
    @State private var showFiles = false

    var body: some View {
        let open = sendOpen(sendMode)
        VStack(alignment: .leading, spacing: 8) {
            if !open { Note(sendClosedReason(sendMode)) }
            else {
                HStack(spacing: 6) {
                    ForEach(keys, id: \.1) { lb, k in
                        Button { onKey(k) } label: {
                            Text(lb).font(mono(12.5)).foregroundStyle(C.text).frame(width: 52).padding(.vertical, 9).pill(C.panel2, C.border, r: 10)
                        }.disabled(busy).keyboardShortcut(keyRowShortcut(k)).hoverEffect(.highlight)
                    }
                }
                SnippetBar(st: st)
                HStack(alignment: .bottom, spacing: 8) {
                    if upload != nil {
                        Menu {
                            Button("사진·동영상") { showPhotos = true }
                            Button("파일") { showFiles = true }
                        } label: { circle("📎", on: false) }.disabled(busy)
                    }
                    Button { dict.active ? dict.stop() : dict.start() } label: { circle(dict.active ? "⏹" : "🎤", on: dict.active) }.disabled(busy)
                    SnippetField(st: st, hint: hint, mono: isMono)
                    let text = st.text
                    let canSend = !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !busy
                    Button {
                        onSend(text) { ok in if ok { st.clear(); attachMsg = nil } }
                    } label: {
                        Text("↑").font(.system(size: 20, weight: .bold)).foregroundStyle(C.onAccent).frame(width: 48, height: 48)
                            .background(canSend ? C.accent : C.panel2, in: Circle())
                    }.disabled(!canSend).keyboardShortcut(.return, modifiers: .command).hoverEffect(.highlight)
                }
                if dict.active { Note("● 듣는 중 — 다 말하면 ⏹ 를 누르세요" + (dict.preview.isEmpty ? "" : "\n\(dict.preview)"), color: C.accent) }
                if let e = dict.error { Note(e, color: C.red) }
                if let a = attachMsg { Note(a.0, color: a.1 ? C.red : C.dim) }
                if let msg { Note(msg, color: C.red) }
            }
        }
        // 넓은 창 — 입력창도 대화 글줄과 같은 폭까지만(끝까지 늘어난 입력칸·버튼 방지)
        .frame(maxWidth: READ_W).frame(maxWidth: .infinity)
        .padding(.horizontal, 12).padding(.vertical, 10).background(C.panel)
        .onAppear {
            dict.onFinish = { said in st.insertAtCursor(said); attachMsg = nil }
            #if DEBUG
            // QA: `-qaDraft <글>` — 처음 뜨는 입력창에 글을 넣어 둔다(보내지 않는다). 창 크기를 바꾼 뒤에도 남는지 본다.
            let qa = ProcessInfo.processInfo.arguments
            if let k = draftKey, let i = qa.firstIndex(of: "-qaDraft"), i + 1 < qa.count, TextDrafts.v[k] == nil, !TextDrafts.qaUsed {
                TextDrafts.qaUsed = true; TextDrafts.v[k] = qa[i + 1]
            }
            #endif
            if let k = draftKey, st.text.isEmpty, let d = TextDrafts.v[k], !d.isEmpty {
                st.set(d, NSRange(location: (d as NSString).length, length: 0))
            }
        }
        .onChange(of: st.text) { if let k = draftKey { TextDrafts.v[k] = st.text.isEmpty ? nil : st.text } }
        .onDisappear { dict.release() }
        .photosPicker(isPresented: $showPhotos, selection: $photoItems, maxSelectionCount: 10, matching: .any(of: [.images, .videos]))
        .onChange(of: photoItems) { Task { await sendPhotos() } }
        .fileImporter(isPresented: $showFiles, allowedContentTypes: [.item], allowsMultipleSelection: true) { r in
            if case .success(let urls) = r { Task { await sendFiles(urls) } }
        }
    }

    private func circle(_ g: String, on: Bool) -> some View {
        Text(g).font(.system(size: 18)).frame(width: 44, height: 44)
            .background(on ? C.accent.opacity(0.25) : C.panel2, in: Circle())
            .overlay(Circle().stroke(on ? C.accent : C.border, lineWidth: 1))
    }

    private func finish(_ got: [String], _ bytes: Int, _ fail: String?) {
        if !got.isEmpty { st.insertAtCursor(got.map { $0.contains(where: \.isWhitespace) ? "\"\($0)\"" : $0 }.joined(separator: " ")) }
        if let fail, got.isEmpty { attachMsg = ("올리기 실패: \(fail)", true) }
        else if let fail { attachMsg = ("\(got.count)개 올림, 일부 실패: \(fail)", true) }
        else { attachMsg = ("맥에 \(got.count)개 올렸습니다(\(bytes / 1024)KB) — 경로가 입력칸에 들어갔습니다. 확인 후 보내세요", false) }
    }

    private func sendPhotos() async {
        let list = photoItems
        guard !list.isEmpty, let upload else { return }
        photoItems = []
        attachMsg = ("올리는 중… (\(list.count)개)", false)
        var got: [String] = [], bytes = 0, fail: String? = nil
        for (i, it) in list.enumerated() {
            do {
                guard let data = try await it.loadTransferable(type: Data.self) else { throw ApiError(msg: "사진을 못 읽었습니다") }
                let ext = it.supportedContentTypes.first?.preferredFilenameExtension ?? "jpg"
                let f = DateFormatter(); f.dateFormat = "yyyyMMdd_HHmmss"; f.locale = Locale(identifier: "en_US_POSIX")
                let name = "phone_\(f.string(from: Date()))\(list.count > 1 ? "_\(i + 1)" : "").\(ext)"
                let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "." + ext)
                try data.write(to: tmp)
                defer { try? FileManager.default.removeItem(at: tmp) }
                let (p, n) = try await upload(name, tmp)
                got.append(p); bytes += n
            } catch { fail = error.localizedDescription }
        }
        finish(got, bytes, fail)
    }

    private func sendFiles(_ urls: [URL]) async {
        guard !urls.isEmpty, let upload else { return }
        attachMsg = ("올리는 중… (\(urls.count)개)", false)
        var got: [String] = [], bytes = 0, fail: String? = nil
        for u in urls {
            let ok = u.startAccessingSecurityScopedResource()
            defer { if ok { u.stopAccessingSecurityScopedResource() } }
            do {
                // 보안 범위 파일은 업로드 중에 접근이 끊길 수 있어 임시 사본으로 보낸다
                let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "-" + u.lastPathComponent)
                try FileManager.default.copyItem(at: u, to: tmp)
                defer { try? FileManager.default.removeItem(at: tmp) }
                let (p, n) = try await upload(u.lastPathComponent, tmp)
                got.append(p); bytes += n
            } catch { fail = error.localizedDescription }
        }
        finish(got, bytes, fail)
    }
}
