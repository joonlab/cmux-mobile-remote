import SwiftUI

/*
 * P4 작업 확인 — 세션 작업 폴더의 git 변경 · 파일 · dev 서버 미리보기. 읽기 전용(안드로이드 Work.kt).
 */
private let IMG_EXT: Set<String> = ["png", "jpg", "jpeg", "gif", "webp", "bmp", "heic"]

struct WorkView: View {
    let m: Machine
    let surfaceId: String
    let cwd: String?
    @Environment(\.dismiss) private var dismiss
    @State private var tab = "git"
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button { dismiss() } label: { Text("✕").font(pf(20)).foregroundStyle(C.text).padding(8) }
                Text("작업 확인").font(pf(16, .bold)).foregroundStyle(C.text)
                Text(cwd ?? "").font(pf(11.5)).foregroundStyle(C.dim).lineLimit(1)
                Spacer()
            }.padding(.horizontal, 12).padding(.vertical, 10)
            HStack(spacing: 6) {
                ForEach([("git", "변경"), ("files", "파일"), ("preview", "미리보기")], id: \.0) { k, lb in
                    Button { tab = k } label: {
                        Text(lb).font(pf(13.5)).foregroundStyle(tab == k ? C.onAccent : C.text).padding(.horizontal, 14).padding(.vertical, 8)
                            .background(tab == k ? C.accent : C.panel2, in: RoundedRectangle(cornerRadius: 10))
                    }
                }
                Spacer()
            }.padding(.horizontal, 12).padding(.bottom, 8)
            Divider1()
            Group {
                switch tab {
                case "git": GitPane(m: m, sid: surfaceId)
                case "files": FilesPane(m: m, sid: surfaceId)
                default: PreviewPane(m: m, cwd: cwd)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }.background(C.bg)
    }
}

private struct Err: View { let msg: String; var body: some View { Text(msg).font(pf(13)).foregroundStyle(C.red).padding(14) } }
private struct Loading: View { var body: some View { Text("불러오는 중…").font(pf(13)).foregroundStyle(C.dim).padding(14) } }

private func statusName(_ x: String, _ y: String) -> String {
    if x == "?" { return "새 파일" }
    if x == "A" || y == "A" { return "추가" }
    if x == "D" || y == "D" { return "삭제" }
    if x == "R" { return "이름 바꿈" }
    if x == "U" || y == "U" { return "충돌" }
    return "수정"
}
private func statusTone(_ x: String, _ y: String) -> Color {
    if x == "?" || x == "A" { return C.green }
    if x == "D" || y == "D" { return C.red }
    if x == "U" || y == "U" { return C.amber }
    return C.accent
}

struct GitPane: View {
    let m: Machine
    let sid: String
    @State private var data: J? = nil
    @State private var err: String? = nil
    @State private var open: String? = nil
    @State private var reload = 0
    var body: some View {
        Group {
            if let p = open { DiffView(m: m, sid: sid, path: p.isEmpty ? nil : p) { open = nil } }
            else if let d = data {
                if !d.b("repo") { Err(msg: "git 저장소가 아닙니다 — «파일» 탭에서 보세요") }
                else {
                    let files = d.a("files")
                    VStack(alignment: .leading, spacing: 0) {
                        HStack(spacing: 8) {
                            Text("⎇ \(d.s("branch") ?? "?")").font(mono(13)).foregroundStyle(C.text).lineLimit(2)
                            Spacer()
                            Button("새로고침") { reload += 1 }.font(pf(13)).foregroundStyle(C.accent).padding(6)
                            if !files.isEmpty { Button("전체 diff") { open = "" }.font(pf(13)).foregroundStyle(C.accent).padding(6) }
                        }.padding(12)
                        if let s = d.s("shortstat") { Text(s).font(pf(12)).foregroundStyle(C.dim).padding(.horizontal, 12) }
                        if files.isEmpty { Text("변경 없음 — 작업 트리가 깨끗합니다").font(pf(13)).foregroundStyle(C.dim).padding(14) }
                        List(Array(files.enumerated()), id: \.offset) { _, f in
                            let x = f.s("x") ?? "", y = f.s("y") ?? "", path = f.s("path") ?? ""
                            Button { open = path } label: {
                                HStack(spacing: 10) {
                                    Text(statusName(x, y)).font(pf(11.5, .semibold)).foregroundStyle(statusTone(x, y)).frame(width: 56, alignment: .leading)
                                    Text(path).font(mono(13)).foregroundStyle(C.text).lineLimit(2)
                                }
                            }.listRowBackground(C.bg)
                        }.listStyle(.plain).scrollContentBackground(.hidden)
                    }
                }
            } else if let err { Err(msg: err) } else { Loading() }
        }
        .task(id: reload) {
            do { data = try await WorkApi.git(m, sid); err = nil } catch { err = error.localizedDescription }
        }
    }
}

