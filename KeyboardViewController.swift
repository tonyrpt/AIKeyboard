
import UIKit
import Translation
import UniformTypeIdentifiers

class KeyboardViewController: UIInputViewController {

    struct AIMessage: Codable {
        let message: String
        let translation: String?
        let responses: [String]
    }

    private var responses: [String] = []
    private var responseButtons: [UIButton] = []

    private let statusLabel = UILabel()
    private let messageLabel = UILabel()
    private let translationLabel = UILabel()
    private let modelStatusLabel = UILabel()
    private let translationStatusLabel = UILabel()
    private let accessStatusLabel = UILabel()
    private var pasteRequestID: UUID?
    private var diagnosticTask: Task<Void, Never>?
    private var diagnosticButtons: [UIButton] = []

    override func viewDidLoad() {
        super.viewDidLoad()
        setupKeyboard()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        accessStatusLabel.text = "Full Access: \(hasFullAccess ? "On" : "Off")"
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        pasteRequestID = nil
        diagnosticTask?.cancel()
        diagnosticTask = nil
        diagnosticButtons.forEach { $0.isEnabled = true }
        modelStatusLabel.text = "Foundation Models: ready to test."
        translationStatusLabel.text = "Translation: ready to test."
        showError("Copy text, then tap the system Paste button.")
        statusLabel.textColor = .secondaryLabel
    }

