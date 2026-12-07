
import SwiftUI
import Translation

@main
struct AIKeyboardApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}

struct ContentView: View {
    @State private var keyboardTestField = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("Translation Setup") {
                    if #available(iOS 26.0, *) {
                        TranslationSetupView()
                    } else {
                        Text("Keyboard translation requires iOS 26 or later.")
                    }
                }

                Section("Keyboard") {
                    Button("Enable Keyboard") {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    }
                    TextField("Keyboard test field", text: $keyboardTestField)
                }

                NavigationLink("Automatic Context") {
                    CaptureSetupView()
                }

                NavigationLink("Diagnostics") {
                    DiagnosticsView()
                }
            }
            .navigationTitle("AI Reply Keyboard")
        }
    }
}

private struct CaptureSetupView: View {
    @State private var status = ""
    @State private var confirmingClear = false

    var body: some View {
        Form {
            Section("Private Inbox") {
                Text(status)
                Button("Check Inbox", action: refresh)
                Button("Write Test Message") {
                    update {
                        try $0.capture(text: "Are we still meeting at noon?", senderName: "Test Sender",
                                       senderAddress: nil, route: .senderFilter)
                    }
                }
                Button("Clear Captured Messages", role: .destructive) {
                    confirmingClear = true
                }
                Text("The keyboard ignores messages older than 15 minutes. The app removes expired entries when it checks the inbox or captures a new message. Up to 12 messages are kept locally.")
                    .font(.footnote)
            }
            Section("Shortcuts Setup") {
                Text("In Shortcuts, create a Message automation and choose Run Immediately. Add AI Reply Keyboard’s Capture Incoming Message action.")
                Text("For selected contacts, set Sender, leave Message Contains unset, and choose Sender Filter in the action.")
                Text("For broader coverage, leave Sender unset, enter one space in Message Contains, and choose Single-Space Filter in the action.")
                Text("For both rules, set Message Text to the incoming message content from Shortcut Input. Map Sender Name and Sender Address only when Shortcuts supplies those values.")
            }
            Section("Keyboard") {
                Text("Open AI Reply Keyboard and choose the intended message under Recent Messages. The inbox is shared locally with the keyboard. The app cannot determine which chat is open.")
            }
        }
        .navigationTitle("Automatic Context")
        .onAppear(perform: refresh)
        .confirmationDialog("Clear captured messages?", isPresented: $confirmingClear, titleVisibility: .visible) {
            Button("Clear Captured Messages", role: .destructive) { update { try $0.clear() } }
        }
    }

    private func refresh() {
        update { try $0.prune() }
    }

    private func update(_ operation: (CaptureInbox) throws -> Void) {
        do {
            let inbox = try CaptureInbox()
            try operation(inbox)
            let count = try inbox.recent().count
            status = "Shared inbox available in the app · \(count) recent."
        } catch {
            status = "Inbox check failed. \(error.localizedDescription)"
        }
    }
}

private struct DiagnosticsView: View {
    @State private var status = "Ready to test."
    @State private var isTesting = false

    var body: some View {
        Form {
            Section("Foundation Models · Companion App") {
                Button("Test Foundation Models") {
                    isTesting = true
                    status = "Checking availability and running a sample…"
                    Task { @MainActor in
                        status = await FoundationModelsDiagnostic.run()
                        isTesting = false
                    }
                }
                .disabled(isTesting)
                Text(status)
            }
            Text("To test the extension, open the keyboard and tap the ellipsis in its toolbar.")
        }
        .navigationTitle("Diagnostics")
    }
}

@available(iOS 26.0, *)
private struct TranslationSetupView: View {
    @State private var configuration: TranslationSession.Configuration?
    @State private var languages = ["es"]
    @State private var source = "es"
    @State private var status = "Download languages you want to translate into English."
    @State private var isPreparing = false

    var body: some View {
        Group {
            Picker("Incoming language", selection: $source) {
                ForEach(languages, id: \.self) { identifier in
                    Text(Locale.current.localizedString(forIdentifier: identifier) ?? identifier)
                        .tag(identifier)
                }
            }
            .disabled(isPreparing)
            Button("Prepare for English translation") {
                isPreparing = true
                status = "Checking languages. Approve the system download if asked."
                let language = Locale.Language(identifier: source)
                if var existing = configuration, existing.source == language {
                    existing.invalidate()
                    configuration = existing
                } else {
                    configuration = .init(source: language, target: Locale.Language(identifier: "en"))
                }
            }
            .disabled(isPreparing)
            .translationTask(configuration) { session in
                do {
                    try await session.prepareTranslation()
                    status = await session.isReady
                        ? "The selected language and English are ready on this device."
                        : "Languages are still preparing. Try again after the download."
                } catch {
                    status = "Translation setup error · \(error.localizedDescription)"
                }
                isPreparing = false
            }
            Text(status)
        }
        .task {
            let supported = await LanguageAvailability().supportedLanguages
            let identifiers = Set(supported.map(\.minimalIdentifier)).filter { $0 != "en" }
            if !identifiers.isEmpty {
                languages = identifiers.sorted {
                    let first = Locale.current.localizedString(forIdentifier: $0) ?? $0
                    let second = Locale.current.localizedString(forIdentifier: $1) ?? $1
                    return first.localizedStandardCompare(second) == .orderedAscending
                }
                if !languages.contains(source) {
                    source = languages[0]
                }
            }
        }
    }
}
