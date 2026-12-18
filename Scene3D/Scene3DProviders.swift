import Foundation

/// Specialised text-to-3D / image-to-3D services (official REST APIs, the user's own API key).
/// Only used after the user has confirmed the cost; never for simple geometry, which SmartCode builds itself.
public enum Scene3DProviderKind: String, CaseIterable, Codable, Sendable, Identifiable {
    case meshy, tripo

    public var id: String { rawValue }
    public var title: String { self == .meshy ? "Meshy" : "Tripo" }
    public var keychainKey: String { "scene3d.\(rawValue).apikey" }
    public var signupURL: URL { URL(string: self == .meshy ? "https://www.meshy.ai/api" : "https://platform.tripo3d.ai")! }
    /// What the user is told before anything is billed (no invented prices).
    public var costNote: String {
        switch self {
        case .meshy: return String(localized: "Billed by Meshy in credits per task from your Meshy account (Meshy's documentation shows about 30 credits for a textured model as an example).")
        case .tripo: return String(localized: "Billed by Tripo in credits per task from your Tripo account, according to Tripo's price list.")
        }
    }
}

public struct Scene3DProviderStatus: Codable, Sendable, Equatable {
    public enum State: String, Codable, Sendable { case pending, running, succeeded, failed }
    public var state: State
    public var progress: Int
    public var modelURL: String?
    public var error: String?
    public var rawStatus: String
}

public enum Scene3DProviderError: Error, LocalizedError, Equatable {
    case invalidKey(String), noCredits(String), rateLimited(String), server(String, Int), invalidResponse(String), rejected(String)
    public var errorDescription: String? {
        switch self {
        case .invalidKey(let p): return String(localized: "\(p): the API key is invalid or missing.")
        case .noCredits(let p): return String(localized: "\(p): not enough credits on your account.")
        case .rateLimited(let p): return String(localized: "\(p): too many requests – please try again shortly.")
        case .server(let p, let code): return String(localized: "\(p) answered with error \(code).")
        case .invalidResponse(let p): return String(localized: "\(p) sent an unexpected answer.")
        case .rejected(let m): return m
        }
    }
}

public enum Scene3DProviderAPI {
    static let meshyBase = "https://api.meshy.ai/openapi/v2"
    static let tripoBase = "https://api.tripo3d.ai/v2/openapi"

    static func json(_ url: String, method: String, key: String, body: [String: Any]?) -> URLRequest {
        var r = URLRequest(url: URL(string: url)!)
        r.httpMethod = method
        r.timeoutInterval = 60
        r.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        if let body {
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.httpBody = try? JSONSerialization.data(withJSONObject: body)
        }
        return r
    }

    /// Request that starts a generation. `imageDataURI`: "data:image/png;base64,…" (Meshy) – Tripo needs an upload token instead.
    public static func createRequest(_ kind: Scene3DProviderKind, prompt: String, imageDataURI: String? = nil, tripoFileToken: String? = nil, key: String) -> URLRequest {
        switch kind {
        case .meshy:
            if let image = imageDataURI {
                return json("\(meshyBase)/image-to-3d", method: "POST", key: key,
                            body: ["image_url": image, "should_texture": true, "texture_model": "meshy-7", "enable_pbr": true, "target_formats": ["glb"]])
            }
            return json("\(meshyBase)/text-to-3d", method: "POST", key: key,
                        body: ["prompt": String(prompt.prefix(800)), "should_texture": true, "texture_model": "meshy-7", "enable_pbr": true, "target_formats": ["glb"]])
        case .tripo:
            if let token = tripoFileToken {
                return json("\(tripoBase)/task", method: "POST", key: key, body: ["type": "image_to_model", "file": ["type": "png", "file_token": token]])
            }
            return json("\(tripoBase)/task", method: "POST", key: key, body: ["type": "text_to_model", "prompt": String(prompt.prefix(1_000))])
        }
    }

