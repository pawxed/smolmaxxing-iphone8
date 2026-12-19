import SwiftUI

struct ContentView: View {
    @StateObject private var model = ChatModel()

    var body: some View {
        NavigationView {
            VStack(spacing: 0) {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 10) {
                            ForEach(model.messages) { m in
                                MessageView(message: m).id(m.id)
                            }
                        }
                        .padding()
                    }
                    .onChange(of: model.messages.last?.text) { _ in
                        if let last = model.messages.last {
                            proxy.scrollTo(last.id, anchor: .bottom)
                        }
                    }
                }
                if !model.info.isEmpty {
                    Text(model.info)
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .padding(6)
                }
                Divider()
                HStack(alignment: .bottom, spacing: 8) {
                    TextEditor(text: $model.input)
                        .frame(minHeight: 40, maxHeight: 120)
                        .padding(6)
                        .background(Color(.secondarySystemBackground))
                        .cornerRadius(10)
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color(.separator)))
                    Button(model.busy ? "Stop" : "Send") {
                        if model.busy { model.stop() } else { model.send() }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!model.busy && model.input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .padding(10)
            }
            .navigationTitle("SmolChat")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("New") { model.reset() }
                }
            }
            .onAppear { model.discover() }
            .sheet(isPresented: $model.showPicker) {
                ModelPicker(models: model.models) { name in
                    model.startEngine(model: name)
                }
            }
        }
        .navigationViewStyle(.stack)
    }
}

struct MessageView: View {
    let message: ChatMessage

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(message.role == "user" ? "You" : "Model")
                .font(.caption)
                .foregroundColor(.secondary)
            Text(attributed(message.text))
            if message.streaming {
                Text("…").foregroundColor(.secondary)
            }
            if !message.stats.isEmpty {
                Text(message.stats).font(.caption2).foregroundColor(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(message.role == "user" ? Color.accentColor.opacity(0.15) : Color(.secondarySystemBackground))
        .cornerRadius(10)
    }

    private func attributed(_ s: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: s, options: options)) ?? AttributedString(s)
    }
}

struct ModelPicker: View {
    let models: [String]
    let pick: (String) -> Void

    var body: some View {
        NavigationView {
            List(models, id: \.self) { name in
                Button(name) { pick(name) }
            }
            .navigationTitle("Pick a model")
        }
    }
}
