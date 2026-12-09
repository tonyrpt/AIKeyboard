
import Contacts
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
    @Environment(\.scenePhase) private var scenePhase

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
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { CaptureContactLookup.refreshInbox() }
            }
            .onReceive(NotificationCenter.default.publisher(for: .CNContactStoreDidChange)) { _ in
                CaptureContactLookup.refreshInbox()
            }
        }
    }
}

@MainActor
private struct CaptureSetupView: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var result = "No action run yet."
    @State private var report = CaptureStorageDiagnostics.fileReport()
    @State private var keychainResult: String?
    @State private var attempt = 0
    @State private var confirmingClear = false
    @State private var resolvingContacts = false
    @State private var contactsStatus = CaptureContactLookup.permissionStatus

    var body: some View {
        Form {
            Section("Storage Diagnostics") {
                Text(result)
                    .font(.headline)
                Text(report)
                    .font(.footnote.monospaced())
                Button("Check Shared Storage") {
                    run("Check Shared Storage") { try $0.prune() }
                }
                Button("Write Test Message", action: writeTestMessage)
                    .buttonStyle(.borderedProminent)
                Button("Write Keychain Test Markers") {
                    attempt += 1
                    result = "Action \(attempt) · Keychain test completed"
                    keychainResult = CaptureStorageDiagnostics.writeCompanionMarkers()
                    report = CaptureStorageDiagnostics.fileReport()
                }
                if let keychainResult {
                    Text(keychainResult)
                        .font(.footnote.monospaced())
                }
            }
            Section("Private Inbox") {
                Button("Clear Captured Messages", role: .destructive) {
                    confirmingClear = true
                }
                Text("Up to 12 messages are kept locally. The keyboard hides entries after 15 minutes. The app removes expired entries on the next capture or storage check.")
                    .font(.footnote)
            }
            Section("Sender Labels") {
                if CNContactStore.authorizationStatus(for: .contacts) == .notDetermined {
                    Button("Allow Contacts Access", action: enableContacts)
                        .disabled(resolvingContacts)
                } else {
                    Button("Manage Contacts Access") {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    }
                }
                Text(contactsStatus)
                    .font(.footnote)
            }
            Section("Shortcuts Setup") {
                Text("In Shortcuts, create a Message automation and choose Run Immediately. Add AI Reply Keyboard’s Capture Incoming Message action.")
                Text("For selected contacts, set Sender, leave Message Contains unset, and choose Sender Filter in the action.")
                Text("For broader coverage, leave Sender unset, enter one space in Message Contains, and choose Single-Space Filter in the action.")
                Text("For both rules, set Message Text to the incoming message content from Shortcut Input. Map Sender Name and Sender Address only when Shortcuts supplies those values.")
            }
            Section("Keyboard") {
                Text("Open AI Reply Keyboard and choose a sender and a capture time under Recent Messages. Sender groups can include several chats, so select only the capture you intend to answer.")
                Text("For the document identifier experiment, open the keyboard’s ellipsis menu and start recording. Tag each sample with its test chat label.")
            }
        }
        .navigationTitle("Automatic Context")
        .onAppear { report = CaptureStorageDiagnostics.fileReport() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { contactsStatus = CaptureContactLookup.permissionStatus }
        }
        .confirmationDialog("Clear captured messages?", isPresented: $confirmingClear, titleVisibility: .visible) {
            Button("Clear Captured Messages", role: .destructive) {
                run("Clear Captured Messages") { try $0.clear() }
                keychainResult = CaptureStorageDiagnostics.clearCompanionMarkers()
            }
        }
    }

    private func enableContacts() {
        resolvingContacts = true
        Task { @MainActor in
            defer { resolvingContacts = false }
            do {
                try await CaptureContactLookup.requestPermission()
                CaptureContactLookup.refreshInbox()
                contactsStatus = CaptureContactLookup.permissionStatus
            } catch {
                contactsStatus = error.localizedDescription
            }
        }
    }

    private func writeTestMessage() {
        run("Write Test Message") { inbox in
            let sender = "Test Sender"
            let text = "Are we still meeting at noon?"
            let id = try inbox.capture(text: text, senderName: sender, senderAddress: nil, route: .senderFilter)
            let record = try inbox.recent().first { $0.id == id }
            guard record?.text == text, record?.senderName == sender else {
                throw CocoaError(.fileReadCorruptFile)
            }
        }
    }

    private func run(_ action: String, operation: (CaptureInbox) throws -> Void) {
        attempt += 1
        let prefix = "Action \(attempt) · \(action)"
        do {
            try operation(CaptureInbox())
            result = "\(prefix) passed."
        } catch {
            result = "\(prefix) failed. \(CaptureStorageDiagnostics.describe(error))"
        }
        report = CaptureStorageDiagnostics.fileReport()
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
    @State private var languages = ["en", "es"]
    @State private var source = "es"
    @State private var target = "en"
    @State private var status = "Download languages for incoming or outgoing translation."
    @State private var isPreparing = false

    var body: some View {
        Group {
            Picker("Source language", selection: $source) {
                ForEach(languages, id: \.self) { identifier in
                    Text(Locale.current.localizedString(forIdentifier: identifier) ?? identifier)
                        .tag(identifier)
                }
            }
            .disabled(isPreparing)
            Picker("Target language", selection: $target) {
                ForEach(languages, id: \.self) { identifier in
                    Text(Locale.current.localizedString(forIdentifier: identifier) ?? identifier).tag(identifier)
                }
            }
            .disabled(isPreparing)
            Button("Prepare translation languages") {
                isPreparing = true
                status = "Checking languages. Approve the system download if asked."
                let language = Locale.Language(identifier: source)
                let destination = Locale.Language(identifier: target)
                if var existing = configuration, existing.source == language, existing.target == destination {
                    existing.invalidate()
                    configuration = existing
                } else {
                    configuration = .init(source: language, target: destination)
                }
            }
            .disabled(isPreparing || source == target)
            .translationTask(configuration) { session in
                do {
                    try await session.prepareTranslation()
                    status = await session.isReady
                        ? "The selected languages are ready on this device."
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
            let identifiers = Set(supported.map(\.minimalIdentifier))
            if !identifiers.isEmpty {
                languages = identifiers.sorted {
                    let first = Locale.current.localizedString(forIdentifier: $0) ?? $0
                    let second = Locale.current.localizedString(forIdentifier: $1) ?? $1
                    return first.localizedStandardCompare(second) == .orderedAscending
                }
                if !languages.contains(source) {
                    source = languages[0]
                }
                if !languages.contains(target) { target = languages.first { $0 != source } ?? source }
            }
        }
    }
}
