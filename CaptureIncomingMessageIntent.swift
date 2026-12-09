import AppIntents

enum CaptureAutomation: String, AppEnum {
    case senderFilter
    case spaceFilter

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Automation Filter"
    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .senderFilter: "Sender Filter",
        .spaceFilter: "Single-Space Filter"
    ]

    var route: CaptureRoute { self == .senderFilter ? .senderFilter : .spaceFilter }
}

struct CaptureIncomingMessageIntent: AppIntent {
    static let title: LocalizedStringResource = "Capture Incoming Message"
    static let description = IntentDescription("Saves a recent incoming message locally for AI Reply Keyboard.")
    static let openAppWhenRun = false

    @Parameter(title: "Message Text")
    var message: String

    @Parameter(title: "Automation Filter")
    var automation: CaptureAutomation

    @Parameter(title: "Sender Name")
    var senderName: String?

    @Parameter(title: "Sender Address")
    var senderAddress: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Capture \(\.$message) using \(\.$automation)") {
            \.$senderName
            \.$senderAddress
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        try CaptureInbox().capture(text: message, senderName: senderName,
                                   senderAddress: senderAddress, route: automation.route)
        CaptureContactLookup.refreshInbox()
        return .result()
    }
}
