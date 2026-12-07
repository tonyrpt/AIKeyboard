import Foundation
import Security

enum CaptureStorageDiagnostics {
    static let build = "Storage diagnostics 3"
    private static let service = "com.aireply.app.automatic-context.storage-probe"
    private static let appDefault = "companion-default"
    private static let appGroup = "companion-group"

    static func fileReport() -> String {
        let remaps = CaptureInbox.remappedGroupIdentifiers
        let effective = CaptureInbox.sharedContainer()?.identifier
        let readResult: String
        if effective != nil {
            do {
                let count = try CaptureInbox().recent().count
                readResult = "Inbox read: OK (\(count) recent)"
            } catch {
                readResult = "Inbox read: \(describe(error))"
            }
        } else {
            readResult = "Inbox read: unavailable because the container lookup returned nil"
        }
        return [
            build,
            "Bundle: \(Bundle.main.bundleIdentifier ?? "unknown")",
            "Configured group: \(CaptureInbox.groupIdentifier)",
            "Signer remap metadata: \(remaps.isEmpty ? "none" : remaps.joined(separator: ", "))",
            "Accessible container: \(effective ?? "none")",
            readResult
        ].joined(separator: "\n")
    }

    static func describe(_ error: Error) -> String {
        let nsError = error as NSError
        if error is CaptureInbox.InboxError {
            return nsError.localizedDescription
        }
        var details = "\(nsError.domain) \(nsError.code): \(nsError.localizedDescription)"
        if let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? NSError {
            details += " (\(underlying.domain) \(underlying.code))"
        }
        return details
    }

    static func writeCompanionMarkers() -> String {
        let group = testGroup
        return [
            writeMarker(account: appDefault, group: nil, label: "Companion default Keychain write"),
            writeMarker(account: appGroup, group: group, label: "Configured/effective group Keychain write (\(group))")
        ].joined(separator: "\n")
    }

    enum KeyboardProbe: CaseIterable, Sendable {
        case companionDefault, keyboardDefault, companionGroup, groupAccess

        var title: String {
            switch self {
            case .companionDefault: "Companion default marker"
            case .keyboardDefault: "Keyboard default control"
            case .companionGroup: "Companion App Group marker"
            case .groupAccess: "Keyboard App Group access"
            }
        }

        func run() -> String {
            switch self {
            case .companionDefault:
                // The unscoped query searches only groups the signed keyboard can access.
                return readMarker(account: appDefault, group: nil, label: title)
            case .keyboardDefault:
                return probeMembership(nil, label: title)
            case .companionGroup:
                return readMarker(account: appGroup, group: testGroup, label: title)
            case .groupAccess:
                return probeMembership(testGroup, label: title)
            }
        }
    }

    static func clearCompanionMarkers() -> String {
        let results = [appDefault, appGroup].map { account in
            SecItemDelete(query(account: account, group: nil) as CFDictionary)
        }
        if let error = results.first(where: { $0 != errSecSuccess && $0 != errSecItemNotFound }) {
            return format(error)
        }
        return "Diagnostic Keychain markers cleared"
    }

    private static var testGroup: String {
        CaptureInbox.sharedContainer()?.identifier ?? CaptureInbox.groupIdentifier
    }

    private static func probeMembership(_ group: String?, label: String) -> String {
        let account = "keyboard-membership-\(UUID())"
        let result = writeMarker(account: account, group: group, label: label, verifyRead: group == nil)
        SecItemDelete(query(account: account, group: group) as CFDictionary)
        return result
    }

    private static func writeMarker(account: String, group: String?, label: String, verifyRead: Bool = false) -> String {
        let match = query(account: account, group: group)
        let marker = Data(String(Date.now.timeIntervalSince1970).utf8)
        var attributes = match
        attributes[kSecValueData as String] = marker
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        attributes[kSecReturnAttributes as String] = true
        var result: CFTypeRef?
        let status = SecItemAdd(attributes as CFDictionary, &result)
        if status == errSecDuplicateItem {
            let updated = SecItemUpdate(match as CFDictionary, [kSecValueData as String: marker] as CFDictionary)
            guard updated == errSecSuccess else { return "\(label): \(format(updated))" }
            return readMarker(account: account, group: group, label: label)
        }
        guard status == errSecSuccess else { return "\(label): \(format(status))" }
        if verifyRead {
            return readMarker(account: account, group: group, label: label)
        }
        let actualGroup = (result as? [String: Any])?[kSecAttrAccessGroup as String] as? String
        return "\(label): OK · \(actualGroup ?? "access group not returned")"
    }

    private static func readMarker(account: String, group: String?, label: String) -> String {
        var match = query(account: account, group: group)
        match[kSecReturnAttributes as String] = true
        match[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(match as CFDictionary, &result)
        guard status == errSecSuccess else { return "\(label): \(format(status))" }
        let item = result as? [String: Any]
        let actualGroup = item?[kSecAttrAccessGroup as String] as? String ?? "access group not returned"
        let data = item?[kSecValueData as String] as? Data
        let time = data.flatMap { Double(String(decoding: $0, as: UTF8.self)) }
        let fresh = time.map { Date.now.timeIntervalSince1970 - $0 < CaptureInbox.retention } ?? false
        return "\(label): \(fresh ? "fresh marker found" : "expired marker") · \(actualGroup)"
    }

    private static func query(account: String, group: String?) -> [String: Any] {
        var result: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: false
        ]
        if let group {
            result[kSecAttrAccessGroup as String] = group
        }
        return result
    }

    private static func format(_ status: OSStatus) -> String {
        let label: String
        switch status {
        case errSecMissingEntitlement: label = "missing entitlement"
        case errSecItemNotFound: label = "item missing or inaccessible"
        case errSecInteractionNotAllowed: label = "interaction not allowed or protected data unavailable"
        default: label = SecCopyErrorMessageString(status, nil) as String? ?? "Keychain error"
        }
        return "OSStatus \(status) · \(label)"
    }
}
