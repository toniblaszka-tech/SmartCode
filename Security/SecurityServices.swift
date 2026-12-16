import Foundation
import LocalAuthentication
import SmartCodeKit

/// Face ID / Touch ID / passcode app lock.
@MainActor
enum BiometricLock {
    static var biometryName: String {
        let ctx = LAContext()
        _ = ctx.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        switch ctx.biometryType {
        case .faceID: return "Face ID"
        case .touchID: return "Touch ID"
        case .opticID: return "Optic ID"
        default: return String(localized: "Passcode")
        }
    }

    static func authenticate(reason: String) async -> Bool {
        let ctx = LAContext()
        var error: NSError?
        guard ctx.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else { return false }
        return (try? await ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)) ?? false
    }
}

/// Local audit log of security-relevant actions. Never contains tokens, keys or message content.
actor AuditLog {
    static let shared = AuditLog()
    struct Entry: Codable, Identifiable, Hashable {
        var id = UUID()
        var date: Date
        var action: String
        var detail: String
    }

    private var url: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("audit.jsonl")
    }

    func record(_ action: String, _ detail: String = "") {
        let entry = Entry(date: Date(), action: action, detail: Redactor.redact(detail))
        guard var line = try? JSONEncoder().encode(entry) else { return }
        line.append(0x0A)
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(line)
            try? handle.close()
        } else {
            try? line.write(to: url, options: [.atomic, .completeFileProtection])
        }
    }

    func entries(limit: Int = 500) -> [Entry] {
        guard let data = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return data.split(separator: "\n").suffix(limit).compactMap { try? JSONDecoder().decode(Entry.self, from: Data($0.utf8)) }.reversed()
    }

    func clear() { try? FileManager.default.removeItem(at: url) }
}

/// Removes anything that looks like a credential before text is logged.
enum Redactor {
    static let patterns = [
        #"sk-[A-Za-z0-9_\-]{8,}"#,            // OpenAI / Anthropic style keys
        #"(?i)bearer\s+[A-Za-z0-9\._\-]+"#,
        #"eyJ[A-Za-z0-9_\-]+\.[A-Za-z0-9_\-]+\.[A-Za-z0-9_\-]+"#, // JWTs
        #"(?i)(api[_-]?key|token|password|secret)\s*[:=]\s*\S+"#,
    ]

    static func redact(_ s: String) -> String {
        patterns.reduce(s) { result, p in
            result.replacingOccurrences(of: p, with: "[REDACTED]", options: .regularExpression)
        }
    }
}

/// Validates attachments before they are sent anywhere.
enum AttachmentValidator {
    static let maxImageBytes = 15 * 1024 * 1024
    static let maxFileBytes = 25 * 1024 * 1024
    static let textTypes = ["txt", "md", "markdown", "csv", "json", "swift", "py", "js", "ts", "html", "css", "xml",
                            "yaml", "yml", "log", "java", "kt", "c", "h", "cpp", "rs", "go", "rb", "php", "sh", "sql"]

    static func validateFile(name: String, data: Data) throws -> ContentPart {
        let ext = (name as NSString).pathExtension.lowercased()
        guard data.count <= maxFileBytes else { throw AIProviderError.invalidFile(String(localized: "\(name) is larger than 25 MB.")) }
        if ext == "pdf" {
            guard data.starts(with: Array("%PDF".utf8)) else { throw AIProviderError.invalidFile(String(localized: "\(name) is not a valid PDF.")) }
            return .file(name: name, data: data, mimeType: "application/pdf")
        }
        if textTypes.contains(ext) {
            guard String(data: data, encoding: .utf8) != nil else { throw AIProviderError.invalidFile(String(localized: "\(name) is not UTF-8 text.")) }
            return .file(name: name, data: data, mimeType: "text/plain")
        }
        throw AIProviderError.invalidFile(String(localized: "\(name): this file type is not supported. Use PDF or text files."))
    }

    static func validateImage(_ data: Data, mimeType: String) throws -> ContentPart {
        guard data.count <= maxImageBytes else { throw AIProviderError.invalidFile(String(localized: "The image is larger than 15 MB.")) }
        return .image(data: data, mimeType: mimeType)
    }
}
