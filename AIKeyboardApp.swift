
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
    @State private var modelStatus = "Ready to test."
    @State private var isTestingModel = false
    @State private var keyboardTestField = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("Foundation Models · Companion App") {
                    Button("Test Foundation Models") {
                        isTestingModel = true
                        modelStatus = "Checking availability and running a sample…"
                        Task { @MainActor in
                            modelStatus = await FoundationModelsDiagnostic.run()
                            isTestingModel = false
                        }
                    }
                    .disabled(isTestingModel)
                    Text(modelStatus)
                }

                Section("Translation Setup") {
                    if #available(iOS 26.0, *) {
                        TranslationSetupView()
                    } else {
                        Text("The keyboard translation test requires iOS 26 or later.")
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
            }
            .navigationTitle("AI Reply Keyboard")
        }
    }
}

@available(iOS 26.0, *)
private struct TranslationSetupView: View {
    @State private var configuration: TranslationSession.Configuration?
    @State private var status = "Prepare Spanish and English before testing keyboard translation."
    @State private var isPreparing = false

    var body: some View {
        Button("Prepare Spanish → English") {
            isPreparing = true
            status = "Checking languages. Approve the system download if asked."
            if configuration == nil {
                configuration = .init(
                    source: Locale.Language(identifier: "es"),
                    target: Locale.Language(identifier: "en")
                )
            } else {
                configuration?.invalidate()
            }
        }
        .disabled(isPreparing)
        .translationTask(configuration) { session in
            do {
                try await session.prepareTranslation()
                status = await session.isReady
                    ? "Spanish → English is ready on this device."
                    : "Languages are still preparing. Try again after the download."
            } catch {
                status = "Translation setup error · \(error.localizedDescription)"
            }
            isPreparing = false
        }
        Text(status)
    }
}
