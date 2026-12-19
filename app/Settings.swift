import Foundation

struct EngineSettings: Codable, Equatable {
    // Defaults match the measured-fastest on-device CLI configuration:
    // 4 generation threads (E-cores hide pager flash latency), pool 32,
    // small routing bias, and smolchat's own repeat window of 256.
    var threads: Int = 4
    var threadsBatch: Int = 6
    var context: Int = 1024
    var ubatch: Int = 256
    var predict: Int = 400
    var predictEnabled: Bool = true
    var seed: Int = 0
    var seedEnabled: Bool = false
    var repeatLast: Int = 256
    var repeatLastEnabled: Bool = true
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
    var moePool: Int = 32
    var moeBias: Double = 0.05
    var moePrefetchK: Int = 0
    var moePrefetchAhead: Int = 0
    var moeReaders: Int = 0
    var chunkGuided: Bool = true
    var moePager: Bool = true
    var moePrefetch: Bool = true
    var moeLFU: Double = 0.95
    var moeGroups: Int = 0
    var moeGroupsUsed: Int = 0
    var moeKmin: Int = 0
    var moeTopp: Double = 0
    var moeInflight: Int = 0
    var moeNoCache: Bool = true
    var moeStats: Bool = false
    var moeVerify: Bool = false
    var moeQ2LutRef: Bool = false
    var moeTrace: String = ""
    var faEps: Double = 0.001
    var faPrune: Bool = true
    var q1Lut: Bool = true
    var opprof: Bool = false

    enum CodingKeys: String, CodingKey {
        case threads, threadsBatch, context, ubatch, predict, predictEnabled, seed, seedEnabled
        case repeatLast, repeatLastEnabled, noThink
        case experts, spec, temperature, tempEnabled, repeatPenalty, repeatPenaltyEnabled
        case systemPrompt, tavilyKey
        case moePool, moeBias, moePrefetchK, moePrefetchAhead, moeReaders, chunkGuided
        case moePager, moePrefetch, moeLFU, moeGroups, moeGroupsUsed, moeKmin, moeTopp
        case moeInflight, moeNoCache, moeStats, moeVerify, moeQ2LutRef, moeTrace
        case faEps, faPrune, q1Lut, opprof
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        threads = try c.decodeIfPresent(Int.self, forKey: .threads) ?? 4
        threadsBatch = try c.decodeIfPresent(Int.self, forKey: .threadsBatch) ?? 6
        context = try c.decodeIfPresent(Int.self, forKey: .context) ?? 1024
        ubatch = try c.decodeIfPresent(Int.self, forKey: .ubatch) ?? 256
        predict = try c.decodeIfPresent(Int.self, forKey: .predict) ?? 400
        predictEnabled = try c.decodeIfPresent(Bool.self, forKey: .predictEnabled) ?? true
        seed = try c.decodeIfPresent(Int.self, forKey: .seed) ?? 0
        seedEnabled = try c.decodeIfPresent(Bool.self, forKey: .seedEnabled) ?? false
        repeatLast = try c.decodeIfPresent(Int.self, forKey: .repeatLast) ?? 256
        repeatLastEnabled = try c.decodeIfPresent(Bool.self, forKey: .repeatLastEnabled) ?? true
        noThink = try c.decodeIfPresent(Bool.self, forKey: .noThink) ?? false
        experts = try c.decodeIfPresent(Int.self, forKey: .experts) ?? 0
        spec = try c.decodeIfPresent(Int.self, forKey: .spec) ?? 0
        temperature = try c.decodeIfPresent(Double.self, forKey: .temperature) ?? 0.7
        tempEnabled = try c.decodeIfPresent(Bool.self, forKey: .tempEnabled) ?? true
        repeatPenalty = try c.decodeIfPresent(Double.self, forKey: .repeatPenalty) ?? 1.15
        repeatPenaltyEnabled = try c.decodeIfPresent(Bool.self, forKey: .repeatPenaltyEnabled) ?? true
        systemPrompt = try c.decodeIfPresent(String.self, forKey: .systemPrompt) ?? ""
        tavilyKey = try c.decodeIfPresent(String.self, forKey: .tavilyKey) ?? ""
        moePool = try c.decodeIfPresent(Int.self, forKey: .moePool) ?? 32
        moeBias = try c.decodeIfPresent(Double.self, forKey: .moeBias) ?? 0.05
        moePrefetchK = try c.decodeIfPresent(Int.self, forKey: .moePrefetchK) ?? 0
        moePrefetchAhead = try c.decodeIfPresent(Int.self, forKey: .moePrefetchAhead) ?? 0
        moeReaders = try c.decodeIfPresent(Int.self, forKey: .moeReaders) ?? 0
        chunkGuided = try c.decodeIfPresent(Bool.self, forKey: .chunkGuided) ?? true
        moePager = try c.decodeIfPresent(Bool.self, forKey: .moePager) ?? true
        moePrefetch = try c.decodeIfPresent(Bool.self, forKey: .moePrefetch) ?? true
        moeLFU = try c.decodeIfPresent(Double.self, forKey: .moeLFU) ?? 0.95
        moeGroups = try c.decodeIfPresent(Int.self, forKey: .moeGroups) ?? 0
        moeGroupsUsed = try c.decodeIfPresent(Int.self, forKey: .moeGroupsUsed) ?? 0
        moeKmin = try c.decodeIfPresent(Int.self, forKey: .moeKmin) ?? 0
        moeTopp = try c.decodeIfPresent(Double.self, forKey: .moeTopp) ?? 0
        moeInflight = try c.decodeIfPresent(Int.self, forKey: .moeInflight) ?? 0
        moeNoCache = try c.decodeIfPresent(Bool.self, forKey: .moeNoCache) ?? true
        moeStats = try c.decodeIfPresent(Bool.self, forKey: .moeStats) ?? false
        moeVerify = try c.decodeIfPresent(Bool.self, forKey: .moeVerify) ?? false
        moeQ2LutRef = try c.decodeIfPresent(Bool.self, forKey: .moeQ2LutRef) ?? false
        moeTrace = try c.decodeIfPresent(String.self, forKey: .moeTrace) ?? ""
        faEps = try c.decodeIfPresent(Double.self, forKey: .faEps) ?? 0.001
        faPrune = try c.decodeIfPresent(Bool.self, forKey: .faPrune) ?? true
        q1Lut = try c.decodeIfPresent(Bool.self, forKey: .q1Lut) ?? true
        opprof = try c.decodeIfPresent(Bool.self, forKey: .opprof) ?? false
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
