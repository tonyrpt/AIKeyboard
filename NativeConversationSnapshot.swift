import Foundation

struct NativeConversationSnapshot: Equatable {
    struct Entry: Equatable {
        let text: String
        let sender: String
        let isText: Bool
        let sentBySelf: Bool?
    }

    let thread: String
    let kind: String
    let entries: [Entry]
    let selfIdentifiers: Set<String>
    let recipients: Set<String>
    let names: [String: String]

    var incoming: [String] {
        entries.compactMap { entry in
            guard entry.isText,
                  !entry.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  entry.sentBySelf != true,
                  !selfIdentifiers.contains(entry.sender),
                  entry.sentBySelf == false || (!entry.sender.isEmpty && !selfIdentifiers.isEmpty)
            else { return nil }
            return entry.text
        }
    }

    var participants: [String] {
        let senders = entries.map(\.sender).filter { !$0.isEmpty }
        return Set(names.keys).union(selfIdentifiers).union(recipients).union(senders).sorted().map { id in
            if let name = names[id], !name.isEmpty { return "\(name) (\(id))" }
            return id
        }
    }
}

struct NativeConversationState {
    private(set) var snapshot: NativeConversationSnapshot?
    private(set) var callbackCount = 0

    @discardableResult
    mutating func update(_ context: NativeConversationSnapshot?, fromCallback: Bool = false) -> Bool {
        if fromCallback { callbackCount += 1 }
        let previous = snapshot
        snapshot = context.flatMap {
            $0.thread.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0
        }
        return previous != snapshot
    }
}
