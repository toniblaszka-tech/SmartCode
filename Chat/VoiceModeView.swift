import SwiftUI
import SmartCodeKit

/// Full-screen voice conversation like ChatGPT's voice mode:
/// listen → (pause detected) → send → think → speak the answer → listen again.
/// Tap the orb to interrupt; mute pauses the microphone.
struct VoiceModeView: View {
    @Bindable var vm: ChatViewModel
    @Environment(\.dismiss) private var dismiss
    @Environment(AppState.self) private var app
    @State private var recognizer = SpeechRecognizer()
    @State private var phase: Phase = .starting
    @State private var heard = ""
    @State private var muted = false
    @State private var turn: Task<Void, Never>?
    /// Natural OpenAI realtime voice when an OpenAI API key is allowed; otherwise iPhone voice.
    @State private var realtime: RealtimeVoiceSession?

    enum Phase: Equatable { case starting, listening, thinking, speaking, paused, failed(String) }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: DS.Spacing.xl) {
                HStack {
                    Text(vm.selectionTitle)
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.white.opacity(0.6))
                    Spacer()
                }
                .padding(.horizontal)

                Spacer()

                Button(action: orbTapped) {
                    VoiceOrb(level: realtime.map { max($0.inputLevel, $0.outputLevel) } ?? recognizer.level, phase: displayPhase)
                        .frame(width: 240, height: 240)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(statusText)

                VStack(spacing: DS.Spacing.s) {
                    Text(statusText)
                        .font(.title3.weight(.medium))
                        .foregroundStyle(.white)
                        .contentTransition(.opacity)
                    Text(liveText.isEmpty ? " " : liveText)
                        .font(.callout)
                        .foregroundStyle(.white.opacity(0.6))
                        .multilineTextAlignment(.center)
                        .lineLimit(3)
                        .padding(.horizontal, DS.Spacing.xl)
                }
                .animation(.easeInOut(duration: 0.2), value: statusText)

                Spacer()

                HStack(spacing: 56) {
                    Button { toggleMute() } label: {
                        Image(systemName: muted ? "mic.slash.fill" : "mic.fill")
                            .font(.title2)
                            .frame(width: 64, height: 64)
                            .background(Circle().fill(.white.opacity(muted ? 0.9 : 0.15)))
                            .foregroundStyle(muted ? .black : .white)
                    }
                    .accessibilityLabel(muted ? String(localized: "Unmute") : String(localized: "Mute"))

                    Button { close() } label: {
                        Image(systemName: "xmark")
                            .font(.title2.weight(.semibold))
                            .frame(width: 64, height: 64)
                            .background(Circle().fill(Color.red))
                            .foregroundStyle(.white)
                    }
                    .accessibilityLabel(String(localized: "End voice mode"))
                }
                .padding(.bottom, DS.Spacing.xl)
            }
            .padding(.top)
        }
        .preferredColorScheme(.dark)
        .task { await begin() }
        .onDisappear { stopEverything() }
        .onChange(of: recognizer.errorMessage) { _, error in
            if let error { phase = .failed(error) }
        }
    }

    private var liveText: String {
        guard let realtime else { return heard }
        return realtime.assistantTranscript.isEmpty ? realtime.userTranscript : realtime.assistantTranscript
    }

    /// Phase shown by the orb (realtime state mapped onto the same phases).
    private var displayPhase: Phase {
        guard let realtime else { return phase }
        switch realtime.state {
        case .idle, .connecting: return .starting
        case .listening, .userSpeaking: return muted ? .paused : .listening
        case .responding: return realtime.outputLevel > 0.02 ? .speaking : .thinking
        case .failed(let message): return .failed(message)
        }
    }

    private var statusText: String {
        switch displayPhase {
        case .starting: return String(localized: "Starting…")
        case .listening: return String(localized: "Listening")
        case .thinking: return vm.statusText ?? String(localized: "Thinking…")
        case .speaking: return String(localized: "Tap to interrupt")
        case .paused: return String(localized: "Microphone muted")
        case .failed(let message): return message
        }
    }

    // MARK: Conversation loop

    private func begin() async {
        let engine = app.settings.data.voiceEngine ?? "realtime"
        if engine == "realtime", await RealtimeVoiceSession.isAvailable(store: app.credentials),
           let key = try? await app.credentials.readString(ProviderID.openAI.apiKeyStorageKey) {
            let session = RealtimeVoiceSession()
            session.onTurn = { user, answer in vm.appendVoiceTurn(user: user, assistant: answer) }
            realtime = session
            var instructions = "You are SmartCode, a friendly voice assistant. Answer briefly and naturally in the user's language."
            let personal = app.settings.data.personalInstructions.trimmingCharacters(in: .whitespacesAndNewlines)
            if !personal.isEmpty { instructions += "\n\nUser instructions:\n\(personal)" }
            await session.start(apiKey: key, instructions: instructions, voice: app.settings.data.realtimeVoice ?? "marin")
        } else {
            await listen()
        }
    }

    private func listen() async {
        guard !muted else { phase = .paused; return }
        heard = ""
        phase = .listening
        let started = await recognizer.start(onText: { heard = $0 }, onSilence: { submit() })
        if !started { phase = .failed(recognizer.errorMessage ?? String(localized: "Speech recognition failed.")) }
    }

    private func submit() {
        let text = heard.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, phase == .listening else { return }
        recognizer.stop()
        Haptics.tap()
        phase = .thinking
        turn?.cancel()
        turn = Task { @MainActor in
            vm.input = text
            vm.send()
            // Wait for the answer.
            while vm.isGenerating {
                try? await Task.sleep(nanoseconds: 150_000_000)
                if Task.isCancelled { return }
            }
            if let error = vm.errorMessage {
                phase = .failed(error)
                return
            }
            guard let reply = vm.messages.last, reply.role == .assistant, !reply.text.isEmpty else {
                await listen(); return
            }
            phase = .speaking
            await SpeechSynthesizer.shared.speakAndWait(reply.text, settings: app.settings.data)
            if Task.isCancelled { return }
            await listen()
        }
    }

    private func orbTapped() {
        if let realtime {
            if case .failed = realtime.state {
                realtime.stop()
                self.realtime = nil
                Task { await begin() }
            } else {
                realtime.interrupt()
            }
            return
        }
        switch phase {
        case .speaking:
            SpeechSynthesizer.shared.stop()       // the turn continues with listening
        case .thinking:
            vm.stop()
        case .listening:
            submit()                               // send now without waiting for the pause
        case .paused, .failed:
            muted = false
            Task { await listen() }
        case .starting:
            break
        }
    }

    private func toggleMute() {
        muted.toggle()
        Haptics.tap()
        if let realtime { realtime.muted = muted; return }
        if muted {
            recognizer.stop()
            if phase == .listening { phase = .paused }
        } else if phase == .paused || phase == .listening {
            Task { await listen() }
        }
    }

    private func stopEverything() {
        realtime?.stop()
        turn?.cancel()
        recognizer.stop(deactivateSession: true)
        SpeechSynthesizer.shared.stop()
    }

    private func close() {
        stopEverything()
        dismiss()
    }
}

