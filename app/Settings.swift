import Foundation

struct EngineSettings: Codable {
    var threads: Int = 2
    var threadsBatch: Int = 4
    var context: Int = 1024
    var ubatch: Int = 256
    var experts: Int = 0
    var spec: Int = 0
    var temperature: Double = 0.7
    var repeatPenalty: Double = 1.15
    var systemPrompt: String = ""
    var tavilyKey: String = ""
}

final class SettingsStore: ObservableObject {
    private static let key = "engine.settings.v1"

    @Published var s: EngineSettings {
        didSet { persist() }
    }

    init() {
        var v = EngineSettings()
        if let data = UserDefaults.standard.data(forKey: Self.key),
           let d = try? JSONDecoder().decode(EngineSettings.self, from: data) {
            v = d
        }
        s = v
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(s) {
            UserDefaults.standard.set(data, forKey: Self.key)
        }
    }
}
