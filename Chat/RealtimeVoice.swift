import Foundation
import AVFoundation
import Speech
import Observation
import SmartCodeKit

/// Natural speech-to-speech voice (like ChatGPT's voice mode) via the OpenAI Realtime API.
///
/// Source: developers.openai.com/api/docs/guides/realtime-websocket and realtime-conversations
/// (checked 2026-12-16): `wss://api.openai.com/v1/realtime?model=gpt-realtime-2.1`, session type
/// "realtime", PCM 24 kHz in/out, `semantic_vad`, voice "marin", events `input_audio_buffer.append`,
/// `response.output_audio.delta`, `response.output_audio_transcript.delta`, `response.done`.
///
/// Requires the user's OpenAI API key with paid usage allowed (the ChatGPT plan only covers the
/// Responses API). Microphone audio uses Apple's echo cancellation so the voice can be interrupted.
@Observable
@MainActor
final class RealtimeVoiceSession {
    enum State: Equatable { case idle, connecting, listening, userSpeaking, responding, failed(String) }

    static let model = "gpt-realtime-2.1"
    static let voices = ["marin", "cedar", "coral", "sage", "ballad", "verse", "ash", "alloy", "echo", "shimmer"]

    private(set) var state: State = .idle
    private(set) var inputLevel: Float = 0
    private(set) var outputLevel: Float = 0
    private(set) var userTranscript = ""
    private(set) var assistantTranscript = ""
    var muted = false

    /// Called with each finished exchange so it can be saved in the chat.
    var onTurn: ((_ user: String, _ assistant: String) -> Void)?

