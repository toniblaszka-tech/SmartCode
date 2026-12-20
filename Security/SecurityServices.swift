import Foundation
import UIKit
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
    /// Any file up to this size can be attached; formats a model can't read are analysed on the device.
    static let maxFileBytes = 200 * 1024 * 1024
    /// Text files up to this size are sent as they are; larger ones as a shortened report.
    static let maxInlineTextBytes = 400_000
    static let imageTypes: Set<String> = ["png", "jpg", "jpeg", "heic", "heif", "gif", "webp", "bmp", "tif", "tiff"]

    /// What an attachment becomes: the part sent to the model and a short description for the chip.
    struct Prepared: Sendable {
        let part: ContentPart
        let detail: String
        let symbol: String
    }

    /// Prepares any file: PDFs and images as they are, text of any extension inline, everything else
    /// (archives, apps, installers, executables, Office, 3D, media …) as a static analysis report.
    /// Nothing is ever executed.
    static func prepare(name: String, data: Data) throws -> Prepared {
        let ext = (name as NSString).pathExtension.lowercased()
        let size = FileInspector.formatBytes(data.count)
        guard data.count <= maxFileBytes else { throw AIProviderError.invalidFile(String(localized: "\(name) is larger than 200 MB.")) }
        if ext == "pdf" || data.starts(with: Array("%PDF".utf8)) {
            guard data.starts(with: Array("%PDF".utf8)) else { throw AIProviderError.invalidFile(String(localized: "\(name) is not a valid PDF.")) }
            return Prepared(part: .file(name: name, data: data, mimeType: "application/pdf"), detail: "\(size) · PDF", symbol: "doc.richtext")
        }
        if imageTypes.contains(ext), let image = UIImage(data: data),
           let jpeg = image.downscaled(maxDimension: 2048).jpegData(compressionQuality: 0.85) {
            return Prepared(part: try validateImage(jpeg, mimeType: "image/jpeg"), detail: "\(size) · " + String(localized: "Image"), symbol: "photo")
        }
        if data.count <= maxInlineTextBytes, FileInspector.isText(data) {
            return Prepared(part: .file(name: name, data: data, mimeType: "text/plain"), detail: "\(size) · " + String(localized: "Text"),
                            symbol: symbol(forExtension: ext, kind: "Text"))
        }
        let report = FileInspector.inspect(name: name, data: data)
        return Prepared(part: .file(name: name, data: Data(report.text.utf8), mimeType: "text/plain"),
                        detail: "\(size) · \(report.kind)", symbol: symbol(forExtension: ext, kind: report.kind))
    }

    /// A folder: its files are listed and the text files read, like a ZIP project.
    static func prepareFolder(name: String, files: [ZipArchive.Entry]) -> Prepared {
        let report = FileInspector.inspectFolder(name: name, files: files)
        return Prepared(part: .file(name: name + "/", data: Data(report.text.utf8), mimeType: "text/plain"),
                        detail: report.kind, symbol: "folder")
    }

    static func symbol(forExtension ext: String, kind: String) -> String {
        switch ext {
        case "zip", "rar", "7z", "tar", "gz", "tgz", "bz2", "xz": return "doc.zipper"
        case "exe", "msi", "dll", "app", "dmg", "deb", "rpm", "apk", "aab", "ipa", "jar": return "shippingbox"
        case "doc", "docx", "pages", "rtf": return "doc.text"
        case "xls", "xlsx", "numbers", "csv", "tsv": return "tablecells"
        case "ppt", "pptx", "key": return "rectangle.on.rectangle"
        case "blend", "obj", "fbx", "glb", "gltf", "stl", "usdz", "dae", "3mf": return "cube"
        case "mp3", "wav", "m4a", "aac", "flac", "ogg": return "waveform"
        case "mp4", "mov", "m4v", "avi", "mkv", "webm": return "film"
        default:
            return kind.hasPrefix("Text") ? "chevron.left.forwardslash.chevron.right" : "doc"
        }
    }

    /// Kept for callers that need a plain validation (project import).
    static func validateFile(name: String, data: Data) throws -> ContentPart {
        try prepare(name: name, data: data).part
    }

    static func validateImage(_ data: Data, mimeType: String) throws -> ContentPart {
        guard data.count <= maxImageBytes else { throw AIProviderError.invalidFile(String(localized: "The image is larger than 15 MB.")) }
        return .image(data: data, mimeType: mimeType)
    }
}
