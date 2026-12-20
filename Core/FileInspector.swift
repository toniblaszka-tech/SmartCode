import Foundation
import Compression
#if canImport(CryptoKit)
import CryptoKit
#endif

/// Static analysis of any file, on the device, without ever executing it. Produces a readable text report for the
/// AI (formats a model cannot read itself: archives, apps, installers, executables, Office files, 3D files …).
///
/// Safety: nothing is run; archives are listed from their central directory and only small text entries are
/// decompressed (size and ratio limits against ZIP bombs); entry paths are only displayed, never written.
public enum FileInspector {

    public struct Report: Sendable, Equatable {
        /// Short human label, e.g. "Windows executable (PE32+, x64, GUI)".
        public var kind: String
        /// The full report text for the model.
        public var text: String
    }

    /// Default size of a report (characters) – roughly 30k tokens.
    public static let defaultBudget = 120_000

    // MARK: Text detection

    /// Whether the data is readable text (valid UTF-8 without NUL bytes) – whatever the file extension.
    public static func isText(_ data: Data) -> Bool {
        if data.isEmpty { return true }
        if data.prefix(1_000_000).contains(0) { return false }
        return String(data: data, encoding: .utf8) != nil
    }

    // MARK: Entry point

    public static func inspect(name: String, data: Data, budget: Int = defaultBudget) -> Report {
        let ext = (name as NSString).pathExtension.lowercased()
        let header = headerLines(name: name, data: data)
        let (kind, body) = analyse(name: name, ext: ext, data: data, budget: max(2_000, budget - header.count - 400))
        var text = "SmartCode static file analysis – the file was NOT executed or opened by any program.\n"
        text += header + "Type: \(kind)\n\n" + body
        if text.count > budget { text = String(text.prefix(budget)) + "\n… (report shortened)" }
        return Report(kind: kind, text: text)
    }

    /// A folder picked in the Files app: analysed like a ZIP project (structure, project type, text contents).
    public static func inspectFolder(name: String, files: [ZipArchive.Entry], budget: Int = defaultBudget) -> Report {
        let archive = ZipArchive.make(files)
        let inner = zipReport(name: name, ext: "zip", data: archive, budget: max(2_000, budget - 600)).1
        let total = files.reduce(0) { $0 + $1.data.count }
        var text = "SmartCode analysis of a folder – nothing was executed.\nFolder: \(name)/\n"
        text += "Files: \(files.count), \(formatBytes(total))\n" + inner
        if text.count > budget { text = String(text.prefix(budget)) + "\n… (report shortened)" }
        return Report(kind: "Folder (\(files.count) files)", text: text)
    }

    static func headerLines(name: String, data: Data) -> String {
        var s = "File: \(name)\nSize: \(formatBytes(data.count)) (\(data.count) bytes)\n"
        if let hash = sha256(data) { s += "SHA-256: \(hash)\n" }
        return s
    }

    static func analyse(name: String, ext: String, data: Data, budget: Int) -> (String, String) {
        let b = [UInt8](data.prefix(4_096))
        func starts(_ magic: [UInt8], at offset: Int = 0) -> Bool {
            b.count >= offset + magic.count && Array(b[offset..<(offset + magic.count)]) == magic
        }
        if starts([0x50, 0x4B, 0x03, 0x04]) || starts([0x50, 0x4B, 0x05, 0x06]) {
            return zipReport(name: name, ext: ext, data: data, budget: budget)
        }
        if starts([0x4D, 0x5A]) { return peReport(data, ext: ext) }
        if starts([0x7F, 0x45, 0x4C, 0x46]) { return elfReport(b) }
        if starts([0xCF, 0xFA, 0xED, 0xFE]) || starts([0xCE, 0xFA, 0xED, 0xFE]) || starts([0xFE, 0xED, 0xFA, 0xCF])
            || starts([0xFE, 0xED, 0xFA, 0xCE]) {
            return machOReport(b)
        }
        if starts([0xCA, 0xFE, 0xBA, 0xBE]) {
            // Universal Mach-O and Java class files share the magic; class files have a small "number of archs".
            let count = b.count >= 8 ? Int(b[4]) << 24 | Int(b[5]) << 16 | Int(b[6]) << 8 | Int(b[7]) : 0
            if ext == "class" || count > 40 { return ("Java class file", "Compiled Java bytecode (class file version \(count & 0xFFFF)).\n") }
            return machOReport(b)
        }
        if starts([0x1F, 0x8B]) { return gzipReport(name: name, data: data, budget: budget) }
        if b.count > 262, starts(Array("ustar".utf8), at: 257) { return ("TAR archive", tarListing(data, budget: budget)) }
        if starts(Array("Rar!".utf8)) { return ("RAR archive", "RAR archives can't be unpacked on the device. Listing their content needs the server (not available yet).\n") }
        if starts([0x37, 0x7A, 0xBC, 0xAF, 0x27, 0x1C]) { return ("7-Zip archive", "7z archives can't be unpacked on the device. Listing their content needs the server (not available yet).\n") }
        if starts(Array("!<arch>\n".utf8)) { return arReport(data, ext: ext) }
        if starts([0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1]) {
            let label = ["msi": "Windows Installer package (MSI)", "doc": "Word 97–2003 document", "xls": "Excel 97–2003 workbook",
                         "ppt": "PowerPoint 97–2003 presentation", "msg": "Outlook message"][ext] ?? "OLE compound file"
            return (label, "Microsoft compound file (OLE/CFB). Structured content is not extracted on the device.\n" + stringsSample(data))
        }
        if data.count > 512, isDMG(data) { return ("macOS disk image (DMG)", "Apple disk image (UDIF). Its content can't be mounted on the device.\n") }
        if starts(Array("glTF".utf8)) { return glbReport(data) }
        if starts(Array("Kaydara FBX Binary".utf8)) {
            let version = data.count >= 27 ? Int(b[23]) | Int(b[24]) << 8 | Int(b[25]) << 16 | Int(b[26]) << 24 : 0
            return ("FBX 3D model (binary)", "Autodesk FBX binary, version \(version).\n")
        }
        if starts(Array("BLENDER".utf8)), b.count >= 12 {
            let pointer = b[7] == UInt8(ascii: "-") ? "64-bit" : "32-bit"
            let endian = b[8] == UInt8(ascii: "v") ? "little-endian" : "big-endian"
            let version = String(decoding: b[9..<12], as: UTF8.self)
            return ("Blender file (.blend)", "Blender scene, saved with Blender \(version.prefix(1)).\(version.dropFirst()) (\(pointer), \(endian)).\n")
        }
        if ext == "stl", data.count >= 84, !isText(data.prefix(84)) {
            let triangles = Int(b[80]) | Int(b[81]) << 8 | Int(b[82]) << 16 | Int(b[83]) << 24
            let ok = 84 + triangles * 50 == data.count
            return ("STL 3D model (binary)", "\(triangles) triangles\(ok ? "" : " (size does not match the triangle count)").\n")
        }
        if let media = mediaKind(b, ext: ext) { return (media, "Media file. Content analysis (transcription, frames) is not done on the device.\n") }
        if isText(data) {
            let text = String(decoding: data, as: UTF8.self)
            return ("Text (\(ext.isEmpty ? "no extension" : ext))", clip(text, budget))
        }
        return ("Unknown binary format", "Magic bytes: \(hex(b.prefix(16)))\n" + stringsSample(data))
    }

