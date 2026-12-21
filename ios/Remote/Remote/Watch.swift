import Foundation
import UserNotifications
import BackgroundTasks
import UIKit
import CryptoKit

/*
 * P1 알림(안드로이드 Notify.kt) — iOS 는 상주 포그라운드 서비스가 없다. 대체:
 *  ① 앱이 떠 있는 동안 맥마다 /events 롱폴 → 로컬 알림(권한·질문은 소리, 턴 완료는 조용히)
 *  ② 백그라운드로 가면 짧은 백그라운드 시간 동안 이어 받고, BGAppRefresh(시스템이 정하는 주기)로 /sessions 를 한 번씩 본다
 *  ③ 권한 알림에 1/2/No 버튼 — 앱 시트와 같은 answer/permission API(에이전트가 sig 를 다시 대조, 바뀌었으면 409).
 *     잠금화면에서 누르면 잠금 해제부터(.authenticationRequired)
 * 원칙: 세션당 알림 하나(식별자 = 맥:세션, 같은 식별자로 갈아 끼움). 작업 중 진행 알림(Live Update)은 없다 — README.
 */
@MainActor
final class Watch: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    static let shared = Watch()
    static let refreshId = "kr.joonlab.cmuxremote.refresh"
    @Published var enabled = UserDefaults.standard.object(forKey: "ui.watch") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(enabled, forKey: "ui.watch")
            if enabled { UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }; start() } else { stop() }
        }
    }
    var visible = false
    /** 다른 앱 링크·알림 탭 → 루트가 받아 연다. */
    var onOpen: ((URL) -> Void)?

    private var tasks: [Task<Void, Never>] = []
    /** 맥별 /events 실패 문구(안드로이드 상주 알림의 «연결 안 됨») — 목록 머리 아래에 띄운다. */
    @Published var errors: [String: String] = [:]
    // 식별자 → blocked · progress · done / 막힘 sig(없으면 ""). 앱이 다시 떠도(백그라운드 새로고침) 같은 알림을
    // 소리 내며 다시 올리지 않게 UserDefaults 에 둔다.
    private var shown: [String: String] = UserDefaults.standard.dictionary(forKey: "watch.shown") as? [String: String] ?? [:] {
        didSet { UserDefaults.standard.set(shown, forKey: "watch.shown") }
    }
    private var shownSig: [String: String] = UserDefaults.standard.dictionary(forKey: "watch.sig") as? [String: String] ?? [:] {
        didSet { UserDefaults.standard.set(shownSig, forKey: "watch.sig") }
    }
    private var snaps: [String: [J]] = [:]
    private var bgTask: UIBackgroundTaskIdentifier = .invalid

    func setup() {
        let c = UNUserNotificationCenter.current()
        c.delegate = self
        // -qaNoAuth: 시뮬레이터 QA 때 알림 허용 창이 화면을 가리지 않게(개발 전용 실행 인자)
        if enabled && !ProcessInfo.processInfo.arguments.contains("-qaNoAuth") { c.requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in } }
        restoreCategories()
        BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.refreshId, using: nil) { t in
            Task { @MainActor in await Watch.shared.backgroundCheck(t as! BGAppRefreshTask) }
        }
    }

    func start() {
        guard enabled, tasks.isEmpty else { return }
        for m in MACHINES { tasks.append(Task { await poll(m) }) }
    }

    func stop() { tasks.forEach { $0.cancel() }; tasks = []; errors = [:] }

    /** 백그라운드로 — 짧은 시간 동안 롱폴을 이어 가고, 새로고침 작업을 예약한다. */
    func enteredBackground() {
        visible = false
        schedule()
        guard enabled else { return }
        bgTask = UIApplication.shared.beginBackgroundTask(withName: "watch") { [weak self] in
            Task { @MainActor in self?.endBg() }
        }
    }
    func enteredForeground() { visible = true; endBg(); start() }
    private func endBg() {
        if bgTask != .invalid { UIApplication.shared.endBackgroundTask(bgTask); bgTask = .invalid }
    }

    func schedule() {
        guard enabled else { return }
        let r = BGAppRefreshTaskRequest(identifier: Self.refreshId)
        r.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
        try? BGTaskScheduler.shared.submit(r)
    }

    private func backgroundCheck(_ t: BGAppRefreshTask) async {
        schedule()
        let job = Task {
            for m in MACHINES {
                // /sessions 의 prompt 는 줄 하나로 줄인 것이라 sig·선택지가 없다 — 롱폴과 같은 /events 스냅숏(after 없음 =
                // 바로 돌려줌, 막힌 탭엔 sig·options 가 든 prompt 전체)을 한 번 받는다(안드로이드 Notify.kt 와 같은 출처)
                if let d = try? await Api.events(m, after: nil, epoch: nil, wait: 0) {
                    snaps[m.key] = d.a("tabs")
                    apply(m, quiet: false)
                }
            }
        }
        t.expirationHandler = { job.cancel() }
        await job.value
        t.setTaskCompleted(success: true)
    }

    private func poll(_ m: Machine) async {
        var epoch: String? = nil
        var cursor: Int? = nil
        var backoff = 5.0
        while !Task.isCancelled {
            do {
                let d = try await Api.events(m, after: cursor, epoch: epoch, wait: 25)
                if d.b("reset") || d["tabs"] != nil {
                    let first = epoch == nil
                    snaps[m.key] = d.a("tabs")
                    apply(m, quiet: first)
                }
                let gone = d.a("events").filter { $0.s("kind") == "gone" }.compactMap { $0.s("surfaceId") }
                for sid in gone { forget("\(m.key):\(sid)") }
                epoch = d.s("epoch"); cursor = d.i("cursor")
                if errors[m.key] != nil { errors.removeValue(forKey: m.key) }
                backoff = 5
            } catch {
                if Task.isCancelled { break }
                errors[m.key] = error.localizedDescription
                try? await Task.sleep(for: .seconds(backoff))
                backoff = min(backoff * 2, 60)
            }
        }
    }

    private func tagOf(_ m: Machine, _ t: J) -> String { "\(m.key):\(t.s("sessionId") ?? t.s("surfaceId") ?? "")" }

    private func rank(_ s: String) -> Int {
        switch s { case "permission", "question": return 0; case "running": return 1; case "workflow": return 2; case "background": return 3; default: return 9 }
    }

    private func apply(_ m: Machine, quiet: Bool) {
        var bySession: [String: J] = [:]
        for t in snaps[m.key] ?? [] {
            let tag = tagOf(m, t)
            if let o = bySession[tag], rank(o.s("status") ?? "") <= rank(t.s("status") ?? "") { continue }
            bySession[tag] = t
        }
        for (tag, t) in bySession {
            switch t.s("status") ?? "" {
            case "permission", "question":
                let sig = t.o("prompt")?.s("sig") ?? ""
                if shown[tag] != "blocked" || shownSig[tag] != sig {
                    let fresh = shown[tag] != "blocked"
                    post(blocked(m, t, tag: tag), id: tag, silent: quiet || visible || !fresh)
                    shown[tag] = "blocked"; shownSig[tag] = sig
                }
            case "running", "workflow", "background":
                // 진행 알림(안드로이드 Live Update)은 없다 — 지금 떠 있는 막힘 알림만 «진행 중»으로 정리
                if shown[tag] == "blocked" { remove(tag) }
                shown[tag] = "progress"; shownSig.removeValue(forKey: tag)
            default:
                if shown[tag] == "progress" || shown[tag] == "blocked" {
                    let c = base(m, t)
                    c.body = "턴 완료 — 입력을 기다립니다"
                    c.interruptionLevel = .passive
                    post(c, id: tag, silent: true)
                    shown[tag] = "done"; shownSig.removeValue(forKey: tag)
                }
            }
        }
        for tag in shown.keys where tag.hasPrefix("\(m.key):") && bySession[tag] == nil {
            // 끝난 알림은 그대로 두고 기록만 지운다(UserDefaults 에 쌓이지 않게)
            if shown[tag] != "done" { forget(tag) } else { shown.removeValue(forKey: tag) }
        }
    }

    private func forget(_ tag: String) {
        if shown.removeValue(forKey: tag) != nil { remove(tag); shownSig.removeValue(forKey: tag) }
    }

    private func remove(_ id: String) {
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [id])
    }

    private func base(_ m: Machine, _ t: J) -> UNMutableNotificationContent {
        let c = UNMutableNotificationContent()
        c.title = t.s("cleanTitle") ?? "(제목 없음)"
        c.subtitle = m.label
        c.threadIdentifier = m.key
        c.userInfo = ["url": "cmuxremote://tab/\(m.key)/\(t.s("surfaceId") ?? "")", "machine": m.key, "surfaceId": t.s("surfaceId") ?? ""]
        return c
    }

    private func blocked(_ m: Machine, _ t: J, tag: String) -> UNMutableNotificationContent {
        let c = base(m, t)
        let p = t.o("prompt")
        let isPerm = t.s("status") == "permission"
        if isPerm {
            let head = [p?.s("title"), p?.s("line").flatMap { $0.isEmpty ? nil : $0 }].compactMap { $0 }.joined(separator: " · ")
            var body = head.isEmpty ? (p?.s("question") ?? "권한을 기다립니다") : head
            let opts = p?.a("options") ?? []
            for o in opts { body += "\n\(o.i("n") ?? 0). \(o.s("label") ?? "")" }
            c.body = body
            if let sig = p?.s("sig"), !opts.isEmpty {
                // 범주 이름은 sig 의 SHA-256 앞 16자 — 프로세스마다 바뀌는 hashValue 를 쓰면 앱이 다시 뜬 뒤 버튼이 사라진다
                let cat = "perm-" + SHA256.hash(data: Data(sig.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
                let btns: [[String: Any]] = permButtons(opts).map { ["n": $0.i("n") ?? 0, "label": $0.s("label") ?? ""] }
                register(Self.category(cat, btns))
                c.categoryIdentifier = cat
                c.userInfo["buttons"] = btns
                c.userInfo["sig"] = sig
                c.userInfo["labels"] = Dictionary(uniqueKeysWithValues: opts.map { ("n\($0.i("n") ?? 0)", $0.s("label") ?? "") })
            }
        } else {
            c.body = t.s("askText") ?? "질문에 답해 주세요"
            c.categoryIdentifier = "question"
        }
        c.interruptionLevel = .active
        return c
    }

    private static func category(_ id: String, _ btns: [[String: Any]]) -> UNNotificationCategory {
        let acts = btns.map { o -> UNNotificationAction in
            let n = o.i("n") ?? 0
            let full = o.s("label") ?? ""
            let l = full.count > 24 ? String(full.prefix(23)) + "…" : full
            return UNNotificationAction(identifier: "n\(n)", title: "\(n). \(l)",
                                        options: full.lowercased().hasPrefix("no") ? [.authenticationRequired, .destructive] : [.authenticationRequired])
        }
        return UNNotificationCategory(identifier: id, actions: acts, intentIdentifiers: [])
    }

    /** 앱이 다시 뜨면 범주가 비어 있다 — 아직 떠 있는 권한 알림(userInfo 의 buttons)에서 범주를 되살린다. */
    private func restoreCategories() {
        let c = UNUserNotificationCenter.current()
        c.setNotificationCategories([UNNotificationCategory(identifier: "question", actions: [], intentIdentifiers: [])])
        c.getDeliveredNotifications { ns in
            let found: [(String, [[String: Any]])] = ns.compactMap { n in
                let ct = n.request.content
                guard ct.categoryIdentifier.hasPrefix("perm-"), let b = ct.userInfo["buttons"] as? [[String: Any]] else { return nil }
                return (ct.categoryIdentifier, b)
            }
            nonisolated(unsafe) let list = found
            Task { @MainActor in
                for (id, b) in list where Watch.shared.categories[id] == nil { Watch.shared.register(Self.category(id, b)) }
            }
        }
    }

    private var categories: [String: UNNotificationCategory] = [:]
    private func register(_ cat: UNNotificationCategory) {
        categories[cat.identifier] = cat
        if categories.count > 30 { categories.removeValue(forKey: categories.keys.first { $0 != cat.identifier }!) }
        let all = Set(categories.values).union([UNNotificationCategory(identifier: "question", actions: [], intentIdentifiers: [])])
        UNUserNotificationCenter.current().setNotificationCategories(all)
    }

    /** 버튼은 셋까지 — 1번 · (2번이 모드 전환이 아니면 2번) · 마지막 «No». 모드 전환은 앱에서만(Notify.kt 실측). */
    private func permButtons(_ all: [J]) -> [J] {
        let lbl = { (o: J) in (o.s("label") ?? "").lowercased() }
        let no = all.last { lbl($0).hasPrefix("no") }
        let yes = all.filter { o in (no == nil || o.i("n") != no?.i("n")) && !lbl(o).contains("mode") }
        return Array(yes.prefix(no != nil ? 2 : 3)) + (no.map { [$0] } ?? [])
    }

    private func post(_ c: UNMutableNotificationContent, id: String, silent: Bool) {
        if !silent { c.sound = .default }
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: c, trigger: nil))
    }

    // MARK: 알림 응답

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent n: UNNotification) async -> UNNotificationPresentationOptions {
        // 앱을 보는 중 — 소리 없이 목록에만(이미 보고 있다)
        [.list]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive r: UNNotificationResponse) async {
        let info = r.notification.request.content.userInfo
        let id = r.notification.request.identifier
        let title = r.notification.request.content.title
        let sub = r.notification.request.content.subtitle
        let act = r.actionIdentifier
        if act.hasPrefix("n"), let n = Int(act.dropFirst()), let mk = info["machine"] as? String, let m = await MainActor.run(body: { machine(mk) }),
           let sid = info["surfaceId"] as? String, let sig = info["sig"] as? String {
            let label = (info["labels"] as? [String: String])?[act] ?? "\(n)"
            let msg: String
            do {
                let res = try await Api.answerPermission(m, sid, sig: sig, n: n)
                msg = res.b("ok") ? "답함 — \(n). \(label)" : "눌렀지만 화면이 그대로입니다 — 앱에서 확인하세요"
            } catch let e as ApiError where e.code == 409 {
                msg = "화면이 바뀌어 누르지 않았습니다 — 눌러서 앱에서 보기"
            } catch { msg = "실패: \(error.localizedDescription)" }
            let c = UNMutableNotificationContent()
            c.title = title; c.subtitle = sub; c.body = msg; c.userInfo = ["url": info["url"] ?? ""]
            c.interruptionLevel = .passive
            try? await center.add(UNNotificationRequest(identifier: id, content: c, trigger: nil))
            return
        }
        if act == UNNotificationDefaultActionIdentifier, let s = info["url"] as? String, let u = URL(string: s) {
            await MainActor.run { Watch.shared.onOpen?(u) }
        }
    }
}
