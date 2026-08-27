import UIKit

final class SettingsViewController: UIViewController {
    private let settings = SettingsStore()

    private let urlField = UITextField()
    private let tokenField = UITextField()
    private let wakePhraseField = UITextField()
    private let debugModeSwitch = UISwitch()

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        title = "Settings"

        urlField.placeholder = "Nightscout URL"
        urlField.text = settings.nightscoutURL?.absoluteString
        urlField.autocapitalizationType = .none
        urlField.keyboardType = .URL
        urlField.borderStyle = .roundedRect

        tokenField.placeholder = "API Token"
        tokenField.text = settings.apiToken
        tokenField.autocapitalizationType = .none
        tokenField.isSecureTextEntry = true
        tokenField.borderStyle = .roundedRect

        wakePhraseField.placeholder = "Wake phrase"
        wakePhraseField.text = settings.wakePhrase
        wakePhraseField.borderStyle = .roundedRect

        debugModeSwitch.isOn = settings.debugModeEnabled
        let debugModeLabel = UILabel()
        debugModeLabel.text = "Debug Mode"
        let debugModeRow = UIStackView(arrangedSubviews: [debugModeLabel, debugModeSwitch])
        debugModeRow.axis = .horizontal
        debugModeRow.distribution = .equalSpacing

        let saveButton = UIButton(type: .system)
        saveButton.setTitle("Save", for: .normal)
        saveButton.addTarget(self, action: #selector(save), for: .touchUpInside)

        let stack = UIStackView(arrangedSubviews: [urlField, tokenField, wakePhraseField, debugModeRow, saveButton])
        stack.axis = .vertical
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -24),
            stack.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 24)
        ])
    }

    @objc private func save() {
        settings.nightscoutURL = urlField.text.flatMap(URL.init(string:))
        settings.apiToken = tokenField.text
        if let wakePhrase = wakePhraseField.text, !wakePhrase.isEmpty {
            settings.wakePhrase = wakePhrase
        }
        settings.debugModeEnabled = debugModeSwitch.isOn
        navigationController?.popViewController(animated: true)
    }
}
