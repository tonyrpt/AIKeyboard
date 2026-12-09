import Foundation
import Security

@main
struct CaptureInboxChecks {
    @MainActor
    static func main() throws {
        let args = CommandLine.arguments
        if args.count == 4 && args[1] == "--write" {
            try CaptureInbox(directory: URL(fileURLWithPath: args[2], isDirectory: true))
                .capture(text: args[3], senderName: nil, senderAddress: nil, route: .senderFilter)
            return
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let inbox = CaptureInbox(directory: directory)
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        checkSenderSelection(start: start)
        precondition(CaptureInbox.isSignerRemap(CaptureInbox.groupIdentifier + ".A1BC2345DE"))
        precondition(!CaptureInbox.isSignerRemap(CaptureInbox.groupIdentifier))
        precondition(!CaptureInbox.isSignerRemap("group.com.unrelated.A1BC2345DE"))
        precondition(!CaptureInbox.isSignerRemap(CaptureInbox.groupIdentifier + ".short"))

        try inbox.capture(text: "See you soon", senderName: "Sam", senderAddress: "+1 (555) 0100",
                          route: .senderFilter, now: start)
        try inbox.capture(text: "See you soon", senderName: nil, senderAddress: "+1 555 0100",
                          route: .spaceFilter, now: start.addingTimeInterval(1))
        let paired = try inbox.recent(now: start.addingTimeInterval(1))
        precondition(paired.count == 1 && paired[0].routes == [.senderFilter, .spaceFilter])
        precondition(paired[0].senderLabel == "Sam")

        try inbox.capture(text: "See you soon", senderName: "Sam", senderAddress: nil,
                          route: .senderFilter, now: start.addingTimeInterval(2))
        try inbox.capture(text: "See you soon", senderName: "Pat", senderAddress: nil,
                          route: .spaceFilter, now: start.addingTimeInterval(3))
        let distinct = try inbox.recent(now: start.addingTimeInterval(3))
        precondition(distinct.count == 3)

        try inbox.clear()
        try inbox.capture(text: "Yes indeed", senderName: nil, senderAddress: nil,
                          route: .spaceFilter, now: start)
        try inbox.capture(text: "Yes indeed", senderName: "Sam", senderAddress: nil,
                          route: .senderFilter, now: start.addingTimeInterval(1))
        let enriched = try inbox.recent(now: start.addingTimeInterval(1))
        precondition(enriched.count == 1 && enriched[0].senderLabel == "Sam")

        for index in 0...CaptureInbox.limit {
            try inbox.capture(text: index == CaptureInbox.limit ? "👍" : "Capture \(index)",
                              senderName: nil, senderAddress: nil, route: .senderFilter, now: start)
        }
        let bounded = try inbox.recent(now: start)
        precondition(bounded.count == CaptureInbox.limit && bounded.first?.text == "👍")
        try inbox.prune(now: start.addingTimeInterval(CaptureInbox.retention))
        let expired = try inbox.recent(now: start)
        precondition(expired.isEmpty)

        try inbox.capture(text: "Yes", senderName: nil, senderAddress: nil, route: .senderFilter, now: start)
        try inbox.clear()
        let cleared = try inbox.recent(now: start)
        precondition(cleared.isEmpty)

        try testConcurrentWriters(directory: directory, inbox: inbox)
        try testKeychainTransport()
        try testSenderGrouping(inbox: inbox)
        testDocumentTrace()
        print("Capture inbox checks passed.")
    }

    private static func checkSenderSelection(start: Date) {
        func capture(_ text: String, address: String?, time: TimeInterval) -> CapturedMessage {
            CapturedMessage(id: UUID(), text: text, senderName: "Same Display Name",
                            senderAddress: address, receivedAt: start.addingTimeInterval(time),
                            routes: [.senderFilter], contactName: "Same Contact Name")
        }
        let first = capture("First from confirmed sender", address: "+1 (555) 0100", time: 1)
        let other = capture("Different sender", address: "+1 (555) 0200", time: 2)
        let second = capture("Second from confirmed sender", address: "+1-555-0100", time: 3)
        let unknown = capture("Missing address", address: nil, time: 4)
        let email = capture("Same label, email address", address: "same@example.com", time: 5)
        let newest = capture("New arrival from confirmed sender", address: " +15550100 ", time: 6)
        let interleaved = [email, unknown, second, other, first]
        let sender = first.senderGroup
        precondition(CaptureSelection.messages(in: interleaved, for: sender).map(\.id) == [first.id, second.id])
        precondition(CaptureSelection.messages(in: interleaved + [newest], for: sender).last?.id == newest.id)
        precondition(CaptureSelection.messages(in: interleaved, for: other.senderGroup).map(\.id) == [other.id])
        precondition(CaptureSelection.messages(in: interleaved, for: unknown.senderGroup).map(\.id) == [unknown.id])
        let approved: Set<UUID> = [first.id, other.id, unknown.id, email.id, newest.id]
        let context = CaptureSelection.earlierMessages(in: interleaved + [newest], before: second, confirmedIDs: approved)
        precondition(context.map(\.id) == [first.id])
        precondition(CaptureSelection.earlierMessages(in: interleaved, before: second, confirmedIDs: []).isEmpty)
        precondition(CaptureSelection.earlierMessages(in: interleaved, before: other, confirmedIDs: approved).isEmpty)
        precondition(CaptureSelection.earlierMessages(in: interleaved, before: unknown, confirmedIDs: approved).isEmpty)
    }

    @MainActor
    private static func testSenderGrouping(inbox: CaptureInbox) throws {
        try inbox.clear()
        try inbox.capture(text: "A", senderName: nil, senderAddress: "+1 (555) 0100", route: .senderFilter)
        try inbox.capture(text: "B", senderName: nil, senderAddress: "+15550100", route: .senderFilter)
        try inbox.capture(text: "C", senderName: "Same label", senderAddress: nil, route: .senderFilter)
        try inbox.capture(text: "D", senderName: "Same label", senderAddress: nil, route: .senderFilter)
        let count = try inbox.applyContactNames(["phone:+15550100": "Test Contact"])
        precondition(count == 2)
        let records = try inbox.recent()
        let groups = Dictionary(grouping: records, by: \.senderGroup)
        precondition(groups.count == 3)
        precondition(groups[.address("phone:+15550100")]?.allSatisfy { $0.senderLabel == "Test Contact" } == true)
        precondition(CaptureSenderIdentity.key("15550100") != CaptureSenderIdentity.key("+15550100"))
        precondition(CaptureSenderIdentity.key("Phone 555") == nil)
    }

    private static func testDocumentTrace() {
        var trace = DocumentIdentityTrace()
        let shared = UUID()
        let changed = UUID()
        let firstRun = UUID()
        let secondRun = UUID()
        trace.record(.opened, document: shared, extensionRun: firstRun)
        precondition(trace.events.isEmpty)
        trace.start()
        trace.record(.sample, document: shared, extensionRun: firstRun, sample: .chatA)
        trace.record(.sample, document: shared, extensionRun: firstRun, sample: .chatB)
        trace.record(.sample, document: changed, extensionRun: secondRun, sample: .chatA)
        precondition(trace.labels(for: shared) == [.chatA, .chatB])
        precondition(trace.documents(for: .chatA) == [shared, changed])
        for _ in 0...DocumentIdentityTrace.limit {
            trace.record(.opened, document: changed, extensionRun: secondRun)
        }
        precondition(trace.events.count == DocumentIdentityTrace.limit)
        trace.stop()
        trace.record(.dismissed, document: changed, extensionRun: secondRun)
        precondition(trace.events.last?.kind == .opened)
    }

    @MainActor
    private static func testConcurrentWriters(directory: URL, inbox: CaptureInbox) throws {
        let messages = (0..<CaptureInbox.limit).map { "Concurrent capture \($0)" }
        let workers = try messages.map { text in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
            process.arguments = ["--write", directory.path, text]
            try process.run()
            return process
        }
        for worker in workers {
            worker.waitUntilExit()
            precondition(worker.terminationStatus == 0)
        }
        let records = try inbox.recent()
        precondition(records.count == messages.count && Set(records.map(\.text)) == Set(messages))
    }

    private static func testKeychainTransport() throws {
        var stored: Data?
        var protectionError: OSStatus?
        var addCount = 0
        let keychain = InboxKeychain { operation in
            if let protectionError { return (protectionError, nil) }
            switch operation {
            case .read:
                return (stored == nil ? errSecItemNotFound : errSecSuccess, stored)
            case .add(let data):
                addCount += 1
                precondition(stored == nil)
                stored = data
            case .update(let data):
                guard stored != nil else { return (errSecItemNotFound, nil) }
                stored = data
            case .delete:
                guard stored != nil else { return (errSecItemNotFound, nil) }
                stored = nil
            }
            return (errSecSuccess, nil)
        }

        let noItem = try keychain.read()
        precondition(noItem == nil)
        let first = Data("first".utf8)
        let second = Data(repeating: 65, count: 32_768)
        try keychain.write(first)
        try keychain.write(second)
        let updated = try keychain.read()
        precondition(updated == second && addCount == 1)

        protectionError = errSecInteractionNotAllowed
        do {
            try keychain.write(first)
            preconditionFailure("Protected Keychain write should fail.")
        } catch let error as InboxKeychain.Failure {
            precondition(error.status == errSecInteractionNotAllowed && error.action == "update")
        }
        do {
            _ = try keychain.read()
            preconditionFailure("Protected Keychain read must not look like an empty inbox.")
        } catch let error as InboxKeychain.Failure {
            precondition(error.status == errSecInteractionNotAllowed && error.action == "read")
        }
        protectionError = nil
        let preserved = try keychain.read()
        precondition(preserved == second && addCount == 1)
        try keychain.clear()
        try keychain.clear()
        let deleted = try keychain.read()
        precondition(deleted == nil)
    }
}