    // MARK: ZIP family (ZIP, IPA, APK, AAB, JAR, DOCX, XLSX, PPTX, USDZ …)

    static func zipReport(name: String, ext: String, data: Data, budget: Int) -> (String, String) {
        let entries: [ZipReader.Listing]
        do { entries = try ZipReader.list(data) } catch {
            return ("ZIP archive (unreadable)", "The archive could not be read: \(error.localizedDescription)\n")
        }
        let files = entries.filter { !$0.isDirectory }
        let paths = Set(files.map(\.path))
        func has(_ p: String) -> Bool { paths.contains(p) }
        var out = ""
        var kind = "ZIP archive"
        let total = files.reduce(0) { $0 + $1.size }
        let unsafe = files.filter { FileExtractor.sanitize($0.path) == nil }
        if files.contains(where: \.encrypted) { out += "⚠︎ Some entries are password-protected and can't be read.\n" }
        if !unsafe.isEmpty {
            out += "⚠︎ \(unsafe.count) entries have unsafe paths (absolute or \"..\" – path traversal). They are never written anywhere: "
                + unsafe.prefix(5).map(\.path).joined(separator: ", ") + "\n"
        }
        if total > 0, data.count > 0, total / max(1, data.count) > 100 {
            out += "⚠︎ Very high compression ratio (\(total / max(1, data.count)):1) – possible ZIP bomb; only small entries are read.\n"
        }

        if ext == "ipa" || files.contains(where: { $0.path.hasPrefix("Payload/") && $0.path.contains(".app/") }) {
            kind = "iOS app (IPA)"
            out += ipaDetails(data, files: files)
        } else if has("AndroidManifest.xml") && files.contains(where: { $0.path.hasSuffix(".dex") }) {
            kind = "Android app (APK)"
            out += androidDetails(files)
        } else if has("BundleConfig.pb") || files.contains(where: { $0.path.hasPrefix("base/manifest/") }) {
            kind = "Android App Bundle (AAB)"
            out += androidDetails(files)
        } else if has("word/document.xml") {
            kind = "Word document (DOCX)"
            out += officeText(data, files: files, parts: ["word/document.xml"], budget: budget)
        } else if has("xl/workbook.xml") {
            kind = "Excel workbook (XLSX)"
            out += xlsxDetails(data, files: files, budget: budget)
        } else if has("ppt/presentation.xml") {
            kind = "PowerPoint presentation (PPTX)"
            let slides = files.map(\.path).filter { $0.hasPrefix("ppt/slides/slide") && $0.hasSuffix(".xml") }
                .sorted { slideNumber($0) < slideNumber($1) }
            out += officeText(data, files: files, parts: slides, budget: budget, labelEach: "Slide")
        } else if ext == "usdz" {
            kind = "USDZ 3D scene"
        } else if ext == "jar" || ext == "war" || has("META-INF/MANIFEST.MF") && files.contains(where: { $0.path.hasSuffix(".class") }) {
            kind = "Java archive (JAR)"
            out += jarDetails(data, files: files)
        } else if ext == "epub" {
            kind = "E-book (EPUB)"
        }

        out += "\nEntries: \(files.count) files, \(formatBytes(total)) uncompressed.\n"
        if let project = projectType(paths) { out += "Project type: \(project)\n" }
        out += "\nStructure:\n" + tree(files.map(\.path), maxLines: 250)
        // Source and text files (manifests and READMEs first), within the budget.
        if !["Word document (DOCX)", "Excel workbook (XLSX)", "PowerPoint presentation (PPTX)"].contains(kind) {
            out += textContents(data, files: files, budget: budget - out.count)
        }
        return (kind, out)
    }

