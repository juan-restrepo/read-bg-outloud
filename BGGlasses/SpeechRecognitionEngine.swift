import AVFoundation
import Speech

enum SpeechRecognitionError: Error {
    case recognizerUnavailable
    case onDeviceRecognitionUnavailable
    case authorizationDenied
}

extension SpeechRecognitionError: LocalizedError {
    var errorDescription: String? {
        switch self {
        case .recognizerUnavailable:
            return "Speech recognition isn't available on this device."
        case .onDeviceRecognitionUnavailable:
            return "This device doesn't support on-device speech recognition."
        case .authorizationDenied:
            return "Microphone or speech recognition access wasn't granted."
        }
    }
}

final class SpeechRecognitionEngine: SpeechRecognizing {
    var onTranscript: ((String) -> Void)?
    var onListeningFailed: ((Error) -> Void)?

    private let recognizer: SFSpeechRecognizer?
    private let audioEngine = AVAudioEngine()
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?

    /// Bumped by every `start()` and `stop()`. A recognition task's completion closure
    /// captures the generation it was created in and ignores itself once that no longer
    /// matches, so a cancelled task's trailing callback can't restart us into a loop.
    private var generation = 0

    init(locale: Locale = Locale(identifier: "en-US")) {
        recognizer = SFSpeechRecognizer(locale: locale)
    }

    func start() throws {
        guard let recognizer = recognizer, recognizer.isAvailable else {
            throw SpeechRecognitionError.recognizerUnavailable
        }

        // Authorization must be checked (and requested) before the on-device capability
        // guard below: supportsOnDeviceRecognition is known to report false until the
        // on-device model assets are provisioned, and provisioning is tied to the app
        // having been authorized and having exercised the recognizer at least once. Checking
        // capability first would mean start() throws before the permission prompt ever has a
        // chance to appear, even on a fully capable device.
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized:
            break
        case .notDetermined:
            requestPermissions()
            throw SpeechRecognitionError.authorizationDenied
        case .denied, .restricted:
            throw SpeechRecognitionError.authorizationDenied
        @unknown default:
            throw SpeechRecognitionError.authorizationDenied
        }

        // requiresOnDeviceRecognition is set below; without the model present that would
        // make start() succeed while every recognition attempt silently failed.
        guard recognizer.supportsOnDeviceRecognition else {
            throw SpeechRecognitionError.onDeviceRecognitionUnavailable
        }

        let audioSession = AVAudioSession.sharedInstance()
        // .allowBluetooth (not the newer .allowBluetoothHFP) is used deliberately: it's
        // available since early iOS and compiles cleanly on both the local Xcode 15.4/iOS 17
        // SDK and the CI Xcode 26/iOS 26 SDK (where it's deprecated but not removed).
        // allowBluetoothHFP was introduced alongside that iOS 26 deprecation and isn't
        // present in the iOS 17 SDK, so using it here would break local builds.
        //
        // .voiceChat (not .measurement) enables Apple's voice-processing I/O: echo
        // cancellation and AGC. Echo cancellation matters here because we speak the reply
        // through the same route we're listening on, and AGC/noise suppression help in the
        // wind/road noise the app is designed for. .defaultToSpeaker keeps TTS on the
        // loudspeaker rather than the earpiece receiver when no accessory is connected.
        try audioSession.setCategory(
            .playAndRecord,
            mode: .voiceChat,
            options: [.allowBluetooth, .defaultToSpeaker, .duckOthers]
        )
        try audioSession.setActive(true, options: .notifyOthersOnDeactivation)

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleInterruption),
            name: AVAudioSession.interruptionNotification,
            object: audioSession
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleRouteChange),
            name: AVAudioSession.routeChangeNotification,
            object: audioSession
        )

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.requiresOnDeviceRecognition = true
        recognitionRequest = request

        let inputNode = audioEngine.inputNode
        let recordingFormat = inputNode.outputFormat(forBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: recordingFormat) { [weak self] buffer, _ in
            self?.recognitionRequest?.append(buffer)
        }

        audioEngine.prepare()
        try audioEngine.start()

        generation += 1
        let taskGeneration = generation

        recognitionTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
            guard let self = self, taskGeneration == self.generation else { return }

            if let result = result {
                self.onTranscript?(result.bestTranscription.formattedString)
            }

            // A recognition task ends on error, on the audio duration limit, or on
            // finalization. Nothing else restarts it, so without this the audio engine
            // would keep running while recognition had silently stopped.
            if error != nil || result?.isFinal == true {
                self.restartAfterTaskEnded(dueTo: error)
            }
        }
    }

    func stop() {
        generation += 1
        audioEngine.stop()
        audioEngine.inputNode.removeTap(onBus: 0)
        recognitionRequest?.endAudio()
        recognitionTask?.cancel()
        recognitionRequest = nil
        recognitionTask = nil
        NotificationCenter.default.removeObserver(self, name: AVAudioSession.interruptionNotification, object: nil)
        NotificationCenter.default.removeObserver(self, name: AVAudioSession.routeChangeNotification, object: nil)
    }

    private func restartAfterTaskEnded(dueTo error: Error?) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.stop()
            do {
                try self.start()
            } catch let startError {
                self.onListeningFailed?(error ?? startError)
            }
        }
    }

    /// Proactively ask for both permissions the session needs, then retry on a grant.
    ///
    /// Best effort: `start()` keeps its synchronous `throws` contract, so there is no
    /// caller waiting on this. If the object graph is still alive when the user grants
    /// access, listening comes up on its own; otherwise the next tap succeeds.
    private func requestPermissions() {
        if AVAudioApplication.shared.recordPermission == .undetermined {
            AVAudioApplication.requestRecordPermission { _ in }
        }

        SFSpeechRecognizer.requestAuthorization { [weak self] status in
            guard status == .authorized else { return }
            DispatchQueue.main.async {
                try? self?.start()
            }
        }
    }

    @objc private func handleInterruption(_ notification: Notification) {
        guard
            let info = notification.userInfo,
            let typeValue = info[AVAudioSessionInterruptionTypeKey] as? UInt,
            let type = AVAudioSession.InterruptionType(rawValue: typeValue)
        else { return }

        guard type == .ended else { return }
        restart()
    }

    /// Reacts only to an accessory actually connecting or disconnecting (e.g. AirPods),
    /// not to `.categoryChange`/`.override` — those two reasons are commonly triggered by
    /// `start()`'s own `setCategory`/`setActive` calls, and restarting in response to them
    /// would set up an infinite notification loop.
    @objc private func handleRouteChange(_ notification: Notification) {
        guard
            let info = notification.userInfo,
            let reasonValue = info[AVAudioSessionRouteChangeReasonKey] as? UInt,
            let reason = AVAudioSession.RouteChangeReason(rawValue: reasonValue)
        else { return }

        switch reason {
        case .newDeviceAvailable, .oldDeviceUnavailable:
            restart()
        default:
            break
        }
    }

    /// Notification delivery isn't guaranteed to land on the main queue; `stop()`/`start()`
    /// touch `AVAudioEngine`/`AVAudioSession`, so both run there for consistency with
    /// `restartAfterTaskEnded`.
    private func restart() {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.stop()
            do {
                try self.start()
            } catch {
                self.onListeningFailed?(error)
            }
        }
    }
}
