import Foundation
import AVFoundation
import Speech
import Observation

/// Speech-to-text (Speech framework). Used for dictation in the composer and for voice mode.
///
/// Fixes compared to the first version: no forced on-device recognition (failed silently when the
/// language model was not downloaded), a fresh audio engine per session, validation of the
/// microphone format, visible errors, live audio level and silence detection.
@Observable
@MainActor
final class SpeechRecognizer {
    private(set) var isRecording = false
    private(set) var transcript = ""
    /// 0…1, smoothed microphone level for animations.
    private(set) var level: Float = 0
    var errorMessage: String?

    private var engine: AVAudioEngine?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var silenceTask: Task<Void, Never>?
    private var stoppedOnPurpose = false

    private static var recognizer: SFSpeechRecognizer? {
        let preferred = Locale.preferredLanguages.first.map(Locale.init(identifier:)) ?? Locale.current
        return SFSpeechRecognizer(locale: preferred) ?? SFSpeechRecognizer(locale: Locale.current)
            ?? SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    }

    /// Dictation toggle for the composer.
    func toggle(onText: @escaping (String) -> Void) async {
        if isRecording { stop(); return }
        _ = await start(onText: onText)
    }

    /// Starts listening. `onSilence` fires once after `silenceSeconds` without new words.
    @discardableResult
    func start(onText: @escaping (String) -> Void,
               onSilence: (() -> Void)? = nil,
               silenceSeconds: Double = 1.4) async -> Bool {
        stop()
        errorMessage = nil
        transcript = ""
        guard await Self.requestPermissions() else {
            errorMessage = String(localized: "Microphone or speech recognition access was denied. You can allow it in the Settings app.")
            return false
        }
        guard let recognizer = Self.recognizer, recognizer.isAvailable else {
            errorMessage = String(localized: "Speech recognition is not available right now. Check your internet connection.")
            return false
        }
        do {
            try VoiceAudioSession.activate()
            let engine = AVAudioEngine()
            let input = engine.inputNode
            let format = input.outputFormat(forBus: 0)
            guard format.sampleRate > 0, format.channelCount > 0 else {
                throw SpeechError.noMicrophone
            }
            let request = SFSpeechAudioBufferRecognitionRequest()
            request.shouldReportPartialResults = true
            request.addsPunctuation = true
            request.taskHint = .dictation

            input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
                request.append(buffer)
                let rms = Self.rms(buffer)
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.level = self.level * 0.6 + rms * 0.4
                }
            }
            engine.prepare()
            try engine.start()

            self.engine = engine
            self.request = request
            stoppedOnPurpose = false
            isRecording = true

            task = recognizer.recognitionTask(with: request) { [weak self] result, error in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if let result {
                        let text = result.bestTranscription.formattedString
                        if text != self.transcript {
                            self.transcript = text
                            onText(text)
                            self.armSilence(onSilence, after: silenceSeconds)
                        }
                    }
                    if let error, !self.stoppedOnPurpose {
                        let code = (error as NSError).code
                        // 1110 = no speech detected, 216/301 = cancelled: not worth an error message.
                        if ![1110, 216, 301].contains(code) { self.errorMessage = error.localizedDescription }
                        self.stop()
                    }
                }
            }
            return true
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            stop()
            return false
        }
    }

    func stop(deactivateSession: Bool = false) {
        stoppedOnPurpose = true
        silenceTask?.cancel()
        silenceTask = nil
        if let engine {
            engine.stop()
            engine.inputNode.removeTap(onBus: 0)
        }
        request?.endAudio()
        task?.cancel()
        engine = nil
        request = nil
        task = nil
        isRecording = false
        level = 0
        if deactivateSession { VoiceAudioSession.deactivate() }
    }

    private func armSilence(_ handler: (() -> Void)?, after seconds: Double) {
        guard let handler else { return }
        silenceTask?.cancel()
        silenceTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled, let self, !self.transcript.isEmpty else { return }
            handler()
        }
    }

    nonisolated private static func rms(_ buffer: AVAudioPCMBuffer) -> Float {
        guard let data = buffer.floatChannelData?[0] else { return 0 }
        let n = Int(buffer.frameLength)
        guard n > 0 else { return 0 }
        var sum: Float = 0
        for i in 0..<n { sum += data[i] * data[i] }
        let rms = (sum / Float(n)).squareRoot()
        return min(1, rms * 12)
    }

    static func requestPermissions() async -> Bool {
        let speechStatus = SFSpeechRecognizer.authorizationStatus()
        let speechOK: Bool
        if speechStatus == .notDetermined {
            speechOK = await withCheckedContinuation { c in
                SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0 == .authorized) }
            }
        } else {
            speechOK = speechStatus == .authorized
        }
        let micOK = await AVAudioApplication.requestRecordPermission()
        return speechOK && micOK
    }

    enum SpeechError: LocalizedError {
        case noMicrophone
        var errorDescription: String? { String(localized: "No microphone input is available.") }
    }
}

