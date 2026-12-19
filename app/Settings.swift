import Foundation

struct EngineSettings: Codable, Equatable {
    var threads: Int = 2
    var threadsBatch: Int = 4
    var context: Int = 1024
    var ubatch: Int = 256
    var predict: Int = 400
    var predictEnabled: Bool = true
    var seed: Int = 0
    var seedEnabled: Bool = false
    var repeatLast: Int = 256
    var repeatLastEnabled: Bool = false
    var noThink: Bool = false
    var experts: Int = 0
    var spec: Int = 0
    var temperature: Double = 0.7
    var tempEnabled: Bool = true
    var repeatPenalty: Double = 1.15
    var repeatPenaltyEnabled: Bool = true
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
        case threads, threadsBatch, context, ubatch, predict, predictEnabled, seed, seedEnabled
        case repeatLast, repeatLastEnabled, noThink
        case experts, spec, temperature, tempEnabled, repeatPenalty, repeatPenaltyEnabled
        case systemPrompt, tavilyKey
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
        predictEnabled = try c.decodeIfPresent(Bool.self, forKey: .predictEnabled) ?? true
        seed = try c.decodeIfPresent(Int.self, forKey: .seed) ?? 0
        seedEnabled = try c.decodeIfPresent(Bool.self, forKey: .seedEnabled) ?? false
        repeatLast = try c.decodeIfPresent(Int.self, forKey: .repeatLast) ?? 256
        repeatLastEnabled = try c.decodeIfPresent(Bool.self, forKey: .repeatLastEnabled) ?? false
        noThink = try c.decodeIfPresent(Bool.self, forKey: .noThink) ?? false
        experts = try c.decodeIfPresent(Int.self, forKey: .experts) ?? 0
        spec = try c.decodeIfPresent(Int.self, forKey: .spec) ?? 0
        temperature = try c.decodeIfPresent(Double.self, forKey: .temperature) ?? 0.7
        tempEnabled = try c.decodeIfPresent(Bool.self, forKey: .tempEnabled) ?? true
        repeatPenalty = try c.decodeIfPresent(Double.self, forKey: .repeatPenalty) ?? 1.15
        repeatPenaltyEnabled = try c.decodeIfPresent(Bool.self, forKey: .repeatPenaltyEnabled) ?? true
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

// Settings are per-model by default: each model file keeps its own values,
// with one global set as the fallback for models that have none.
final class SettingsStore: ObservableObject {
    private static let globalKey = "engine.settings.global.v1"
    private static let perModelKey = "engine.settings.permodel.v1"
    private static let legacyKey = "engine.settings.v1"

    @Published var globalS: EngineSettings
    @Published var perModel: [String: EngineSettings]

    init() {
        var g = EngineSettings()
        for key in [Self.globalKey, Self.legacyKey] {
            if let data = UserDefaults.standard.data(forKey: key),
               let d = try? JSONDecoder().decode(EngineSettings.self, from: data) {
                g = d
                break
            }
        }
        globalS = g
        if let data = UserDefaults.standard.data(forKey: Self.perModelKey),
           let d = try? JSONDecoder().decode([String: EngineSettings].self, from: data) {
            perModel = d
        } else {
            perModel = [:]
        }
    }

    func effective(for model: String?) -> EngineSettings {
        if let m = model, let s = perModel[m] {
            return s
        }
        return globalS
    }

    func set(_ s: EngineSettings, scopeAll: Bool, model: String?) {
        if scopeAll || model == nil {
            globalS = s
            if let data = try? JSONEncoder().encode(s) {
                UserDefaults.standard.set(data, forKey: Self.globalKey)
            }
        } else {
            perModel[model!] = s
            if let data = try? JSONEncoder().encode(perModel) {
                UserDefaults.standard.set(data, forKey: Self.perModelKey)
            }
        }
    }
}
