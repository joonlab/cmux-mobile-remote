import SwiftUI
import UIKit

/**
 * Raycast 스니펫(에이전트 /snippets)을 입력칸에서 쓴다(안드로이드 Snippets.kt).
 * 키워드를 다 치는 순간 펼친다. 단 다른 키워드의 앞부분이면(`;circ1`·`;circ10`) 다음 글자가 긴 키워드로 이어지지 않을 때 펼친다.
 * 펼친 직후엔 «되돌리기» 칩.
 */
@MainActor
final class SnippetStore: ObservableObject {
    static let shared = SnippetStore()
    @Published var list: [Snippet] = []
    private var byKey: [String: Snippet] = [:]
    private var keys: [String] = []

    func load(_ items: [Snippet]) {
        list = items
        byKey = [:]
        for s in items { if let k = s.keyword, !k.isEmpty, byKey[k] == nil { byKey[k] = s } }
        keys = byKey.keys.sorted { $0.count > $1.count }
    }

    /** 스니펫은 한 번만 — 먼저 답하는 맥에서(맥마다 같은 사본). */
    func loadLoop() async {
        while list.isEmpty && !Task.isCancelled {
            for m in MACHINES {
                if let r = try? await Api.snippets(m), !r.isEmpty { load(r); break }
            }
            if list.isEmpty { try? await Task.sleep(for: .seconds(15)) }
        }
    }

    private func isFinal(_ k: String) -> Bool { !keys.contains { $0.count > k.count && $0.hasPrefix(k) } }

    /** 방금 한 글자를 쳤을 때 펼칠 키워드. (스니펫, 키워드 뒤에 남길 글자) */
    func match(_ before: String) -> (Snippet, String)? {
        for k in keys where before.hasSuffix(k) && isFinal(k) { return (byKey[k]!, "") }
        guard let lastCh = before.last else { return nil }
        let last = String(lastCh)
        let head = String(before.dropLast())
        for k in keys where head.hasSuffix(k) && !keys.contains(where: { $0.hasPrefix(k + last) }) { return (byKey[k]!, last) }
        return nil
    }

    private let DEFAULT_RECENT = [";cc", ";auq", ";work"]
    private let HIDDEN_CHIPS: Set<String> = [";ut"]
    func recent() -> [Snippet] {
        let raw = UserDefaults.standard.string(forKey: "snippets.recent")
        let ks = raw?.split(separator: "\u{1f}").map(String.init).filter { !$0.isEmpty } ?? DEFAULT_RECENT
        return Array(ks.filter { !HIDDEN_CHIPS.contains($0) }.compactMap { k in byKey[k] ?? list.first { $0.name == k } }.prefix(8))
    }
    func used(_ s: Snippet) {
        let id = s.keyword ?? s.name
        let prev = recent().map { $0.keyword ?? $0.name }.filter { $0 != id }
        UserDefaults.standard.set(([id] + prev).prefix(12).joined(separator: "\u{1f}"), forKey: "snippets.recent")
        objectWillChange.send()
    }
}

struct Arg: Hashable { let name: String; let options: [String]; let def: String? }

