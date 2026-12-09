import Foundation
import AVFoundation
import Speech

/**
 * 누르고-말하고-다시 누르기 받아쓰기(안드로이드 Attach.kt Dictation → iOS Speech).
 * 켜져 있는 동안은 인식 덩어리가 끝날 때마다(최종 결과·약 1분 한도·오류) 그 글을 모으고 곧바로 다시 듣는다.
 * 멈춤을 누르면 모은 글 전체를 한 번에 돌려준다. 보내지는 않는다(입력칸에만).
 */
@MainActor
final class Dictation: ObservableObject {
    @Published private(set) var active = false
    @Published private(set) var preview = ""
    @Published var error: String? = nil
    var onFinish: (String) -> Void = { _ in }

    private let rec = SFSpeechRecognizer(locale: Locale(identifier: "ko-KR"))
    private let engine = AVAudioEngine()
    private var req: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var done: [String] = []
    private var partial = ""
    private var stopping = false
    private var gen = 0

    private func show() { preview = (done + [partial]).filter { !$0.isEmpty }.joined(separator: " ") }

    func start() {
        guard !active else { return }
        error = nil
        SFSpeechRecognizer.requestAuthorization { st in
            Task { @MainActor in
                guard st == .authorized else { self.error = "음성 인식 권한이 없어 받아쓸 수 없습니다(설정 → 개인정보 보호)"; return }
                AVAudioApplication.requestRecordPermission { ok in
                    Task { @MainActor in
                        guard ok else { self.error = "마이크 권한이 없어 받아쓸 수 없습니다"; return }
                        self.begin()
                    }
                }
            }
        }
    }

    private func begin() {
        guard let rec, rec.isAvailable else { error = "이 기기에서 한국어 음성 인식을 쓸 수 없습니다"; return }
        do {
            let s = AVAudioSession.sharedInstance()
            try s.setCategory(.record, mode: .measurement, options: .duckOthers)
            try s.setActive(true, options: .notifyOthersOnDeactivation)
            let input = engine.inputNode
            input.removeTap(onBus: 0)
            input.installTap(onBus: 0, bufferSize: 1024, format: input.outputFormat(forBus: 0)) { [weak self] buf, _ in
                self?.req?.append(buf)
            }
            engine.prepare()
            try engine.start()
        } catch { self.error = "듣기 실패: \(error.localizedDescription)"; return }
        done = []; partial = ""; stopping = false; preview = ""
        active = true
        next()
    }

    /** 덩어리 하나 듣기 — 끝나면(최종·오류) 모으고 다시. */
    private func next() {
        guard active, !stopping, let rec else { finish(); return }
        gen += 1
        let my = gen
        let r = SFSpeechAudioBufferRecognitionRequest()
        r.shouldReportPartialResults = true
        if rec.supportsOnDeviceRecognition { r.requiresOnDeviceRecognition = true }   // 오프라인 우선
        r.addsPunctuation = true
        req = r
        task = rec.recognitionTask(with: r) { [weak self] res, err in
            Task { @MainActor in
                guard let self, my == self.gen else { return }
                if let res {
                    self.partial = res.bestTranscription.formattedString
                    self.show()
                    if res.isFinal { self.commit(); if self.stopping { self.finish() } else { self.next() } ; return }
                }
                if err != nil {
                    self.commit()
                    if self.stopping { self.finish() }
                    else { DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { if self.active && my == self.gen { self.next() } } }
                }
            }
        }
    }

    private func commit() {
        if !partial.trimmingCharacters(in: .whitespaces).isEmpty { done.append(partial) }
        partial = ""; show()
    }

    /** 멈춤 — 듣던 덩어리의 최종 결과를 받고 끝낸다. 1.5초 안에 안 오면 들은 데까지로. */
    func stop() {
        guard active, !stopping else { return }
        stopping = true
        req?.endAudio()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.finish() }
    }

    private func finish() {
        guard active else { return }
        active = false
        gen += 1
        commit()
        task?.cancel(); task = nil; req = nil
        if engine.isRunning { engine.stop() }
        engine.inputNode.removeTap(onBus: 0)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        let text = done.joined(separator: " ").trimmingCharacters(in: .whitespaces)
        preview = ""
        if !text.isEmpty { onFinish(text) }
    }

    func release() { stopping = true; finish() }
}
