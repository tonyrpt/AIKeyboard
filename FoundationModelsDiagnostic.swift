import Foundation
import FoundationModels

@MainActor
enum FoundationModelsDiagnostic {
    static func run() async -> String {
        guard #available(iOS 26.0, *) else {
            return "Unavailable · requires iOS 26 or later."
        }

        let model = SystemLanguageModel.default
        switch model.availability {
        case .available:
            break
        case .unavailable(.deviceNotEligible):
            return "Unavailable · this device is ineligible for Apple Intelligence."
        case .unavailable(.appleIntelligenceNotEnabled):
            return "Unavailable · enable Apple Intelligence in Settings."
        case .unavailable(.modelNotReady):
            return "Unavailable · the on-device model is still preparing."
        case .unavailable(let reason):
            return "Unavailable · \(reason)."
        @unknown default:
            return "Unavailable · unrecognized model availability."
        }

        do {
            let session = LanguageModelSession(model: model)
            let response = try await session.respond(
                to: "Write one short, friendly sentence confirming a meeting at noon.",
                options: GenerationOptions(maximumResponseTokens: 64)
            )
            let output = response.content.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !output.isEmpty else {
                return "Error · model returned an empty response."
            }
            return "Operational · \(output)"
        } catch {
            return "Error during generation · \(error.localizedDescription)"
        }
    }
}