private let TOKEN = try! NSRegularExpression(pattern: #"\{(cursor|clipboard|date[^}]*|argument[^}]*)\}"#)
private func attr(_ src: String, _ key: String) -> String? {
    guard let r = src.range(of: key + #"\s*=\s*"([^"]*)""#, options: .regularExpression) else { return nil }
    let m = String(src[r])
    guard let q1 = m.firstIndex(of: "\"") else { return nil }
    return String(m[m.index(after: q1)..<m.index(before: m.endIndex)])
}

private func tokens(_ text: String) -> [(NSRange, String)] {
    let ns = text as NSString
    return TOKEN.matches(in: text, range: NSRange(location: 0, length: ns.length)).map { ($0.range, ns.substring(with: $0.range(at: 1))) }
}

func argsOf(_ text: String) -> [Arg] {
    var seen = Set<String>()
    return tokens(text).map(\.1).filter { $0.hasPrefix("argument") }.compactMap { a in
        let name = attr(a, "name") ?? "값"
        guard seen.insert(name).inserted else { return nil }
        let opts = attr(a, "options")?.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } ?? []
        return Arg(name: name, options: opts, def: attr(a, "default"))
    }
}

/** placeholder 를 채운다 → (펼친 글, 커서 위치(UTF-16, 없으면 nil)). */
func resolve(_ text: String, _ args: [String: String]) -> (String, Int?) {
    let ns = text as NSString
    var out = ""
    var cursor: Int? = nil
    var last = 0
    for (r, t) in tokens(text) {
        out += ns.substring(with: NSRange(location: last, length: r.location - last))
        if t == "cursor" { if cursor == nil { cursor = (out as NSString).length } }
        else if t == "clipboard" { out += UIPasteboard.general.string ?? "" }
        else if t.hasPrefix("date") {
            var fmt = attr(t, "format") ?? "yyyy-MM-dd"
            if attr(t, "format") == nil, let q = t.range(of: #""([^"]+)""#, options: .regularExpression) {
                fmt = String(t[q]).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
            }
            let f = DateFormatter(); f.locale = Locale(identifier: "ko_KR"); f.dateFormat = fmt
            out += f.string(from: Date())
        } else if t.hasPrefix("argument") {
            out += args[attr(t, "name") ?? "값"] ?? attr(t, "default") ?? ""
        }
        last = r.location + r.length
    }
    out += ns.substring(from: last)
    return (out, cursor)
}

/** 입력칸 상태 — 글·선택(UTF-16 NSRange)·되돌리기·{argument} 입력 창. */
@MainActor
final class SnippetFieldState: ObservableObject {
    @Published var text = ""
    @Published var sel = NSRange(location: 0, length: 0)
    @Published var undo: (String, NSRange, String)? = nil      // (펼치기 전 글, 선택, 키워드)
    @Published var askArgs: Snippet? = nil
    private var pendingGo: (([String: String]) -> Void)? = nil
    /** UITextView 에 밀어 넣을 값(앱이 바꿨을 때만). */
    var revision = 0

    func set(_ t: String, _ s: NSRange) { text = t; sel = s; revision += 1 }
    func clear() { set("", NSRange(location: 0, length: 0)); undo = nil }

    /** 커서 자리에 끼운다 — 앞뒤가 글자면 공백 하나씩(받아쓰기·올린 파일 경로). */
    func insertAtCursor(_ piece: String) {
        let ns = text as NSString
        let a = min(sel.location, ns.length), b = min(sel.location + sel.length, ns.length)
        let pre = a > 0 && !isSpace(ns.character(at: a - 1)) ? " " : ""
        let post = b < ns.length && !isSpace(ns.character(at: b)) ? " " : ""
        let ins = pre + piece + post
        set(ns.replacingCharacters(in: NSRange(location: a, length: b - a), with: ins),
            NSRange(location: a + (ins as NSString).length, length: 0))
    }
    private func isSpace(_ c: unichar) -> Bool { c == 32 || c == 10 || c == 9 }

    func insert(_ s: Snippet) { apply(s, base: text, start: sel.location, end: sel.location + sel.length, tail: "", before: nil) }

    func apply(_ s: Snippet, base: String, start: Int, end: Int, tail: String, before: (String, NSRange)?) {
        let go: ([String: String]) -> Void = { [weak self] args in
            guard let self else { return }
            let (body, cur) = resolve(s.text, args)
            let ns = base as NSString
            let out = ns.substring(to: start) + body + tail + ns.substring(from: min(end, ns.length))
            let pos = start + (cur ?? ((body as NSString).length + (tail as NSString).length))
            self.set(out, NSRange(location: pos, length: 0))
            if let before, let k = s.keyword { self.undo = (before.0, before.1, k) } else { self.undo = nil }
            SnippetStore.shared.used(s)
        }
        if !argsOf(s.text).isEmpty { pendingGo = go; askArgs = s } else { go([:]) }
    }

    func finishArgs(_ v: [String: String]?) {
        let g = pendingGo
        pendingGo = nil; askArgs = nil
        if let v { g?(v) }
    }

    /** 사람이 친 변화. 한 글자 늘었고 커서가 그 끝에 있을 때만 키워드를 본다. */
    func userChanged(_ nt: String, _ ns: NSRange) {
        let oldLen = (text as NSString).length
        let oldText = text, oldSel = sel
        text = nt; sel = ns
        undo = nil
        guard (nt as NSString).length == oldLen + 1, ns.length == 0 else { return }
        let before = (nt as NSString).substring(to: ns.location)
        guard let (s, tail) = SnippetStore.shared.match(before) else { return }
        let start = ns.location - (tail as NSString).length - ((s.keyword ?? "") as NSString).length
        guard start >= 0 else { return }
        _ = oldText; _ = oldSel
        apply(s, base: nt, start: start, end: ns.location, tail: tail, before: (nt, ns))
    }
}

/** 커서를 아는 입력칸(UITextView). SwiftUI TextField 는 커서 자리를 알려 주지 않는다. */
struct SnippetTextView: UIViewRepresentable {
    @ObservedObject var st: SnippetFieldState
    var mono = false
    var singleLine = false
    var fontSize: CGFloat = 14.5
    @Binding var height: CGFloat

    func makeUIView(context: Context) -> UITextView {
        let v = UITextView()
        v.delegate = context.coordinator
        v.backgroundColor = .clear
        v.textContainerInset = .zero
        v.textContainer.lineFragmentPadding = 0
        v.isScrollEnabled = true
        v.autocorrectionType = .no
        v.autocapitalizationType = .none
        v.smartQuotesType = .no
        v.smartDashesType = .no
        v.tintColor = UIColor(C.accent)
        v.textColor = UIColor(C.text)
        if singleLine { v.returnKeyType = .done }
        return v
    }

    func updateUIView(_ v: UITextView, context: Context) {
        v.font = mono ? .monospacedSystemFont(ofSize: fontSize, weight: .regular) : UIFont(name: "Pretendard-Regular", size: fontSize)
        if context.coordinator.rev != st.revision || v.text != st.text {
            context.coordinator.rev = st.revision
            if v.text != st.text { v.text = st.text }
            let len = (st.text as NSString).length
            v.selectedRange = NSRange(location: min(st.sel.location, len), length: min(st.sel.length, max(0, len - st.sel.location)))
        }
        DispatchQueue.main.async { context.coordinator.measure(v) }
    }

    func makeCoordinator() -> Co { Co(self) }

    final class Co: NSObject, UITextViewDelegate {
        var p: SnippetTextView
        var rev = -1
        init(_ p: SnippetTextView) { self.p = p }
        func textViewDidChange(_ v: UITextView) {
            let t = v.text ?? ""
            let s = v.selectedRange
            MainActor.assumeIsolated {
                p.st.userChanged(t, s)
                rev = p.st.revision
                if p.st.text != t {           // 펼쳤다 — 바로 반영
                    v.text = p.st.text
                    v.selectedRange = p.st.sel
                }
            }
            measure(v)
        }
        func textViewDidChangeSelection(_ v: UITextView) {
            let s = v.selectedRange
            MainActor.assumeIsolated { if p.st.text == v.text { p.st.sel = s } }
        }
        func textView(_ v: UITextView, shouldChangeTextIn r: NSRange, replacementText t: String) -> Bool {
            if p.singleLine && t == "\n" { v.resignFirstResponder(); return false }
            return true
        }
        func measure(_ v: UITextView) {
            let lines: CGFloat = p.singleLine ? 1 : 6
            let lh = (v.font?.lineHeight ?? 18)
            let h = min(max(lh, v.sizeThatFits(CGSize(width: v.bounds.width > 0 ? v.bounds.width : 200, height: .infinity)).height), lh * lines + 2)
            if abs(h - p.height) > 0.5 { p.height = h }
        }
    }
}

struct SnippetField: View {
    @ObservedObject var st: SnippetFieldState
    let hint: String
    var singleLine = false
    var mono = false
    @Environment(\.textScale) private var k
    @State private var h: CGFloat = 20
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ZStack(alignment: .topLeading) {
                if st.text.isEmpty { Text(hint).font(pf(14.5 * k)).foregroundStyle(C.dim).lineLimit(1) }
                SnippetTextView(st: st, mono: mono, singleLine: singleLine, fontSize: 14.5 * k, height: $h).frame(height: h)
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
            .frame(minHeight: 46)
            .background(C.raised, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(C.border, lineWidth: 1))
            if let u = st.undo {
                Button("↶ \(u.2) 되돌리기") { st.set(u.0, u.1); st.undo = nil }
                    .font(pf(12)).foregroundStyle(C.accent).padding(4)
            }
        }
        .sheet(item: Binding(get: { st.askArgs }, set: { if $0 == nil { st.finishArgs(nil) } })) { s in
            ArgSheet(s: s) { st.finishArgs($0) }.presentationDetents([.medium, .large])
        }
    }
}

