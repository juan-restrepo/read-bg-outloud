import UIKit

final class ViewController: UIViewController {
    private let settings = SettingsStore()
    private var voiceSession: VoiceSession?

    /// Lives for the app session (not recreated per listen), so entries survive stopping and
    /// restarting listening. Only ever populated when `settings.debugModeEnabled` is on.
    private let debugLogStore = DebugLogStore()

    private let statusLabel = UILabel()
    private let toggleButton = UIButton(type: .system)

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        title = "BG Glasses"

        statusLabel.text = "Stopped"
        statusLabel.textAlignment = .center
        statusLabel.translatesAutoresizingMaskIntoConstraints = false

        toggleButton.setTitle("Start Listening", for: .normal)
        toggleButton.addTarget(self, action: #selector(toggleListening), for: .touchUpInside)
        toggleButton.translatesAutoresizingMaskIntoConstraints = false

        let settingsButton = UIBarButtonItem(title: "Settings", style: .plain, target: self, action: #selector(openSettings))
        navigationItem.rightBarButtonItem = settingsButton

        let debugButton = UIBarButtonItem(title: "Debug", style: .plain, target: self, action: #selector(openDebugLog))
        navigationItem.leftBarButtonItem = debugButton

        let stack = UIStackView(arrangedSubviews: [statusLabel, toggleButton])
        stack.axis = .vertical
        stack.spacing = 16
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: view.centerYAnchor)
        ])
    }

    @objc private func toggleListening() {
        if voiceSession == nil {
            startListening()
        } else {
            voiceSession?.stop()
            voiceSession = nil
            statusLabel.text = "Stopped"
            toggleButton.setTitle("Start Listening", for: .normal)
        }
    }

    private func startListening() {
        guard let nightscoutURL = settings.nightscoutURL, let apiToken = settings.apiToken else {
            statusLabel.text = "Set up Nightscout in Settings first"
            return
        }

        let nightscout = NightscoutClient(baseURL: nightscoutURL, apiToken: apiToken)
        let dispatcher = QueryDispatcher(wakePhrase: settings.wakePhrase)
        let recognizer = SpeechRecognitionEngine()
        let speaker = TextToSpeechOutput()
        if settings.debugModeEnabled {
            dispatcher.onDebugEvent = { [weak debugLogStore] heard, outcome in
                debugLogStore?.record(DebugLogEntry(date: Date(), heardText: heard, outcome: outcome))
            }
        }

        let session = VoiceSession(recognizer: recognizer, dispatcher: dispatcher, nightscout: nightscout, speaker: speaker)
        session.onListeningFailed = { [weak self] error in
            guard let self = self else { return }
            self.voiceSession = nil
            self.statusLabel.text = "Stopped: \(error.localizedDescription)"
            self.toggleButton.setTitle("Start Listening", for: .normal)
        }

        do {
            try session.start()
            voiceSession = session
            statusLabel.text = "Listening for \"\(settings.wakePhrase)\""
            toggleButton.setTitle("Stop Listening", for: .normal)
        } catch {
            statusLabel.text = "Couldn't start: \(error.localizedDescription)"
        }
    }

    @objc private func openSettings() {
        navigationController?.pushViewController(SettingsViewController(), animated: true)
    }

    @objc private func openDebugLog() {
        navigationController?.pushViewController(DebugLogViewController(store: debugLogStore), animated: true)
    }
}
