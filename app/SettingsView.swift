import SwiftUI
import Darwin

struct SettingsView: View {
    @ObservedObject var store: SettingsStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationView {
            Form {
                Section("Engine (applies when the model starts)") {
                    Stepper("Threads: \(store.s.threads)", value: $store.s.threads, in: 1...6)
                    Stepper("Prompt threads: \(store.s.threadsBatch)", value: $store.s.threadsBatch, in: 0...6)
                    Stepper("Context: \(store.s.context)", value: $store.s.context, in: 256...4096, step: 256)
                    Stepper("Micro-batch: \(store.s.ubatch)", value: $store.s.ubatch, in: 32...1024, step: 32)
                    Stepper("Experts per token: \(store.s.experts == 0 ? "model default" : String(store.s.experts))",
                            value: $store.s.experts, in: 0...16)
                    Stepper("Speculative tokens: \(store.s.spec)", value: $store.s.spec, in: 0...8)
                    HStack {
                        Text("Temperature")
                        Spacer()
                        Text(String(format: "%.2f", store.s.temperature)).foregroundColor(.secondary)
                    }
                    Slider(value: $store.s.temperature, in: 0...1.5, step: 0.05)
                    HStack {
                        Text("Repeat penalty")
                        Spacer()
                        Text(String(format: "%.2f", store.s.repeatPenalty)).foregroundColor(.secondary)
                    }
                    Slider(value: $store.s.repeatPenalty, in: 1.0...1.5, step: 0.05)
                }
                Section("Expert pager (GGML_MOE_*, 0 = engine default)") {
                    Stepper("Pool per layer: \(store.s.moePool == 0 ? "default" : String(store.s.moePool))",
                            value: $store.s.moePool, in: 0...128, step: 4)
                    HStack {
                        Text("Routing bias")
                        Spacer()
                        Text(String(format: "%.2f", store.s.moeBias)).foregroundColor(.secondary)
                    }
                    Slider(value: $store.s.moeBias, in: 0...0.3, step: 0.01)
                    Stepper("Prefetch experts: \(store.s.moePrefetchK)", value: $store.s.moePrefetchK, in: 0...16)
                    Stepper("Prefetch layers ahead: \(store.s.moePrefetchAhead)", value: $store.s.moePrefetchAhead, in: 0...4)
                    Stepper("Reader threads: \(store.s.moeReaders)", value: $store.s.moeReaders, in: 0...8)
                    Toggle("Guided matmul scheduling", isOn: $store.s.chunkGuided)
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
