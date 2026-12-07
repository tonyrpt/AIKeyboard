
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

                NavigationLink("Diagnostics") {
                    DiagnosticsView()
                }
            }
            .navigationTitle("AI Reply Keyboard")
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
