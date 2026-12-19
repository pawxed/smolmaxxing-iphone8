import SwiftUI
import Darwin

struct SettingsView: View {
    @ObservedObject var store: SettingsStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationView {
            Form {
                Section("Engine (applies when the model starts)") {
                    Stepper("-t threads: \(store.s.threads)", value: $store.s.threads, in: 1...6)
                    Stepper("-tb prompt threads: \(store.s.threadsBatch)", value: $store.s.threadsBatch, in: 0...6)
                    Stepper("-c context: \(store.s.context)", value: $store.s.context, in: 256...4096, step: 256)
                    Stepper("-b micro-batch: \(store.s.ubatch)", value: $store.s.ubatch, in: 32...1024, step: 32)
                    Stepper("-n max tokens: \(store.s.predict)", value: $store.s.predict, in: 32...4096, step: 32)
                    Stepper("--seed: \(store.s.seed == 0 ? "random" : String(store.s.seed))",
                            value: $store.s.seed, in: 0...100000, step: 1)
                    Stepper("--repeat-last: \(store.s.repeatLast)", value: $store.s.repeatLast, in: 0...1024, step: 16)
                    Toggle("--no-think", isOn: $store.s.noThink)
                    Stepper("--experts: \(store.s.experts == 0 ? "model default" : String(store.s.experts))",
                            value: $store.s.experts, in: 0...16)
                    Stepper("--spec: \(store.s.spec)", value: $store.s.spec, in: 0...8)
                    HStack {
                        Text("--temp")
                        Spacer()
                        Text(String(format: "%.2f", store.s.temperature)).foregroundColor(.secondary)
                    }
                    Slider(value: $store.s.temperature, in: 0...1.5, step: 0.05)
                    HStack {
                        Text("--repeat-penalty")
                        Spacer()
                        Text(String(format: "%.2f", store.s.repeatPenalty)).foregroundColor(.secondary)
                    }
                    Slider(value: $store.s.repeatPenalty, in: 1.0...1.5, step: 0.05)
                }
                Section("GGML_MOE_* (expert pager, 0 = engine default)") {
                    Stepper("GGML_MOE_POOL: \(store.s.moePool == 0 ? "default" : String(store.s.moePool))",
                            value: $store.s.moePool, in: 0...128, step: 4)
                    HStack {
                        Text("GGML_MOE_BIAS")
                        Spacer()
                        Text(String(format: "%.2f", store.s.moeBias)).foregroundColor(.secondary)
                    }
                    Slider(value: $store.s.moeBias, in: 0...0.3, step: 0.01)
                    Stepper("GGML_MOE_PREFETCH_K: \(store.s.moePrefetchK)", value: $store.s.moePrefetchK, in: 0...16)
                    Stepper("GGML_MOE_PREFETCH_AHEAD: \(store.s.moePrefetchAhead)", value: $store.s.moePrefetchAhead, in: 0...4)
                    Stepper("GGML_MOE_READERS: \(store.s.moeReaders)", value: $store.s.moeReaders, in: 0...8)
                    Toggle("GGML_CHUNK_GUIDED", isOn: $store.s.chunkGuided)
                }
                Section("System prompt") {
                    TextEditor(text: $store.s.systemPrompt)
                        .frame(minHeight: 80)
                }
                Section("Web search (Tavily)") {
                    SecureField("API key", text: $store.s.tavilyKey)
                }
                Section {
                    Button("Apply and relaunch") {
                        exit(0)
                    }
                    .foregroundColor(.red)
                } footer: {
                    Text("The engine only reads these at launch, so the app has to restart for changes to apply.")
                }
            }
            .navigationTitle("Settings")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
