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

    private var task: Task<Void, Never>?
    private var engineStarted = false
    private var engineDone: DispatchSemaphore?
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
        var args = ["smolchat", "-m", path, "--serve", "8080", "--host", "127.0.0.1",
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
        let done = DispatchSemaphore(value: 0)
        engineDone = done
        DispatchQueue.global(qos: .userInteractive).async {
            var cArgs = args.map { strdup($0) }
            cArgs.append(nil)
            _ = smolchat_main(Int32(args.count), &cArgs)
            done.signal()
        }
        waitForServer(300)
    }

    // Stops the in-process engine (generation aborted, server loop ended, model
    // freed) and optionally opens the model picker afterwards — no relaunch.
    func stopEngine(thenSwitch: Bool, onStopped: (() -> Void)? = nil) {
        guard engineStarted else {
            if thenSwitch {
                refreshModels()
                showPicker = true
            }
            onStopped?()
            return
        }
        info = "Stopping model…"
        task?.cancel()
        smolchat_request_stop()
        let done = engineDone
        DispatchQueue.global().async {
            _ = done?.wait(timeout: .now() + 15)
            DispatchQueue.main.async {
                self.engineStarted = false
                self.engineDone = nil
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
        var req = URLRequest(url: URL(string: "http://127.0.0.1:8080/reset")!)
        req.httpMethod = "POST"
        req.setValue("1", forHTTPHeaderField: "X-Smolchat")
        URLSession.shared.dataTask(with: req).resume()
        messages = sess.messages.map { m in
            var c = ChatMessage(role: m.role, text: m.text)
            c.stats = m.stats
            return c
        }
        currentSessionID = id
    }

    private func waitForServer(_ tries: Int) {
        guard tries > 0 else {
            info = "The server did not start."
            return
        }
        var req = URLRequest(url: URL(string: "http://127.0.0.1:8080/")!)
        req.timeoutInterval = 2
        URLSession.shared.dataTask(with: req) { [weak self] _, resp, _ in
            DispatchQueue.main.async {
                guard let self = self else { return }
                if let http = resp as? HTTPURLResponse, http.statusCode == 200 {
                    self.info = ""
                } else {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.waitForServer(tries - 1) }
                }
            }
        }.resume()
    }

    func reset() {
        guard !busy else { return }
        saveCurrentSession()
        currentSessionID = nil
        var req = URLRequest(url: URL(string: "http://127.0.0.1:8080/reset")!)
        req.httpMethod = "POST"
        req.setValue("1", forHTTPHeaderField: "X-Smolchat")
        URLSession.shared.dataTask(with: req).resume()
        messages = []
        attachments = []
        searchContext = ""
        searchQuery = ""
        deviceContext = ""
        deviceLabel = ""
    }

    func stop() {
        task?.cancel()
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
        task = Task { await self.stream(text: payload, index: index) }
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

    private func stream(text: String, index: Int) async {
        guard let url = URL(string: "http://127.0.0.1:8080/chat") else { return }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("1", forHTTPHeaderField: "X-Smolchat")
        req.setValue("text/plain", forHTTPHeaderField: "Content-Type")
        req.httpBody = Data(text.utf8)
        var buffer = Data()
        var count = 0
        var lastApply = Date()
        do {
            let (bytes, _) = try await URLSession.shared.bytes(for: req)
            for try await byte in bytes {
                if Task.isCancelled { break }
                buffer.append(byte)
                count += 1
                // Throttle UI updates: at most ~8/second. Applying per chunk
                // made the list re-render constantly and the text stutter.
                if count % 16 == 0 && Date().timeIntervalSince(lastApply) > 0.12 {
                    let b = buffer
                    lastApply = Date()
                    await MainActor.run { self.apply(b, index: index) }
                }
            }
        } catch {
            if !Task.isCancelled {
                await MainActor.run { self.setError(error.localizedDescription, index: index) }
            }
        }
        let b = buffer
        await MainActor.run { self.finish(b, index: index) }
    }

    private func apply(_ buffer: Data, index: Int) {
        guard index < messages.count else { return }
        if let cut = buffer.firstIndex(of: 0x1E) {
            messages[index].text = String(decoding: buffer[..<cut], as: UTF8.self)
            messages[index].stats = String(decoding: buffer[buffer.index(after: cut)...], as: UTF8.self)
        } else {
            messages[index].text = String(decoding: buffer, as: UTF8.self)
        }
    }

    private func setError(_ message: String, index: Int) {
        guard index < messages.count else { return }
        messages[index].stats = "Error: " + message
    }

    private func finish(_ buffer: Data, index: Int) {
        apply(buffer, index: index)
        if index < messages.count {
            messages[index].streaming = false
        }
        busy = false
        saveCurrentSession()
    }
}