struct DiffView: View {
    let m: Machine
    let sid: String
    let path: String?
    let onBack: () -> Void
    @State private var text: String? = nil
    @State private var err: String? = nil
    @State private var cut = false
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Button("‹ 목록", action: onBack).font(pf(13.5)).foregroundStyle(C.accent).padding(6)
                Text(path ?? "전체 diff").font(mono(13)).foregroundStyle(C.text).lineLimit(1)
            }.padding(10)
            if let err { Err(msg: err) }
            else if let text {
                if text.isEmpty { Text("차이 없음").font(pf(13)).foregroundStyle(C.dim).padding(14) }
                else { CodeLines(lines: text.components(separatedBy: "\n") + (cut ? ["… (너무 길어 잘림)"] : []), diff: true) }
            } else { Loading() }
        }
        .task(id: path) {
            do { let j = try await WorkApi.diff(m, sid, path); text = j.s("diff") ?? ""; cut = j.b("truncated") } catch { err = error.localizedDescription }
        }
    }
}

/** 고정폭 줄 목록 — diff 면 +/-/@@ 색. 가로로 밀어 긴 줄을 본다. */
struct CodeLines: View {
    let lines: [String]
    var diff = false
    var body: some View {
        ScrollView([.vertical, .horizontal]) {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(Array(lines.enumerated()), id: \.offset) { _, ln in
                    let (fg, bg): (Color, Color) = {
                        if !diff { return (C.textCode, .clear) }
                        if ln.hasPrefix("+++") || ln.hasPrefix("---") { return (C.dim, .clear) }
                        if ln.hasPrefix("+") { return (C.green, C.green.opacity(0.10)) }
                        if ln.hasPrefix("-") { return (C.red, C.red.opacity(0.10)) }
                        if ln.hasPrefix("@@") { return (C.violet, .clear) }
                        if ln.hasPrefix("diff --git") || ln.hasPrefix("새 파일") { return (C.text, C.panel2) }
                        return (C.textCode, .clear)
                    }()
                    Text(ln.isEmpty ? " " : ln).font(mono(12)).foregroundStyle(fg).fixedSize().padding(.vertical, 1)
                        .frame(maxWidth: .infinity, alignment: .leading).background(bg)
                }
            }.padding(.horizontal, 10).textSelection(.enabled)
        }
    }
}

private func human(_ n: Int) -> String {
    if n >= 1 << 20 { return String(format: "%.1fMB", Double(n) / 1048576) }
    if n >= 1024 { return "\(n / 1024)KB" }
    return "\(n)B"
}

struct FilesPane: View {
    let m: Machine
    let sid: String
    @State private var path = ""
    @State private var data: J? = nil
    @State private var err: String? = nil
    @State private var openFile: String? = nil
    var body: some View {
        Group {
            if let f = openFile { FileView(m: m, sid: sid, path: f) { openFile = nil } }
            else {
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        if !path.isEmpty {
                            Button("‹ 위로") { path = path.contains("/") ? String(path[..<path.lastIndex(of: "/")!]) : "" }
                                .font(pf(13.5)).foregroundStyle(C.accent).padding(6)
                        }
                        Text("/" + path).font(mono(13)).foregroundStyle(C.text).lineLimit(1)
                    }.padding(10)
                    if let err { Err(msg: err) }
                    else if let d = data {
                        List(Array(d.a("entries").enumerated()), id: \.offset) { _, e in
                            let name = e.s("name") ?? "", dir = e.b("dir"), secret = e.b("secret"), outside = e.b("outside")
                            let full = path.isEmpty ? name : "\(path)/\(name)"
                            Button { if dir { path = full } else { openFile = full } } label: {
                                HStack(spacing: 10) {
                                    Text(outside ? "↗" : dir ? "📁" : secret ? "🔒" : "📄").font(.system(size: 15))
                                    Text(name).font(pf(13.5)).foregroundStyle(secret || outside ? C.dim : C.text).lineLimit(1)
                                    Spacer()
                                    Text(outside ? "밖을 가리킴" : secret && !dir ? "비밀 — 내용 안 보냄" : dir ? "" : human(e.i("size") ?? 0))
                                        .font(pf(11.5)).foregroundStyle(C.dim)
                                }
                            }.disabled(outside || (secret && !dir)).listRowBackground(C.bg)
                        }.listStyle(.plain).scrollContentBackground(.hidden)
                    } else { Loading() }
                }
            }
        }
        .task(id: path) {
            data = nil; err = nil
            do { data = try await WorkApi.files(m, sid, path) } catch { err = error.localizedDescription }
        }
    }
}

