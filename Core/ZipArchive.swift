import Foundation
import Compression

/// Minimal, dependency-free ZIP writer (PKZIP 2.0: deflate or store, UTF-8 names).
/// Produces archives that open in Files, Finder, Windows Explorer and `unzip`.
public enum ZipArchive {
    public struct Entry: Sendable {
        public var path: String
        public var data: Data
        public init(path: String, data: Data) {
            self.path = path
            self.data = data
        }
    }

    public static func make(_ entries: [Entry], date: Date = Date()) -> Data {
        var out = Data()
        var central = Data()
        let (dosTime, dosDate) = dosDateTime(date)
        var count: UInt16 = 0

        for entry in entries {
            let name = Data(entry.path.utf8)
            let crc = crc32(entry.data)
            let deflated = deflate(entry.data)
            let useDeflate = deflated.map { $0.count < entry.data.count } ?? false
            let payload = useDeflate ? deflated! : entry.data
            let method: UInt16 = useDeflate ? 8 : 0
            let offset = UInt32(out.count)

            // Local file header
            out.append(le32(0x04034b50)); out.append(le16(20)); out.append(le16(0x0800)) // UTF-8 names
            out.append(le16(method)); out.append(le16(dosTime)); out.append(le16(dosDate))
            out.append(le32(crc)); out.append(le32(UInt32(payload.count))); out.append(le32(UInt32(entry.data.count)))
            out.append(le16(UInt16(name.count))); out.append(le16(0))
            out.append(name); out.append(payload)

            // Central directory record (made by Unix so permissions are rw-r--r--)
            central.append(le32(0x02014b50)); central.append(le16(0x0314)); central.append(le16(20))
            central.append(le16(0x0800)); central.append(le16(method)); central.append(le16(dosTime)); central.append(le16(dosDate))
            central.append(le32(crc)); central.append(le32(UInt32(payload.count))); central.append(le32(UInt32(entry.data.count)))
            central.append(le16(UInt16(name.count))); central.append(le16(0)); central.append(le16(0))
            central.append(le16(0)); central.append(le16(0)); central.append(le32(UInt32(0o100644) << 16))
            central.append(le32(offset)); central.append(name)
            count += 1
        }
        let centralOffset = UInt32(out.count)
        out.append(central)
        // End of central directory
        out.append(le32(0x06054b50)); out.append(le16(0)); out.append(le16(0))
        out.append(le16(count)); out.append(le16(count))
        out.append(le32(UInt32(central.count))); out.append(le32(centralOffset)); out.append(le16(0))
        return out
    }

    // MARK: Helpers

    /// Raw DEFLATE (RFC 1951) via Apple's Compression framework (COMPRESSION_ZLIB is headerless).
    static func deflate(_ data: Data) -> Data? {
        guard !data.isEmpty else { return nil }
        let capacity = data.count + 1024
        var result = Data(count: capacity)
        let written = result.withUnsafeMutableBytes { dst -> Int in
            data.withUnsafeBytes { src -> Int in
                compression_encode_buffer(dst.bindMemory(to: UInt8.self).baseAddress!, capacity,
                                          src.bindMemory(to: UInt8.self).baseAddress!, data.count,
                                          nil, COMPRESSION_ZLIB)
            }
        }
        guard written > 0 else { return nil }
        result.count = written
        return result
    }

    static let crcTable: [UInt32] = (0..<256).map { i -> UInt32 in
        var c = UInt32(i)
        for _ in 0..<8 { c = (c & 1) != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1 }
        return c
    }

