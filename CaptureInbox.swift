import Foundation

enum CaptureRoute: String, Codable {
    case senderFilter
    case spaceFilter
}

struct CapturedMessage: Codable, Identifiable {
    let id: UUID
    let text: String
    var senderName: String?
    var senderAddress: String?
    let receivedAt: Date
    var routes: Set<CaptureRoute>

    var senderLabel: String { senderName ?? senderAddress ?? "Unknown sender" }
}

struct CaptureInbox {
    static let groupIdentifier = "group.com.aireply.app.automatic-context"
    static let retention: TimeInterval = 15 * 60
    static let limit = 12
    static let overlapWindow: TimeInterval = 10

    static var remappedGroupIdentifiers: [String] {
        let signerGroups = Bundle.main.object(forInfoDictionaryKey: "ALTAppGroups") as? [String] ?? []
        return signerGroups.filter { isSignerRemap($0) }
    }

    static func isSignerRemap(_ identifier: String) -> Bool {
        let prefix = groupIdentifier + "."
        guard identifier.hasPrefix(prefix) else { return false }
        let suffix = identifier.dropFirst(prefix.count)
        return suffix.utf8.count == 10 && suffix.utf8.allSatisfy {
            (65...90).contains($0) || (48...57).contains($0)
        }
    }

    static func sharedContainer() -> (identifier: String, url: URL)? {
        for identifier in [groupIdentifier] + remappedGroupIdentifiers {
            if let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: identifier) {
                return (identifier, url)
            }
        }
        return nil
    }

    enum InboxError: LocalizedError {
        case missingGroup
        case invalidMessage

        var errorDescription: String? {
            switch self {
            case .missingGroup:
                "iOS did not return a shared container for the configured App Group or its signer-provided remap."
            case .invalidMessage:
                "Provide nonempty message text of up to 2,000 UTF-8 bytes."
            }
        }
    }

    let directory: URL

    init(directory: URL) {
        self.directory = directory
    }

    init() throws {
        guard let container = Self.sharedContainer() else {
            throw InboxError.missingGroup
        }
        self.init(directory: container.url.appendingPathComponent("IncomingContext", isDirectory: true))
    }

    private var file: URL { directory.appendingPathComponent("recent.json") }

    func recent(now: Date = .now) throws -> [CapturedMessage] {
        try read().filter { now.timeIntervalSince($0.receivedAt) < Self.retention }
    }

    // The companion app is the sole writer. The keyboard only reads atomic snapshots.
    @MainActor
    @discardableResult
    func capture(
        text: String, senderName: String?, senderAddress: String?, route: CaptureRoute, now: Date = .now
    ) throws -> UUID {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, text.utf8.count <= 2_000 else {
            throw InboxError.invalidMessage
        }
        let name = cleanMetadata(senderName)
        let address = cleanMetadata(senderAddress)
        var records = try recent(now: now)
        let overlap = records.indices.filter { index in
            let record = records[index]
            let age = now.timeIntervalSince(record.receivedAt)
            return age >= 0 && age <= Self.overlapWindow &&
                record.text == text && !record.routes.contains(route)
        }
        let comparisons = overlap.map { ($0, sameSender(records[$0], name: name, address: address)) }
        // Pair the oldest matching capture first. Without identity, only pair an unambiguous candidate.
        let duplicate = comparisons.last(where: { $0.1 == true })?.0 ??
            (comparisons.count == 1 && comparisons[0].1 == nil ? comparisons[0].0 : nil)
        let id: UUID
        if let duplicate {
            id = records[duplicate].id
            records[duplicate].routes.insert(route)
            records[duplicate].senderName = records[duplicate].senderName ?? name
            records[duplicate].senderAddress = records[duplicate].senderAddress ?? address
        } else {
            id = UUID()
            records.insert(
                CapturedMessage(id: id, text: text, senderName: name, senderAddress: address,
                                receivedAt: now, routes: [route]),
                at: 0
            )
        }
        try write(Array(records.prefix(Self.limit)))
        return id
    }

    @MainActor
    func prune(now: Date = .now) throws {
        let records = try read()
        let remaining = records.filter { now.timeIntervalSince($0.receivedAt) < Self.retention }
        if remaining.isEmpty {
            try clear()
        } else if records.count != remaining.count {
            try write(remaining)
        }
    }

    @MainActor
    func clear() throws {
        do {
            try FileManager.default.removeItem(at: file)
        } catch let error as CocoaError where error.code == .fileNoSuchFile || error.code == .fileReadNoSuchFile {
            return
        }
    }

    private func read() throws -> [CapturedMessage] {
        do {
            return try JSONDecoder().decode([CapturedMessage].self, from: Data(contentsOf: file))
        } catch let error as CocoaError where error.code == .fileNoSuchFile || error.code == .fileReadNoSuchFile {
            return []
        }
    }

    private func write(_ records: [CapturedMessage]) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var folder = directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
        let data = try JSONEncoder().encode(records)
        #if os(iOS)
        try data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try data.write(to: file, options: .atomic)
        #endif
    }

    private func cleanMetadata(_ value: String?) -> String? {
        guard let value else { return nil }
        let cleaned = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? nil : String(cleaned.prefix(160))
    }

    private func sameSender(_ record: CapturedMessage, name: String?, address: String?) -> Bool? {
        if let existing = record.senderAddress, let address {
            return normalizedAddress(existing) == normalizedAddress(address)
        }
        if let existing = record.senderName, let name {
            return existing.caseInsensitiveCompare(name) == .orderedSame
        }
        return nil
    }

    private func normalizedAddress(_ address: String) -> String {
        let digits = address.filter(\.isNumber)
        if address.allSatisfy({ $0.isNumber || "+()- .".contains($0) }), !digits.isEmpty {
            return digits
        }
        return address.lowercased()
    }
}
