import Foundation

enum CaptureRoute: String, Codable {
    case senderFilter
    case spaceFilter
}

struct CapturedMessage: Codable, Equatable, Identifiable {
    let id: UUID
    let text: String
    var senderName: String?
    var senderAddress: String?
    let receivedAt: Date
    var routes: Set<CaptureRoute>
    var contactName: String? = nil

    var senderLabel: String { contactName ?? senderName ?? senderAddress ?? "Unknown sender" }
    var senderGroup: CaptureSenderGroup {
        senderAddress.flatMap(CaptureSenderIdentity.key).map(CaptureSenderGroup.address) ?? .unidentified(id)
    }
}

enum CaptureSenderGroup: Hashable {
    case address(String)
    case unidentified(UUID)
}

enum CaptureSelection {
    static func messages(in inbox: [CapturedMessage], for sender: CaptureSenderGroup) -> [CapturedMessage] {
        // An unresolved address is safe to use only for that individual capture.
        inbox.filter { $0.senderGroup == sender }.sorted { $0.receivedAt < $1.receivedAt }
    }

    static func earlierMessages(
        in inbox: [CapturedMessage], before primary: CapturedMessage, confirmedIDs: Set<UUID>
    ) -> [CapturedMessage] {
        guard case .address = primary.senderGroup else { return [] }
        return messages(in: inbox, for: primary.senderGroup).filter {
            $0.receivedAt < primary.receivedAt && confirmedIDs.contains($0.id)
        }
    }
}

enum CaptureSenderIdentity {
    static func key(_ value: String) -> String? {
        let address = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if let phone = phoneNumber(address) { return "phone:" + phone }
        let email = address.split(separator: "@", omittingEmptySubsequences: false)
        if email.count == 2, !email[0].isEmpty, !email[1].isEmpty,
           !address.contains(where: \.isWhitespace) {
            return "email:" + address.lowercased()
        }
        return nil
    }

    static func phoneNumber(_ value: String) -> String? {
        let address = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let body = address.hasPrefix("+") ? address.dropFirst() : address[...]
        let digits = body.filter { $0.isASCII && $0.isNumber }
        guard !digits.isEmpty, body.allSatisfy({ ($0.isASCII && $0.isNumber) || "()- .".contains($0) }) else {
            return nil
        }
        return (address.hasPrefix("+") ? "+" : "") + digits
    }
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
        case invalidMessage

        var errorDescription: String? {
            "Provide nonempty message text of up to 2,000 UTF-8 bytes."
        }
    }

    private let storage: CaptureInboxStorage
    private let additionalStorageToClear: CaptureInboxStorage?
    private let writerLock: CaptureInboxWriterLock

    var storageName: String { storage.name }

    init(directory: URL) {
        storage = .appGroup(directory)
        additionalStorageToClear = nil
        writerLock = CaptureInboxWriterLock(directory: directory)
    }

    init() {
        if let container = Self.sharedContainer() {
            storage = .appGroup(container.url.appendingPathComponent("IncomingContext", isDirectory: true))
            additionalStorageToClear = .keychain
        } else {
            storage = .keychain
            additionalStorageToClear = nil
        }
        writerLock = CaptureInboxWriterLock(
            directory: URL.applicationSupportDirectory.appendingPathComponent("IncomingContextLock", isDirectory: true)
        )
    }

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
        return try writerLock.withLock {
            try save(text: text, name: cleanMetadata(senderName), address: cleanMetadata(senderAddress),
                     route: route, now: now)
        }
    }

    private func save(text: String, name: String?, address: String?, route: CaptureRoute, now: Date) throws -> UUID {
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
            let index = records.firstIndex { $0.receivedAt <= now } ?? records.endIndex
            records.insert(
                CapturedMessage(id: id, text: text, senderName: name, senderAddress: address,
                                receivedAt: now, routes: [route]),
                at: index
            )
        }
        try write(Array(records.prefix(Self.limit)))
        return id
    }

    @MainActor
    func prune(now: Date = .now) throws {
        try writerLock.withLock {
            let records = try read()
            let remaining = records.filter { now.timeIntervalSince($0.receivedAt) < Self.retention }
            if remaining.isEmpty {
                try storage.clear()
            } else if records.count != remaining.count {
                try write(remaining)
            }
        }
    }

    @MainActor
    func clear() throws {
        try writerLock.withLock {
            // Attempt both stores even if clearing one of them fails.
            let primary = Result { try storage.clear() }
            let secondary = Result {
                if let additionalStorageToClear {
                    try additionalStorageToClear.clear()
                }
            }
            try primary.get()
            try secondary.get()
        }
    }

    @MainActor
    func applyContactNames(_ names: [String: String], checkedNumbers: Set<String>? = nil) throws -> Int {
        try writerLock.withLock {
            let records = try recent()
            var updated = records
            for index in updated.indices {
                if let checkedNumbers {
                    guard let number = updated[index].senderAddress.flatMap(CaptureSenderIdentity.phoneNumber),
                          checkedNumbers.contains(number) else { continue }
                }
                let key = updated[index].senderAddress.flatMap(CaptureSenderIdentity.key)
                updated[index].contactName = key.flatMap { names[$0] }.flatMap(cleanMetadata)
            }
            if zip(records, updated).contains(where: { $0.0.contactName != $0.1.contactName }) {
                try write(updated)
            }
            return updated.filter { $0.contactName != nil }.count
        }
    }

    private func read() throws -> [CapturedMessage] {
        guard let data = try storage.read() else { return [] }
        return try JSONDecoder().decode([CapturedMessage].self, from: data)
    }

    private func write(_ records: [CapturedMessage]) throws {
        try storage.write(JSONEncoder().encode(records))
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
