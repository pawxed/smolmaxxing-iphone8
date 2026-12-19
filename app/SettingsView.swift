import SwiftUI

struct SettingsView: View {
    @ObservedObject var store: SettingsStore
    let modelName: String?
    var onReload: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var draft: EngineSettings
    @State private var scopeAll = false
    @State private var syncing = false

    init(store: SettingsStore, modelName: String?, onReload: (() -> Void)? = nil) {
        self.store = store
        self.modelName = modelName
        self.onReload = onReload
        _draft = State(initialValue: store.effective(for: modelName))
    }

    var body: some View {
        NavigationView {
            Form {
                scopeSection
                engineSection
                samplingSection
                pagerSection
                pagerSection2
                pagerSection3
                kernelsSection
                promptSection
                searchSection
                reloadSection
            }
            .navigationTitle("Settings")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .onChange(of: scopeAll) { _ in
                syncing = true
                draft = scopeAll ? store.globalS : store.effective(for: modelName)
                syncing = false
            }
            .onChange(of: draft) { _ in
                if !syncing {
                    store.set(draft, scopeAll: scopeAll, model: modelName)
                }
            }
        }
    }

    @ViewBuilder private var scopeSection: some View {
        if let name = modelName {
            Section {
                Picker("Applies to", selection: $scopeAll) {
                    Text("This model").tag(false)
                    Text("All models").tag(true)
                }
                .pickerStyle(.segmented)
            } footer: {
                Text(scopeAll
                     ? "Writes the global defaults used by models without their own settings."
                     : "Only \(name) gets these values; other models keep theirs.")
            }
        }
    }

    @ViewBuilder private var engineSection: some View {
        Section("Engine (applies when the model starts)") {
            Stepper("-t threads: \(draft.threads)", value: $draft.threads, in: 1...6)
            Stepper("-tb prompt threads: \(draft.threadsBatch)", value: $draft.threadsBatch, in: 0...6)
            Stepper("-c context: \(draft.context)", value: $draft.context, in: 256...4096, step: 256)
            Stepper("-b micro-batch: \(draft.ubatch)", value: $draft.ubatch, in: 32...1024, step: 32)
            Toggle("-n", isOn: $draft.predictEnabled)
            if draft.predictEnabled {
                Stepper("max tokens: \(draft.predict)", value: $draft.predict, in: 32...4096, step: 32)
            } else {
                Text("off: reply runs to the context limit").font(.caption).foregroundColor(.secondary)
            }
            Toggle("--seed", isOn: $draft.seedEnabled)
            if draft.seedEnabled {
                Stepper("fixed seed: \(draft.seed)", value: $draft.seed, in: 0...100000, step: 1)
            } else {
                Text("off: random seed every run").font(.caption).foregroundColor(.secondary)
            }
        }
    }

    @ViewBuilder private var samplingSection: some View {
        Section("Engine (sampling)") {
            Toggle("--repeat-last", isOn: $draft.repeatLastEnabled)
            if draft.repeatLastEnabled {
                Stepper("window: \(draft.repeatLast)", value: $draft.repeatLast, in: 0...1024, step: 16)
            } else {
                Text("off: --repeat-last 0 (repeat penalty has no window)").font(.caption).foregroundColor(.secondary)
            }
            Toggle("--no-think", isOn: $draft.noThink)
            Stepper("--experts: \(draft.experts == 0 ? "model default" : String(draft.experts))",
                    value: $draft.experts, in: 0...16)
            Stepper("--spec: \(draft.spec)", value: $draft.spec, in: 0...8)
            Toggle("--temp", isOn: $draft.tempEnabled)
            if draft.tempEnabled {
                HStack {
                    Text("value")
                    Spacer()
                    Text(String(format: "%.2f", draft.temperature)).foregroundColor(.secondary)
                }
                Slider(value: $draft.temperature, in: 0...1.5, step: 0.05)
            } else {
                Text("off: greedy sampling (--temp 0)").font(.caption).foregroundColor(.secondary)
            }
            Toggle("--repeat-penalty", isOn: $draft.repeatPenaltyEnabled)
            if draft.repeatPenaltyEnabled {
                HStack {
                    Text("value")
                    Spacer()
                    Text(String(format: "%.2f", draft.repeatPenalty)).foregroundColor(.secondary)
                }
                Slider(value: $draft.repeatPenalty, in: 1.0...1.5, step: 0.05)
            } else {
                Text("off: no penalty (--repeat-penalty 1.0)").font(.caption).foregroundColor(.secondary)
            }
        }
    }