    public static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFFFFFF
        for byte in data { crc = crcTable[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8) }
        return crc ^ 0xFFFFFFFF
    }

    static func dosDateTime(_ date: Date) -> (UInt16, UInt16) {
        let c = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        // Split into typed steps: one long expression exceeds the type checker's time limit on slower machines.
        let hour: Int = c.hour ?? 0, minute: Int = c.minute ?? 0, second: Int = c.second ?? 0
        let year: Int = max(0, (c.year ?? 1980) - 1980), month: Int = c.month ?? 1, dayOfMonth: Int = c.day ?? 1
        let time: Int = (hour << 11) | (minute << 5) | (second / 2)
        let day: Int = (year << 9) | (month << 5) | dayOfMonth
        return (UInt16(time), UInt16(day))
    }

    static func le16(_ v: UInt16) -> Data { withUnsafeBytes(of: v.littleEndian) { Data($0) } }
    static func le32(_ v: UInt32) -> Data { withUnsafeBytes(of: v.littleEndian) { Data($0) } }
}

/// Minimal, safe ZIP reader for importing projects (store + deflate, UTF-8 names).
/// Protects against zip bombs and path traversal ("zip slip").
public enum ZipReader {
    public struct Limits: Sendable {
        public var maxEntries = 3_000
        public var maxFileBytes = 8 * 1024 * 1024
        public var maxTotalBytes = 80 * 1024 * 1024
        public init() {}
    }

    public enum ReadError: LocalizedError, Equatable {
        case notAZip, unsupported(String), tooLarge, corrupt(String)
        public var errorDescription: String? {
            switch self {
            case .notAZip: return String(localized: "This is not a ZIP file.")
            case .unsupported(let what): return String(localized: "Unsupported ZIP feature: \(what)")
            case .tooLarge: return String(localized: "The ZIP archive is too large.")
            case .corrupt(let what): return String(localized: "The ZIP archive is damaged (\(what)).")
            }
        }
    }

    /// Folders and files that never belong in a project import.
    public static func isIgnored(_ path: String) -> Bool {
        let parts = path.split(separator: "/").map(String.init)
        let ignoredDirs: Set<String> = ["__MACOSX", ".git", "node_modules", ".build", "build", "dist", "DerivedData",
                                        ".next", ".svelte-kit", "Pods", ".gradle", "__pycache__", ".venv", "venv", ".idea", ".vscode"]
        if parts.dropLast().contains(where: ignoredDirs.contains) { return true }
        let name = parts.last ?? ""
        return name == ".DS_Store" || name.hasPrefix("._") || name == "Thumbs.db"
    }