    /// Multipart upload of an image to Tripo (returns a file token via `parseTripoUpload`).
    public static func tripoUploadRequest(png: Data, key: String) -> URLRequest {
        let boundary = "SmartCode-\(UUID().uuidString)"
        var r = URLRequest(url: URL(string: "\(tripoBase)/upload")!)
        r.httpMethod = "POST"
        r.timeoutInterval = 120
        r.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        r.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        var body = Data()
        body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"image.png\"\r\nContent-Type: image/png\r\n\r\n".utf8))
        body.append(png)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        r.httpBody = body
        return r
    }

    public static func parseTripoUpload(_ data: Data, status: Int) throws -> String {
        try check(.tripo, data: data, status: status)
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let token = (json["data"] as? [String: Any])?["image_token"] as? String ?? (json["data"] as? [String: Any])?["file_token"] as? String else {
            throw Scene3DProviderError.invalidResponse("Tripo")
        }
        return token
    }

    public static func parseCreate(_ kind: Scene3DProviderKind, data: Data, status: Int) throws -> String {
        try check(kind, data: data, status: status)
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { throw Scene3DProviderError.invalidResponse(kind.title) }
        switch kind {
        case .meshy:
            guard let id = json["id"] as? String ?? json["result"] as? String else { throw Scene3DProviderError.invalidResponse(kind.title) }
            return id
        case .tripo:
            if let code = json["code"] as? Int, code != 0 { throw Scene3DProviderError.rejected("Tripo: " + ((json["message"] as? String) ?? "code \(code)")) }
            guard let id = (json["data"] as? [String: Any])?["task_id"] as? String else { throw Scene3DProviderError.invalidResponse(kind.title) }
            return id
        }
    }

    public static func pollRequest(_ kind: Scene3DProviderKind, taskID: String, key: String) -> URLRequest {
        let safe = taskID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? taskID
        switch kind {
        case .meshy: return json("\(meshyBase)/tasks/\(safe)", method: "GET", key: key, body: nil)
        case .tripo: return json("\(tripoBase)/task/\(safe)", method: "GET", key: key, body: nil)
        }
    }

    public static func parsePoll(_ kind: Scene3DProviderKind, data: Data, status: Int) throws -> Scene3DProviderStatus {
        try check(kind, data: data, status: status)
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { throw Scene3DProviderError.invalidResponse(kind.title) }
        switch kind {
        case .meshy:
            let raw = (json["status"] as? String ?? "").uppercased()
            let progress = (json["progress"] as? NSNumber)?.intValue ?? 0
            let output = json["output"] as? [String: Any] ?? json
            let urls = output["model_urls"] as? [String: Any] ?? [:]
            let state: Scene3DProviderStatus.State = raw == "SUCCEEDED" ? .succeeded : ["FAILED", "CANCELED", "CANCELLED", "EXPIRED"].contains(raw) ? .failed
                : raw == "IN_PROGRESS" ? .running : .pending
            let err = (json["task_error"] as? [String: Any])?["message"] as? String ?? (json["error"] as? [String: Any])?["message"] as? String
            return Scene3DProviderStatus(state: state, progress: progress, modelURL: urls["glb"] as? String, error: state == .failed ? (err ?? raw) : nil, rawStatus: raw)
        case .tripo:
            let d = json["data"] as? [String: Any] ?? [:]
            let raw = (d["status"] as? String ?? "").lowercased()
            let progress = (d["progress"] as? NSNumber)?.intValue ?? 0
            let output = d["output"] as? [String: Any] ?? [:]
            let url = output["pbr_model"] as? String ?? output["model"] as? String ?? output["base_model"] as? String
            let state: Scene3DProviderStatus.State = raw == "success" ? .succeeded : ["failed", "cancelled", "banned", "expired", "unknown"].contains(raw) ? .failed
                : raw == "running" ? .running : .pending
            return Scene3DProviderStatus(state: state, progress: progress, modelURL: url, error: state == .failed ? raw : nil, rawStatus: raw)
        }
    }

    static func check(_ kind: Scene3DProviderKind, data: Data, status: Int) throws {
        switch status {
        case 200..<300: return
        case 401: throw Scene3DProviderError.invalidKey(kind.title)
        case 402, 403: throw Scene3DProviderError.noCredits(kind.title)
        case 429: throw Scene3DProviderError.rateLimited(kind.title)
        case 400, 422:
            let msg = ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any]).flatMap { $0["message"] as? String }
            throw Scene3DProviderError.rejected("\(kind.title): " + (msg ?? String(localized: "the request was rejected")))
        default: throw Scene3DProviderError.server(kind.title, status)
        }
    }
}