    @ViewBuilder private var pagerSection: some View {
        Section("GGML_MOE_* (expert pager, 0 = engine default)") {
            Stepper("GGML_MOE_POOL: \(draft.moePool == 0 ? "default" : String(draft.moePool))",
                    value: $draft.moePool, in: 0...128, step: 4)
            HStack {
                Text("GGML_MOE_BIAS")
                Spacer()
                Text(String(format: "%.2f", draft.moeBias)).foregroundColor(.secondary)
            }
            Slider(value: $draft.moeBias, in: 0...0.3, step: 0.01)
            Stepper("GGML_MOE_PREFETCH_K: \(draft.moePrefetchK)", value: $draft.moePrefetchK, in: 0...16)
            Stepper("GGML_MOE_PREFETCH_AHEAD: \(draft.moePrefetchAhead)", value: $draft.moePrefetchAhead, in: 0...4)
            Stepper("GGML_MOE_READERS: \(draft.moeReaders)", value: $draft.moeReaders, in: 0...8)
            Toggle("GGML_CHUNK_GUIDED", isOn: $draft.chunkGuided)
            Toggle("GGML_MOE_PAGER", isOn: $draft.moePager)
            Toggle("GGML_MOE_PREFETCH", isOn: $draft.moePrefetch)
        }
    }

    @ViewBuilder private var pagerSection2: some View {
        Section("GGML_MOE_* (expert pager, 0 = engine default)") {
            HStack {
                Text("GGML_MOE_LFU")
                Spacer()
                Text(String(format: "%.2f", draft.moeLFU)).foregroundColor(.secondary)
            }
            Slider(value: $draft.moeLFU, in: 0...1, step: 0.01)
            Stepper("GGML_MOE_GROUPS: \(draft.moeGroups == 0 ? "default (8)" : String(draft.moeGroups))",
                    value: $draft.moeGroups, in: 0...32)
            Stepper("GGML_MOE_GROUPS_USED: \(draft.moeGroupsUsed == 0 ? "default (4)" : String(draft.moeGroupsUsed))",
                    value: $draft.moeGroupsUsed, in: 0...32)
            Stepper("GGML_MOE_KMIN: \(draft.moeKmin == 0 ? "default (4)" : String(draft.moeKmin))",
                    value: $draft.moeKmin, in: 0...16)
            HStack {
                Text("GGML_MOE_TOPP")
                Spacer()
                Text(draft.moeTopp == 0 ? "off" : String(format: "%.2f", draft.moeTopp)).foregroundColor(.secondary)
            }
            Slider(value: $draft.moeTopp, in: 0...1, step: 0.05)
            Stepper("GGML_MOE_PREFETCH_INFLIGHT: \(draft.moeInflight == 0 ? "default (48)" : String(draft.moeInflight))",
                    value: $draft.moeInflight, in: 0...256, step: 8)
        }
    }

    @ViewBuilder private var pagerSection3: some View {
        Section {
            Toggle("GGML_MOE_NOCACHE", isOn: $draft.moeNoCache)
            Toggle("GGML_MOE_STATS", isOn: $draft.moeStats)
            Toggle("GGML_MOE_VERIFY", isOn: $draft.moeVerify)
            Toggle("GGML_MOE_Q2LUT_REF", isOn: $draft.moeQ2LutRef)
            TextField("GGML_MOE_TRACE (file path)", text: $draft.moeTrace)
                .textInputAutocapitalization(.never)
                .disableAutocorrect(true)
        } header: {
            Text("GGML_MOE_* (expert pager, 0 = engine default)")
        }
    }

    @ViewBuilder private var kernelsSection: some View {
        Section("GGML_* (kernels)") {
            HStack {
                Text("GGML_FA_EPS")
                Spacer()
                Text(String(format: "%g", draft.faEps)).foregroundColor(.secondary)
            }
            Slider(value: $draft.faEps, in: 0...0.01, step: 0.0005)
            Toggle("GGML_FA_PRUNE", isOn: $draft.faPrune)
            Toggle("GGML_Q1_LUT", isOn: $draft.q1Lut)
            Toggle("GGML_OPPROF", isOn: $draft.opprof)
        }
    }

    @ViewBuilder private var promptSection: some View {
        Section("System prompt") {
            TextEditor(text: $draft.systemPrompt)
                .frame(minHeight: 80)
        }
    }

    @ViewBuilder private var searchSection: some View {
        Section("Web search (Tavily)") {
            SecureField("API key", text: $draft.tavilyKey)
        }
    }

    @ViewBuilder private var reloadSection: some View {
        if onReload != nil {
            Section {
                Button("Reload model with new settings") {
                    onReload?()
                    dismiss()
                }
            } footer: {
                Text("Stops the current model and starts it again with these values. Applies when a model starts; use the title menu to stop or switch models.")
            }
        }
    }
}
