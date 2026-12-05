
import UIKit

class KeyboardViewController: UIInputViewController {

    var responses = [
        "Yes, what time works for you?",
        "Let me check my schedule.",
        "Unfortunately, I'm busy tomorrow."
    ]

    var responseButtons: [UIButton] = []
    let statusLabel = UILabel()

    override func viewDidLoad() {
        super.viewDidLoad()

        view.backgroundColor = .systemGroupedBackground

        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false

        let title = UILabel()
        title.text = "AI Reply Keyboard"
        title.textAlignment = .center
        title.font = .boldSystemFont(ofSize: 16)
        stack.addArrangedSubview(title)

        let loadButton = UIButton(type: .system)
        loadButton.setTitle("Load AI Responses", for: .normal)
        loadButton.backgroundColor = .systemBlue
        loadButton.setTitleColor(.white, for: .normal)
        loadButton.layer.cornerRadius = 8
        loadButton.heightAnchor.constraint(equalToConstant: 40).isActive = true

        loadButton.addTarget(
            self,
            action: #selector(loadResponses),
            for: .touchUpInside
        )

        stack.addArrangedSubview(loadButton)

        statusLabel.text = "Ready to load responses"
        statusLabel.font = .systemFont(ofSize: 11)
        statusLabel.textAlignment = .center
        statusLabel.numberOfLines = 0
        stack.addArrangedSubview(statusLabel)

        for response in responses {
            let button = UIButton(type: .system)
            button.setTitle(response, for: .normal)
            button.titleLabel?.numberOfLines = 2
            button.titleLabel?.font = .systemFont(ofSize: 14)
            button.titleLabel?.textAlignment = .center
            button.backgroundColor = .secondarySystemGroupedBackground
            button.layer.cornerRadius = 8
            button.heightAnchor.constraint(equalToConstant: 44).isActive = true

            button.addTarget(
                self,
                action: #selector(insertResponse(_:)),
                for: .touchUpInside
            )

            responseButtons.append(button)
            stack.addArrangedSubview(button)
        }

        let globe = UIButton(type: .system)
        globe.setTitle("🌐 Switch Keyboard", for: .normal)
        globe.addTarget(
            self,
            action: #selector(advanceToNextInputMode),
            for: .touchUpInside
        )

        stack.addArrangedSubview(globe)
        view.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: view.topAnchor, constant: 8),
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -12),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: view.bottomAnchor)
        ])

        let height = view.heightAnchor.constraint(equalToConstant: 310)
        height.priority = .defaultHigh
        height.isActive = true
    }

    @objc func loadResponses() {

        guard hasFullAccess else {
            statusLabel.text = "Enable Allow Full Access in Settings."
            return
        }

        guard let clipboard = UIPasteboard.general.string else {
            statusLabel.text = "No clipboard text found."
            return
        }

        guard let data = clipboard.data(using: .utf8),
              let decoded = try? JSONDecoder().decode([String].self, from: data),
              decoded.count == 3 else {
            statusLabel.text = "Clipboard does not contain three valid responses."
            return
        }

        responses = decoded

        for (index, button) in responseButtons.enumerated() {
            button.setTitle(responses[index], for: .normal)
        }

        statusLabel.text = "AI responses loaded!"
    }

    @objc func insertResponse(_ sender: UIButton) {
        if let response = sender.currentTitle {
            textDocumentProxy.insertText(response)
        }
    }
}
