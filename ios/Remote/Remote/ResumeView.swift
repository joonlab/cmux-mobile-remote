import SwiftUI

/**
 * 기록 앱 → 이어가기(cmuxremote://resume/{sid}). 세 맥 모두에 resume-check 를 물은 뒤 사람이 맥을 직접 고른다(기본값 없음).
 * 한 맥에서 이미 돌고 있으면 다른 맥 버튼은 막는다 — 두 맥 운용 규칙 1. 에이전트도 같은 검사를 다시 한다.
 */
struct ResumeSheet: View {
    let sid: String
    let title: String?
    @ObservedObject var store: Store
    let onOpen: (Sel) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var checks: [String: Result<J, Error>] = [:]
    @State private var busy: String? = nil
    @State private var msg: String? = nil
    @State private var skip = false

    private func check() async {
        await withTaskGroup(of: (String, Result<J, Error>).self) { g in
            for m in MACHINES {
                g.addTask { do { return (m.key, .success(try await Api.resumeCheck(m, sid))) } catch { return (m.key, .failure(error)) } }
            }
            for await (k, r) in g { checks[k] = r }
        }
    }

    var body: some View {
        let runningOn: (Machine, String)? = MACHINES.lazy.compactMap { m -> (Machine, String)? in
            guard case .success(let d)? = checks[m.key] else { return nil }
            if d.o("live") != nil { return (m, "\(m.label) cmux 에서 실행 중") }
            if let ow = d.o("owner"), ow.b("alive"), let hm = machineOfHand(ow.s("host")) { return (hm, "\(hm.label) 에서 진행 중(pid \(ow.i("pid") ?? 0))") }
            return nil
        }.first
        let name = title ?? checks.values.compactMap { r -> String? in if case .success(let d) = r { return d.s("name") }; return nil }.first ?? String(sid.prefix(8))
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text("이어가기").font(pf(16, .bold)).foregroundStyle(C.text)
                Text(name).font(pf(14, .semibold)).foregroundStyle(C.text).lineLimit(2)
                Note("세션 \(sid.prefix(8)) — 고른 맥의 cmux 에 새 워크스페이스를 만들고 claude --resume 으로 되살립니다")
                if let r = runningOn { Note("⛔ \(r.1) — 한 세션은 한 맥에서만 진행합니다", color: C.amber) }
                ForEach(MACHINES) { m in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(m.label).font(pf(14, .bold)).foregroundStyle(C.text)
                        switch checks[m.key] {
                        case nil: Note("확인하는 중…")
                        case .failure(let e)?: Note(e.localizedDescription, color: C.red)
                        case .success(let d)?:
                            if let c = d.s("cwd") { Note(shortPath(c) + (d.b("cwdExists") ? "" : " (이 맥에 없음)")) }
                            let action = d.s("action") ?? ""
                            Note(d.s("reason") ?? "", color: action == "resume" ? C.green : action == "open" ? C.accent : action == "confirm" ? C.amber : C.red)
                            if let live = d.o("live") {
                                actBtn("이 탭 열기", busy == nil) { onOpen(Sel(machineKey: m.key, surfaceId: (live.s("surfaceId") ?? "").uppercased())) }
                            } else if action == "resume" || action == "confirm" {
                                let mode = store.states[m.key]?.sendMode
                                let ok = runningOn == nil && sendOpen(mode)
                                actBtn(busy == m.key ? "만드는 중…" : action == "confirm" ? "확인 없이 \(m.label)에서 이어가기" : "\(m.label)에서 이어가기", ok && busy == nil) {
                                    busy = m.key; msg = nil
                                    Task {
                                        do {
                                            let res = try await Api.resume(m, sid, force: action == "confirm", skip: skip)
                                            let sf = (res["surfaces"] as? [Any])?.first as? String
                                            if let sf, !sf.isEmpty {
                                                onOpen(res.b("already") ? Sel(machineKey: m.key, surfaceId: sf.uppercased())
                                                       : Sel(machineKey: m.key, surfaceId: sf.uppercased(), kind: "shell", title: "↩ \(name)", autoChat: true))
                                            } else { msg = "워크스페이스는 만들었지만 탭 id 를 못 받았습니다" }
                                        } catch { msg = error.localizedDescription; await check() }
                                        busy = nil
                                    }
                                }
                                if !sendOpen(mode) { Note(sendClosedReason(mode)) }
                            }
                        }
                    }.padding(12).frame(maxWidth: .infinity, alignment: .leading).background(C.panel2, in: RoundedRectangle(cornerRadius: 12))
                }
                HStack(spacing: 6) {
                    PickChip(label: "권한 확인 그대로", on: !skip) { skip = false }
                    PickChip(label: "권한 건너뛰기", on: skip) { skip = true }
                }
                if let msg { Note(msg, color: C.red) }
                Button("닫기") { dismiss() }.font(pf(14)).foregroundStyle(C.dim).padding(12)
            }.padding(18)
        }
        .background(C.raised)
        .task(id: sid) { await check() }
    }

    private func actBtn(_ label: String, _ enabled: Bool, _ a: @escaping () -> Void) -> some View {
        Button(action: a) {
            Text(label).font(pf(14, .bold)).foregroundStyle(enabled ? C.onAccent : C.dim).frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12).padding(.vertical, 11).background(enabled ? C.accent : C.panel, in: RoundedRectangle(cornerRadius: 10))
        }.disabled(!enabled)
    }
}
