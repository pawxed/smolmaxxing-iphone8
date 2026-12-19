import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @StateObject private var model = ChatModel()
    @State private var showSettings = false
    @State private var showEventForm = false
    @State private var showCalendar = false
    @State private var showReminders = false
    @State private var showImporter = false
    @State private var showHistory = false
    @State private var showModelActions = false
    @State private var eventTitle = ""
    @State private var eventDate = Date()
    @State private var reminderTitle = ""

    var body: some View {
        // --preview-settings (simulator screenshot runs only) shows Settings
        // directly instead of as a sheet, so the layout is always captured.
        if ProcessInfo.processInfo.arguments.contains("--preview-settings") {
            SettingsView(store: model.settings, modelName: nil)
        } else {
        NavigationView {
            VStack(spacing: 0) {
                chat
                composer
            }
            .background(Color(.systemBackground))
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Button {
                        if model.currentModel.isEmpty {
                            model.discover()
                        } else {
                            showModelActions = true
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(model.currentModel.isEmpty ? "SmolChat" : model.currentModel)
                                .font(.headline)
                                .minimumScaleFactor(0.7)
                                .lineLimit(1)
                            if !model.currentModel.isEmpty {
                                Image(systemName: "chevron.down").font(.caption2)
                            }
                        }
                    }
                    .foregroundColor(.primary)
                }
                ToolbarItemGroup(placement: .navigationBarLeading) {
                    Button { showHistory = true } label: {
                        Image(systemName: "clock.arrow.circlepath")
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button { model.reset() } label: {
                        Image(systemName: "square.and.pencil")
                    }
                }
            }
            .confirmationDialog(model.currentModel, isPresented: $showModelActions, titleVisibility: .visible) {
                Button("Switch model") { model.stopEngine(thenSwitch: true) }
                Button("Stop model", role: .destructive) { model.stopEngine(thenSwitch: false) }
                Button("Cancel", role: .cancel) {}
            }
            .onAppear {
                if ProcessInfo.processInfo.arguments.contains("--preview-chat") {
                    model.seedPreviewChat()
                } else {
                    model.discover()
                }
            }
            .sheet(isPresented: $model.showPicker) {
                ModelPicker(models: model.models) { model.startEngine(model: $0) }
            }
            .sheet(isPresented: $showSettings) {
                SettingsView(store: model.settings,
                             modelName: model.currentModel.isEmpty ? nil : model.currentModel,
                             onReload: model.currentModel.isEmpty ? nil : { model.reloadEngine() })
            }
            .sheet(isPresented: $showHistory) {
                NavigationView {
                    Group {
                        if model.history.sessions.isEmpty {
                            Text("No saved chats yet.")
                                .foregroundColor(.secondary)
                        } else {
                            List(model.history.sessions) { s in
                                Button {
                                    model.loadSession(s.id)
                                    showHistory = false
                                } label: {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(s.title).lineLimit(1)
                                        Text(s.model + " · " + s.updated.formatted(date: .abbreviated, time: .shortened))
                                            .font(.caption).foregroundColor(.secondary)
                                    }
                                }
                            }
                        }
                    }
                    .navigationTitle("History")
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Done") { showHistory = false }
                        }
                    }
                }
            }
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
                            Button("Attach to message") {
                                model.attachCalendarContext()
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
    }

    @ViewBuilder private var chat: some View {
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
    }

    @ViewBuilder private var composer: some View {
        VStack(spacing: 6) {
            if !model.attachments.isEmpty || !model.searchContext.isEmpty || !model.deviceContext.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        if !model.deviceContext.isEmpty {
                            chip("device: " + model.deviceLabel) { model.deviceContext = ""; model.deviceLabel = "" }
                        }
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
                Text(model.info)
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12)
            }
            HStack(alignment: .center, spacing: 8) {
                Menu {
                    Button { showImporter = true } label: { Label("Attach a text file", systemImage: "paperclip") }
                    Button { model.tavilySearch() } label: { Label("Search the web", systemImage: "magnifyingglass") }
                    Divider()
                    Button { model.attachTimeContext() } label: { Label("Attach current time", systemImage: "clock") }
                    Button { model.tools.loadToday(); showCalendar = true } label: { Label("Today's calendar", systemImage: "calendar") }
                    Button { showEventForm = true } label: { Label("New calendar event", systemImage: "calendar.badge.plus") }
                    Button { showReminders = true } label: { Label("Reminders", systemImage: "checklist") }
                    Divider()
                    Button { showSettings = true } label: { Label("Settings", systemImage: "gear") }
                } label: {
                    Image(systemName: "plus")
                        .font(.title3)
                }
                .tint(.accentColor)
                TextField("Message", text: $model.input)
                    .lineLimit(1)
                    .padding(.horizontal, 12)
                    .frame(height: 38)
                    .background(Color(.secondarySystemBackground))
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .stroke(Color(.separator), lineWidth: 0.5))
                Button {
                    if model.busy { model.stop() } else { model.send() }
                } label: {
                    Image(systemName: model.busy ? "stop.circle.fill" : "arrow.up.circle.fill")
                        .font(.title2)
                }
                .tint(model.busy || !(model.input.isEmpty && model.attachments.isEmpty && model.searchContext.isEmpty && model.deviceContext.isEmpty) ? .accentColor : .secondary)
                .disabled(!model.busy && model.input.isEmpty && model.attachments.isEmpty && model.searchContext.isEmpty && model.deviceContext.isEmpty)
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
                // Plain text while streaming (markdown parsing the whole reply
                // on every update was quadratic and made the text stutter);
                // markdown is applied once, when the reply finishes.
                Text(message.streaming ? AttributedString(message.text) : attributed(message.text))
                    .textSelection(.enabled)
                if message.streaming && message.text.isEmpty {
                    HStack(spacing: 4) {
                        ForEach(0..<3) { _ in
                            Circle().frame(width: 5, height: 5).foregroundColor(.secondary)
                        }
                        Text("Thinking…")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
                if !message.stats.isEmpty {
                    Text(message.stats).font(.caption2).foregroundColor(.secondary)
                }
            }
            .padding(10)
            .background(message.role == "user" ? Color.accentColor : Color(.secondarySystemBackground))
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