/// Shared audio session setup for dictation, voice mode and read-aloud.
enum VoiceAudioSession {
    static func activate() throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .default,
                                options: [.defaultToSpeaker, .duckOthers, .allowBluetoothA2DP])
        try session.setActive(true, options: [])
    }

    static func deactivate() {
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}

/// Text-to-speech with the best installed system voice (on-device, free).
@MainActor
final class SpeechSynthesizer: NSObject, AVSpeechSynthesizerDelegate {
    static let shared = SpeechSynthesizer()
    private let synth = AVSpeechSynthesizer()
    private var finished: CheckedContinuation<Void, Never>?
    private(set) var isSpeaking = false

    override init() {
        super.init()
        synth.delegate = self
    }

    /// Speaks and returns when finished or stopped.
    func speakAndWait(_ text: String, settings: SettingsData) async {
        stop()
        let utterance = makeUtterance(text, settings: settings)
        isSpeaking = true
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            finished = c
            synth.speak(utterance)
        }
        isSpeaking = false
    }

    func speak(_ text: String, settings: SettingsData) {
        stop()
        try? VoiceAudioSession.activate()
        isSpeaking = true
        synth.speak(makeUtterance(text, settings: settings))
    }

    func toggle(_ text: String) {
        if synth.isSpeaking { stop() } else { speak(text, settings: AppSettings.load(from: .standard)) }
    }

    func stop() {
        if synth.isSpeaking { synth.stopSpeaking(at: .immediate) }
        resume()
    }

    private func resume() {
        isSpeaking = false
        finished?.resume()
        finished = nil
    }

    private func makeUtterance(_ text: String, settings: SettingsData) -> AVSpeechUtterance {
        let utterance = AVSpeechUtterance(string: Self.speakable(text))
        utterance.rate = settings.speechRate
        utterance.voice = settings.voiceIdentifier.flatMap(AVSpeechSynthesisVoice.init(identifier:)) ?? Self.bestVoice()
        return utterance
    }

    /// Premium > enhanced > default voice for the user's language.
    static func bestVoice() -> AVSpeechSynthesisVoice? {
        let lang = Locale.preferredLanguages.first ?? Locale.current.identifier
        let code = String(lang.prefix(2))
        let voices = AVSpeechSynthesisVoice.speechVoices().filter { $0.language.hasPrefix(code) }
        return voices.max { $0.quality.rawValue < $1.quality.rawValue } ?? AVSpeechSynthesisVoice(language: lang)
    }

    /// Removes Markdown, code and source lists so answers sound natural.
    static func speakable(_ text: String) -> String {
        var t = text
        if let range = t.range(of: "\n\n**Sources**") ?? t.range(of: "\n\n**Quellen**") { t = String(t[..<range.lowerBound]) }
        t = t.replacingOccurrences(of: #"```[\s\S]*?```"#, with: String(localized: " (code omitted) "), options: .regularExpression)
        t = t.replacingOccurrences(of: #"\[([^\]]+)\]\([^)]+\)"#, with: "$1", options: .regularExpression)
        t = t.replacingOccurrences(of: #"https?://\S+"#, with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: #"[*_#`>|]"#, with: "", options: .regularExpression)
        return t
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in self.resume() }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor in self.resume() }
    }
}
