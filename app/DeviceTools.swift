import Foundation
import EventKit
import AVFoundation
import Speech

final class DeviceTools: ObservableObject {
    private let store = EKEventStore()
    @Published var today: [EKEvent] = []
    @Published var reminders: [EKReminder] = []
    @Published var status: String = ""

    static let time: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()

    func loadToday() {
        loadToday { _ in }
    }

    // Asks for calendar permission, then collects today's events from EventKit.
    // The completion runs on the main queue with whether access was granted.
    func loadToday(completion: @escaping (Bool) -> Void) {
        store.requestAccess(to: .event) { [weak self] granted, _ in
            guard let self = self else {
                DispatchQueue.main.async { completion(false) }
                return
            }
            guard granted else {
                DispatchQueue.main.async {
                    self.status = "Calendar access denied (Settings > Privacy)."
                    completion(false)
                }
                return
            }
            let cal = Calendar.current
            let start = cal.startOfDay(for: Date())
            let end = cal.date(byAdding: .day, value: 1, to: start) ?? start
            let pred = self.store.predicateForEvents(withStart: start, end: end, calendars: nil)
            let list = self.store.events(matching: pred).sorted { $0.startDate < $1.startDate }
            DispatchQueue.main.async {
                self.today = list
                completion(true)
            }
        }
    }

    // Structured context collected from EventKit for the model (not typed by the user).
    func todayContext() -> String {
        var lines = ["[device context: calendar, today]"]
        if today.isEmpty {
            lines.append("- no events today")
        }
        for e in today {
            let calName = e.calendar?.title ?? "calendar"
            lines.append("- \(DeviceTools.time.string(from: e.startDate))–\(DeviceTools.time.string(from: e.endDate)) \(e.title ?? "untitled") (\(calName))")
        }
        return lines.joined(separator: "\n")
    }

    func addEvent(title: String, start: Date) {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        store.requestAccess(to: .event) { [weak self] granted, _ in
            guard let self = self, granted else { return }
            let e = EKEvent(eventStore: self.store)
            e.title = t
            e.startDate = start
            e.endDate = start.addingTimeInterval(3600)
            e.calendar = self.store.defaultCalendarForNewEvents
            try? self.store.save(e, span: .thisEvent)
            self.loadToday()
        }
    }

    func removeEvent(_ e: EKEvent) {
        try? store.remove(e, span: .thisEvent)
        loadToday()
    }

    func summary() -> String {
        if today.isEmpty { return "No events today." }
        return today.map { DeviceTools.time.string(from: $0.startDate) + " " + ($0.title ?? "untitled") }.joined(separator: "\n")
    }

    func loadReminders() {
        store.requestAccess(to: .reminder) { [weak self] granted, _ in
            guard let self = self, granted else { return }
            let pred = self.store.predicateForReminders(in: nil)
            self.store.fetchReminders(matching: pred) { items in
                let list = (items ?? []).filter { !$0.isCompleted }
                DispatchQueue.main.async { self.reminders = list }
            }
        }
    }

    func addReminder(title: String) {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        store.requestAccess(to: .reminder) { [weak self] granted, _ in
            guard let self = self, granted else { return }
            let r = EKReminder(eventStore: self.store)
            r.title = t
            r.calendar = self.store.defaultCalendarForNewReminders()
            try? self.store.save(r, commit: true)
            self.loadReminders()
        }
    }

    func completeReminder(_ r: EKReminder) {
        r.isCompleted = true
        try? store.save(r, commit: true)
        loadReminders()
    }
}

final class SpeechInput: ObservableObject {
    @Published var listening = false
    @Published var transcript = ""
    var onText: ((String) -> Void)?
    var onStop: (() -> Void)?

    private let recognizer = SFSpeechRecognizer()
    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?

    func toggle() {
        if listening { stop() } else { start() }
    }

    private func start() {
        SFSpeechRecognizer.requestAuthorization { [weak self] status in
            guard status == .authorized else { return }
            AVAudioSession.sharedInstance().requestRecordPermission { ok in
                guard ok else { return }
                DispatchQueue.main.async { self?.begin() }
            }
        }
    }

    private func begin() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.record, mode: .measurement, options: .duckOthers)
        try? session.setActive(true, options: .notifyOthersOnDeactivation)
        request = SFSpeechAudioBufferRecognitionRequest()
        request?.shouldReportPartialResults = true
        let node = engine.inputNode
        node.installTap(onBus: 0, bufferSize: 1024, format: node.outputFormat(forBus: 0)) { [weak self] buf, _ in
            self?.request?.append(buf)
        }
        engine.prepare()
        try? engine.start()
        listening = true
        if let req = request {
            task = recognizer?.recognitionTask(with: req) { [weak self] result, _ in
                guard let self = self, let r = result else { return }
                let text = r.bestTranscription.formattedString
                DispatchQueue.main.async {
                    self.transcript = text
                    self.onText?(text)
                }
            }
        }
    }

    func stop() {
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        request?.endAudio()
        task?.cancel()
        request = nil
        task = nil
        try? AVAudioSession.sharedInstance().setActive(false)
        listening = false
        onStop?()
    }
}

final class Speaker {
    private let synth = AVSpeechSynthesizer()

    func speak(_ text: String) {
        if synth.isSpeaking { synth.stopSpeaking(at: .immediate) }
        let u = AVSpeechUtterance(string: text)
        u.rate = AVSpeechUtteranceDefaultSpeechRate
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio, options: .duckOthers)
        try? AVAudioSession.sharedInstance().setActive(true)
        synth.speak(u)
    }
}