    static func ipaDetails(_ data: Data, files: [ZipReader.Listing]) -> String {
        var out = ""
        guard let plistEntry = files.first(where: {
            let parts = $0.path.split(separator: "/")
            return parts.count == 3 && parts[0] == "Payload" && parts[1].hasSuffix(".app") && parts[2] == "Info.plist"
        }) else { return "No Payload/<App>.app/Info.plist found.\n" }
        let app = plistEntry.path.split(separator: "/")[1]
        out += "App bundle: \(app)\n"
        if let raw = try? ZipReader.extract(data, plistEntry, maxBytes: 2_000_000),
           let plist = try? PropertyListSerialization.propertyList(from: raw, format: nil) as? [String: Any] {
            let keys = ["CFBundleDisplayName", "CFBundleName", "CFBundleIdentifier", "CFBundleShortVersionString", "CFBundleVersion",
                        "MinimumOSVersion", "CFBundleExecutable", "DTPlatformName", "DTSDKName", "DTXcode", "UIDeviceFamily",
                        "UIRequiredDeviceCapabilities", "UIBackgroundModes", "NSExtension"]
            for key in keys {
                if let value = plist[key] { out += "\(key): \(describe(value))\n" }
            }
            let usage = plist.keys.filter { $0.hasPrefix("NS") && $0.hasSuffix("UsageDescription") }.sorted()
            if !usage.isEmpty {
                out += "Privacy permissions requested:\n" + usage.map { "- \($0): \(describe(plist[$0] ?? ""))" }.joined(separator: "\n") + "\n"
            }
            if let schemes = plist["CFBundleURLTypes"] { out += "URL schemes: \(describe(schemes))\n" }
        }
        let prefix = "Payload/\(app)/"
        let frameworks = Set(files.compactMap { f -> String? in
            guard f.path.hasPrefix(prefix + "Frameworks/") else { return nil }
            return f.path.dropFirst((prefix + "Frameworks/").count).split(separator: "/").first.map(String.init)
        }).sorted()
        if !frameworks.isEmpty { out += "Embedded frameworks (\(frameworks.count)): \(frameworks.joined(separator: ", "))\n" }
        let plugins = Set(files.compactMap { f -> String? in
            guard f.path.hasPrefix(prefix + "PlugIns/") else { return nil }
            return f.path.dropFirst((prefix + "PlugIns/").count).split(separator: "/").first.map(String.init)
        }).sorted()
        if !plugins.isEmpty { out += "App extensions: \(plugins.joined(separator: ", "))\n" }
        out += files.contains(where: { $0.path == prefix + "embedded.mobileprovision" })
            ? "Signed with a provisioning profile (embedded.mobileprovision).\n"
            : "No provisioning profile (unsigned IPA – SideStore/AltStore sign it on install).\n"
        if let profile = files.first(where: { $0.path == prefix + "embedded.mobileprovision" }),
           let raw = try? ZipReader.extract(data, profile, maxBytes: 1_000_000),
           let xmlStart = raw.range(of: Data("<?xml".utf8)), let xmlEnd = raw.range(of: Data("</plist>".utf8)),
           xmlStart.lowerBound < xmlEnd.upperBound,
           let plist = try? PropertyListSerialization.propertyList(from: raw.subdata(in: xmlStart.lowerBound..<xmlEnd.upperBound), format: nil) as? [String: Any] {
            for key in ["Name", "TeamName", "ExpirationDate"] {
                if let v = plist[key] { out += "Profile \(key): \(describe(v))\n" }
            }
            if let ent = plist["Entitlements"] as? [String: Any] {
                out += "Entitlements: \(ent.keys.sorted().joined(separator: ", "))\n"
            }
        }
        return out
    }

    static func androidDetails(_ files: [ZipReader.Listing]) -> String {
        var out = ""
        let dex = files.filter { $0.path.hasSuffix(".dex") }
        out += "DEX files (compiled code): \(dex.count)\n"
        let abis = Set(files.compactMap { f -> String? in
            let parts = f.path.split(separator: "/")
            if parts.count >= 3, parts[0] == "lib" { return String(parts[1]) }
            if parts.count >= 4, parts[1] == "lib" { return String(parts[2]) }
            return nil
        }).sorted()
        out += abis.isEmpty ? "No native libraries (pure Java/Kotlin).\n" : "Native libraries for: \(abis.joined(separator: ", "))\n"
        let natives = Set(files.filter { $0.path.hasSuffix(".so") }.map { ($0.path as NSString).lastPathComponent }).sorted()
        if !natives.isEmpty { out += "Native libraries: \(natives.prefix(40).joined(separator: ", "))\n" }
        if files.contains(where: { $0.path.contains("libflutter.so") }) { out += "Framework: Flutter\n" }
        if files.contains(where: { $0.path.contains("libreactnativejni.so") || $0.path.contains("index.android.bundle") }) { out += "Framework: React Native\n" }
        if files.contains(where: { $0.path.contains("libunity.so") }) { out += "Engine: Unity\n" }
        if files.contains(where: { $0.path.hasPrefix("META-INF/") && ($0.path.hasSuffix(".RSA") || $0.path.hasSuffix(".EC") || $0.path.hasSuffix(".DSA")) }) {
            out += "Signed (v1 JAR signature present).\n"
        }
        out += "AndroidManifest.xml is in Android's binary XML format; package name and permissions need a server-side decoder.\n"
        return out
    }

    static func jarDetails(_ data: Data, files: [ZipReader.Listing]) -> String {
        var out = ""
        out += "Class files: \(files.filter { $0.path.hasSuffix(".class") }.count)\n"
        for name in ["META-INF/MANIFEST.MF", "plugin.yml", "paper-plugin.yml", "bungee.yml", "fabric.mod.json", "META-INF/mods.toml", "mcmod.info"] {
            if let e = files.first(where: { $0.path == name }), let raw = try? ZipReader.extract(data, e, maxBytes: 200_000) {
                if name != "META-INF/MANIFEST.MF" { out += "Minecraft mod/plugin descriptor found.\n" }
                out += "\n--- \(name) ---\n" + clip(String(decoding: raw, as: UTF8.self), 6_000) + "\n"
            }
        }
        return out
    }