    private func setupKeyboard() {

        view.backgroundColor = .systemGroupedBackground

        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false

        let title = UILabel()
        title.text = "AI Reply Keyboard"
        title.textAlignment = .center
        title.font = .boldSystemFont(ofSize: 17)
        stack.addArrangedSubview(title)

        let configuration = UIPasteControl.Configuration()
        configuration.displayMode = .iconAndLabel
        let pasteControl = UIPasteControl(configuration: configuration)
        pasteConfiguration = UIPasteConfiguration(acceptableTypeIdentifiers: [UTType.plainText.identifier])
        pasteControl.target = self
        stack.addArrangedSubview(pasteControl)

        statusLabel.text = "Copy text, then tap the system Paste button."
        statusLabel.font = .systemFont(ofSize: 12)
        statusLabel.textAlignment = .center
        statusLabel.numberOfLines = 0
        stack.addArrangedSubview(statusLabel)

        messageLabel.font = .systemFont(ofSize: 14)
        messageLabel.numberOfLines = 0
        messageLabel.textColor = .label
        messageLabel.isHidden = true
        stack.addArrangedSubview(messageLabel)

        translationLabel.font = .systemFont(ofSize: 14)
        translationLabel.numberOfLines = 0
        translationLabel.textColor = .systemBlue
        translationLabel.isHidden = true
        stack.addArrangedSubview(translationLabel)

        for _ in 0..<3 {

            let button = UIButton(type: .system)

            button.titleLabel?.font = .systemFont(
                ofSize: 14,
                weight: .medium
            )

            button.titleLabel?.numberOfLines = 3
            button.titleLabel?.textAlignment = .center
            button.titleLabel?.lineBreakMode = .byWordWrapping
            button.backgroundColor = .secondarySystemGroupedBackground
            button.layer.cornerRadius = 10

            let buttonHeight = button.heightAnchor.constraint(
                equalToConstant: 58
            )
            buttonHeight.priority = .defaultHigh
            buttonHeight.isActive = true

            button.addTarget(
                self,
                action: #selector(insertResponse(_:)),
                for: .touchUpInside
            )

            button.isHidden = true
            responseButtons.append(button)
            stack.addArrangedSubview(button)
        }

        let controls = UIStackView()
        controls.axis = .horizontal
        controls.distribution = .fillEqually

        let globe = UIButton(type: .system)
        globe.setTitle("🌐 Switch Keyboard", for: .normal)

        globe.addTarget(
            self,
            action: #selector(advanceToNextInputMode),
            for: .touchUpInside
        )

        let deleteButton = UIButton(type: .system)
        deleteButton.setTitle("⌫ Delete", for: .normal)

        deleteButton.addTarget(
            self,
            action: #selector(deleteCharacter),
            for: .touchUpInside
        )

        controls.addArrangedSubview(globe)
        controls.addArrangedSubview(deleteButton)
        stack.addArrangedSubview(controls)

        accessStatusLabel.font = .preferredFont(forTextStyle: .footnote)
        stack.addArrangedSubview(accessStatusLabel)

        let modelButton = UIButton(type: .system)
        modelButton.setTitle("Test Foundation Models", for: .normal)
        modelButton.addTarget(self, action: #selector(testFoundationModels), for: .touchUpInside)
        stack.addArrangedSubview(modelButton)
        modelStatusLabel.text = "Foundation Models: ready to test."
        modelStatusLabel.numberOfLines = 0
        stack.addArrangedSubview(modelStatusLabel)

        let translateButton = UIButton(type: .system)
        translateButton.setTitle("Test Spanish → English", for: .normal)
        translateButton.addTarget(self, action: #selector(testTranslation), for: .touchUpInside)
        stack.addArrangedSubview(translateButton)
        translationStatusLabel.text = "Translation: ready to test."
        translationStatusLabel.numberOfLines = 0
        stack.addArrangedSubview(translationStatusLabel)
        diagnosticButtons = [modelButton, translateButton]

        let scrollView = UIScrollView()
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        view.addSubview(scrollView)
        scrollView.addSubview(stack)

        NSLayoutConstraint.activate([

            scrollView.topAnchor.constraint(
                equalTo: view.topAnchor
            ),

            scrollView.bottomAnchor.constraint(
                equalTo: view.bottomAnchor
            ),

            scrollView.leadingAnchor.constraint(
                equalTo: view.leadingAnchor
            ),

            scrollView.trailingAnchor.constraint(
                equalTo: view.trailingAnchor
            ),

            stack.topAnchor.constraint(
                equalTo: scrollView.contentLayoutGuide.topAnchor,
                constant: 8
            ),

            stack.bottomAnchor.constraint(
                equalTo: scrollView.contentLayoutGuide.bottomAnchor,
                constant: -8
            ),

            stack.leadingAnchor.constraint(
                equalTo: scrollView.contentLayoutGuide.leadingAnchor,
                constant: 12
            ),

            stack.trailingAnchor.constraint(
                equalTo: scrollView.contentLayoutGuide.trailingAnchor,
                constant: -12
            ),

            stack.widthAnchor.constraint(
                equalTo: scrollView.frameLayoutGuide.widthAnchor,
                constant: -24
            )
        ])

        let height = view.heightAnchor.constraint(
            equalToConstant: 400
        )

        height.priority = .defaultHigh
        height.isActive = true
    }

    override func paste(itemProviders: [NSItemProvider]) {
        let requestID = UUID()
        pasteRequestID = requestID
        guard let provider = itemProviders.first(where: { $0.canLoadObject(ofClass: NSString.self) }) else {
            showError("Paste error: no plain text was provided.")
            return
        }

        showError("Importing text…")
        provider.loadObject(ofClass: NSString.self) { [weak self] value, error in
            let text = (value as? NSString).map { $0 as String }
            let errorMessage = error?.localizedDescription
            Task { @MainActor in
                guard let self, self.pasteRequestID == requestID else { return }
                self.pasteRequestID = nil
                if let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    self.importText(text)
                } else {
                    self.showError("Paste error: \(errorMessage ?? "No text was received.")")
                }
            }
        }
    }

    private func importText(_ text: String) {

        let cleaned = text
            .replacingOccurrences(of: "```json", with: "")
            .replacingOccurrences(of: "```", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard let data = cleaned.data(using: .utf8) else {
            showError("Paste error: unable to decode text.")
            return
        }

        if let decoded = try? JSONDecoder().decode(
            AIMessage.self,
            from: data
        ), decoded.responses.count == 3 {

            responses = decoded.responses

            messageLabel.text = "Responding to: \(decoded.message)"
            messageLabel.isHidden = false

            if let translation = decoded.translation,
               !translation.isEmpty {

                translationLabel.text =
                    "English translation: \(translation)"

                translationLabel.isHidden = false

            } else {
                translationLabel.isHidden = true
            }

            statusLabel.text = "Paste operational · three legacy replies loaded."

        } else if let decoded = try? JSONDecoder().decode(
            [String].self,
            from: data
        ), decoded.count == 3 {

            responses = decoded
            messageLabel.isHidden = true
            translationLabel.isHidden = true

            statusLabel.text = "Paste operational · three legacy replies loaded."

        } else {

            responses = []
            messageLabel.text = String(text.prefix(500))
            messageLabel.isHidden = false
            translationLabel.text = nil
            translationLabel.isHidden = true
            statusLabel.text = "Paste operational · plain text received (preview up to 500 characters)."
        }

        updateButtons()
        statusLabel.textColor = .systemGreen
    }

    @objc private func testFoundationModels() {
        runDiagnostic(label: modelStatusLabel, name: "Foundation Models") {
            await FoundationModelsDiagnostic.run()
        }
    }

    @objc private func testTranslation() {
        runDiagnostic(label: translationStatusLabel, name: "Translation") {
            guard #available(iOS 26.0, *) else {
                return "Unavailable · requires iOS 26 or later."
            }
            let source = Locale.Language(identifier: "es")
            let target = Locale.Language(identifier: "en")
            switch await LanguageAvailability().status(from: source, to: target) {
            case .installed:
                break
            case .supported:
                return "Languages are missing. Use Translation Setup in the companion app."
            case .unsupported:
                return "Unavailable · Spanish → English is unsupported."
            @unknown default:
                return "Unavailable · unrecognized language status."
            }

            do {
                let session = TranslationSession(installedSource: source, target: target)
                let response = try await session.translate("La reunión empieza al mediodía.")
                return "Operational · \(response.targetText)"
            } catch {
                return "Error during translation · \(error.localizedDescription)"
            }
        }
    }

    private func runDiagnostic(
        label: UILabel,
        name: String,
        operation: @escaping @MainActor () async -> String
    ) {
        guard diagnosticTask == nil else { return }
        diagnosticButtons.forEach { $0.isEnabled = false }
        label.text = "\(name): checking availability and running a sample…"
        diagnosticTask = Task { @MainActor [weak self, weak label] in
            let result = await operation()
            guard !Task.isCancelled, let self else { return }
            label?.text = "\(name): \(result)"
            self.diagnosticTask = nil
            self.diagnosticButtons.forEach { $0.isEnabled = true }
        }
    }

    private func updateButtons() {

        for (index, button) in responseButtons.enumerated() {

            if index < responses.count {

                button.setTitle(
                    responses[index],
                    for: .normal
                )

                button.isHidden = false

            } else {
                button.isHidden = true
            }
        }
    }

    private func showError(_ message: String) {

        responses = []
        messageLabel.text = nil
        messageLabel.isHidden = true
        translationLabel.text = nil
        translationLabel.isHidden = true

        updateButtons()

        statusLabel.text = message
        statusLabel.textColor = .systemOrange
    }

    @objc private func insertResponse(_ sender: UIButton) {

        guard let response = sender.currentTitle else {
            return
        }

        textDocumentProxy.insertText(response)
    }

    @objc private func deleteCharacter() {
        textDocumentProxy.deleteBackward()
    }
}
