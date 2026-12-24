import Foundation
import Observation

/// The language of the app: English unless the person chooses German (start screen or Settings › Language).
///
/// The choice works at once and without a restart. Every text of the app is read through `AppLanguage.bundle`
/// (see `String(localized:)` below), and reading it inside a SwiftUI view makes that view redraw when the language changes.
/// `AppleLanguages` is written as well, so texts of iOS itself (permission questions, system sheets) and the language
/// shown in the iOS Settings follow from the next start.
@Observable
public final class AppLanguage: @unchecked Sendable {
    public enum Code: String, CaseIterable, Identifiable, Sendable {
        case en, de
        public var id: String { rawValue }
        /// Always written in its own language, so everybody finds theirs.
        public var name: String { self == .de ? "Deutsch" : "English" }
        public var flag: String { self == .de ? "🇩🇪" : "🇬🇧" }
        init?(tag: String) { self.init(rawValue: String(tag.prefix(2)).lowercased()) }
    }

    public static let shared = AppLanguage()

    /// Texts are also read outside the main thread (research, 3D): lock-protected.
    @ObservationIgnored private let lock = NSLock()
    @ObservationIgnored private var stored: State

    private struct State { var code: Code; var bundle: Bundle; var locale: Locale }

    static let choiceKey = "smartcode.language"
    /// What this app last wrote to `AppleLanguages`; a different value means the language was changed in the iOS Settings.
    static let writtenKey = "smartcode.language.written"

    init() { stored = Self.state(.en) }

    private var state: State {
        access(keyPath: \.current)
        lock.lock(); defer { lock.unlock() }
        return stored
    }

    public var current: Code { state.code }
    public static var current: Code { shared.current }
    public static var bundle: Bundle { shared.state.bundle }
    /// Chosen language with the region of the device: English text keeps 24-hour time and € where the person lives.
    public static var locale: Locale { shared.state.locale }

    /// First thing at launch, before iOS decides which language the app has.
    public func load(defaults: UserDefaults = .standard) {
        // Test runs choose the language with -AppleLanguages; nothing is stored then.
        if let argument = Self.languages(defaults.volatileDomain(forName: UserDefaults.argumentDomain)["AppleLanguages"]).first {
            return apply(Code(tag: argument) ?? .en)
        }
        let system = Self.languages(Bundle.main.bundleIdentifier.flatMap { defaults.persistentDomain(forName: $0) }?["AppleLanguages"]).first
        let written = defaults.string(forKey: Self.writtenKey)
        let code = Self.resolve(choice: defaults.string(forKey: Self.choiceKey), system: system, written: written)
        store(code, defaults)
        apply(code)
    }

    /// English, unless the person chose something in the app or, later than that, in the iOS Settings.
    static func resolve(choice: String?, system: String?, written: String?) -> Code {
        if let system, system != written, let changed = Code(tag: system) { return changed }
        return choice.flatMap(Code.init(rawValue:)) ?? .en
    }

    /// The person picks a language.
    public func choose(_ code: Code, defaults: UserDefaults = .standard) {
        apply(code)
        store(code, defaults)
    }

    private func store(_ code: Code, _ defaults: UserDefaults) {
        let rest = Self.deviceLanguages.filter { Code(tag: $0) != code }
        defaults.set(code.rawValue, forKey: Self.choiceKey)
        defaults.set(code.rawValue, forKey: Self.writtenKey)
        defaults.set([code.rawValue] + rest, forKey: "AppleLanguages")
    }

    private func apply(_ code: Code) {
        withMutation(keyPath: \.current) {
            lock.lock(); defer { lock.unlock() }
            stored = Self.state(code)
        }
    }

    private static func state(_ code: Code) -> State {
        // The English texts are the keys themselves: en.lproj has no table for them and returns the key. (Outside the app –
        // package tests – there is no en.lproj; the bundle of this class has no table either.)
        let folder = Bundle.main.path(forResource: code.rawValue, ofType: "lproj").flatMap(Bundle.init(path:))
        let bundle = folder ?? (code == .en ? Bundle(for: AppLanguage.self) : .main)
        // Not `Locale.current`: reading it here would fix the language of iOS texts before it is written.
        let region = UserDefaults.standard.string(forKey: "AppleLocale").flatMap { Locale(identifier: $0).region?.identifier } ?? (code == .de ? "DE" : "US")
        return State(code: code, bundle: bundle, locale: Locale(identifier: "\(code.rawValue)_\(region)"))
    }

    // MARK: Speaking

    /// Dictation and reading aloud. English is also the default for people whose iPhone speaks another language,
    /// so it follows the iPhone; German was chosen on purpose.
    public static var spoken: String {
        let device = deviceLanguages.first ?? "en-US"
        return current == .de && Code(tag: device) != .de ? "de-DE" : device
    }

    /// The languages of the iPhone, without the choice made for this app.
    static var deviceLanguages: [String] {
        let all = languages(CFPreferencesCopyValue("AppleLanguages" as CFString, kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost))
        return all.isEmpty ? Locale.preferredLanguages : all
    }

    private static func languages(_ value: Any?) -> [String] { value as? [String] ?? [] }
}

/// Replaces Foundation's initialiser inside this module: every text follows the language chosen in the app.
extension String {
    init(localized key: String.LocalizationValue) {
        self.init(localized: key, table: nil, bundle: AppLanguage.bundle, locale: AppLanguage.locale, comment: nil)
    }
}