    static func xlsxDetails(_ data: Data, files: [ZipReader.Listing], budget: Int) -> String {
        var out = ""
        if let wb = files.first(where: { $0.path == "xl/workbook.xml" }), let raw = try? ZipReader.extract(data, wb, maxBytes: 4_000_000) {
            let xml = String(decoding: raw, as: UTF8.self)
            let names = matches(#"<sheet[^>]*name="([^"]*)""#, in: xml)
            if !names.isEmpty { out += "Sheets: \(names.map(xmlUnescape).joined(separator: ", "))\n" }
        }
        let shared: [String]
        if let ss = files.first(where: { $0.path == "xl/sharedStrings.xml" }), let raw = try? ZipReader.extract(data, ss, maxBytes: 16_000_000) {
            shared = sharedStrings(String(decoding: raw, as: UTF8.self))
        } else { shared = [] }
        let sheets = files.map(\.path).filter { $0.hasPrefix("xl/worksheets/sheet") && $0.hasSuffix(".xml") }.sorted { slideNumber($0) < slideNumber($1) }
        var remaining = budget - out.count
        for path in sheets {
            guard remaining > 500, let e = files.first(where: { $0.path == path }),
                  let raw = try? ZipReader.extract(data, e, maxBytes: 24_000_000) else { continue }
            let rows = sheetRows(String(decoding: raw, as: UTF8.self), shared: shared)
            let csv = rows.map { $0.joined(separator: "\t") }.joined(separator: "\n")
            let block = "\n--- \(path) (\(rows.count) rows, tab-separated) ---\n" + clip(csv, remaining - 200) + "\n"
            out += block
            remaining -= block.count
        }
        return out
    }

    static func officeText(_ data: Data, files: [ZipReader.Listing], parts: [String], budget: Int, labelEach: String? = nil) -> String {
        var out = ""
        var remaining = budget
        for (index, path) in parts.enumerated() {
            guard remaining > 200, let e = files.first(where: { $0.path == path }),
                  let raw = try? ZipReader.extract(data, e, maxBytes: 24_000_000) else { continue }
            let text = xmlText(String(decoding: raw, as: UTF8.self))
            let block = (labelEach.map { "\n--- \($0) \(index + 1) ---\n" } ?? "\nText content:\n") + clip(text, remaining - 100) + "\n"
            out += block
            remaining -= block.count
        }
        return out
    }

    /// Readable text from Office XML: paragraph/row ends become line breaks, tags are removed.
    static func xmlText(_ xml: String) -> String {
        var s = xml
        for tag in ["</w:p>", "</a:p>", "<w:br/>", "<w:tab/>", "</w:tr>"] {
            s = s.replacingOccurrences(of: tag, with: tag == "<w:tab/>" ? "\t" : "\n")
        }
        s = s.replacingOccurrences(of: "</w:tc>", with: "\t")
        s = s.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
        s = xmlUnescape(s)
        s = s.replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func sharedStrings(_ xml: String) -> [String] {
        xml.components(separatedBy: "<si>").dropFirst().map { item in
            let end = item.range(of: "</si>").map { String(item[..<$0.lowerBound]) } ?? item
            return xmlUnescape(matches(#"<t[^>]*>([^<]*)</t>"#, in: end).joined())
        }
    }

    static func sheetRows(_ xml: String, shared: [String], maxRows: Int = 5_000) -> [[String]] {
        var rows: [[String]] = []
        for rowChunk in xml.components(separatedBy: "<row").dropFirst().prefix(maxRows) {
            var cells: [String] = []
            for cell in rowChunk.components(separatedBy: "<c ").dropFirst() {
                let isShared = cell.range(of: #"^[^>]*t="s""#, options: .regularExpression) != nil
                let isInline = cell.range(of: #"^[^>]*t="inlineStr""#, options: .regularExpression) != nil
                if isInline {
                    cells.append(xmlUnescape(matches(#"<t[^>]*>([^<]*)</t>"#, in: cell).joined()))
                } else if let v = matches(#"<v>([^<]*)</v>"#, in: cell).first {
                    if isShared, let i = Int(v), i >= 0, i < shared.count { cells.append(shared[i]) } else { cells.append(xmlUnescape(v)) }
                } else {
                    cells.append("")
                }
            }
            rows.append(cells)
        }
        return rows
    }

    static func xmlUnescape(_ s: String) -> String {
        s.replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&amp;", with: "&")
    }

    static func slideNumber(_ path: String) -> Int {
        Int(path.filter(\.isNumber)) ?? 0
    }

    /// Recognises common project layouts from file names.
    public static func projectType(_ paths: Set<String>) -> String? {
        let names = Set(paths.map { ($0 as NSString).lastPathComponent })
        var types: [String] = []
        if names.contains("Package.swift") { types.append("Swift package") }
        if paths.contains(where: { $0.contains(".xcodeproj/") }) || names.contains("project.yml") { types.append("Xcode project") }
        if names.contains("package.json") { types.append("Node.js / JavaScript") }
        if names.contains("tsconfig.json") { types.append("TypeScript") }
        if names.contains("Cargo.toml") { types.append("Rust (Cargo)") }
        if names.contains("go.mod") { types.append("Go module") }
        if names.contains("pyproject.toml") || names.contains("requirements.txt") || names.contains("setup.py") { types.append("Python") }
        if names.contains("pom.xml") { types.append("Java (Maven)") }
        if names.contains("build.gradle") || names.contains("build.gradle.kts") { types.append("Gradle (Java/Kotlin/Android)") }
        if paths.contains(where: { $0.hasSuffix(".csproj") || $0.hasSuffix(".sln") }) { types.append(".NET (C#)") }
        if names.contains("CMakeLists.txt") || names.contains("Makefile") { types.append("C/C++ (CMake/Make)") }
        if names.contains("pubspec.yaml") { types.append("Flutter/Dart") }
        if names.contains("Dockerfile") || names.contains("docker-compose.yml") || names.contains("compose.yaml") { types.append("Docker") }
        if names.contains("index.html") && !names.contains("package.json") { types.append("Static website") }
        return types.isEmpty ? nil : types.joined(separator: ", ")
    }

    /// Contents of text entries: manifests and READMEs first, then source files – small entries only.
    static func textContents(_ data: Data, files: [ZipReader.Listing], budget: Int) -> String {
        guard budget > 1_000 else { return "" }
        let important: Set<String> = ["package.json", "Package.swift", "Cargo.toml", "go.mod", "pyproject.toml", "requirements.txt",
                                      "pom.xml", "build.gradle", "build.gradle.kts", "CMakeLists.txt", "Dockerfile", "project.yml",
                                      "pubspec.yaml", "tsconfig.json", "Makefile", "setup.py", "plugin.yml", "AndroidManifest.xml"]
        let binaryExt: Set<String> = ["png", "jpg", "jpeg", "gif", "webp", "heic", "ico", "icns", "pdf", "zip", "jar", "class", "dex", "so",
                                      "dylib", "a", "o", "exe", "dll", "bin", "car", "nib", "mp3", "mp4", "mov", "wav", "ttf", "otf", "woff",
                                      "woff2", "glb", "fbx", "blend", "usdz", "db", "sqlite", "mobileprovision", "arsc", "lock"]
        let candidates = files.filter { f in
            let ext = (f.path as NSString).pathExtension.lowercased()
            return !f.encrypted && f.size > 0 && f.size <= 400_000 && !binaryExt.contains(ext) && !ZipReader.isIgnored(f.path)
                && FileExtractor.sanitize(f.path) != nil
        }
        func rank(_ f: ZipReader.Listing) -> (Int, Int, String) {
            let name = (f.path as NSString).lastPathComponent
            if important.contains(name) { return (0, f.path.count, f.path) }
            if name.lowercased().hasPrefix("readme") { return (1, f.path.count, f.path) }
            return (2, f.path.split(separator: "/").count, f.path)
        }
        let ordered = candidates.sorted { rank($0) < rank($1) }
        var out = "\nFile contents (text files, most important first):\n"
        var remaining = budget - out.count
        var shown = 0
        var extracted = 0
        for f in ordered {
            guard remaining > 300, extracted < 8_000_000 else { break }
            guard let raw = try? ZipReader.extract(data, f, maxBytes: 400_000) else { continue }
            extracted += raw.count
            guard isText(raw) else { continue }
            let text = String(decoding: raw, as: UTF8.self)
            let block = "\n--- \(f.path) ---\n" + clip(text, min(remaining - 80, 40_000)) + "\n"
            out += block
            remaining -= block.count
            shown += 1
        }
        if shown < ordered.count { out += "\n(\(ordered.count - shown) further text files not shown – ask for a specific file.)\n" }
        return shown == 0 ? "" : out
    }

    // MARK: Windows PE (EXE, DLL, installers)

    static func peReport(_ data: Data, ext: String) -> (String, String) {
        let bytes = [UInt8](data.prefix(8 * 1024 * 1024))
        func u16(_ o: Int) -> Int? { o >= 0 && o + 2 <= bytes.count ? Int(bytes[o]) | Int(bytes[o + 1]) << 8 : nil }
        func u32(_ o: Int) -> Int? {
            o >= 0 && o + 4 <= bytes.count ? Int(bytes[o]) | Int(bytes[o + 1]) << 8 | Int(bytes[o + 2]) << 16 | Int(bytes[o + 3]) << 24 : nil
        }
        guard let peOffset = u32(0x3C), let sig = u32(peOffset), sig == 0x0000_4550 else {
            return ("DOS executable (MZ)", "MZ header without a Windows PE header (old DOS program or damaged file).\n")
        }
        let coff = peOffset + 4
        let machine = u16(coff) ?? 0
        let sectionCount = u16(coff + 2) ?? 0
        let timestamp = u32(coff + 4) ?? 0
        let optionalSize = u16(coff + 16) ?? 0
        let characteristics = u16(coff + 18) ?? 0
        let opt = coff + 20
        let magic = u16(opt) ?? 0
        let is64 = magic == 0x20B
        let subsystem = u16(opt + 68) ?? 0
        let dirBase = opt + (is64 ? 112 : 96)
        let isDLL = characteristics & 0x2000 != 0
        let arch: String = [0x14C: "x86 (32-bit)", 0x8664: "x64", 0xAA64: "ARM64", 0x1C4: "ARM (32-bit)"][machine] ?? String(format: "0x%04X", machine)
        let sub: String = [1: "native/driver", 2: "GUI (Windows app with window)", 3: "console", 9: "Windows CE", 10: "EFI application",
                           14: "Xbox"][subsystem] ?? "subsystem \(subsystem)"
        var out = "Format: \(is64 ? "PE32+" : "PE32") · Architecture: \(arch) · \(isDLL ? "DLL (library)" : "Executable") · \(sub)\n"
        if timestamp > 0 {
            let date = Date(timeIntervalSince1970: TimeInterval(timestamp))
            out += "Link timestamp: \(ISO8601DateFormatter().string(from: date)) (can be faked or zeroed by reproducible builds)\n"
        }
        // Sections (name, virtual address, raw pointer) for RVA → file offset.
        var sections: [(name: String, va: Int, vsize: Int, raw: Int, rawSize: Int)] = []
        var s = opt + optionalSize
        for _ in 0..<min(sectionCount, 96) {
            guard s + 40 <= bytes.count else { break }
            let name = String(decoding: bytes[s..<(s + 8)].prefix { $0 != 0 }, as: UTF8.self)
            sections.append((name, u32(s + 12) ?? 0, u32(s + 8) ?? 0, u32(s + 20) ?? 0, u32(s + 16) ?? 0))
            s += 40
        }
        if !sections.isEmpty { out += "Sections: \(sections.map(\.name).joined(separator: ", "))\n" }
        func offset(_ rva: Int) -> Int? {
            for sec in sections where rva >= sec.va && rva < sec.va + max(sec.vsize, sec.rawSize) { return rva - sec.va + sec.raw }
            return nil
        }
        func cString(_ o: Int) -> String? {
            guard o >= 0, o < bytes.count else { return nil }
            let end = bytes[o...].prefix(260).firstIndex(of: 0) ?? min(bytes.count, o + 260)
            return String(decoding: bytes[o..<end], as: UTF8.self)
        }
        // .NET: CLR runtime header (data directory 14).
        if let clr = u32(dirBase + 14 * 8), clr != 0 { out += "Runtime: .NET (managed code, C#/VB.NET/F#)\n" }
        // Imported DLLs (data directory 1).
        if let importRVA = u32(dirBase + 8), importRVA != 0, var d = offset(importRVA) {
            var dlls: [String] = []
            for _ in 0..<512 {
                guard let nameRVA = u32(d + 12), nameRVA != 0, let o = offset(nameRVA), let name = cString(o) else { break }
                dlls.append(name)
                d += 20
            }
            if !dlls.isEmpty { out += "Imported DLLs (\(dlls.count)): \(dlls.prefix(60).joined(separator: ", "))\n" }
        }
        // Version resource strings (UTF-16LE key/value pairs).
        let versionKeys = ["CompanyName", "FileDescription", "ProductName", "FileVersion", "ProductVersion", "OriginalFilename", "LegalCopyright"]
        let info = versionKeys.compactMap { key -> String? in versionValue(key, in: data).map { "\(key): \($0)" } }
        if !info.isEmpty { out += "Version information:\n" + info.joined(separator: "\n") + "\n" }
        // Recognisable packers, installers and toolchains.
        let tech = detectToolchain(data)
        if !tech.isEmpty { out += "Recognised: \(tech.joined(separator: ", "))\n" }
        if data.count > 0, let overlay = peOverlay(sections: sections.map { ($0.raw, $0.rawSize) }, size: data.count), overlay > 4_096 {
            out += "Appended data after the last section: \(formatBytes(overlay)) (typical for installers and self-extracting archives).\n"
        }
        out += "Signature: \(u32(dirBase + 4 * 8).map { $0 != 0 ? "Authenticode signature present (not verified on the device)" : "not signed" } ?? "unknown")\n"
        out += "\nNote: Windows programs can't run on iPhone. This is a static analysis only.\n"
        out += stringsSample(data, limit: 40)
        let label = "Windows \(isDLL ? "library (DLL)" : ext == "msi" ? "installer" : "executable") (\(is64 ? "PE32+" : "PE32"), \(arch), \(isDLL ? "DLL" : subsystem == 2 ? "GUI" : subsystem == 3 ? "console" : sub))"
        return (label, out)
    }

    static func peOverlay(sections: [(Int, Int)], size: Int) -> Int? {
        guard let end = sections.map({ $0.0 + $0.1 }).max(), end > 0, end < size else { return nil }
        return size - end
    }

    static func versionValue(_ key: String, in data: Data) -> String? {
        var pattern = Data()
        for u in key.utf16 { pattern.append(UInt8(u & 0xFF)); pattern.append(UInt8(u >> 8)) }
        pattern.append(contentsOf: [0, 0])
        guard let range = data.range(of: pattern) else { return nil }
        var i = range.upperBound
        // Padding to the next 32-bit boundary (zero bytes).
        while i < data.endIndex, i < range.upperBound + 4, data[i] == 0 { i += 1 }
        if (i - data.startIndex) % 2 != 0 { i -= 1 }
        var units: [UInt16] = []
        while i + 1 < data.endIndex, units.count < 200 {
            let unit = UInt16(data[i]) | UInt16(data[i + 1]) << 8
            if unit == 0 { break }
            units.append(unit)
            i += 2
        }
        let value = String(decoding: units, as: UTF16.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty || value.unicodeScalars.contains(where: { $0.value < 0x20 }) ? nil : value
    }

    static func detectToolchain(_ data: Data) -> [String] {
        let head = data.prefix(12 * 1024 * 1024)
        let tail = data.suffix(4 * 1024 * 1024)
        func has(_ s: String) -> Bool { head.range(of: Data(s.utf8)) != nil || tail.range(of: Data(s.utf8)) != nil }
        var found: [String] = []
        if has("Nullsoft") || has("NSIS Error") { found.append("NSIS installer") }
        if has("Inno Setup") { found.append("Inno Setup installer") }
        if has("InstallShield") { found.append("InstallShield installer") }
        if has("MEI\u{0C}\u{0B}\u{0A}\u{0B}\u{0E}") || has("pyi-runtime-tmpdir") || has("PyInstaller") { found.append("PyInstaller (Python)") }
        if has("Go build ID") || has("runtime.gopanic") { found.append("Go") }
        if has("rust_panic") || has("/rustc/") { found.append("Rust") }
        if has("electron.asar") || has("Electron Framework") { found.append("Electron") }
        if has("UPX!") { found.append("UPX-packed") }
        if has("Qt5Core") || has("Qt6Core") { found.append("Qt") }
        if has("tauri") { found.append("Tauri") }
        return found
    }

    // MARK: ELF / Mach-O

    static func elfReport(_ b: [UInt8]) -> (String, String) {
        guard b.count >= 20 else { return ("ELF binary", "Truncated ELF header.\n") }
        let is64 = b[4] == 2
        let little = b[5] == 1
        let type = little ? Int(b[16]) | Int(b[17]) << 8 : Int(b[17]) | Int(b[16]) << 8
        let machine = little ? Int(b[18]) | Int(b[19]) << 8 : Int(b[19]) | Int(b[18]) << 8
        let arch = [0x03: "x86", 0x3E: "x86-64", 0xB7: "ARM64 (aarch64)", 0x28: "ARM (32-bit)", 0xF3: "RISC-V", 0x08: "MIPS"][machine] ?? "machine \(machine)"
        let kind = [1: "relocatable object", 2: "executable", 3: "shared object / PIE executable", 4: "core dump"][type] ?? "type \(type)"
        let label = "Linux/Unix ELF \(kind) (\(is64 ? "64" : "32")-bit, \(arch))"
        return (label, "\(label), \(little ? "little" : "big")-endian. Linux programs can't run on iPhone.\n")
    }

    static func machOReport(_ b: [UInt8]) -> (String, String) {
        guard b.count >= 8 else { return ("Mach-O binary", "") }
        if b[0] == 0xCA {
            let count = Int(b[4]) << 24 | Int(b[5]) << 16 | Int(b[6]) << 8 | Int(b[7])
            return ("Apple universal binary (\(count) architectures)", "Fat Mach-O for macOS/iOS with \(count) architectures.\n")
        }
        let little = b[0] == 0xCF || b[0] == 0xCE
        let cpu = little ? Int(b[4]) | Int(b[5]) << 8 | Int(b[6]) << 16 | Int(b[7]) << 24
                         : Int(b[4]) << 24 | Int(b[5]) << 16 | Int(b[6]) << 8 | Int(b[7])
        let arch = [0x0100_000C: "ARM64", 0x0100_0007: "x86-64", 7: "x86", 12: "ARM"][cpu] ?? "cpu \(cpu)"
        return ("Apple Mach-O binary (\(arch))", "Mach-O executable or library for Apple platforms (\(arch)).\n")
    }

    // MARK: gzip / tar / ar (DEB)

    static func gzipReport(name: String, data: Data, budget: Int) -> (String, String) {
        guard let inner = gunzip(data, maxOutput: 64 * 1024 * 1024) else {
            return ("gzip archive", "Could not decompress (damaged or larger than 64 MB unpacked).\n")
        }
        var out = "Unpacked size (first 64 MB max): \(formatBytes(inner.count))\n"
        if inner.count > 262, inner.subdata(in: 257..<262) == Data("ustar".utf8) {
            out += tarListing(inner, budget: budget - out.count)
            return ("tar.gz archive", out)
        }
        if isText(inner.prefix(200_000)) {
            return ("gzip-compressed text", out + clip(String(decoding: inner.prefix(400_000), as: UTF8.self), budget - out.count))
        }
        return ("gzip archive", out)
    }

    /// Decompresses gzip (RFC 1952) with an output limit. nil when damaged.
    public static func gunzip(_ data: Data, maxOutput: Int) -> Data? {
        let b = [UInt8](data.prefix(512))
        guard b.count >= 18, b[0] == 0x1F, b[1] == 0x8B, b[2] == 8 else { return nil }
        let flags = b[3]
        var p = 10
        if flags & 0x04 != 0 { guard b.count > p + 2 else { return nil }; p += 2 + (Int(b[p]) | Int(b[p + 1]) << 8) }
        if flags & 0x08 != 0 { while p < data.count, data[data.startIndex + p] != 0 { p += 1 }; p += 1 }
        if flags & 0x10 != 0 { while p < data.count, data[data.startIndex + p] != 0 { p += 1 }; p += 1 }
        if flags & 0x02 != 0 { p += 2 }
        guard p < data.count - 8 else { return nil }
        let deflated = data.subdata(in: (data.startIndex + p)..<(data.endIndex - 8))
        let capacity = min(maxOutput, max(1 << 20, deflated.count * 30))
        var out = Data(count: capacity)
        let written = out.withUnsafeMutableBytes { dst in
            deflated.withUnsafeBytes { src in
                compression_decode_buffer(dst.bindMemory(to: UInt8.self).baseAddress!, capacity,
                                          src.bindMemory(to: UInt8.self).baseAddress!, deflated.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard written > 0 else { return nil }
        out.count = written
        return out
    }

    static func tarListing(_ data: Data, budget: Int) -> String {
        var names: [String] = []
        var total = 0
        var p = data.startIndex
        while p + 512 <= data.endIndex, names.count < 20_000 {
            let header = data.subdata(in: p..<(p + 512))
            if header.allSatisfy({ $0 == 0 }) { break }
            let name = String(decoding: header.prefix(100).prefix { $0 != 0 }, as: UTF8.self)
            let prefix = String(decoding: header.subdata(in: 345..<500).prefix { $0 != 0 }, as: UTF8.self)
            let sizeText = String(decoding: header.subdata(in: 124..<136).prefix { $0 != 0 && $0 != 0x20 }, as: UTF8.self)
            let size = Int(sizeText, radix: 8) ?? 0
            let type = header[156]
            let full = prefix.isEmpty ? name : prefix + "/" + name
            if type != UInt8(ascii: "5"), !full.isEmpty { names.append(full); total += size }
            p += 512 + ((size + 511) / 512) * 512
        }
        return "Entries: \(names.count) files, \(formatBytes(total)).\n\nStructure:\n" + tree(names, maxLines: 250)
    }

    static func arReport(_ data: Data, ext: String) -> (String, String) {
        var members: [String] = []
        var p = data.startIndex + 8
        while p + 60 <= data.endIndex, members.count < 1_000 {
            let header = data.subdata(in: p..<(p + 60))
            let name = String(decoding: header.prefix(16), as: UTF8.self).trimmingCharacters(in: .whitespaces)
            let size = Int(String(decoding: header.subdata(in: 48..<58), as: UTF8.self).trimmingCharacters(in: .whitespaces)) ?? 0
            members.append("\(name) (\(formatBytes(size)))")
            p += 60 + size + (size % 2)
        }
        let isDeb = ext == "deb" || members.contains { $0.hasPrefix("debian-binary") }
        return (isDeb ? "Debian package (DEB)" : "ar archive", "Members: \(members.joined(separator: ", "))\n")
    }

    // MARK: 3D / media / misc

    static func glbReport(_ data: Data) -> (String, String) {
        let b = [UInt8](data.prefix(20))
        guard b.count >= 20 else { return ("glTF binary (GLB)", "") }
        let jsonLength = Int(b[12]) | Int(b[13]) << 8 | Int(b[14]) << 16 | Int(b[15]) << 24
        guard 20 + jsonLength <= data.count,
              let json = try? JSONSerialization.jsonObject(with: data.subdata(in: (data.startIndex + 20)..<(data.startIndex + 20 + jsonLength))) as? [String: Any] else {
            return ("glTF binary (GLB)", "The JSON chunk could not be read.\n")
        }
        var out = ""
        for key in ["scenes", "nodes", "meshes", "materials", "textures", "images", "animations", "skins", "cameras"] {
            if let a = json[key] as? [Any] { out += "\(key): \(a.count)\n" }
        }
        if let asset = json["asset"] as? [String: Any] { out += "Generator: \(asset["generator"] ?? "unknown"), glTF \(asset["version"] ?? "?")\n" }
        if let meshes = json["meshes"] as? [[String: Any]] {
            let names = meshes.compactMap { $0["name"] as? String }
            if !names.isEmpty { out += "Mesh names: \(names.prefix(40).joined(separator: ", "))\n" }
        }
        return ("glTF binary 3D model (GLB)", out)
    }

    static func mediaKind(_ b: [UInt8], ext: String) -> String? {
        func at(_ o: Int, _ s: String) -> Bool { b.count >= o + s.utf8.count && Array(b[o..<(o + s.utf8.count)]) == Array(s.utf8) }
        if b.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return "PNG image" }
        if b.starts(with: [0xFF, 0xD8, 0xFF]) { return "JPEG image" }
        if at(0, "GIF8") { return "GIF image" }
        if at(0, "RIFF") && at(8, "WEBP") { return "WebP image" }
        if at(0, "RIFF") && at(8, "WAVE") { return "WAV audio" }
        if at(0, "RIFF") && at(8, "AVI ") { return "AVI video" }
        if at(4, "ftyp") {
            if at(8, "heic") || at(8, "heix") || at(8, "mif1") { return "HEIC image" }
            if at(8, "qt  ") { return "QuickTime video (MOV)" }
            if at(8, "M4A ") { return "AAC audio (M4A)" }
            return "MP4 media"
        }
        if at(0, "ID3") || b.starts(with: [0xFF, 0xFB]) || b.starts(with: [0xFF, 0xF3]) { return "MP3 audio" }
        if at(0, "fLaC") { return "FLAC audio" }
        if at(0, "OggS") { return "Ogg audio/video" }
        if b.starts(with: [0x1A, 0x45, 0xDF, 0xA3]) { return ext == "webm" ? "WebM video" : "Matroska video (MKV)" }
        return nil
    }

    static func isDMG(_ data: Data) -> Bool {
        let tail = data.suffix(512)
        return tail.prefix(4) == Data("koly".utf8)
    }

    // MARK: Helpers

    /// Printable ASCII runs of at least 6 characters (first `limit`), a classic first look into unknown binaries.
    static func stringsSample(_ data: Data, limit: Int = 60) -> String {
        var found: [String] = []
        var current: [UInt8] = []
        for byte in data.prefix(2 * 1024 * 1024) {
            if byte >= 0x20 && byte < 0x7F {
                current.append(byte)
            } else {
                if current.count >= 6 { found.append(String(decoding: current, as: UTF8.self)) }
                current.removeAll(keepingCapacity: true)
                if found.count >= limit * 4 { break }
            }
        }
        let unique = NSOrderedSet(array: found.filter { $0.count <= 200 }).array.compactMap { $0 as? String }.prefix(limit)
        return unique.isEmpty ? "" : "\nReadable strings (sample):\n" + unique.joined(separator: "\n") + "\n"
    }

    /// An indented tree of paths (directories first), at most `maxLines` lines.
    public static func tree(_ paths: [String], maxLines: Int) -> String {
        final class Node { var children: [String: Node] = [:]; var isFile = false }
        let root = Node()
        for path in paths {
            var node = root
            let parts = path.split(separator: "/").map(String.init)
            for (i, part) in parts.enumerated() {
                let next = node.children[part] ?? Node()
                if i == parts.count - 1 { next.isFile = true }
                node.children[part] = next
                node = next
            }
        }
        var lines: [String] = []
        var truncated = false
        func fileCount(_ node: Node) -> Int { node.children.values.reduce(0) { $0 + ($1.children.isEmpty ? 1 : fileCount($1)) } }
        func walk(_ node: Node, depth: Int) {
            let sorted = node.children.sorted { a, b in
                let ad = !a.value.children.isEmpty, bd = !b.value.children.isEmpty
                return ad != bd ? ad : a.key.localizedStandardCompare(b.key) == .orderedAscending
            }
            for (name, child) in sorted {
                if lines.count >= maxLines { truncated = true; return }
                let isDir = !child.children.isEmpty
                lines.append(String(repeating: "  ", count: depth) + name + (isDir ? "/" : ""))
                if isDir {
                    if depth >= 6 { lines.append(String(repeating: "  ", count: depth + 1) + "… (\(fileCount(child)) files)"); continue }
                    walk(child, depth: depth + 1)
                }
            }
        }
        walk(root, depth: 0)
        if truncated { lines.append("… (\(paths.count) files in total)") }
        return lines.joined(separator: "\n") + "\n"
    }

    static func matches(_ pattern: String, in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let ns = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).compactMap { m in
            m.numberOfRanges > 1 && m.range(at: 1).location != NSNotFound ? ns.substring(with: m.range(at: 1)) : nil
        }
    }

    static func describe(_ value: Any) -> String {
        switch value {
        case let s as String: return s
        case let n as NSNumber: return n.stringValue
        case let a as [Any]: return a.map(describe).joined(separator: ", ")
        case let d as [String: Any]: return d.keys.sorted().map { "\($0)=\(describe(d[$0]!))" }.joined(separator: "; ")
        case let date as Date: return ISO8601DateFormatter().string(from: date)
        default: return String(describing: value)
        }
    }

    static func clip(_ s: String, _ n: Int) -> String {
        guard n > 0 else { return "" }
        return s.count > n ? String(s.prefix(n)) + "\n… (shortened)" : s
    }

    static func hex(_ bytes: ArraySlice<UInt8>) -> String { bytes.map { String(format: "%02X", $0) }.joined(separator: " ") }

    public static func formatBytes(_ n: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(n), countStyle: .file)
    }

    static func sha256(_ data: Data) -> String? {
        #if canImport(CryptoKit)
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        #else
        return nil
        #endif
    }
}