/// Animated orb: reacts to the microphone while listening, swirls while thinking,
/// and pulses while speaking.
struct VoiceOrb: View {
    let level: Float
    let phase: VoiceModeView.Phase

    var body: some View {
        TimelineView(.animation) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            let scale: CGFloat = {
                switch phase {
                case .listening: return 1 + CGFloat(level) * 0.35
                case .speaking: return 1 + 0.06 * CGFloat(sin(t * 6)) + 0.04 * CGFloat(sin(t * 2.3))
                case .thinking: return 0.9 + 0.03 * CGFloat(sin(t * 3))
                default: return 0.92 + 0.02 * CGFloat(sin(t * 1.5))
                }
            }()
            ZStack {
                Circle()
                    .fill(AngularGradient(colors: [.white, Color(hex: "9EC5FF"), Color(hex: "4F8BFF"), Color(hex: "B8E1FF"), .white],
                                          center: .center, angle: .degrees(t * (phase == .thinking ? 160 : 40))))
                    .blur(radius: 18)
                    .opacity(0.9)
                Circle()
                    .fill(RadialGradient(colors: [.white, .white.opacity(0.0)], center: .center, startRadius: 4, endRadius: 120))
                    .scaleEffect(0.75 + 0.1 * CGFloat(sin(t * 2)))
                    .blendMode(.plusLighter)
            }
            .clipShape(Circle())
            .scaleEffect(scale)
            .opacity(phase == .paused ? 0.45 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.6), value: level)
        }
    }
}
