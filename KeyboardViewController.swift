import NaturalLanguage
import Translation
import UIKit
import UniformTypeIdentifiers

final class KeyboardViewController: UIInputViewController {
    private static let extensionRun = UUID()
    private struct LegacyMessage: Decodable {
        let message: String
        let translation: String?
        let responses: [String]
    }

    private struct Input {
        let text: String
        let document: UUID
        let replacesSelection: Bool
        let capturedSender: String?
        let capture: CapturedMessage?
    }

    private let modeControl = UISegmentedControl(items: ["Reply", "Translate", "Rewrite"])
    private let draftPanel = UIStackView()
    private let draftTarget = UIButton(type: .system)
    private let draftRewrite = UIButton(type: .system)
    private let draftApply = UIButton(type: .system)
    private let draftStatus = UILabel()
    private let draftSource = UILabel()
    private let draftPreview = UILabel()
    private var draftLanguages = ["en", "es"]
    private var pendingDraft: DraftSnapshot?
    private var draftResult: String?
    private var deleteTask: Task<Void, Never>?
    private var deleteDocument: UUID?
    private var repeatedDelete = false
    private let contextMenu = UIButton(type: .system)
    private let confirmContext = UIButton(type: .system)
    private let contextPreview = UILabel()
    private var contextCandidate: CapturedMessage?
    private var confirmedContext: [CapturedMessage] = []

    private let mainPanel = UIStackView()
    private let diagnosticsPanel = UIStackView()
    private let scroll = UIScrollView()
    private let messagePanel = UIStackView()
    private let inboxPanel = UIStackView()
    private let inboxRows = UIStackView()
    private let inboxStatus = UILabel()
    private let nativeDiagnostic = UILabel()
    private var nativeConversation = NativeConversationState()
    private var nativeSessionOpen = false
    private var selectedSender: CaptureSenderGroup?
    private var displayedCaptures: [CapturedMessage]?
    private var inboxRefreshTask: Task<Void, Never>?
    private var observedDocument: UUID?
    private var trace = DocumentIdentityTrace.load()
    private var traceTask: Task<Void, Never>?
    private let traceSummary = UILabel()
    private let traceLog = UILabel()
    private let traceToggle = UIButton(type: .system)
    private let sampleButton = UIButton(type: .system)
    private let traceLogToggle = UIButton(type: .system)
    private let capturedSenderLabel = UILabel()
    private let messageLabel = UILabel()
    private let translationLabel = UILabel()
    private let statusLabel = UILabel()
    private let statusRow = UIStackView()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let accessLabel = UILabel()
    private let diagnosticLabel = UILabel()
    private let storageDiagnosticLabel = UILabel()
    private var keychainLabels: [CaptureStorageDiagnostics.KeyboardProbe: UILabel] = [:]
    private var keychainTask: Task<Void, Never>?
    private let diagnosticToggle = UIButton(type: .system)
    private let toneButton = UIButton(type: .system)
    private let regenerateButton = UIButton(type: .system)
    private let clearButton = UIButton(type: .system)
    private var replyButtons: [UIButton] = []
    private var diagnosticButtons: [UIButton] = []

    private var tone = ReplyTone.natural
    private var input: Input?
    private var activeDocument: UUID?
    private var replies: [SuggestedReply] = []
    private var previousReplies: [String] = []
    private var requestID = UUID()
    private var task: Task<Void, Never>?
    private var pasteLoad: Progress?
    private let initialStatus = "Copy an incoming message and tap Paste, or use selected text."

    override func viewDidLoad() {
        super.viewDidLoad()
        setupKeyboard()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        clearMessage()
        resetDraft()
        observedDocument = textDocumentProxy.documentIdentifier
        recordDocument(.opened)
        startTraceObservation()
        updateAccessLabel()
        nativeSessionOpen = true
        inspectNativeConversation()
        refreshInbox()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        inspectNativeConversation()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if let observedDocument {
            recordDocument(.dismissed, document: observedDocument)
        }
        observedDocument = nil
        traceTask?.cancel()
        traceTask = nil
        clearMessage()
        resetDraft()
        removeInboxRows()
        inboxStatus.text = nil
        showDiagnostics(false)
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        nativeSessionOpen = false
        nativeConversation = NativeConversationState()
        nativeDiagnostic.text = nil
        stopDeleting()
        inboxRefreshTask?.cancel()
        inboxRefreshTask = nil
        invalidateWork()
    }

    override func textDidChange(_ textInput: (any UITextInput)?) {
        super.textDidChange(textInput)
        observeDocument()
        inspectNativeConversation()
        invalidateChangedDraft()
    }

    override func selectionDidChange(_ textInput: (any UITextInput)?) {
        super.selectionDidChange(textInput)
        observeDocument()
        inspectNativeConversation()
        invalidateChangedDraft()
    }

    @available(iOS 18.4, *)
    override func conversationContext(_ context: UIConversationContext?, didChange textInput: (any UITextInput)?) {
        super.conversationContext(context, didChange: textInput)
        guard nativeSessionOpen else { return }
        observeDocument()
        updateNativeConversation(context.map { snapshot(of: $0) }, fromCallback: true)
    }

