import Contacts
import Foundation

enum CaptureContactLookup {
    enum LookupError: LocalizedError {
        case accessUnavailable

        var errorDescription: String? {
            "Contacts access is unavailable. The keyboard can still show the captured sender address."
        }
    }

    static func names(for phoneNumbers: Set<String>) async throws -> [String: String] {
        guard !phoneNumbers.isEmpty else { return [:] }
        let store = CNContactStore()
        let status = CNContactStore.authorizationStatus(for: .contacts)
        if status == .notDetermined {
            guard try await store.requestAccess(for: .contacts) else { throw LookupError.accessUnavailable }
        } else if status == .denied || status == .restricted {
            throw LookupError.accessUnavailable
        }

        return try await Task.detached(priority: .userInitiated) {
            let store = CNContactStore()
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
        }.value
    }
}