    /// Returns the files of the archive (directories, ignored and unsafe paths are skipped).
    /// A single shared top-level folder is removed ("my-app/src/x.js" → "src/x.js").
    public static func read(_ data: Data, limits: Limits = Limits()) throws -> [ZipArchive.Entry] {
        let bytes = [UInt8](data)
        guard bytes.count >= 22 else { throw ReadError.notAZip }
        func u16(_ o: Int) throws -> Int {
            guard o >= 0, o + 2 <= bytes.count else { throw ReadError.corrupt("offset") }
            return Int(bytes[o]) | Int(bytes[o + 1]) << 8
        }
        func u32(_ o: Int) throws -> Int {
            guard o >= 0, o + 4 <= bytes.count else { throw ReadError.corrupt("offset") }
            return Int(bytes[o]) | Int(bytes[o + 1]) << 8 | Int(bytes[o + 2]) << 16 | Int(bytes[o + 3]) << 24
        }
        // End of central directory: search backwards (comment can be up to 64 KB).
        var eocd = -1
        var i = bytes.count - 22
        let stop = max(0, bytes.count - 22 - 65_535)
        while i >= stop {
            if bytes[i] == 0x50, bytes[i + 1] == 0x4b, bytes[i + 2] == 0x05, bytes[i + 3] == 0x06 { eocd = i; break }
            i -= 1
        }
        guard eocd >= 0 else { throw ReadError.notAZip }
        let count = try u16(eocd + 10)
        let cdOffset = try u32(eocd + 16)
        if count == 0xFFFF || cdOffset == 0xFFFF_FFFF { throw ReadError.unsupported("ZIP64") }
        guard count <= limits.maxEntries else { throw ReadError.tooLarge }

        var entries: [ZipArchive.Entry] = []
        var total = 0
        var p = cdOffset
        for _ in 0..<count {
            guard try u32(p) == 0x02014b50 else { throw ReadError.corrupt("central directory") }
            let flags = try u16(p + 8)
            let method = try u16(p + 10)
            let crc = UInt32(try u32(p + 16))
            let compSize = try u32(p + 20)
            let size = try u32(p + 24)
            let nameLen = try u16(p + 28), extraLen = try u16(p + 30), commentLen = try u16(p + 32)
            let localOffset = try u32(p + 42)
            guard p + 46 + nameLen <= bytes.count else { throw ReadError.corrupt("name") }
            let rawName = String(decoding: bytes[(p + 46)..<(p + 46 + nameLen)], as: UTF8.self)
            p += 46 + nameLen + extraLen + commentLen

            let name = rawName.replacingOccurrences(of: "\\", with: "/")
            if name.hasSuffix("/") || isIgnored(name) { continue }
            if flags & 1 != 0 { throw ReadError.unsupported(String(localized: "password protection")) }
            guard size <= limits.maxFileBytes else { continue }   // skip huge single files (videos, binaries)
            total += size
            guard total <= limits.maxTotalBytes else { throw ReadError.tooLarge }
            guard let path = FileExtractor.sanitize(name) else { continue }

            guard try u32(localOffset) == 0x04034b50 else { throw ReadError.corrupt("local header") }
            let start = localOffset + 30 + (try u16(localOffset + 26)) + (try u16(localOffset + 28))
            guard start >= 0, start + compSize <= bytes.count else { throw ReadError.corrupt("data") }
            let payload = Data(bytes[start..<(start + compSize)])
            let content: Data
            switch method {
            case 0: content = payload
            case 8: content = try inflate(payload, size: size)
            default: throw ReadError.unsupported("method \(method)")
            }
            guard content.count == size, ZipArchive.crc32(content) == crc else { throw ReadError.corrupt(path) }
            entries.append(ZipArchive.Entry(path: path, data: content))
        }
        return stripCommonRoot(entries)
    }

    /// One entry of the central directory – read without decompressing anything.
    public struct Listing: Sendable, Equatable {
        public var path: String
        public var size: Int
        public var compressedSize: Int
        public var method: Int
        public var crc: UInt32
        public var localOffset: Int
        public var encrypted: Bool
        public var isDirectory: Bool { path.hasSuffix("/") }
    }

    /// Lists all entries (names and sizes) from the central directory. Nothing is decompressed, so this is safe
    /// for ZIP bombs. Paths are reported as stored (not sanitised) – use `FileExtractor.sanitize` before writing.
    public static func list(_ data: Data, maxEntries: Int = 200_000) throws -> [Listing] {
        try data.withUnsafeBytes { raw -> [Listing] in
            let bytes = raw.bindMemory(to: UInt8.self)
            let n = bytes.count
            guard n >= 22 else { throw ReadError.notAZip }
            func u16(_ o: Int) throws -> Int {
                guard o >= 0, o + 2 <= n else { throw ReadError.corrupt("offset") }
                return Int(bytes[o]) | Int(bytes[o + 1]) << 8
            }
            func u32(_ o: Int) throws -> Int {
                guard o >= 0, o + 4 <= n else { throw ReadError.corrupt("offset") }
                return Int(bytes[o]) | Int(bytes[o + 1]) << 8 | Int(bytes[o + 2]) << 16 | Int(bytes[o + 3]) << 24
            }
            var eocd = -1
            var i = n - 22
            let stop = max(0, n - 22 - 65_535)
            while i >= stop {
                if bytes[i] == 0x50, bytes[i + 1] == 0x4b, bytes[i + 2] == 0x05, bytes[i + 3] == 0x06 { eocd = i; break }
                i -= 1
            }
            guard eocd >= 0 else { throw ReadError.notAZip }
            let count = try u16(eocd + 10)
            let cdOffset = try u32(eocd + 16)
            if count == 0xFFFF || cdOffset == 0xFFFF_FFFF { throw ReadError.unsupported("ZIP64") }
            guard count <= maxEntries else { throw ReadError.tooLarge }
            var result: [Listing] = []
            result.reserveCapacity(count)
            var p = cdOffset
            for _ in 0..<count {
                guard try u32(p) == 0x02014b50 else { throw ReadError.corrupt("central directory") }
                let flags = try u16(p + 8)
                let method = try u16(p + 10)
                let crc = UInt32(try u32(p + 16))
                let compSize = try u32(p + 20)
                let size = try u32(p + 24)
                let nameLen = try u16(p + 28), extraLen = try u16(p + 30), commentLen = try u16(p + 32)
                let localOffset = try u32(p + 42)
                guard p + 46 + nameLen <= n else { throw ReadError.corrupt("name") }
                let name = String(decoding: bytes[(p + 46)..<(p + 46 + nameLen)], as: UTF8.self)
                    .replacingOccurrences(of: "\\", with: "/")
                result.append(Listing(path: name, size: size, compressedSize: compSize, method: method, crc: crc,
                                      localOffset: localOffset, encrypted: flags & 1 != 0))
                p += 46 + nameLen + extraLen + commentLen
            }
            return result
        }
    }