    private func inspectNativeConversation() {
        guard nativeSessionOpen else { return }
        if #available(iOS 18.4, *) {
            let context: UIConversationContext? = textDocumentProxy.conversationContext ?? nil
            updateNativeConversation(context.map { snapshot(of: $0) })
        } else {
            nativeDiagnostic.text = "Native conversation unavailable (requires iOS 18.4)\nConversation callbacks: 0"
        }
    }

    @available(iOS 18.4, *)
    private func snapshot(of context: UIConversationContext) -> NativeConversationSnapshot {
        NativeConversationSnapshot(
            thread: context.threadIdentifier,
            kind: context is UIMessageConversationContext ? "Message" : "Conversation",
            entries: context.entries.map { entry in
                let message = entry as? UIMessageConversationContext.MessageEntry
                return .init(text: entry.text, sender: entry.senderIdentifier,
                             isText: message.map { $0.dataKind == .text } ?? true,
                             sentBySelf: message?.wasSentBySelf)
            },
            selfIdentifiers: context.selfIdentifiers,
            recipients: context.responsePrimaryRecipientIdentifiers,
            names: context.participantNameByIdentifier.mapValues {
                PersonNameComponentsFormatter.localizedString(from: $0, style: .default)
            }
        )
    }

    private func updateNativeConversation(_ snapshot: NativeConversationSnapshot?, fromCallback: Bool = false) {
        guard nativeSessionOpen else { return }
        let previousThread = nativeConversation.snapshot?.thread
        let changed = nativeConversation.update(snapshot, fromCallback: fromCallback)
        if previousThread != nativeConversation.snapshot?.thread {
            clearMessage()
        }
        let callbacks = "Conversation callbacks: \(nativeConversation.callbackCount)"
        if let current = nativeConversation.snapshot {
            nativeDiagnostic.text = [
                "Native conversation available (\(current.kind))",
                "Thread: \(current.thread)",
                "Entries: \(current.entries.count) · Incoming texts: \(current.incoming.count)",
                "Participants: \(current.participants.joined(separator: ", "))",
                "Self: \(current.selfIdentifiers.sorted().joined(separator: ", "))",
                "Reply recipients: \(current.recipients.sorted().joined(separator: ", "))",
                callbacks
            ].joined(separator: "\n")
        } else {
            nativeDiagnostic.text = "Native conversation unavailable\nThread: — · Entries: 0\n\(callbacks)"
        }
        if changed { refreshInbox() }
    }

    private func setupKeyboard() {
        view.backgroundColor = .systemGroupedBackground
        let title = UILabel()
        title.text = "AI Reply"
        title.font = .preferredFont(forTextStyle: .headline)
        title.adjustsFontForContentSizeCategory = true

        let globe = iconButton("globe", label: "Switch Keyboard")
        globe.addTarget(self, action: #selector(handleInputModeList(from:with:)), for: .allTouchEvents)
        let delete = iconButton("delete.left", label: "Delete")
        delete.addTarget(self, action: #selector(startDeleting), for: .touchDown)
        delete.addTarget(self, action: #selector(finishDeleting), for: .touchUpInside)
        delete.addTarget(self, action: #selector(stopDeleting), for: [.touchCancel, .touchUpOutside, .touchDragExit])
        diagnosticToggle.configuration = .borderless()
        diagnosticToggle.configuration?.image = UIImage(systemName: "ellipsis.circle")
        diagnosticToggle.accessibilityLabel = "Diagnostics"
        diagnosticToggle.addTarget(self, action: #selector(toggleDiagnostics), for: .touchUpInside)
        let toolbar = UIStackView(arrangedSubviews: [title, globe, delete, diagnosticToggle])
        toolbar.alignment = .center
        toolbar.spacing = 4

        let pasteStyle = UIPasteControl.Configuration()
        pasteStyle.displayMode = .iconAndLabel
        pasteStyle.cornerStyle = .medium
        let paste = UIPasteControl(configuration: pasteStyle)
        pasteConfiguration = UIPasteConfiguration(acceptableTypeIdentifiers: [UTType.plainText.identifier])
        paste.target = self

        let manual = UIButton(type: .system)
        manual.configuration = .tinted()
        manual.configuration?.title = "Use Selected Text"
        manual.accessibilityHint = "Type the incoming message in the compose field using your regular keyboard, then select it."
        manual.addTarget(self, action: #selector(importSelection), for: .touchUpInside)
        let importRow = UIStackView(arrangedSubviews: [paste, manual])
        importRow.distribution = .fillEqually
        importRow.spacing = 8

        configureLabel(messageLabel, style: .subheadline)
        configureLabel(translationLabel, style: .footnote)
        translationLabel.textColor = .secondaryLabel
        let messageTitle = UILabel()
        configureLabel(messageTitle, style: .caption1)
        messageTitle.textColor = .secondaryLabel
        messageTitle.text = "Responding to"
        configureLabel(capturedSenderLabel, style: .caption1)
        capturedSenderLabel.textColor = .secondaryLabel
        configureStack(messagePanel)
        messagePanel.spacing = 4
        for item in [messageTitle, capturedSenderLabel, messageLabel, translationLabel] {
            messagePanel.addArrangedSubview(item)
        }
        contextMenu.configuration = .tinted()
        contextMenu.configuration?.title = "Choose Earlier Context"
        contextMenu.showsMenuAsPrimaryAction = true
        configureLabel(contextPreview, style: .footnote)
        confirmContext.configuration = .tinted()
        confirmContext.configuration?.title = "Confirm This Context"
        confirmContext.addTarget(self, action: #selector(addConfirmedContext), for: .touchUpInside)
        for item in [contextMenu, contextPreview, confirmContext] {
            messagePanel.addArrangedSubview(item)
        }

        toneButton.configuration = .tinted()
        toneButton.showsMenuAsPrimaryAction = true
        updateToneMenu()
        regenerateButton.configuration = .tinted()
        regenerateButton.configuration?.title = "Regenerate"
        regenerateButton.configuration?.image = UIImage(systemName: "arrow.clockwise")
        regenerateButton.configuration?.imagePadding = 5
        regenerateButton.addTarget(self, action: #selector(regenerate), for: .touchUpInside)
        clearButton.configuration = .borderless()
        clearButton.configuration?.title = "Clear"
        clearButton.addTarget(self, action: #selector(clearAndRefresh), for: .touchUpInside)
        let actions = UIStackView(arrangedSubviews: [toneButton, regenerateButton, clearButton])
        actions.spacing = 4

        statusRow.alignment = .center
        statusRow.spacing = 8
        spinner.hidesWhenStopped = true
        configureLabel(statusLabel, style: .footnote)
        statusRow.addArrangedSubview(spinner)
        statusRow.addArrangedSubview(statusLabel)

        configureStack(mainPanel)
        configureStack(inboxPanel)
        configureStack(inboxRows)
        inboxRows.spacing = 4
        let refresh = iconButton("arrow.clockwise", label: "Refresh recent messages")
        refresh.addTarget(self, action: #selector(refreshInbox), for: .touchUpInside)
        let inboxTitle = UILabel()
        configureLabel(inboxTitle, style: .headline)
        inboxTitle.text = "Recent Messages"
        let inboxHeader = UIStackView(arrangedSubviews: [inboxTitle, refresh])
        inboxHeader.alignment = .center
        configureLabel(inboxStatus, style: .footnote)
        configureLabel(nativeDiagnostic, style: .caption1)
        nativeDiagnostic.textColor = .secondaryLabel
        inboxStatus.textColor = .secondaryLabel
        for item in [inboxHeader, inboxStatus, inboxRows] {
            inboxPanel.addArrangedSubview(item)
        }
        for item in [nativeDiagnostic, inboxPanel, importRow, messagePanel, actions, statusRow] {
            mainPanel.addArrangedSubview(item)
        }
        for index in 0..<3 {
            let button = UIButton(type: .system)
            button.tag = index
            button.addTarget(self, action: #selector(insertReply(_:)), for: .touchUpInside)
            mainPanel.addArrangedSubview(button)
            replyButtons.append(button)
        }

        configureStack(diagnosticsPanel)
        configureLabel(accessLabel, style: .footnote)
        configureLabel(diagnosticLabel, style: .footnote)
        configureLabel(storageDiagnosticLabel, style: .footnote)
        storageDiagnosticLabel.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        diagnosticsPanel.addArrangedSubview(accessLabel)
        configureLabel(traceSummary, style: .footnote)
        traceSummary.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        configureLabel(traceLog, style: .caption1)
        traceLog.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        traceLog.isHidden = true
        traceToggle.configuration = .tinted()
        traceToggle.addTarget(self, action: #selector(toggleTraceRecording), for: .touchUpInside)
        sampleButton.configuration = .tinted()
        sampleButton.configuration?.title = "Tag Test Chat"
        sampleButton.showsMenuAsPrimaryAction = true
        sampleButton.menu = UIMenu(children: DocumentIdentityTrace.Sample.allCases.map { sample in
            UIAction(title: sample.rawValue) { [weak self] _ in
                self?.observeDocument()
                self?.recordDocument(.sample, sample: sample)
            }
        })
        traceLogToggle.configuration = .tinted()
        traceLogToggle.addTarget(self, action: #selector(toggleTraceLog), for: .touchUpInside)
        let clearTraceButton = diagnosticButton("Clear Trace", action: #selector(clearTrace))
        for view in [traceSummary, traceToggle, sampleButton, traceLogToggle, traceLog, clearTraceButton] {
            diagnosticsPanel.addArrangedSubview(view)
        }
        let storage = diagnosticButton("Rerun Storage and Keychain Checks", action: #selector(testSharedStorage))
        let model = diagnosticButton("Test Foundation Models", action: #selector(testModel))
        let translation = diagnosticButton("Test Spanish → English", action: #selector(testTranslation))
        diagnosticButtons = [storage, model, translation]
        diagnosticsPanel.addArrangedSubview(storage)
        for probe in CaptureStorageDiagnostics.KeyboardProbe.allCases {
            let label = UILabel()
            configureLabel(label, style: .footnote)
            diagnosticsPanel.addArrangedSubview(label)
            keychainLabels[probe] = label
        }
        for item in [storageDiagnosticLabel, model, translation, diagnosticLabel] {
            diagnosticsPanel.addArrangedSubview(item)
        }

        setupDraftPanel()
        modeControl.selectedSegmentIndex = 0
        modeControl.addTarget(self, action: #selector(changeMode), for: .valueChanged)
        let body = UIStackView(arrangedSubviews: [modeControl, mainPanel, draftPanel, diagnosticsPanel])
        configureStack(body)
        body.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(body)
        scroll.alwaysBounceVertical = false

        let root = UIStackView(arrangedSubviews: [toolbar, scroll])
        configureStack(root)
        root.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(root)
        NSLayoutConstraint.activate([
            root.topAnchor.constraint(equalTo: view.topAnchor, constant: 4),
            root.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -4),
            root.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 12),
            root.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -12),
            body.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            body.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -6),
            body.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            body.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            body.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor)
        ])
        let height = view.heightAnchor.constraint(equalToConstant: 365)
        height.priority = .defaultHigh
        height.isActive = true

        showDiagnostics(false)
        clearMessage()
    }

    @objc private func refreshInbox() {
        renderInbox(force: true)
    }

    private func renderInbox(force: Bool) {
        if let context = nativeConversation.snapshot {
            removeInboxRows()
            inboxStatus.text = context.incoming.isEmpty
                ? "No incoming texts in the native conversation."
                : "Incoming texts from the native conversation."
            for text in context.incoming {
                let label = UILabel()
                configureLabel(label, style: .subheadline)
                label.text = text
                inboxRows.addArrangedSubview(label)
            }
            return
        }
        do {
            let messages = try CaptureInbox().recent()
            let document = textDocumentProxy.documentIdentifier
            if let selectedSender {
                let candidates = CaptureSelection.messages(in: messages, for: selectedSender)
                guard force || displayedCaptures != candidates else { return }
                displayedCaptures = candidates
                removeInboxRows()
                if let capture = input?.capture, !candidates.contains(where: { $0.id == capture.id }) {
                    clearMessage()
                    self.selectedSender = selectedSender
                    displayedCaptures = candidates
                    startInboxRefresh()
                }
                let highlightedID = input?.capture?.id ?? candidates.last?.id
                inboxStatus.text = candidates.isEmpty
                    ? "These captures expired or were cleared."
                    : "Captures from this sender can come from different chats. Tap the message to answer."
                addInboxButton(title: "All Senders") { [weak self] in
                    self?.clearMessage()
                    self?.refreshInbox()
                }
                for message in candidates {
                    let id = message.id
                    let time = message.receivedAt.formatted(date: .omitted, time: .standard)
                    let label = id == highlightedID ? "\(time) · \(input?.capture?.id == id ? "Responding to" : "Newest")" : time
                    addInboxButton(title: message.text, subtitle: label, selected: id == highlightedID) { [weak self] in
                        self?.chooseCapture(id, document: document)
                    }
                }
            } else {
                removeInboxRows()
                inboxStatus.text = messages.isEmpty
                    ? "No recent captures. Set up the Shortcuts automations in the companion app."
                    : "Choose a sender to review recent captures."
                let groups = Dictionary(grouping: messages, by: \.senderGroup)
                var shown = Set<CaptureSenderGroup>()
                for message in messages where shown.insert(message.senderGroup).inserted {
                    let key = message.senderGroup
                    let members = groups[key] ?? []
                    let label = members.first(where: { $0.contactName != nil }) ?? message
                    let detail = label.senderAddress == label.senderLabel ? nil : label.senderAddress
                    let count = "\(members.count) capture\(members.count == 1 ? "" : "s")"
                    let subtitle = [detail, count].compactMap { $0 }.joined(separator: " · ")
                    addInboxButton(title: label.senderLabel, subtitle: subtitle) { [weak self] in
                        guard let self, self.textDocumentProxy.documentIdentifier == document else { return }
                        self.clearMessage()
                        self.selectedSender = key
                        self.refreshInbox()
                        self.startInboxRefresh()
                    }
                }
            }
        } catch {
            removeInboxRows()
            displayedCaptures = nil
            inboxStatus.text = "Inbox unavailable. \(CaptureStorageDiagnostics.describe(error)) Open ⋯ for storage diagnostics."
        }
    }

    private func startInboxRefresh() {
        guard inboxRefreshTask == nil else { return }
        inboxRefreshTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
                guard let self else { return }
                self.renderInbox(force: false)
            }
        }
    }

    private func addInboxButton(title: String, subtitle: String? = nil, selected: Bool = false,
                                action: @escaping () -> Void) {
        let button = UIButton(type: .system)
        var style = UIButton.Configuration.tinted()
        style.title = title
        style.subtitle = subtitle
        style.titleAlignment = .leading
        style.titleLineBreakMode = .byWordWrapping
        style.image = UIImage(systemName: selected ? "checkmark.circle.fill" : "chevron.right")
        style.imagePlacement = .trailing
        style.imagePadding = 8
        button.configuration = style
        if selected { button.accessibilityTraits.insert(.selected) }
        button.contentHorizontalAlignment = .fill
        button.addAction(UIAction { _ in action() }, for: .touchUpInside)
        inboxRows.addArrangedSubview(button)
    }

    private func removeInboxRows() {
        for row in inboxRows.arrangedSubviews {
            row.removeFromSuperview()
        }
    }

    private func chooseCapture(_ id: UUID, document: UUID) {
        guard textDocumentProxy.documentIdentifier == document, let selectedSender else {
            observeDocument()
            return
        }
        do {
            guard let item = try CaptureInbox().recent().first(where: {
                $0.id == id && $0.senderGroup == selectedSender
            }) else {
                refreshInbox()
                setStatus("That message expired or was cleared. Choose another capture.", error: true)
                return
            }
            importMessage(item.text, document: document,
                          replacesSelection: false, capturedSender: item.senderLabel, capture: item)
            self.selectedSender = selectedSender
            inboxPanel.isHidden = false
            refreshInbox()
            startInboxRefresh()
            view.layoutIfNeeded()
            scroll.scrollRectToVisible(messagePanel.convert(messagePanel.bounds, to: scroll), animated: true)
        } catch {
            refreshInbox()
            setStatus("The capture could not be opened.", error: true)
        }
    }

    override func paste(itemProviders: [NSItemProvider]) {
        guard diagnosticsPanel.isHidden, modeControl.selectedSegmentIndex == 0 else { return }
        clearMessage()
        let document = textDocumentProxy.documentIdentifier
        activeDocument = document
        let id = requestID
        guard let provider = itemProviders.first(where: { $0.canLoadObject(ofClass: NSString.self) }) else {
            setStatus("Paste could not provide plain text.", error: true)
            return
        }
        setStatus("Importing message…", loading: true)
        pasteLoad = provider.loadObject(ofClass: NSString.self) { [weak self] value, error in
            let text = (value as? NSString).map { $0 as String }
            let failed = error != nil
            Task { @MainActor in
                guard let self, self.isCurrent(id, document: document) else { return }
                self.pasteLoad = nil
                guard let text, !failed else {
                    self.setStatus("Paste could not load text. Try copying it again.", error: true)
                    return
                }
                self.importMessage(text, document: document, replacesSelection: false)
            }
        }
    }

    @objc private func importSelection() {
        guard let selection = textDocumentProxy.selectedText,
              !selection.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            clearMessage()
            setStatus("Type the incoming message with your regular keyboard, switch back, then select the text and tap Use Selected Text.")
            return
        }
        importMessage(selection, document: textDocumentProxy.documentIdentifier, replacesSelection: true)
    }

    private func importMessage(_ text: String, document: UUID, replacesSelection: Bool,
                               capturedSender: String? = nil, capture: CapturedMessage? = nil) {
        clearMessage()
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            setStatus("The imported message is empty.", error: true)
            return
        }
        guard text.utf8.count <= 16_384 else {
            setStatus("This import is too large. Copy a shorter message.", error: true)
            return
        }

        activeDocument = document
        input = Input(text: text, document: document, replacesSelection: replacesSelection,
                      capturedSender: capturedSender, capture: capture)
        updateContextMenu()
        messageLabel.text = text
        capturedSenderLabel.text = capturedSender.map { "From: \($0)" }
        capturedSenderLabel.isHidden = capturedSender == nil
        messagePanel.isHidden = false
        inboxPanel.isHidden = true

        if capturedSender != nil {
            startNativeReplies()
            return
        }

        let legacyData = Data(unfenced(text).utf8)
        if let legacy = try? JSONDecoder().decode(LegacyMessage.self, from: legacyData),
           legacy.responses.count == 3 {
            messageLabel.text = legacy.message
            translationLabel.text = legacy.translation
            translationLabel.isHidden = legacy.translation?.isEmpty != false
            showLegacyReplies(legacy.responses)
        } else if let legacy = try? JSONDecoder().decode([String].self, from: legacyData), legacy.count == 3 {
            messagePanel.isHidden = true
            showLegacyReplies(legacy)
        } else {
            startNativeReplies()
        }
    }

    private func startNativeReplies() {
        regenerateButton.isHidden = false
        toneButton.isHidden = false
        clearButton.isHidden = false
        regenerate()
    }

    private func showLegacyReplies(_ strings: [String]) {
        replies = strings.map { SuggestedReply(text: $0) }
        regenerateButton.isHidden = true
        toneButton.isHidden = true
        clearButton.isHidden = false
        updateReplyButtons()
        setStatus("Legacy replies loaded.")
    }

    private func unfenced(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("```"), trimmed.hasSuffix("```"),
              let newline = trimmed.firstIndex(of: "\n"),
              trimmed.distance(from: newline, to: trimmed.endIndex) > 3 else { return trimmed }
        return String(trimmed[trimmed.index(after: newline)...].dropLast(3))
    }

    @objc private func regenerate() {
        guard let input, input.document == textDocumentProxy.documentIdentifier else { return }
        invalidateWork()
        replies = []
        updateReplyButtons()
        translationLabel.text = nil
        translationLabel.isHidden = true
        guard #available(iOS 26.0, *) else {
            setStatus("Native replies require iOS 26 or later. Legacy replies still work.", error: true)
            return
        }
        guard input.text.utf8.count <= 2_000 else {
            setStatus("For AI replies, copy a shorter message (up to 2,000 UTF-8 bytes).", error: true)
            return
        }
        let id = requestID
        let tone = self.tone
        let previous = previousReplies
        let context = input.capture.map { primary in
            CaptureSelection.earlierMessages(
                in: (try? CaptureInbox().recent()) ?? [], before: primary,
                confirmedIDs: Set(confirmedContext.map(\.id))
            ).map(\.text)
        } ?? []
        setStatus("Detecting language…", loading: true)
        task = Task { @MainActor [weak self] in
            var translationIssue: String?
            var translatedMessage: String?
            do {
                let language: NLLanguage
                let languageNote: String?
                do {
                    language = try IncomingReplyService.detectLanguage(in: input.text)
                    languageNote = nil
                } catch IncomingReplyService.ReplyError.unknownLanguage where input.capturedSender != nil {
                    language = .english
                    languageNote = "Language unclear. Replies are in English."
                }
                let source = Locale.Language(identifier: language.rawValue)
                let languageName = Locale.current.localizedString(forIdentifier: language.rawValue) ?? language.rawValue
                let translator = language == .english ? nil : IncomingReplyService.translationSession(from: source)
                if let translator {
                    guard self?.isCurrent(id, document: input.document) == true else { return }
                    self?.setStatus("Translating from \(languageName)…", loading: true)
                    do {
                        translatedMessage = try await translator.translate(input.text).targetText
                    } catch {
                        try Task.checkCancellation()
                        let availability = await IncomingReplyService.translationStatus(from: source)
                        translationIssue = "English translation unavailable. \(availability)."
                    }
                }

                guard self?.isCurrent(id, document: input.document) == true else { return }
                if let translatedMessage {
                    self?.showTranslation(translatedMessage)
                }
                self?.setStatus("Generating \(languageName) replies…", loading: true)
                var choices = try await IncomingReplyService.generate(
                    message: input.text, language: language, tone: tone, previous: previous,
                    confirmedEarlierMessages: context
                )
                if let translator, translationIssue == nil {
                    guard self?.isCurrent(id, document: input.document) == true else { return }
                    self?.setStatus("Translating replies into English…", loading: true)
                    for index in choices.indices {
                        try Task.checkCancellation()
                        do {
                            choices[index].english = try await translator.translate(choices[index].text).targetText
                        } catch {
                            try Task.checkCancellation()
                            translationIssue = "Some English reply translations could not be loaded."
                        }
                    }
                }
                guard let self, self.isCurrent(id, document: input.document) else { return }
                self.task = nil
                self.replies = choices
                self.previousReplies = choices.map(\.text)
                self.updateReplyButtons()
                let insertHint = input.replacesSelection
                    ? "Tap a reply to replace the selected text."
                    : "Tap a reply to insert it."
                self.setStatus([languageNote, translationIssue, insertHint].compactMap { $0 }.joined(separator: " "))
            } catch {
                guard let self, self.isCurrent(id, document: input.document) else { return }
                self.task = nil
                self.setStatus(
                    [error.localizedDescription, translationIssue].compactMap { $0 }.joined(separator: " "),
                    error: true
                )
            }
        }
    }

    @objc private func insertReply(_ button: UIButton) {
        guard let input, replies.indices.contains(button.tag) else { return }
        let proxy = textDocumentProxy
        guard proxy.documentIdentifier == input.document else {
            clearMessage()
            return
        }
        if input.replacesSelection, proxy.selectedText != input.text {
            setStatus("The selection changed. Select the original text again before inserting.", error: true)
            return
        }
        proxy.insertText(replies[button.tag].text)
        if input.replacesSelection {
            clearMessage()
        }
    }

    @objc private func startDeleting() {
        stopDeleting()
        repeatedDelete = false
        let document = textDocumentProxy.documentIdentifier
        deleteDocument = document
        deleteTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(360))
            var count = 0
            while !Task.isCancelled, let self, self.textDocumentProxy.documentIdentifier == document {
                self.repeatedDelete = true
                self.textDocumentProxy.deleteBackward()
                count += 1
                try? await Task.sleep(for: .milliseconds(count < 8 ? 95 : 45))
            }
        }
    }

    @objc private func finishDeleting() {
        let document = deleteDocument
        stopDeleting()
        if !repeatedDelete, document == nil || document == textDocumentProxy.documentIdentifier {
            textDocumentProxy.deleteBackward()
        }
        repeatedDelete = false
    }

    @objc private func stopDeleting() {
        deleteTask?.cancel()
        deleteTask = nil
    }

    private func observeDocument() {
        guard let previous = observedDocument else { return }
        let document = textDocumentProxy.documentIdentifier
        if previous != document {
            stopDeleting()
            observedDocument = document
            clearMessage()
            resetDraft()
            nativeConversation.update(nil)
            inspectNativeConversation()
            refreshInbox()
            recordDocument(.changed, document: document)
        }
    }

    private func isCurrent(_ id: UUID, document: UUID) -> Bool {
        requestID == id && textDocumentProxy.documentIdentifier == document && !Task.isCancelled
    }

    private func invalidateWork() {
        requestID = UUID()
        task?.cancel()
        task = nil
        pasteLoad?.cancel()
        pasteLoad = nil
    }

    @objc private func clearAndRefresh() {
        clearMessage(keepSender: true)
        refreshInbox()
        if selectedSender != nil { startInboxRefresh() }
    }

    private func clearMessage(keepSender: Bool = false) {
        invalidateWork()
        scroll.setContentOffset(.zero, animated: false)
        activeDocument = nil
        inboxRefreshTask?.cancel()
        inboxRefreshTask = nil
        displayedCaptures = nil
        if !keepSender { selectedSender = nil }
        input = nil
        confirmedContext = []
        contextCandidate = nil
        updateContextMenu()
        replies = []
        previousReplies = []
        inboxPanel.isHidden = false
        messageLabel.text = nil
        capturedSenderLabel.text = nil
        messagePanel.isHidden = true
        translationLabel.text = nil
        translationLabel.isHidden = true
        toneButton.isHidden = true
        regenerateButton.isHidden = true
        clearButton.isHidden = true
        updateReplyButtons()
        setStatus(initialStatus)
    }

    private func showTranslation(_ text: String) {
        translationLabel.text = "English: \(text)"
        translationLabel.isHidden = false
    }

    private func updateContextMenu() {
        contextPreview.text = contextCandidate?.text
        contextPreview.accessibilityHint = "Confirm only if this earlier message belongs with the reply you're drafting."
        contextPreview.isHidden = contextCandidate == nil
        confirmContext.isHidden = contextCandidate == nil
        confirmContext.isEnabled = contextCandidate != nil
        guard let capture = input?.capture, confirmedContext.count < 2,
              case .address = capture.senderGroup,
              let messages = try? CaptureInbox().recent() else {
            contextMenu.isHidden = true
            return
        }
        let choices = messages.filter { item in
            item.senderGroup == capture.senderGroup && item.receivedAt < capture.receivedAt &&
                !confirmedContext.contains(where: { $0.id == item.id })
        }
        contextMenu.isHidden = choices.isEmpty
        contextMenu.menu = UIMenu(children: choices.map { item in
            UIAction(title: item.receivedAt.formatted(date: .omitted, time: .standard)) { [weak self] _ in
                self?.contextCandidate = item
                self?.updateContextMenu()
            }
        })
        contextMenu.configuration?.title = confirmedContext.isEmpty
            ? "Choose Earlier Context" : "Add Another Context Message"
    }

    @objc private func addConfirmedContext() {
        guard let candidate = contextCandidate, let input,
              textDocumentProxy.documentIdentifier == input.document else { return }
        guard let current = try? CaptureInbox().recent(), current.contains(where: { $0.id == candidate.id }) else {
            contextCandidate = nil
            updateContextMenu()
            setStatus("That context message expired or was cleared.", error: true)
            return
        }
        confirmedContext.append(candidate)
        contextCandidate = nil
        updateContextMenu()
        regenerate()
    }

    private func setupDraftPanel() {
        configureStack(draftPanel)
        configureLabel(draftStatus, style: .footnote)
        configureLabel(draftSource, style: .footnote)
        draftSource.textColor = .secondaryLabel
        draftSource.numberOfLines = 4
        configureLabel(draftPreview, style: .body)
        for button in [draftTarget, draftRewrite, draftApply] { button.configuration = .tinted() }
        draftTarget.configuration?.title = "Translate Into…"
        draftTarget.showsMenuAsPrimaryAction = true
        draftRewrite.configuration?.title = "Choose Rewrite"
        draftRewrite.showsMenuAsPrimaryAction = true
        draftRewrite.menu = UIMenu(children: RewriteOption.allCases.map { option in
            UIAction(title: option.rawValue) { [weak self] _ in self?.startDraft(rewrite: option) }
        })
        draftApply.addTarget(self, action: #selector(applyDraft), for: .touchUpInside)
        for item in [draftStatus, draftSource, draftTarget, draftRewrite, draftPreview, draftApply] {
            draftPanel.addArrangedSubview(item)
        }
        updateTranslationMenu()
    }

    @objc private func changeMode() {
        clearMessage(keepSender: true)
        resetDraft()
        mainPanel.isHidden = modeControl.selectedSegmentIndex != 0
        draftPanel.isHidden = modeControl.selectedSegmentIndex == 0
        if modeControl.selectedSegmentIndex == 0 {
            refreshInbox()
            if selectedSender != nil { startInboxRefresh() }
        }
        if modeControl.selectedSegmentIndex == 1, #available(iOS 26.0, *) {
            Task { @MainActor [weak self] in
                let languages = await LanguageAvailability().supportedLanguages
                guard let self, !languages.isEmpty else { return }
                self.draftLanguages = Array(Set(languages.map { DraftTranslationLanguage.normalized($0.minimalIdentifier) }))
                self.updateTranslationMenu()
            }
        }
    }

    private func updateTranslationMenu() {
        let sorted = draftLanguages.sorted { languageName($0).localizedStandardCompare(languageName($1)) == .orderedAscending }
        draftTarget.menu = UIMenu(children: sorted.map { identifier in
            UIAction(title: languageName(identifier)) { [weak self] _ in self?.startDraft(target: identifier) }
        })
    }

    private func languageName(_ identifier: String) -> String {
        Locale.current.localizedString(forIdentifier: identifier) ?? identifier
    }

    private func draftSnapshot() -> DraftSnapshot {
        let proxy = textDocumentProxy
        return DraftSnapshot(document: proxy.documentIdentifier, selection: proxy.selectedText,
                             before: proxy.documentContextBeforeInput, after: proxy.documentContextAfterInput)
    }

    private func resetDraft() {
        pendingDraft = nil
        draftResult = nil
        draftPreview.text = nil
        draftPreview.isHidden = true
        draftApply.isHidden = true
        let translating = modeControl.selectedSegmentIndex == 1
        draftTarget.isHidden = !translating
        draftRewrite.isHidden = translating
        if modeControl.selectedSegmentIndex == 0 {
            draftSource.text = nil
            return
        }
        showDraftSource(draftSnapshot())
    }

    private func showDraftSource(_ snapshot: DraftSnapshot) {
        let text = snapshot.source
        let hasSource = !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        draftSource.text = hasSource ? text : nil
        draftSource.isHidden = !hasSource
        draftTarget.isEnabled = hasSource
        draftRewrite.isEnabled = hasSource
        draftStatus.text = !hasSource ? "Type a draft to get started." : snapshot.selectedSource == nil
            ? "Visible draft text · iOS may provide only part of the draft."
            : "Selected draft text"
    }

    private func invalidateChangedDraft() {
        guard modeControl.selectedSegmentIndex != 0, diagnosticsPanel.isHidden else { return }
        let snapshot = draftSnapshot()
        guard let pendingDraft else { showDraftSource(snapshot); return }
        guard snapshot != pendingDraft else { return }
        invalidateWork()
        resetDraft()
        draftStatus.text = "The draft or selection changed. Generate a new preview."
    }

    private func startDraft(target: String? = nil, rewrite: RewriteOption? = nil) {
        invalidateWork()
        resetDraft()
        guard #available(iOS 26.0, *) else {
            draftStatus.text = "Draft tools require iOS 26 or later."
            return
        }
        let snapshot = draftSnapshot()
        let sourceText = snapshot.source
        guard !sourceText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            draftStatus.text = "Type a draft and try again."
            return
        }
        guard sourceText.utf8.count <= 2_000 else {
            draftStatus.text = "Select a shorter draft (up to 2,000 UTF-8 bytes)."
            return
        }
        pendingDraft = snapshot
        let id = requestID
        draftStatus.text = rewrite == nil ? "Translating…" : "Rewriting…"
        task = Task { @MainActor [weak self] in
            do {
                let result: String?
                if let rewrite {
                    result = try await IncomingReplyService.rewrite(sourceText, option: rewrite)
                } else if let target {
                    result = try await IncomingReplyService.translateDraft(sourceText, to: target)
                } else { return }
                guard let self, self.isCurrent(id, document: snapshot.document) else { return }
                guard self.draftSnapshot() == snapshot else { self.invalidateChangedDraft(); return }
                self.task = nil
                guard let result else {
                    self.draftStatus.text = "No meaningful improvement needed."
                    return
                }
                self.draftResult = result
                self.draftPreview.text = result
                self.draftPreview.isHidden = false
                self.draftApply.configuration?.title = "Replace Selection"
                self.draftApply.isHidden = snapshot.selectedSource == nil
                self.draftStatus.text = snapshot.selectedSource == nil
                    ? "Preview only · iOS may provide just part of the draft."
                    : "Review the preview."
            } catch {
                guard let self, self.isCurrent(id, document: snapshot.document) else { return }
                self.task = nil
                self.draftStatus.text = error.localizedDescription
            }
        }
    }

    @objc private func applyDraft() {
        guard let pendingDraft, let draftResult else { return }
        guard pendingDraft.canReplace(in: draftSnapshot()) else { invalidateChangedDraft(); return }
        resetDraft()
        textDocumentProxy.insertText(draftResult)
    }

    private func setStatus(_ text: String, loading: Bool = false, error: Bool = false) {
        statusLabel.text = text
        statusLabel.textColor = error ? .systemRed : .secondaryLabel
        if loading {
            spinner.startAnimating()
        } else {
            spinner.stopAnimating()
        }
        regenerateButton.isEnabled = !loading
    }

    private func updateToneMenu() {
        toneButton.configuration?.title = tone.rawValue
        toneButton.configuration?.image = UIImage(systemName: "chevron.down")
        toneButton.configuration?.imagePlacement = .trailing
        toneButton.configuration?.imagePadding = 5
        toneButton.accessibilityLabel = "Reply tone, \(tone.rawValue)"
        toneButton.menu = UIMenu(title: "Reply tone", children: ReplyTone.allCases.map { option in
            UIAction(title: option.rawValue, state: option == tone ? .on : .off) { [weak self] _ in
                guard let self, self.tone != option else { return }
                self.tone = option
                self.updateToneMenu()
                self.regenerate()
            }
        })
    }

    private func updateReplyButtons() {
        for (index, button) in replyButtons.enumerated() {
            guard replies.indices.contains(index) else {
                button.isHidden = true
                button.configuration = nil
                button.accessibilityLabel = nil
                continue
            }
            let reply = replies[index]
            var configuration = UIButton.Configuration.filled()
            configuration.baseBackgroundColor = .secondarySystemGroupedBackground
            configuration.baseForegroundColor = .label
            configuration.cornerStyle = .medium
            configuration.title = reply.text
            configuration.subtitle = reply.english.map { "English: \($0)" }
            configuration.titleAlignment = .leading
            configuration.titleLineBreakMode = .byWordWrapping
            configuration.subtitleLineBreakMode = .byWordWrapping
            configuration.image = UIImage(systemName: "arrow.up.left")
            configuration.imagePlacement = .trailing
            configuration.imagePadding = 8
            configuration.contentInsets = NSDirectionalEdgeInsets(top: 9, leading: 12, bottom: 9, trailing: 12)
            button.configuration = configuration
            button.contentHorizontalAlignment = .fill
            button.accessibilityLabel = [reply.text, configuration.subtitle].compactMap { $0 }.joined(separator: ". ")
            button.accessibilityHint = "Inserts this reply into the current field."
            button.isHidden = false
        }
    }

    @objc private func toggleDiagnostics() {
        clearMessage(keepSender: true)
        resetDraft()
        showDiagnostics(diagnosticsPanel.isHidden)
        if diagnosticsPanel.isHidden, modeControl.selectedSegmentIndex == 0 {
            refreshInbox()
            if selectedSender != nil { startInboxRefresh() }
        }
    }

    private func showDiagnostics(_ visible: Bool) {
        diagnosticsPanel.isHidden = !visible
        modeControl.isHidden = visible
        mainPanel.isHidden = visible || modeControl.selectedSegmentIndex != 0
        draftPanel.isHidden = visible || modeControl.selectedSegmentIndex == 0
        diagnosticToggle.configuration?.image = UIImage(systemName: visible ? "xmark.circle" : "ellipsis.circle")
        diagnosticToggle.accessibilityLabel = visible ? "Close Diagnostics" : "Diagnostics"
        diagnosticLabel.text = "Run a sample to check this keyboard process."
        diagnosticButtons.forEach { $0.isEnabled = true }
        updateAccessLabel()
        if visible {
            updateTraceDisplay()
            testSharedStorage()
        } else {
            traceLog.isHidden = true
            keychainTask?.cancel()
            keychainTask = nil
            storageDiagnosticLabel.text = nil
            keychainLabels.values.forEach { $0.text = nil }
        }
    }

    private func updateAccessLabel() {
        accessLabel.text = "Conversation diagnostics 1 · Full Access \(hasFullAccess ? "on" : "off")"
    }

    private func recordDocument(
        _ kind: DocumentIdentityTrace.Kind,
        document: UUID? = nil,
        sample: DocumentIdentityTrace.Sample? = nil
    ) {
        if trace.isRecording {
            trace.record(kind, document: document ?? textDocumentProxy.documentIdentifier,
                         extensionRun: Self.extensionRun, sample: sample)
            trace.persist()
        }
        if !diagnosticsPanel.isHidden { updateTraceDisplay() }
    }

    private func startTraceObservation() {
        traceTask?.cancel()
        guard trace.isRecording else { return }
        traceTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(400)) } catch { return }
                guard let self else { return }
                self.observeDocument()
            }
        }
    }

    @objc private func toggleTraceRecording() {
        if trace.isRecording {
            trace.stop()
            trace.persist()
            traceTask?.cancel()
        } else {
            trace.start()
            recordDocument(.opened)
            startTraceObservation()
        }
        updateTraceDisplay()
    }

    @objc private func toggleTraceLog() {
        traceLog.isHidden.toggle()
        updateTraceDisplay()
    }

    @objc private func clearTrace() {
        traceTask?.cancel()
        traceTask = nil
        trace.clear()
        updateTraceDisplay()
    }

    private func updateTraceDisplay() {
        traceSummary.text = trace.summary(for: textDocumentProxy.documentIdentifier)
        traceToggle.configuration?.title = trace.isRecording ? "Stop Recording" : "Start Recording"
        sampleButton.isEnabled = trace.isRecording
        traceLogToggle.configuration?.title = traceLog.isHidden ? "Show Event Log" : "Hide Event Log"
        guard !traceLog.isHidden else { return }
        traceLog.text = trace.events.isEmpty ? "No events recorded." : trace.events.reversed().map { event in
            let time = event.date.formatted(date: .abbreviated, time: .standard)
            let label = event.sample.map { " · \($0.rawValue)" } ?? ""
            return "\(time) · \(event.kind.rawValue)\(label)\n\(event.document.uuidString) · run \(event.extensionRun.uuidString.prefix(8))"
        }.joined(separator: "\n\n")
    }

    @objc private func testSharedStorage() {
        keychainTask?.cancel()
        for (probe, label) in keychainLabels {
            label.text = "\(probe.title): checking…"
        }
        keychainTask = Task { @MainActor [weak self] in
            await withTaskGroup(of: (CaptureStorageDiagnostics.KeyboardProbe, String).self) { group in
                for probe in CaptureStorageDiagnostics.KeyboardProbe.allCases {
                    group.addTask { (probe, probe.run()) }
                }
                for await (probe, result) in group {
                    guard !Task.isCancelled else { return }
                    self?.keychainLabels[probe]?.text = result
                }
            }
        }
        storageDiagnosticLabel.text = CaptureStorageDiagnostics.fileReport()
    }

    @objc private func testModel() {
        runDiagnostic("Foundation Models") { await FoundationModelsDiagnostic.run() }
    }

    @objc private func testTranslation() {
        runDiagnostic("Translation") {
            guard #available(iOS 26.0, *) else { return "Requires iOS 26 or later." }
            let source = Locale.Language(identifier: "es")
            let availability = await IncomingReplyService.translationStatus(from: source)
            do {
                let response = try await IncomingReplyService.translationSession(from: source)
                    .translate("La reunión empieza al mediodía.")
                return "\(availability). Direct translation succeeded: \(response.targetText)"
            } catch {
                return "\(availability). Direct translation failed: \(error.localizedDescription)"
            }
        }
    }

    private func runDiagnostic(_ name: String, operation: @escaping @MainActor () async -> String) {
        invalidateWork()
        let id = requestID
        diagnosticLabel.text = "\(name): running sample…"
        diagnosticButtons.forEach { $0.isEnabled = false }
        task = Task { @MainActor [weak self] in
            let result = await operation()
            guard let self, self.requestID == id, !Task.isCancelled else { return }
            self.diagnosticLabel.text = "\(name): \(result)"
            self.diagnosticButtons.forEach { $0.isEnabled = true }
            self.task = nil
        }
    }

    private func configureStack(_ stack: UIStackView) {
        stack.axis = .vertical
        stack.spacing = 8
    }

    private func configureLabel(_ label: UILabel, style: UIFont.TextStyle) {
        label.font = .preferredFont(forTextStyle: style)
        label.adjustsFontForContentSizeCategory = true
        label.numberOfLines = 0
    }

    private func diagnosticButton(_ title: String, action: Selector) -> UIButton {
        let button = UIButton(type: .system)
        button.configuration = .tinted()
        button.configuration?.title = title
        button.addTarget(self, action: action, for: .touchUpInside)
        return button
    }

    private func iconButton(_ symbol: String, label: String) -> UIButton {
        let button = UIButton(type: .system)
        button.configuration = .borderless()
        button.configuration?.image = UIImage(systemName: symbol)
        button.accessibilityLabel = label
        button.widthAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        return button
    }
}
