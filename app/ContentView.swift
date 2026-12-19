import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @StateObject private var model = ChatModel()
    @State private var showSettings = false
    @State private var showEventForm = false
    @State private var showCalendar = false
    @State private var showReminders = false
    @State private var showImporter = false
    @State private var eventTitle = ""
    @State private var eventDate = Date()
    @State private var reminderTitle = ""

    var body: some View {
        NavigationView {
            VStack(spacing: 0) {
                chat
                composer
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("SmolChat")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("New") { model.reset() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Menu {
                        Button { showImporter = true } label: { Label("Attach a text file", systemImage: "paperclip") }
                        Button { model.tavilySearch() } label: { Label("Search the web", systemImage: "magnifyingglass") }
                        Divider()
                        Button {
                            model.input = "What time is it? The current time is " + Date().formatted(date: .complete, time: .complete) + "."
                        } label: { Label("Time", systemImage: "clock") }
                        Button { model.tools.loadToday(); showCalendar = true } label: { Label("Today's calendar", systemImage: "calendar") }
                        Button { showEventForm = true } label: { Label("New calendar event", systemImage: "calendar.badge.plus") }
                        Button { showReminders = true } label: { Label("Reminders", systemImage: "checklist") }
                        Divider()
                        Button { showSettings = true } label: { Label("Settings", systemImage: "gear") }
                    } label: {
                        Image(systemName: "plus")
                    }
                }
            }
            .onAppear { model.discover() }
            .sheet(isPresented: $model.showPicker) {
                ModelPicker(models: model.models) { model.startEngine(model: $0) }
            }
            .sheet(isPresented: $showSettings) { SettingsView(store: model.settings) }
            .sheet(isPresented: $showEventForm) {
                NavigationView {
                    Form {
                        TextField("Event title", text: $eventTitle)
                        DatePicker("Starts", selection: $eventDate)
                    }
                    .navigationTitle("New event")
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Cancel") { showEventForm = false }
                        }
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Add") {
                                model.tools.addEvent(title: eventTitle, start: eventDate)
                                eventTitle = ""
                                showEventForm = false
                            }
                        }
                    }
                }
            }
            .sheet(isPresented: $showCalendar) {
                NavigationView {
                    List {
                        ForEach(model.tools.today, id: \.calendarItemIdentifier) { e in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(e.title ?? "untitled")
                                Text(DeviceTools.time.string(from: e.startDate))
                                    .font(.caption).foregroundColor(.secondary)
                            }
                        }
                        .onDelete { idx in idx.forEach { model.tools.removeEvent(model.tools.today[$0]) } }
                    }
                    .navigationTitle("Today")
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Done") { showCalendar = false }
                        }
                        ToolbarItem(placement: .navigationBarTrailing) {
                            Button("Ask") {
                                model.input = "Here are my calendar events for today:\n" + model.tools.summary()
                                showCalendar = false
                            }
                        }
                    }
                    .onAppear { model.tools.loadToday() }
                }
            }
            .sheet(isPresented: $showReminders) {
                NavigationView {
                    VStack(spacing: 0) {
                        HStack {
                            TextField("New reminder", text: $reminderTitle)
                                .textFieldStyle(.roundedBorder)
                            Button("Add") {
                                model.tools.addReminder(title: reminderTitle)
                                reminderTitle = ""
                            }
                        }
                        .padding()
                        List {
                            ForEach(model.tools.reminders, id: \.calendarItemIdentifier) { r in
                                HStack {
                                    Text(r.title)
                                    Spacer()
                                    Button { model.tools.completeReminder(r) } label: {
                                        Image(systemName: "checkmark.circle")
                                    }
                                }
                            }
                            .onDelete { idx in idx.forEach { model.tools.completeReminder(model.tools.reminders[$0]) } }
                        }
                    }
                    .navigationTitle("Reminders")
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Done") { showReminders = false }
                        }
                    }
                    .onAppear { model.tools.loadReminders() }
                }
            }
            .fileImporter(isPresented: $showImporter,
                          allowedContentTypes: [.text, .json, .sourceCode, .data],
                          allowsMultipleSelection: true) { result in
                if case .success(let urls) = result {
                    urls.forEach { model.addFile(url: $0) }
                }
            }
        }
        .navigationViewStyle(.stack)
    }

    @ViewBuilder private var chat: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    if model.messages.isEmpty {
                        VStack(spacing: 10) {
                            Image(systemName: "bubble.left.and.bubble.right")
                                .font(.system(size: 42))
                                .foregroundColor(.secondary)
                            Text("Chat with a local model").font(.headline)
                            Text("Everything runs on this phone. Text files, web search, calendar and reminders are in the + menu.")
                                .font(.footnote)
                                .foregroundColor(.secondary)
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.top, 60)
                    }
                    ForEach(model.messages) { m in
                        MessageView(message: m).id(m.id)
                    }
                }
                .padding()
            }
            .onChange(of: model.messages.last?.text) { _ in
                if let last = model.messages.last {
                    withAnimation(.easeOut(duration: 0.15)) {
                        proxy.scrollTo(last.id, anchor: .bottom)
                    }
                }
            }
        }
    }

    @ViewBuilder private var composer: some View {
        VStack(spacing: 6) {
            if !model.attachments.isEmpty || !model.searchContext.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        if !model.searchContext.isEmpty {
                            chip("search: " + model.searchQuery) { model.searchContext = "" }
                        }
                        ForEach(model.attachments) { a in
                            chip("file: " + a.name) { model.attachments.removeAll { $0.id == a.id } }
                        }
                    }
                    .padding(.horizontal, 12)
                }
            }
            if !model.info.isEmpty {
                Text(model.info).font(.caption).foregroundColor(.secondary)
            }
            HStack(alignment: .bottom, spacing: 8) {
                Button { model.speech.toggle() } label: {
                    Image(systemName: model.speech.listening ? "mic.fill" : "mic")
                }
                .buttonStyle(.bordered)
                TextField("Message", text: $model.input, axis: .vertical)
                    .lineLimit(1...4)
                    .textFieldStyle(.roundedBorder)
                Button {
                    if model.busy { model.stop() } else { model.send() }
                } label: {
                    Image(systemName: model.busy ? "stop.fill" : "arrow.up.circle.fill")
                        .font(.title2)
                }
                .disabled(!model.busy && model.input.isEmpty && model.attachments.isEmpty && model.searchContext.isEmpty)
            }
            .padding(.horizontal, 12)
            .padding(.top, 4)
            .padding(.bottom, 8)
        }
        .background(.bar)
    }

    private func chip(_ label: String, remove: @escaping () -> Void) -> some View {
        HStack(spacing: 4) {
            Text(label).font(.caption).lineLimit(1)
            Button(action: remove) {
                Image(systemName: "xmark.circle.fill").font(.caption)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Color(.secondarySystemBackground))
        .cornerRadius(8)
    }
}

struct MessageView: View {
    let message: ChatMessage

    var body: some View {
        HStack {
            if message.role == "user" { Spacer(minLength: 40) }
            VStack(alignment: .leading, spacing: 4) {
                Text(attributed(message.text))
                    .textSelection(.enabled)
                if message.streaming && message.text.isEmpty {
                    HStack(spacing: 4) {
                        ForEach(0..<3) { _ in
                            Circle().frame(width: 5, height: 5).foregroundColor(.secondary)
                        }
                    }
                }
                if !message.stats.isEmpty {
                    Text(message.stats).font(.caption2).foregroundColor(.secondary)
                }
            }
            .padding(10)
            .background(message.role == "user"
                        ? AnyShapeStyle(LinearGradient(colors: [Color.accentColor.opacity(0.85), Color.accentColor],
                                                      startPoint: .topLeading, endPoint: .bottomTrailing))
                        : AnyShapeStyle(Color(.secondarySystemBackground)))
            .foregroundColor(message.role == "user" ? .white : .primary)
            .cornerRadius(12)
            if message.role != "user" { Spacer(minLength: 40) }
        }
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