struct ArgSheet: View {
    let s: Snippet
    let done: ([String: String]?) -> Void
    @State private var vals: [String: String] = [:]
    var body: some View {
        let args = argsOf(s.text)
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text("\(s.keyword ?? "") \(s.name)").font(pf(15, .bold)).foregroundStyle(C.text)
                ForEach(args, id: \.self) { a in
                    Text(a.name).font(pf(12)).foregroundStyle(C.dim)
                    if !a.options.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(a.options, id: \.self) { o in
                                    PickChip(label: o, on: vals[a.name] == o) { vals[a.name] = o }
                                }
                            }
                        }
                    }
                    PlainField(text: Binding(get: { vals[a.name] ?? "" }, set: { vals[a.name] = $0 }), hint: a.def ?? "직접 입력")
                }
                HStack {
                    Button("취소") { done(nil) }.font(pf(14)).foregroundStyle(C.dim).padding(12)
                    Button { done(vals) } label: {
                        Text("넣기").font(pf(14, .bold)).foregroundStyle(C.onAccent).frame(maxWidth: .infinity).padding(12)
                            .background(C.accent, in: RoundedRectangle(cornerRadius: 12))
                    }
                }
            }.padding(18)
        }
        .background(C.raised)
        .onAppear { for a in args { vals[a.name] = a.def ?? "" } }
    }
}

