
import UIKit

class KeyboardViewController: UIInputViewController {

    let responses = [
        "Yes, what time works for you?",
        "Let me check my schedule.",
        "Unfortunately, I'm busy tomorrow."
    ]

    override func viewDidLoad() {
        super.viewDidLoad()

        view.backgroundColor = .systemGroupedBackground

        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false

        let title = UILabel()
        title.text = "AI Reply Keyboard"
        title.textAlignment = .center
        stack.addArrangedSubview(title)

        for response in responses {
            let button = UIButton(type: .system)
            button.setTitle(response, for: .normal)
            button.backgroundColor = .secondarySystemGroupedBackground
            button.layer.cornerRadius = 8
            button.heightAnchor.constraint(equalToConstant: 44).isActive = true

            button.addTarget(
                self,
                action: #selector(insertResponse(_:)),
                for: .touchUpInside
            )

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
            stack.topAnchor.constraint(equalTo: view.topAnchor, constant: 10),
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -12),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: view.bottomAnchor)
        ])
    }

    @objc func insertResponse(_ sender: UIButton) {
        if let response = sender.currentTitle {
            textDocumentProxy.insertText(response)
        }
    }
}
