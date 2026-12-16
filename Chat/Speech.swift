import Foundation
import AVFoundation
import Speech
import Observation

/// On-device speech-to-text for the composer (Speech framework).
@Observable
@MainActor
final class SpeechRecognizer {
    private(set) var isRecording = false
    var errorMessage: String?
    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private let recognizer = SFSpeechRecognizer(locale: Locale.current) ?? SFSpeechRecognizer(locale: Locale(identifier: "en-US"))

    func toggle(onText: @escaping (String) -> Void) async {
        if isRecording { stop(); return }
        errorMessage = nil
        guard await requestPermissions() else {
            errorMessage = String(localized: "Microphone or speech recognition access was denied. You can allow it in the Settings app.")
            return
        }
        do { try start(onText: onText) } catch { errorMessage = error.localizedDescription; stop() }
    }

    private func requestPermissions() async -> Bool {
        let speech = await withCheckedContinuation { c in SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0 == .authorized) } }
        let mic = await AVAudioApplication.requestRecordPermission()
        return speech && mic
    }

    private func start(onText: @escaping (String) -> Void) throws {
        guard let recognizer, recognizer.isAvailable else { throw AIProviderErrorProxy.unavailable }
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.record, mode: .measurement, options: .duckOthers)
        try session.setActive(true, options: .notifyOthersOnDeactivation)
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        if recognizer.supportsOnDeviceRecognition { request.requiresOnDeviceRecognition = true }
        self.request = request
        let input = engine.inputNode
        input.installTap(onBus: 0, bufferSize: 1024, format: input.outputFormat(forBus: 0)) { buffer, _ in
            request.append(buffer)
        }
        engine.prepare()
        try engine.start()
        isRecording = true
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            Task { @MainActor in
                if let result { onText(result.bestTranscription.formattedString) }
                if error != nil || result?.isFinal == true { self?.stop() }
            }
        }
    }

    func stop() {
        guard isRecording else { return }
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        request?.endAudio()
        task?.cancel()
        request = nil
        task = nil
        isRecording = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    enum AIProviderErrorProxy: LocalizedError {
        case unavailable
        var errorDescription: String? { String(localized: "Speech recognition is not available right now.") }
    }
}

/// Text-to-speech with the system voices (AVSpeechSynthesizer, on-device).
@MainActor
final class SpeechSynthesizer {
    static let shared = SpeechSynthesizer()
    private let synth = AVSpeechSynthesizer()

    func speak(_ text: String, settings: SettingsData) {
        synth.stopSpeaking(at: .immediate)
        let clean = text.replacingOccurrences(of: #"```[\s\S]*?```"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"[*_#`>|]"#, with: "", options: .regularExpression)
        let utterance = AVSpeechUtterance(string: clean)
        utterance.rate = settings.speechRate
        if let id = settings.voiceIdentifier, let voice = AVSpeechSynthesisVoice(identifier: id) {
            utterance.voice = voice
        } else {
            utterance.voice = AVSpeechSynthesisVoice(language: Locale.current.language.languageCode?.identifier)
        }
        synth.speak(utterance)
    }

    func toggle(_ text: String) {
        if synth.isSpeaking { synth.stopSpeaking(at: .immediate) }
        else { speak(text, settings: AppSettings.load(from: .standard)) }
    }
}
