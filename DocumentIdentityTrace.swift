import Foundation

struct DocumentIdentityTrace: Codable {
    enum Sample: String, CaseIterable, Codable {
        case chatA = "Chat A"
        case chatB = "Chat B"
        case group = "Group chat"
        case other = "Other app / field"
    }

    enum Kind: String, Codable {
        case opened = "Opened"
        case dismissed = "Dismissed"
        case changed = "Document changed"
        case sample = "Tagged sample"
    }

    struct Event: Codable {
        let kind: Kind
        let date: Date
        let document: UUID
        let extensionRun: UUID
        let sample: Sample?
    }

    static let limit = 60
    private static let storageKey = "ConversationContextDocumentTraceV1"
    private(set) var isRecording = false
    private(set) var events: [Event] = []

    static func load() -> Self {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              let trace = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
        return trace
    }

    func persist() {
        if let data = try? JSONEncoder().encode(self) {
            UserDefaults.standard.set(data, forKey: Self.storageKey)
        }
    }

    mutating func start() { isRecording = true }
    mutating func stop() { isRecording = false }

    mutating func clear() {
        self = Self()
        UserDefaults.standard.removeObject(forKey: Self.storageKey)
    }

    mutating func record(_ kind: Kind, document: UUID, extensionRun: UUID, sample: Sample? = nil) {
        guard isRecording else { return }
        events.append(Event(kind: kind, date: .now, document: document, extensionRun: extensionRun, sample: sample))
        if events.count > Self.limit {
            events.removeFirst(events.count - Self.limit)
        }
    }

    func labels(for document: UUID) -> Set<Sample> {
        Set(events.lazy.filter { $0.document == document }.compactMap(\.sample))
    }

    func documents(for sample: Sample) -> Set<UUID> {
        Set(events.lazy.filter { $0.sample == sample }.map(\.document))
    }

    func summary(for document: UUID) -> String {
        let matchingLabels = labels(for: document)
        let labelList = Sample.allCases.filter { matchingLabels.contains($0) }.map(\.rawValue)
        var lines = [
            isRecording ? "Recording · up to \(Self.limit) events" : "Recording off",
            "Current document: \(document.uuidString)"
        ]
        if matchingLabels.count > 1 {
            lines.append("Identifier reused across tags: \(labelList.joined(separator: ", "))")
        } else if let label = labelList.first {
            lines.append("Prior test tag: \(label) · confirmation still required")
        } else {
            lines.append("Current identifier has no test tag.")
        }
        for label in Sample.allCases {
            let count = documents(for: label).count
            if count > 0 { lines.append("\(label.rawValue): \(count) distinct ID\(count == 1 ? "" : "s")") }
        }
        return lines.joined(separator: "\n")
    }
}