struct FileView: View {
    let m: Machine
    let sid: String
    let path: String
    let onBack: () -> Void
    @State private var text: String? = nil
    @State private var img: UIImage? = nil
    @State private var note: String? = nil
    @State private var err: String? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Button("‹ 목록", action: onBack).font(pf(13.5)).foregroundStyle(C.accent).padding(6)
                Text(path).font(mono(13)).foregroundStyle(C.text).lineLimit(1)
            }.padding(10)
            if let note { Text(note).font(pf(12)).foregroundStyle(C.dim).padding(.horizontal, 12) }
            if let err { Err(msg: err) }
            else if let img { ScrollView { Image(uiImage: img).resizable().scaledToFit().padding(10) } }
            else if let text { CodeLines(lines: text.components(separatedBy: "\n")) }
            else if note == nil { Loading() }
        }
        .task(id: path) {
            let ext = (path as NSString).pathExtension.lowercased()
            do {
                if IMG_EXT.contains(ext) {
                    let b = try await WorkApi.raw(m, sid, path)
                    guard let i = UIImage(data: b) else { throw ApiError(msg: "그림을 못 읽었습니다") }
                    img = i
                } else {
                    let j = try await WorkApi.file(m, sid, path)
                    if j.b("binary") { note = "바이너리 파일 (\(human(j.i("size") ?? 0))) — 내용 보기 없음" }
                    else {
                        text = j.s("text") ?? ""
                        if j.b("truncated") { note = "앞 512KB 만 보입니다 (전체 \(human(j.i("size") ?? 0)))" }
                    }
                }
            } catch { err = error.localizedDescription }
        }
    }
}

struct PreviewPane: View {
    let m: Machine
    let cwd: String?
    @State private var data: J? = nil
    @State private var err: String? = nil
    @State private var url: String? = nil
    @State private var reload = 0
    var body: some View {
        Group {
            if let d = data {
                let all = d.a("ports")
                let mine = { (p: J) -> Bool in
                    guard let cwd, let c = p.s("cwd") else { return false }
                    return c == cwd || c.hasPrefix(cwd + "/")
                }
                let sorted = all.sorted { a, b in mine(a) != mine(b) ? mine(a) : (a.i("port") ?? 0) < (b.i("port") ?? 0) }
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        Text("\(m.label)에서 열려 있는 포트 — 누르면 폰에서 엽니다").font(pf(12.5)).foregroundStyle(C.dim)
                        Spacer()
                        Button("새로고침") { reload += 1 }.font(pf(13)).foregroundStyle(C.accent).padding(6)
                    }.padding(12)
                    List(Array(sorted.enumerated()), id: \.offset) { _, p in
                        let port = p.i("port") ?? 0
                        Button { url = "\(WorkApi.previewBase(m))/__cmr/open?port=\(port)" } label: {
                            HStack(spacing: 10) {
                                Text(":\(port)").font(mono(15, .semibold)).foregroundStyle(mine(p) ? C.accent : C.text).frame(width: 72, alignment: .leading)
                                VStack(alignment: .leading) {
                                    Text(p.s("command") ?? "").font(pf(13)).foregroundStyle(C.text)
                                    Text(p.s("cwd") ?? "").font(pf(11)).foregroundStyle(C.dim).lineLimit(1)
                                }
                                Spacer()
                                if mine(p) { Text("이 세션").font(pf(11)).foregroundStyle(C.accent).padding(.horizontal, 6).padding(.vertical, 1).pill(.clear, C.accent, r: 6) }
                            }
                        }.listRowBackground(C.bg)
                    }.listStyle(.plain).scrollContentBackground(.hidden)
                }
            } else if let err { Err(msg: err) } else { Loading() }
        }
        .task(id: reload) {
            do { data = try await WorkApi.ports(m); err = nil } catch { err = error.localizedDescription }
        }
        .fullScreenCover(item: Binding(get: { url.map { IdStr(id: $0) } }, set: { url = $0?.id })) { u in
            WebScreen(title: u.id.components(separatedBy: "port=").last.map { ":" + $0 } ?? "", url: u.id) { url = nil }
        }
    }
}

struct IdStr: Identifiable { let id: String }