/** 칩 줄(최근) + «스니펫 ▾» → 검색 목록. */
struct SnippetBar: View {
    @ObservedObject var st: SnippetFieldState
    @ObservedObject private var store = SnippetStore.shared
    @State private var open = false
    var body: some View {
        if !store.list.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    Button { open = true } label: {
                        Text("스니펫 ▾").font(pf(12.5, .semibold)).foregroundStyle(C.text)
                            .padding(.horizontal, 10).padding(.vertical, 7).background(C.panel2, in: RoundedRectangle(cornerRadius: 10))
                    }
                    ForEach(store.recent()) { s in
                        Button { st.insert(s) } label: {
                            Text(s.keyword ?? String(s.name.prefix(10))).font(mono(12.5)).foregroundStyle(C.dim)
                                .padding(.horizontal, 10).padding(.vertical, 7).pill(C.panel2, C.border, r: 10)
                        }
                    }
                }
            }
            .sheet(isPresented: $open) {
                SnippetPicker { s in open = false; st.insert(s) }.presentationDetents([.large])
            }
        }
    }
}

struct SnippetPicker: View {
    let onPick: (Snippet) -> Void
    @State private var q = ""
    @ObservedObject private var store = SnippetStore.shared
    var body: some View {
        let ql = q.trimmingCharacters(in: .whitespaces).lowercased()
        let shown = ql.isEmpty ? store.list : store.list.filter {
            ($0.keyword ?? "").lowercased().contains(ql) || $0.name.lowercased().contains(ql) || $0.text.lowercased().contains(ql)
        }
        VStack(alignment: .leading, spacing: 10) {
            Text("스니펫 \(store.list.count)개").font(pf(15, .bold)).foregroundStyle(C.text)
            PlainField(text: $q, hint: "키워드·이름·내용 검색")
            List(shown) { s in
                Button { onPick(s) } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 8) {
                            if let k = s.keyword { Text(k).font(mono(13)).foregroundStyle(C.accent) }
                            Text(s.name).font(pf(13.5)).foregroundStyle(C.text).lineLimit(1)
                        }
                        Text(s.text.replacingOccurrences(of: "\n", with: " ⏎ ")).font(pf(12)).foregroundStyle(C.dim).lineLimit(1)
                    }
                }.listRowBackground(C.raised)
            }.listStyle(.plain).scrollContentBackground(.hidden)
        }
        .padding(14).background(C.raised)
    }
}

/** 한 줄 입력칸(SwiftUI). */
struct PlainField: View {
    @Binding var text: String
    let hint: String
    var axis: Axis = .horizontal
    @Environment(\.textScale) private var k
    var body: some View {
        TextField("", text: $text, prompt: Text(hint).foregroundStyle(C.dim), axis: axis)
            .font(pf(14.5 * k)).foregroundStyle(C.text).tint(C.accent)
            .textInputAutocapitalization(.never).autocorrectionDisabled()
            .padding(.horizontal, 14).padding(.vertical, 12).frame(minHeight: 46)
            .background(C.raised, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(C.border, lineWidth: 1))
    }
}

struct PickChip: View {
    let label: String
    let on: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(label).font(pf(13)).foregroundStyle(on ? C.onAccent : C.dim).lineLimit(1)
                .padding(.horizontal, 10).padding(.vertical, 8).background(on ? C.accent : C.panel2, in: RoundedRectangle(cornerRadius: 10))
        }.buttonStyle(.plain)
    }
}
