import NaturalLanguage
import Translation
import UIKit
import UniformTypeIdentifiers

final class KeyboardViewController: UIInputViewController {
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
    }

    private let mainPanel = UIStackView()
    private let diagnosticsPanel = UIStackView()
    private let scroll = UIScrollView()
    private let messagePanel = UIStackView()
    private let inboxPanel = UIStackView()
    private let inboxRows = UIStackView()
    private let inboxStatus = UILabel()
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
        updateAccessLabel()
        refreshInbox()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        clearMessage()
        removeInboxRows()
        inboxStatus.text = nil
        showDiagnostics(false)
    }

    override func textDidChange(_ textInput: (any UITextInput)?) {
        super.textDidChange(textInput)
        clearIfDocumentChanged()
    }

    override func selectionDidChange(_ textInput: (any UITextInput)?) {
        super.selectionDidChange(textInput)
        clearIfDocumentChanged()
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
        delete.addTarget(self, action: #selector(deleteCharacter), for: .touchUpInside)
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
        clearButton.addTarget(self, action: #selector(clearMessage), for: .touchUpInside)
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
        inboxStatus.textColor = .secondaryLabel
        for item in [inboxHeader, inboxStatus, inboxRows] {
            inboxPanel.addArrangedSubview(item)
        }
        for item in [importRow, inboxPanel, messagePanel, actions, statusRow] {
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

        let body = UIStackView(arrangedSubviews: [mainPanel, diagnosticsPanel])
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
        removeInboxRows()
        do {
            let messages = try CaptureInbox().recent()
            inboxStatus.text = messages.isEmpty
                ? "No recent captures. Set up the Shortcuts automations in the companion app."
                : "Choose the message you want to answer."
            for message in messages {
                let button = UIButton(type: .system)
                var style = UIButton.Configuration.tinted()
                style.title = message.senderLabel
                let preview = String(message.text.prefix(100))
                    .components(separatedBy: .newlines).joined(separator: " ")
                style.subtitle = message.text.count > 100 ? preview + "…" : preview
                style.titleAlignment = .leading
                style.subtitleLineBreakMode = .byTruncatingTail
                style.image = UIImage(systemName: "chevron.right")
                style.imagePlacement = .trailing
                style.imagePadding = 8
                button.configuration = style
                button.contentHorizontalAlignment = .fill
                let id = message.id
                button.addAction(UIAction { [weak self] _ in self?.chooseCapture(id) }, for: .touchUpInside)
                inboxRows.addArrangedSubview(button)
            }
        } catch {
            inboxStatus.text = "Inbox unavailable. \(CaptureStorageDiagnostics.describe(error)) Open ⋯ for storage diagnostics."
        }
    }

    private func removeInboxRows() {
        for row in inboxRows.arrangedSubviews {
            row.removeFromSuperview()
        }
    }

    private func chooseCapture(_ id: UUID) {
        do {
            guard let item = try CaptureInbox().recent().first(where: { $0.id == id }) else {
                refreshInbox()
                setStatus("That message expired or was cleared. Choose another capture.", error: true)
                return
            }
            importMessage(item.text, document: textDocumentProxy.documentIdentifier,
                          replacesSelection: false, capturedSender: item.senderLabel)
        } catch {
            refreshInbox()
            setStatus("The capture could not be opened.", error: true)
        }
    }

    override func paste(itemProviders: [NSItemProvider]) {
        guard diagnosticsPanel.isHidden else { return }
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

    private func importMessage(_ text: String, document: UUID, replacesSelection: Bool, capturedSender: String? = nil) {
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
        input = Input(text: text, document: document, replacesSelection: replacesSelection, capturedSender: capturedSender)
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
                    message: input.text, language: language, tone: tone, previous: previous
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

    @objc private func deleteCharacter() {
        textDocumentProxy.deleteBackward()
    }

    private func clearIfDocumentChanged() {
        if let activeDocument, activeDocument != textDocumentProxy.documentIdentifier {
            clearMessage()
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

    @objc private func clearMessage() {
        invalidateWork()
        scroll.setContentOffset(.zero, animated: false)
        activeDocument = nil
        input = nil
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
        clearMessage()
        showDiagnostics(diagnosticsPanel.isHidden)
    }

    private func showDiagnostics(_ visible: Bool) {
        diagnosticsPanel.isHidden = !visible
        mainPanel.isHidden = visible
        diagnosticToggle.configuration?.image = UIImage(systemName: visible ? "xmark.circle" : "ellipsis.circle")
        diagnosticToggle.accessibilityLabel = visible ? "Close Diagnostics" : "Diagnostics"
        diagnosticLabel.text = "Run a sample to check this keyboard process."
        diagnosticButtons.forEach { $0.isEnabled = true }
        updateAccessLabel()
        if visible {
            testSharedStorage()
        } else {
            keychainTask?.cancel()
            keychainTask = nil
            storageDiagnosticLabel.text = nil
            keychainLabels.values.forEach { $0.text = nil }
        }
    }

    private func updateAccessLabel() {
        accessLabel.text = "\(CaptureStorageDiagnostics.build) · Full Access \(hasFullAccess ? "on" : "off")"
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
