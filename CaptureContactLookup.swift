import Contacts
import Foundation

enum CaptureContactLookup {
    enum LookupError: LocalizedError {
        case accessUnavailable

        var errorDescription: String? {
            "Contacts access is unavailable. The keyboard can still show the captured sender address."
        }
    }

    @MainActor
    static func refreshInbox() {
        let inbox = CaptureInbox()
        guard let messages = try? inbox.recent() else { return }
        let numbers = Set(messages.compactMap { $0.senderAddress.flatMap(CaptureSenderIdentity.phoneNumber) })
        guard !numbers.isEmpty else { return }
        let status = CNContactStore.authorizationStatus(for: .contacts)
        if status == .denied || status == .restricted {
            _ = try? inbox.applyContactNames([:])
        } else if status != .notDetermined, let matches = try? names(for: numbers) {
            _ = try? inbox.applyContactNames(matches, checkedNumbers: numbers)
        }
    }

    static func requestPermission() async throws {
        if CNContactStore.authorizationStatus(for: .contacts) == .notDetermined {
            _ = try await CNContactStore().requestAccess(for: .contacts)
        }
    }

    static var permissionStatus: String {
        switch CNContactStore.authorizationStatus(for: .contacts) {
        case .authorized: return "Captured phone numbers are checked automatically."
        case .denied, .restricted: return "Contacts access is off. Captures show the sender details provided by Shortcuts."
        case .notDetermined: return "Allow Contacts access to identify captured phone numbers."
        default: return "Captured phone numbers are checked against the contacts you shared."
        }
    }

    private static func names(for phoneNumbers: Set<String>) throws -> [String: String] {
        guard !phoneNumbers.isEmpty else { return [:] }
        let store = CNContactStore()
        let status = CNContactStore.authorizationStatus(for: .contacts)
        if status == .notDetermined || status == .denied || status == .restricted {
            throw LookupError.accessUnavailable
        }

        let keys = [CNContactFormatter.descriptorForRequiredKeys(for: .fullName)]
        var result: [String: String] = [:]
        for number in phoneNumbers {
            let predicate = CNContact.predicateForContacts(matching: CNPhoneNumber(stringValue: number))
            let contacts = try store.unifiedContacts(matching: predicate, keysToFetch: keys)
            if contacts.count == 1, let contact = contacts.first,
               let name = CNContactFormatter.string(from: contact, style: .fullName), !name.isEmpty {
                result["phone:" + number] = name
            }
        }
        return result
    }
}
