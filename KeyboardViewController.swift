
import UIKit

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

    override func viewDidLoad() {
        super.viewDidLoad()
        setupKeyboard()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        loadResponses()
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

        let refreshButton = UIButton(type: .system)
        refreshButton.setTitle(
            "↻ Refresh AI Responses",
            for: .normal
        )
        refreshButton.backgroundColor = .systemBlue
        refreshButton.setTitleColor(.white, for: .normal)
        refreshButton.layer.cornerRadius = 10
        refreshButton.heightAnchor.constraint(
            equalToConstant: 40
        ).isActive = true

        refreshButton.addTarget(
            self,
            action: #selector(loadResponses),
            for: .touchUpInside
        )

        stack.addArrangedSubview(refreshButton)

        statusLabel.text = "Waiting for AI responses..."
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

    @objc private func loadResponses() {

        guard hasFullAccess else {
            showError("Enable Allow Full Access in Settings.")
            return
        }

        guard let clipboard = UIPasteboard.general.string,
              !clipboard.isEmpty else {
            showError("No clipboard content found.")
            return
        }

        let cleaned = clipboard
            .replacingOccurrences(of: "```json", with: "")
            .replacingOccurrences(of: "```", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard let data = cleaned.data(using: .utf8) else {
            showError("Unable to read clipboard.")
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

            statusLabel.text = "✓ AI responses loaded"

        } else if let decoded = try? JSONDecoder().decode(
            [String].self,
            from: data
        ), decoded.count == 3 {

            responses = decoded
            messageLabel.isHidden = true
            translationLabel.isHidden = true

            statusLabel.text = "Responses loaded — no original message included."

        } else {

            showError("No valid AI responses on clipboard.")
            return
        }

        updateButtons()
        statusLabel.textColor = .systemGreen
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
        messageLabel.isHidden = true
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