    private var socket: URLSessionWebSocketTask?
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private var converter: AVAudioConverter?
    private let wireFormat = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 24_000, channels: 1, interleaved: true)!
    private let playFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 24_000, channels: 1, interleaved: false)!
    private var recognizer: SFSpeechRecognizer?
    private var recognition: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private var receiveTask: Task<Void, Never>?

    static func isAvailable(store: CredentialStore) async -> Bool {
        guard AppSettings.load(from: .standard).apiApproved.contains(.openAI) else { return false }
        return (try? await store.readString(ProviderID.openAI.apiKeyStorageKey))?.isEmpty == false
    }

    func start(apiKey: String, instructions: String, voice: String) async {
        state = .connecting
        guard await SpeechRecognizer.requestPermissions() else {
            state = .failed(String(localized: "Microphone access was denied. You can allow it in the Settings app."))
            return
        }
        var request = URLRequest(url: URL(string: "wss://api.openai.com/v1/realtime?model=\(Self.model)")!)
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        let socket = URLSession.shared.webSocketTask(with: request)
        self.socket = socket
        socket.resume()

        send([
            "type": "session.update",
            "session": [
                "type": "realtime",
                "instructions": instructions,
                "audio": [
                    "input": ["format": ["type": "audio/pcm", "rate": 24_000], "turn_detection": ["type": "semantic_vad"]],
                    "output": ["format": ["type": "audio/pcm", "rate": 24_000], "voice": voice],
                ],
            ],
        ])
        receiveTask = Task { [weak self] in await self?.receiveLoop() }
        do {
            try startAudio()
            state = .listening
        } catch {
            state = .failed(error.localizedDescription)
            stop()
        }
    }

    func stop() {
        receiveTask?.cancel()
        receiveTask = nil
        socket?.cancel(with: .normalClosure, reason: nil)
        socket = nil
        engine.inputNode.removeTap(onBus: 0)
        player.stop()
        engine.stop()
        recognition?.endAudio()
        recognitionTask?.cancel()
        recognition = nil
        recognitionTask = nil
        VoiceAudioSession.deactivate()
        if case .failed = state {} else { state = .idle }
    }

    /// Stops the current answer (tap on the orb).
    func interrupt() {
        player.stop()
        player.play()
        send(["type": "response.cancel"])
        outputLevel = 0
        state = .listening
    }

    // MARK: Audio

    private func startAudio() throws {
        try VoiceAudioSession.activate()
        let input = engine.inputNode
        try input.setVoiceProcessingEnabled(true) // echo cancellation: the AI does not hear itself
        let inFormat = input.outputFormat(forBus: 0)
        guard inFormat.sampleRate > 0 else { throw SpeechRecognizer.SpeechError.noMicrophone }
        converter = AVAudioConverter(from: inFormat, to: wireFormat)

        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: playFormat)

        // Local transcription of the user's words (for the chat history only).
        recognizer = SFSpeechRecognizer(locale: Locale.preferredLanguages.first.map(Locale.init(identifier:)) ?? .current)
        startRecognition()

        input.installTap(onBus: 0, bufferSize: 2_400, format: inFormat) { [weak self] buffer, _ in
            guard let self else { return }
            Task { @MainActor in self.handleMicrophone(buffer) }
        }
        engine.prepare()
        try engine.start()
        player.play()
    }

    private func startRecognition() {
        recognitionTask?.cancel()
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        recognition = request
        recognitionTask = recognizer?.recognitionTask(with: request) { [weak self] result, _ in
            guard let text = result?.bestTranscription.formattedString else { return }
            Task { @MainActor in self?.userTranscript = text }
        }
    }

    private func handleMicrophone(_ buffer: AVAudioPCMBuffer) {
        guard !muted, let converter else { inputLevel = 0; return }
        recognition?.append(buffer)
        inputLevel = inputLevel * 0.6 + Self.rms(buffer) * 0.4
        let ratio = wireFormat.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 32
        guard let out = AVAudioPCMBuffer(pcmFormat: wireFormat, frameCapacity: capacity) else { return }
        var consumed = false
        var error: NSError?
        converter.convert(to: out, error: &error) { _, status in
            if consumed { status.pointee = .noDataNow; return nil }
            consumed = true
            status.pointee = .haveData
            return buffer
        }
        guard error == nil, out.frameLength > 0, let samples = out.int16ChannelData?[0] else { return }
        let data = Data(bytes: samples, count: Int(out.frameLength) * 2)
        send(["type": "input_audio_buffer.append", "audio": data.base64EncodedString()])
    }

    private func play(base64: String) {
        guard let data = Data(base64Encoded: base64), data.count >= 2 else { return }
        let frames = AVAudioFrameCount(data.count / 2)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: playFormat, frameCapacity: frames),
              let channel = buffer.floatChannelData?[0] else { return }
        buffer.frameLength = frames
        var sum: Float = 0
        data.withUnsafeBytes { raw in
            let ints = raw.bindMemory(to: Int16.self)
            for i in 0..<Int(frames) {
                let v = Float(Int16(littleEndian: ints[i])) / 32_768
                channel[i] = v
                sum += v * v
            }
        }
        outputLevel = min(1, (sum / Float(frames)).squareRoot() * 6)
        player.scheduleBuffer(buffer) { [weak self] in
            Task { @MainActor in self?.outputLevel *= 0.5 }
        }
    }

    // MARK: Events

    private func receiveLoop() async {
        while !Task.isCancelled, let socket {
            do {
                let message = try await socket.receive()
                guard case .string(let text) = message,
                      let json = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any] else { continue }
                handle(json)
            } catch {
                if !Task.isCancelled {
                    if case .failed = state {} else { state = .failed(String(localized: "Voice connection lost.")) }
                }
                return
            }
        }
    }

    private func handle(_ json: [String: Any]) {
        switch json["type"] as? String ?? "" {
        case "input_audio_buffer.speech_started":
            // User talks over the answer: stop playback immediately.
            player.stop()
            player.play()
            outputLevel = 0
            userTranscript = ""
            startRecognition()
            state = .userSpeaking
        case "input_audio_buffer.speech_stopped":
            state = .responding
        case "response.output_audio.delta":
            if let delta = json["delta"] as? String { play(base64: delta) }
            state = .responding
        case "response.output_audio_transcript.delta":
            assistantTranscript += json["delta"] as? String ?? ""
        case "response.done":
            let user = userTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
            let answer = assistantTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
            if !answer.isEmpty { onTurn?(user, answer) }
            assistantTranscript = ""
            state = .listening
        case "error":
            let err = json["error"] as? [String: Any]
            let message = err?["message"] as? String ?? "Realtime error"
            // Cancelling when nothing is playing is harmless.
            if (err?["code"] as? String)?.contains("cancel") == true { return }
            state = .failed(message)
        default:
            break
        }
    }

    private func send(_ object: [String: Any]) {
        guard let socket, let data = try? JSONSerialization.data(withJSONObject: object),
              let text = String(data: data, encoding: .utf8) else { return }
        socket.send(.string(text)) { _ in }
    }

    nonisolated private static func rms(_ buffer: AVAudioPCMBuffer) -> Float {
        guard let data = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return 0 }
        var sum: Float = 0
        for i in 0..<Int(buffer.frameLength) { sum += data[i] * data[i] }
        return min(1, (sum / Float(buffer.frameLength)).squareRoot() * 12)
    }
}
