import Foundation

struct EngineSettings: Codable {
    var threads: Int = 2
    var threadsBatch: Int = 4
    var context: Int = 1024
    var ubatch: Int = 256
    var predict: Int = 400
    var seed: Int = 0
    var repeatLast: Int = 256
    var noThink: Bool = false
    var experts: Int = 0
    var spec: Int = 0
    var temperature: Double = 0.7
    var repeatPenalty: Double = 1.15
    var systemPrompt: String = ""
    var tavilyKey: String = ""
    // expert pager (GGML_MOE_*); 0 = engine default
    var moePool: Int = 0
    var moeBias: Double = 0
    var moePrefetchK: Int = 0
    var moePrefetchAhead: Int = 0
    var moeReaders: Int = 0
    var chunkGuided: Bool = true

    enum CodingKeys: String, CodingKey {
        case threads, threadsBatch, context, ubatch, predict, seed, repeatLast, noThink
        case experts, spec, temperature
        case repeatPenalty, systemPrompt, tavilyKey
        case moePool, moeBias, moePrefetchK, moePrefetchAhead, moeReaders, chunkGuided
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        threads = try c.decodeIfPresent(Int.self, forKey: .threads) ?? 2
        threadsBatch = try c.decodeIfPresent(Int.self, forKey: .threadsBatch) ?? 4
        context = try c.decodeIfPresent(Int.self, forKey: .context) ?? 1024
        ubatch = try c.decodeIfPresent(Int.self, forKey: .ubatch) ?? 256
        predict = try c.decodeIfPresent(Int.self, forKey: .predict) ?? 400
        seed = try c.decodeIfPresent(Int.self, forKey: .seed) ?? 0
        repeatLast = try c.decodeIfPresent(Int.self, forKey: .repeatLast) ?? 256
        noThink = try c.decodeIfPresent(Bool.self, forKey: .noThink) ?? false
        experts = try c.decodeIfPresent(Int.self, forKey: .experts) ?? 0
        spec = try c.decodeIfPresent(Int.self, forKey: .spec) ?? 0
        temperature = try c.decodeIfPresent(Double.self, forKey: .temperature) ?? 0.7
        repeatPenalty = try c.decodeIfPresent(Double.self, forKey: .repeatPenalty) ?? 1.15
        systemPrompt = try c.decodeIfPresent(String.self, forKey: .systemPrompt) ?? ""
        tavilyKey = try c.decodeIfPresent(String.self, forKey: .tavilyKey) ?? ""
        moePool = try c.decodeIfPresent(Int.self, forKey: .moePool) ?? 0
        moeBias = try c.decodeIfPresent(Double.self, forKey: .moeBias) ?? 0
        moePrefetchK = try c.decodeIfPresent(Int.self, forKey: .moePrefetchK) ?? 0
        moePrefetchAhead = try c.decodeIfPresent(Int.self, forKey: .moePrefetchAhead) ?? 0
        moeReaders = try c.decodeIfPresent(Int.self, forKey: .moeReaders) ?? 0
        chunkGuided = try c.decodeIfPresent(Bool.self, forKey: .chunkGuided) ?? true
    }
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
