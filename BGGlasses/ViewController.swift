import UIKit
import AVFoundation

class ViewController: UIViewController {
    let speechSynth = AVSpeechSynthesizer()

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground

        let button = UIButton(type: .system)
        button.setTitle("Check BG", for: .normal)
        button.addTarget(self, action: #selector(checkBG), for: .touchUpInside)
        button.translatesAutoresizingMaskIntoConstraints = false

        view.addSubview(button)
        NSLayoutConstraint.activate([
            button.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            button.centerYAnchor.constraint(equalTo: view.centerYAnchor)
        ])
    }

    @objc func checkBG() {
        guard let url = URL(string: "https://your-server.com/bg?julian") else { return }

        let task = URLSession.shared.dataTask(with: url) { data, _, error in
            guard let data = data, error == nil else { return }

            if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let bg = json["bg"] as? Int {
                let phrase = "Julian's blood sugar is \(bg)."
                self.speak(phrase)
            }
        }
        task.resume()
    }

    func speak(_ text: String) {
        DispatchQueue.main.async {
            let utterance = AVSpeechUtterance(string: text)
            utterance.voice = AVSpeechSynthesisVoice(language: "en-US")
            self.speechSynth.speak(utterance)
        }
    }
}