    /// Decompresses one listed entry, refusing entries above `maxBytes` and suspicious compression ratios.
    public static func extract(_ data: Data, _ entry: Listing, maxBytes: Int = 8 * 1024 * 1024) throws -> Data {
        guard !entry.encrypted else { throw ReadError.unsupported(String(localized: "password protection")) }
        guard entry.size <= maxBytes else { throw ReadError.tooLarge }
        // ZIP-bomb guard: more than 1:400 is not plausible for real files.
        if entry.size > 1_000_000, entry.compressedSize > 0, entry.size / entry.compressedSize > 400 { throw ReadError.tooLarge }
        let base = data.startIndex
        let o = entry.localOffset
        guard o >= 0, o + 30 <= data.count else { throw ReadError.corrupt("local header") }
        let header = data.subdata(in: (base + o)..<(base + o + 30))
        guard header.prefix(4) == Data([0x50, 0x4b, 0x03, 0x04]) else { throw ReadError.corrupt("local header") }
        let nameLen = Int(header[26]) | Int(header[27]) << 8
        let extraLen = Int(header[28]) | Int(header[29]) << 8
        let start = o + 30 + nameLen + extraLen
        guard start >= 0, start + entry.compressedSize <= data.count else { throw ReadError.corrupt("data") }
        let payload = data.subdata(in: (base + start)..<(base + start + entry.compressedSize))
        let content: Data
        switch entry.method {
        case 0: content = payload
        case 8: content = try inflate(payload, size: entry.size)
        default: throw ReadError.unsupported("method \(entry.method)")
        }
        guard content.count == entry.size, ZipArchive.crc32(content) == entry.crc else { throw ReadError.corrupt(entry.path) }
        return content
    }

    static func inflate(_ data: Data, size: Int) throws -> Data {
        if size == 0 { return Data() }
        var out = Data(count: size)
        let written = out.withUnsafeMutableBytes { dst in
            data.withUnsafeBytes { src in
                compression_decode_buffer(dst.bindMemory(to: UInt8.self).baseAddress!, size,
                                          src.bindMemory(to: UInt8.self).baseAddress!, data.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard written == size else { throw ReadError.corrupt("deflate") }
        return out
    }

    static func stripCommonRoot(_ entries: [ZipArchive.Entry]) -> [ZipArchive.Entry] {
        guard entries.count > 0, entries.allSatisfy({ $0.path.contains("/") }) else { return entries }
        let roots = Set(entries.map { $0.path.split(separator: "/")[0] })
        guard roots.count == 1, let root = roots.first else { return entries }
        return entries.map { ZipArchive.Entry(path: String($0.path.dropFirst(root.count + 1)), data: $0.data) }
    }
}
