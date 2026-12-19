import Foundation
import Darwin

struct ChatMessage: Identifiable {
    let id = UUID()
    var role: String
    var text: String
    var stats: String = ""
    var streaming: Bool = false
}

final class ChatModel: ObservableObject {
    @Published var messages: [ChatMessage] = []
    @Published var input: String = ""
    @Published var busy: Bool = false
    @Published var info: String = ""
    @Published var models: [String] = []
    @Published var showPicker: Bool = false

    private var task: Task<Void, Never>?
    private var engineStarted = false

    func discover() {
        guard !engineStarted else { return }
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let files = (try? FileManager.default.contentsOfDirectory(atPath: docs.path)) ?? []
        models = files.filter { $0.lowercased().hasSuffix(".gguf") }.sorted()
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
        info = "Starting the model…"
        DispatchQueue.global(qos: .userInteractive).async {
            let args = ["smolchat", "-m", path, "--serve", "8080", "--host", "127.0.0.1", "-t", "2", "-c", "1024", "-b", "256"]
            var cArgs = args.map { strdup($0) }
            cArgs.append(nil)
            _ = smolchat_main(Int32(args.count), &cArgs)
        }
        waitForServer(300)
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
        var req = URLRequest(url: URL(string: "http://127.0.0.1:8080/reset")!)
        req.httpMethod = "POST"
        req.setValue("1", forHTTPHeaderField: "X-Smolchat")
        URLSession.shared.dataTask(with: req).resume()
        messages = []
    }

    func stop() {
        task?.cancel()
    }

    func send() {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !busy else { return }
        input = ""
        messages.append(ChatMessage(role: "user", text: text))
        messages.append(ChatMessage(role: "assistant", text: "", streaming: true))
        let index = messages.count - 1
        busy = true
        task = Task { await self.stream(text: text, index: index) }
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
        do {
            let (bytes, _) = try await URLSession.shared.bytes(for: req)
            for try await byte in bytes {
                if Task.isCancelled { break }
                buffer.append(byte)
                count += 1
                if count % 32 == 0 {
                    let b = buffer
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
    }
}
