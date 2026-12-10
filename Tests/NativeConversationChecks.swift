@main
struct NativeConversationChecks {
    static func main() {
        let a = NativeConversationSnapshot(
            thread: "A", kind: "Message", entries: [
                .init(text: "Incoming A", sender: "alex", isText: true, sentBySelf: false),
                .init(text: "Outgoing A", sender: "me", isText: true, sentBySelf: false),
                .init(text: "Outgoing with missing sender", sender: "", isText: true, sentBySelf: true),
                .init(text: "Attachment", sender: "alex", isText: false, sentBySelf: false),
                .init(text: "  ", sender: "alex", isText: true, sentBySelf: false),
                .init(text: "Base entry", sender: "alex", isText: true, sentBySelf: nil),
                .init(text: "Unknown origin", sender: "", isText: true, sentBySelf: nil)
            ], selfIdentifiers: ["me"], recipients: ["alex"], names: ["alex": "Alex"]
        )
        let b = NativeConversationSnapshot(
            thread: "B", kind: "Conversation", entries: [],
            selfIdentifiers: [], recipients: [], names: [:]
        )
        let invalid = NativeConversationSnapshot(
            thread: " ", kind: a.kind, entries: a.entries,
            selfIdentifiers: a.selfIdentifiers, recipients: a.recipients, names: a.names
        )
        var state = NativeConversationState()
        precondition(state.update(a))
        precondition(state.snapshot?.incoming == ["Incoming A", "Base entry"])
        precondition(state.snapshot?.participants == ["Alex (alex)", "me"])
        precondition(!state.update(a, fromCallback: true))
        precondition(state.callbackCount == 1)
        precondition(state.update(b, fromCallback: true))
        precondition(state.snapshot?.thread == "B")
        precondition(state.snapshot?.incoming == [])
        precondition(state.update(nil, fromCallback: true))
        precondition(state.snapshot == nil && state.callbackCount == 3)
        precondition(state.update(a))
        precondition(state.update(invalid))
        precondition(state.snapshot == nil)
        print("Native conversation checks passed")
    }
}
