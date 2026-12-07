import Darwin
import Foundation
import Security

enum CaptureInboxStorage {
    case appGroup(URL)
    case keychain

    var name: String {
        switch self {
        case .appGroup: "App Group"
        case .keychain: "Keychain"
        }
    }

    func read() throws -> Data? {
        switch self {
        case .appGroup(let directory):
            do {
                return try Data(contentsOf: directory.appendingPathComponent("recent.json"))
            } catch let error as CocoaError where error.code == .fileNoSuchFile || error.code == .fileReadNoSuchFile {
                return nil
            }
        case .keychain:
            return try InboxKeychain().read()
        }
    }

    func write(_ data: Data) throws {
        switch self {
        case .appGroup(var directory):
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try directory.setResourceValues(values)
            let file = directory.appendingPathComponent("recent.json")
            #if os(iOS)
            try data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            #else
            try data.write(to: file, options: .atomic)
            #endif
        case .keychain:
            try InboxKeychain().write(data)
        }
    }

    func clear() throws {
        switch self {
        case .appGroup(let directory):
            do {
                try FileManager.default.removeItem(at: directory.appendingPathComponent("recent.json"))
            } catch let error as CocoaError where error.code == .fileNoSuchFile || error.code == .fileReadNoSuchFile {
                return
            }
        case .keychain:
            try InboxKeychain().clear()
        }
    }
}

struct CaptureInboxWriterLock {
    let directory: URL

    // The App Intent and companion app use the same private sandbox. The lock stays on disk so
    // all writer processes lock the same inode. The keyboard never opens it.
    func withLock<T>(_ operation: () throws -> T) throws -> T {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let path = directory.appendingPathComponent("writer.lock").path
        let descriptor = open(path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { throw currentPOSIXError() }
        defer { close(descriptor) }
        while flock(descriptor, LOCK_EX) != 0 {
            let error = currentPOSIXError()
            guard error.code == .EINTR else { throw error }
        }
        defer { flock(descriptor, LOCK_UN) }
        return try operation()
    }

    private func currentPOSIXError() -> POSIXError {
        POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }
}

struct InboxKeychain {
    enum Operation {
        case read
        case add(Data)
        case update(Data)
        case delete
    }

    struct Failure: LocalizedError {
        let action: String
        let status: OSStatus

        var errorDescription: String? {
            let detail = SecCopyErrorMessageString(status, nil) as String? ?? "Keychain error"
            return "Keychain inbox \(action) failed (OSStatus \(status)). \(detail)"
        }
    }

    let perform: (Operation) -> (OSStatus, Data?)

    init(perform: @escaping (Operation) -> (OSStatus, Data?) = InboxKeychain.performSecurityOperation) {
        self.perform = perform
    }

    func read() throws -> Data? {
        let (status, data) = perform(.read)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw Failure(action: "read", status: status) }
        guard let data else { throw Failure(action: "read", status: errSecDecode) }
        return data
    }

    func write(_ data: Data) throws {
        let (status, _) = perform(.update(data))
        if status == errSecSuccess { return }
        guard status == errSecItemNotFound else { throw Failure(action: "update", status: status) }
        let (added, _) = perform(.add(data))
        guard added == errSecSuccess else { throw Failure(action: "add", status: added) }
    }

    func clear() throws {
        let (status, _) = perform(.delete)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw Failure(action: "delete", status: status)
        }
    }

    static func performSecurityOperation(_ operation: Operation) -> (OSStatus, Data?) {
        // Omitting kSecAttrAccessGroup writes to the companion's default group and lets the
        // extension search the groups its current signature authorizes.
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.aireply.app.automatic-context.inbox",
            kSecAttrAccount as String: "recent-messages-v1",
            kSecAttrSynchronizable as String: false
        ]
        #if os(macOS)
        query[kSecUseDataProtectionKeychain as String] = true
        #endif
        switch operation {
        case .read:
            var match = query
            match[kSecReturnData as String] = true
            match[kSecMatchLimit as String] = kSecMatchLimitOne
            var value: CFTypeRef?
            let status = SecItemCopyMatching(match as CFDictionary, &value)
            return (status, value as? Data)
        case .add(let data):
            var attributes = query
            attributes[kSecValueData as String] = data
            attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            return (SecItemAdd(attributes as CFDictionary, nil), nil)
        case .update(let data):
            let changes = [kSecValueData as String: data]
            return (SecItemUpdate(query as CFDictionary, changes as CFDictionary), nil)
        case .delete:
            return (SecItemDelete(query as CFDictionary), nil)
        }
    }
}
