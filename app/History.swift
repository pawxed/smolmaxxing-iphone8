import Foundation

struct StoredMessage: Codable {
    var role: String
    var text: String
    var stats: String = ""
}

struct ChatSession: Codable, Identifiable {
    var id: UUID
    var model: String
    var messages: [StoredMessage]
    var created: Date
    var updated: Date

    var title: String {
        if let first = messages.first(where: { $0.role == "user" }), !first.text.isEmpty {
            return String(first.text.prefix(48))
        }
        return "Chat"
    }
}

final class HistoryStore: ObservableObject {
    @Published var sessions: [ChatSession] = []

    private var fileURL: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return docs.appendingPathComponent("smolchat-history.json")
    }

    init() {
        if let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode([ChatSession].self, from: data) {
            sessions = decoded.sorted { $0.updated > $1.updated }
        }
    }

    func upsert(_ s: ChatSession) {
        sessions.removeAll { $0.id == s.id }
        sessions.insert(s, at: 0)
        sessions.sort { $0.updated > $1.updated }
        persist()
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(sessions) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}
