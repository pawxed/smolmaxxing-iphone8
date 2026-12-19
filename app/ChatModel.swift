import Foundation
import Darwin
import Combine

struct ChatMessage: Identifiable {
    let id = UUID()
    var role: String
    var text: String
    var stats: String = ""
    var streaming: Bool = false
}

struct Attachment: Identifiable {
    let id = UUID()
    var name: String
    var text: String
}

final class ChatModel: ObservableObject {
    let settings = SettingsStore()
    let tools = DeviceTools()
    let history = HistoryStore()

    @Published var messages: [ChatMessage] = []
    @Published var input: String = ""
    @Published var busy: Bool = false
    @Published var info: String = ""
    @Published var models: [String] = []
    @Published var showPicker: Bool = false
    @Published var attachments: [Attachment] = []
    @Published var searchContext: String = ""
    @Published var searchQuery: String = ""
    @Published var deviceContext: String = ""
    @Published var deviceLabel: String = ""
    @Published var currentModel: String = ""

    private var engineStarted = false
    private var engineHandle: UnsafeMutableRawPointer?
    private var chatDone: DispatchSemaphore?
    private var creating = false
    private var currentSessionID: UUID?
    private var bag: Set<AnyCancellable> = []

    init() {
        // nested observable objects: redraw the chat when they change
        tools.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &bag)
        history.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &bag)
    }

    func refreshModels() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let files = (try? FileManager.default.contentsOfDirectory(atPath: docs.path)) ?? []
        models = files.filter { $0.lowercased().hasSuffix(".gguf") }.sorted()
    }

    func discover() {
        guard !engineStarted else { return }
        refreshModels()
        if models.isEmpty {
            info = "No model. Copy a .gguf into SmolChat's folder with the Files app, then reopen."
        } else if models.count == 1 {
            startEngine(model: models[0])
        } else {
            showPicker = true
        }
    }

    func startEngine(model name: String) {
        guard !engineStarted else { return }
        engineStarted = true
        showPicker = false
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let path = docs.appendingPathComponent(name).path
        let s = settings.effective(for: name)
        currentModel = name
        var args = ["smolchat", "-m", path,
                    "-t", String(s.threads), "-c", String(s.context), "-b", String(s.ubatch),
                    "-n", s.predictEnabled ? String(s.predict) : "8192",
                    "--repeat-last", s.repeatLastEnabled ? String(s.repeatLast) : "0",
                    "--temp", s.tempEnabled ? String(s.temperature) : "0",
                    "--repeat-penalty", s.repeatPenaltyEnabled ? String(s.repeatPenalty) : "1.0"]
        if s.threadsBatch > 0 { args += ["-tb", String(s.threadsBatch)] }
        if s.experts > 0 { args += ["--experts", String(s.experts)] }
        if s.seedEnabled { args += ["--seed", String(s.seed)] }
        if s.noThink { args += ["--no-think"] }
        if s.spec > 0 { args += ["--spec", String(s.spec)] }
        if !s.systemPrompt.isEmpty { args += ["-s", s.systemPrompt] }
        setenv("GGML_MOE_PAGER", s.moePager ? "1" : "0", 1)
        setenv("GGML_MOE_PREFETCH", s.moePrefetch ? "1" : "0", 1)
        setenv("GGML_MOE_LFU", String(format: "%g", s.moeLFU), 1)
        if s.moePool > 0 { setenv("GGML_MOE_POOL", String(s.moePool), 1) }
        if s.moeBias > 0 { setenv("GGML_MOE_BIAS", String(format: "%g", s.moeBias), 1) }
        if s.moePrefetchK > 0 { setenv("GGML_MOE_PREFETCH_K", String(s.moePrefetchK), 1) }
        if s.moePrefetchAhead > 0 { setenv("GGML_MOE_PREFETCH_AHEAD", String(s.moePrefetchAhead), 1) }
        if s.moeReaders > 0 { setenv("GGML_MOE_READERS", String(s.moeReaders), 1) }
        setenv("GGML_CHUNK_GUIDED", s.chunkGuided ? "1" : "0", 1)
        if s.moeGroups > 0 { setenv("GGML_MOE_GROUPS", String(s.moeGroups), 1) }
        if s.moeGroupsUsed > 0 { setenv("GGML_MOE_GROUPS_USED", String(s.moeGroupsUsed), 1) }
        if s.moeKmin > 0 { setenv("GGML_MOE_KMIN", String(s.moeKmin), 1) }
        if s.moeTopp > 0 { setenv("GGML_MOE_TOPP", String(format: "%g", s.moeTopp), 1) }
        if s.moeInflight > 0 { setenv("GGML_MOE_PREFETCH_INFLIGHT", String(s.moeInflight), 1) }
        setenv("GGML_MOE_NOCACHE", s.moeNoCache ? "1" : "0", 1)
        if s.moeStats { setenv("GGML_MOE_STATS", "1", 1) } else { unsetenv("GGML_MOE_STATS") }
        if s.moeVerify { setenv("GGML_MOE_VERIFY", "1", 1) } else { unsetenv("GGML_MOE_VERIFY") }
        if s.moeQ2LutRef { setenv("GGML_MOE_Q2LUT_REF", "1", 1) } else { unsetenv("GGML_MOE_Q2LUT_REF") }
        if !s.moeTrace.isEmpty { setenv("GGML_MOE_TRACE", s.moeTrace, 1) }
        setenv("GGML_FA_EPS", String(format: "%g", s.faEps), 1)
        setenv("GGML_FA_PRUNE", s.faPrune ? "1" : "0", 1)
        setenv("GGML_Q1_LUT", s.q1Lut ? "1" : "0", 1)
        setenv("GGML_OPPROF", s.opprof ? "1" : "0", 1)
        info = "Starting the model…"
        creating = true
        DispatchQueue.global(qos: .userInteractive).async { [weak self] in
            var cArgs = args.map { strdup($0) }
            cArgs.append(nil)
            var err = [CChar](repeating: 0, count: 512)
            let handle = smolchat_engine_new(Int32(args.count), &cArgs, &err, Int32(err.count))
            cArgs.forEach { if let p = $0 { free(p) } }
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.creating = false
                if let handle = handle {
                    self.engineHandle = handle
                    self.info = ""
                } else {
                    self.engineStarted = false
                    self.currentModel = ""
                    self.info = "Model load failed: " + String(cString: err)
                }
            }
        }
    }

    // Stops generation, frees the model in-process, and optionally opens the
    // model picker afterwards — no relaunch, no HTTP server involved.
    func stopEngine(thenSwitch: Bool, onStopped: (() -> Void)? = nil) {
        guard engineStarted, !creating else {
            if thenSwitch {
                refreshModels()
                showPicker = true
            }
            onStopped?()
            return
        }
        info = "Stopping model…"
        smolchat_request_stop()
        let done = chatDone
        let handle = engineHandle
        DispatchQueue.global().async {
            _ = done?.wait(timeout: .now() + 15)
            if let handle = handle {
                smolchat_engine_free(handle)
            }
            DispatchQueue.main.async {
                self.engineStarted = false
                self.engineHandle = nil
                self.chatDone = nil
                self.currentModel = ""
                self.busy = false
                self.info = ""
                if thenSwitch {
                    self.refreshModels()
                    self.showPicker = true
                }
                onStopped?()
            }
        }
    }

    // Reloads the current model in-process with the latest settings
    // (no app relaunch): stop the engine, then start it again.
    func reloadEngine() {
        guard !currentModel.isEmpty else { return }
        let name = currentModel
        stopEngine(thenSwitch: false) { [weak self] in
            self?.startEngine(model: name)
        }
    }

    // Simulator screenshot runs only (--preview-chat): sample bubbles so the
    // CI layout job captures real chat rendering, including a waiting reply.
    func seedPreviewChat() {
        var a = ChatMessage(role: "assistant", text: "This is an **assistant** reply with a [link](https://example.com) and `code`.")
        a.stats = "128 tok, 12.30 tok/s; prompt 42 tok, 30.00 tok/s"
        var b = ChatMessage(role: "assistant", text: "", streaming: true)
        b.streaming = true
        messages = [
            ChatMessage(role: "user", text: "What is the capital of France?"),
            a,
            ChatMessage(role: "user", text: "And of Japan?"),
            b,
        ]
        currentModel = "preview.gguf"
    }

    func saveCurrentSession() {
        guard !messages.isEmpty else { return }
        let now = Date()
        let id = currentSessionID ?? UUID()
        currentSessionID = id
        let stored = messages.map { StoredMessage(role: $0.role, text: $0.text, stats: $0.stats) }
        history.upsert(ChatSession(id: id, model: currentModel, messages: stored, created: now, updated: now))
    }

    func loadSession(_ id: UUID) {
        guard let sess = history.sessions.first(where: { $0.id == id }) else { return }
        saveCurrentSession()
        if let h = engineHandle { smolchat_engine_reset(h) }
        messages = sess.messages.map { m in
            var c = ChatMessage(role: m.role, text: m.text)
            c.stats = m.stats
            return c
        }
        currentSessionID = id
    }

    func reset() {
        guard !busy else { return }
        saveCurrentSession()
        currentSessionID = nil
        if let h = engineHandle { smolchat_engine_reset(h) }
        messages = []
        attachments = []
        searchContext = ""
        searchQuery = ""
        deviceContext = ""
        deviceLabel = ""
    }

    func stop() {
        smolchat_request_stop()
    }

    func addFile(url: URL) {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard let text = try? String(contentsOf: url, encoding: .utf8) else {
            info = "That file is not readable as text."
            return
        }
        let cut = text.count > 65536
        attachments.append(Attachment(name: url.lastPathComponent + (cut ? " (truncated)" : ""),
                                      text: cut ? String(text.prefix(65536)) : text))
    }

    // Device data collected by the app, attached to the next message as
    // structured context (same mechanism as search results), never typed
    // into the user's message.
    func attachTimeContext() {
        let now = Date()
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyy-MM-dd HH:mm:ss ZZZZ"
        deviceContext = "[device context: time]\nnow: " + fmt.string(from: now)
        deviceLabel = "time"
    }

    func attachCalendarContext() {
        info = "Reading calendar…"
        tools.loadToday { [weak self] granted in
            guard let self = self else { return }
            self.info = ""
            if granted {
                self.deviceContext = self.tools.todayContext()
                self.deviceLabel = "calendar (today)"
            } else {
                self.info = "Calendar access denied (Settings > Privacy)."
            }
        }
    }

    func send() {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !(text.isEmpty && attachments.isEmpty && searchContext.isEmpty && deviceContext.isEmpty), !busy else { return }
        guard engineHandle != nil else {
            info = "No model loaded — tap the title to pick one."
            return
        }
        var payload = ""
        if !deviceContext.isEmpty {
            payload += deviceContext + "\n\n"
        }
        if !searchContext.isEmpty {
            payload += "Web search results for \"" + searchQuery + "\":\n" + searchContext + "\n\n"
        }
        payload += text
        for a in attachments {
            payload += "\n\n--- file: " + a.name + " ---\n" + a.text + "\n--- end of " + a.name + " ---"
        }
        var shown = text
        if !deviceContext.isEmpty { shown += (shown.isEmpty ? "" : "\n") + "[device: " + deviceLabel + "]" }
        if !searchContext.isEmpty { shown += (shown.isEmpty ? "" : "\n") + "[search: " + searchQuery + "]" }
        for a in attachments { shown += (shown.isEmpty ? "" : "\n") + "[" + a.name + "]" }
        attachments = []
        searchContext = ""
        searchQuery = ""
        deviceContext = ""
        deviceLabel = ""
        input = ""
        messages.append(ChatMessage(role: "user", text: shown))
        messages.append(ChatMessage(role: "assistant", text: "", streaming: true))
        let index = messages.count - 1
        busy = true
        stream(text: payload, index: index)
    }

    func tavilySearch() {
        let key = settings.effective(for: currentModel.isEmpty ? nil : currentModel).tavilyKey.trimmingCharacters(in: .whitespaces)
        let q = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else {
            info = "Type what to search for first."
            return
        }
        guard !key.isEmpty else {
            info = "Add a Tavily API key in Settings."
            return
        }
        info = "Searching…"
        Task {
            do {
                let results = try await tavily(query: q, key: key)
                await MainActor.run {
                    self.searchContext = results
                    self.searchQuery = q
                    self.info = ""
                }
            } catch {
                await MainActor.run { self.info = "Search failed: \(error.localizedDescription)" }
            }
        }
    }

    private func tavily(query: String, key: String) async throws -> String {
        var req = URLRequest(url: URL(string: "https://api.tavily.com/search")!)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        let body: [String: Any] = ["query": query, "max_results": 5, "include_answer": true, "api_key": key]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, resp) = try await URLSession.shared.data(for: req)
        if let http = resp as? HTTPURLResponse, http.statusCode != 200 {
            throw NSError(domain: "tavily", code: http.statusCode,
                          userInfo: [NSLocalizedDescriptionKey: "HTTP \(http.statusCode)"])
        }
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        var out = ""
        if let answer = json["answer"] as? String, !answer.isEmpty {
            out += "Answer: " + answer + "\n"
        }
        if let results = json["results"] as? [[String: Any]] {
            for r in results {
                if let title = r["title"] as? String, let content = r["content"] as? String {
                    out += "- " + title + ": " + content + "\n"
                }
            }
        }
        return out.isEmpty ? "No results." : out
    }

    // Direct in-process generation: no HTTP server, no loopback socket.
    // Runs on a detached task; pieces arrive through the C callback above,
    // throttled to ~8 UI updates/second.
    private func stream(text: String, index: Int) {
        guard let handle = engineHandle else { return }
        let done = DispatchSemaphore(value: 0)
        chatDone = done
        let box = StreamBox(index: index, model: self)
        let opaque = Unmanaged.passUnretained(box).toOpaque()
        Task.detached(priority: .userInitiated) {
            var stats = [CChar](repeating: 0, count: 1024)
            let ok = text.withCString { prompt in
                smolchat_engine_chat(handle, prompt, smolchatPiece, opaque, &stats, Int32(stats.count))
            }
            let finalBuffer = box.buffer
            let statsStr = String(cString: stats)
            let success = ok != 0
            DispatchQueue.main.async { [weak self] in
                self?.finish(finalBuffer, index: index, stats: statsStr, ok: success)
            }
            done.signal()
        }
    }

    func apply(_ buffer: Data, index: Int) {
        guard index < messages.count else { return }
        messages[index].text = String(decoding: buffer, as: UTF8.self)
    }

    private func finish(_ buffer: Data, index: Int, stats: String, ok: Bool) {
        apply(buffer, index: index)
        if index < messages.count {
            messages[index].streaming = false
            messages[index].stats = ok ? stats : "Error: " + stats
        }
        busy = false
        saveCurrentSession()
    }
}

final class StreamBox {
    var buffer = Data()
    var lastApply = Date()
    let index: Int
    weak var model: ChatModel?

    init(index: Int, model: ChatModel) {
        self.index = index
        self.model = model
    }

    func append(_ data: UnsafePointer<CChar>, _ len: Int) {
        buffer.append(Data(bytes: data, count: len))
        if Date().timeIntervalSince(lastApply) > 0.12 {
            lastApply = Date()
            let b = buffer
            let idx = index
            DispatchQueue.main.async { [weak model] in
                model?.apply(b, index: idx)
            }
        }
    }
}

private func smolchatPiece(data: UnsafePointer<CChar>?, len: Int32, ctx: UnsafeMutableRawPointer?) {
    guard let data = data, let ctx = ctx else { return }
    let box = Unmanaged<StreamBox>.fromOpaque(ctx).takeUnretainedValue()
    box.append(data, Int(len))
}
