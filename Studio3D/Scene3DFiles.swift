import Foundation
import SceneKit
import ModelIO
import AVFoundation
import UIKit
import UniformTypeIdentifiers
import SmartCodeKit

/// Export formats offered in the chat card and the Studio.
enum Scene3DExportFormat: String, CaseIterable, Identifiable {
    case glb, gltf, usdz, usda, obj, stl, png, jpeg, mp4
    var id: String { rawValue }
    var title: String {
        switch self {
        case .glb: return String(localized: "GLB – Blender, Unity, Unreal, web")
        case .gltf: return String(localized: "glTF (text)")
        case .usdz: return String(localized: "USDZ – iPhone, AR, Keynote")
        case .usda: return String(localized: "USD (text)")
        case .obj: return String(localized: "OBJ + MTL (zip)")
        case .stl: return String(localized: "STL – 3D printer (mm)")
        case .png: return String(localized: "Image (PNG)")
        case .jpeg: return String(localized: "Image (JPEG)")
        case .mp4: return String(localized: "Video (MP4)")
        }
    }
    var symbol: String {
        switch self {
        case .glb, .gltf, .usda, .obj: return "cube"
        case .usdz: return "arkit"
        case .stl: return "printer"
        case .png, .jpeg: return "photo"
        case .mp4: return "film"
        }
    }
    var fileExtension: String { self == .jpeg ? "jpg" : self == .obj ? "zip" : rawValue }
}

/// Writes exports to temporary files for the share sheet / Files app, and reads imports.
@MainActor
enum Scene3DFiles {
    struct ExportError: LocalizedError { let message: String; var errorDescription: String? { message } }

    static func baseName(_ doc: Scene3DDocument) -> String {
        let t = doc.title.components(separatedBy: CharacterSet.alphanumerics.union(.whitespaces).inverted).joined().trimmingCharacters(in: .whitespaces)
        return String((t.isEmpty ? "SmartCode 3D" : t).prefix(60))
    }

    /// Meshes and textures as values (exports may run off the main thread).
    static func assets(for doc: Scene3DDocument) -> ([String: Scene3DMesh], [String: Data]) {
        let store = Scene3DStore.shared
        var meshes: [String: Scene3DMesh] = [:], textures: [String: Data] = [:]
        for o in doc.objects {
            if let ref = o.meshRef, meshes[ref] == nil, let m = store.mesh(ref, scene: doc.id) { meshes[ref] = m }
            if let tex = o.texture, textures[tex] == nil, let d = store.texture(tex, scene: doc.id) { textures[tex] = d }
        }
        return (meshes, textures)
    }

    static func export(_ doc: Scene3DDocument, format: Scene3DExportFormat, renderMode: Scene3DRenderMode = .realistic,
                       progress: ((Double) -> Void)? = nil) async throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("scene3d-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(baseName(doc) + "." + format.fileExtension)
        let (meshes, textures) = assets(for: doc)
        let meshLookup: Scene3DExporter.MeshLookup = { meshes[$0] }
        let textureLookup: Scene3DExporter.TextureLookup = { textures[$0] }
        switch format {
        case .glb, .gltf, .usda, .obj, .stl:
            let name = baseName(doc)
            let data: Data = try await Task.detached(priority: .userInitiated) {
                var options = Scene3DExporter.Options()
                switch format {
                case .glb: return Scene3DExporter.glb(doc, options: options, meshes: meshLookup, textures: textureLookup)
                case .gltf: return Scene3DExporter.gltf(doc, options: options, meshes: meshLookup, textures: textureLookup)
                case .usda: return Scene3DExporter.usda(doc, options: options, meshes: meshLookup)
                case .stl:
                    options.millimeters = true
                    return Scene3DExporter.stl(doc, options: options, meshes: meshLookup)
                case .obj:
                    let files = Scene3DExporter.obj(doc, name: name, options: options, meshes: meshLookup, textures: textureLookup)
                    return ZipArchive.make(files.map { ZipArchive.Entry(path: $0.0, data: $0.1) })
                default: throw ExportError(message: "")
                }
            }.value
            try data.write(to: url, options: .atomic)
        case .usdz:
            let builder = Scene3DSceneBuilder(document: doc, mode: .material, quality: .high, helpers: false)
            builder.cameraNode.removeFromParentNode()
            guard builder.scene.write(to: url, options: nil, delegate: nil, progressHandler: nil) else {
                throw ExportError(message: String(localized: "USDZ could not be written"))
            }
        case .png, .jpeg:
            let image = try render(doc, size: CGSize(width: 2_048, height: 2_048), mode: renderMode)
            guard let data = format == .png ? image.pngData() : image.jpegData(compressionQuality: 0.9) else {
                throw ExportError(message: String(localized: "The image could not be encoded"))
            }
            try data.write(to: url, options: .atomic)
        case .mp4:
            try await video(doc, to: url, mode: renderMode, progress: progress)
        }
        return url
    }

    // MARK: Rendering (offscreen, Metal)

    static func renderer(_ builder: Scene3DSceneBuilder) throws -> SCNRenderer {
        guard let device = MTLCreateSystemDefaultDevice() else { throw ExportError(message: String(localized: "No GPU available for rendering")) }
        let r = SCNRenderer(device: device, options: nil)
        r.scene = builder.scene
        r.pointOfView = builder.cameraNode
        r.autoenablesDefaultLighting = false
        return r
    }

    static func render(_ doc: Scene3DDocument, size: CGSize, mode: Scene3DRenderMode, time: Double = 0) throws -> UIImage {
        let builder = Scene3DSceneBuilder(document: doc, mode: mode, quality: .high, helpers: false)
        if mode != .realistic { builder.scene.background.contents = UIColor(white: 0.96, alpha: 1) }
        builder.apply(time: time)
        return try renderer(builder).snapshot(atTime: time, with: size, antialiasingMode: .multisampling4X)
    }

    /// Video of the animation (or a turntable when the scene has none), H.264 1080×1080 at 30 fps.
    static func video(_ doc: Scene3DDocument, to url: URL, mode: Scene3DRenderMode, progress: ((Double) -> Void)?) async throws {
        let builder = Scene3DSceneBuilder(document: doc, mode: mode, quality: .medium, helpers: false)
        if mode != .realistic { builder.scene.background.contents = UIColor(white: 0.96, alpha: 1) }
        let r = try renderer(builder)
        let hasAnimation = doc.duration > 0
        let seconds = hasAnimation ? min(60, max(2, doc.duration)) : 6
        let fps = 30, frames = Int(seconds * Double(fps))
        let size = CGSize(width: 1_080, height: 1_080)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 1_080, AVVideoHeightKey: 1_080])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: 1_080, kCVPixelBufferHeightKey as String: 1_080,
        ])
        guard writer.canAdd(input) else { throw ExportError(message: String(localized: "The video could not be created")) }
        writer.add(input)
        guard writer.startWriting() else { throw ExportError(message: writer.error?.localizedDescription ?? String(localized: "The video could not be created")) }
        writer.startSession(atSourceTime: .zero)
        let center = builder.center, radius = builder.radius
        for f in 0..<frames {
            try Task.checkCancellation()
            let t = Double(f) / Double(fps)
            if hasAnimation {
                builder.apply(time: t)
            } else {
                let angle = t / seconds * 2 * .pi
                let distance = radius / tan(22.5 * .pi / 180) * 1.15
                let pos = center + SIMD3(sin(angle) * distance, distance * 0.55, cos(angle) * distance)
                builder.cameraNode.simdPosition = SIMD3<Float>(pos)
                builder.cameraNode.simdLook(at: SIMD3<Float>(center))
            }
            let image = r.snapshot(atTime: t, with: size, antialiasingMode: .multisampling4X)
            while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 5_000_000) }
            guard let pool = adaptor.pixelBufferPool, let buffer = pixelBuffer(image, pool: pool) else { continue }
            adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(f), timescale: CMTimeScale(fps)))
            progress?(Double(f + 1) / Double(frames))
            if f % 10 == 0 { await Task.yield() }
        }
        input.markAsFinished()
        await writer.finishWriting()
        if writer.status != .completed { throw ExportError(message: writer.error?.localizedDescription ?? String(localized: "The video could not be created")) }
    }

    static func pixelBuffer(_ image: UIImage, pool: CVPixelBufferPool) -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
        guard let buffer, let cg = image.cgImage else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let ctx = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer),
                                  bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        ctx.setFillColor(UIColor.white.cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: ctx.width, height: ctx.height))
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: ctx.width, height: ctx.height))
        return buffer
    }

    // MARK: Import

    static let importTypes: [UTType] = ["glb", "gltf", "obj", "stl", "usdz", "usd", "usda", "usdc", "ply", "mtl", "png", "jpg", "jpeg", "bin"]
        .compactMap { UTType(filenameExtension: $0) }

    /// Imports one model (with optional companion files: .mtl, textures, .bin) as a new scene.
    static func importFiles(_ urls: [URL]) throws -> (id: String, version: Int, warnings: [String]) {
        var files: [String: Data] = [:]
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            guard size <= Scene3DImporter.maxFileBytes else { throw ExportError(message: String(localized: "\(url.lastPathComponent) is larger than 200 MB")) }
            files[url.lastPathComponent] = try Data(contentsOf: url)
        }
        let modelExts = ["glb", "gltf", "obj", "stl", "usdz", "usd", "usda", "usdc", "ply"]
        guard let main = files.keys.first(where: { modelExts.contains(($0 as NSString).pathExtension.lowercased()) }), let data = files[main] else {
            throw ExportError(message: String(localized: "No 3D model among the selected files (GLB, glTF, OBJ, STL, USDZ, USD, PLY)"))
        }
        let ext = (main as NSString).pathExtension.lowercased()
        var result: Scene3DImporter.Result
        if let format = Scene3DImporter.Format.from(fileExtension: ext) {
            result = try Scene3DImporter.load(data, format: format, name: main, companions: files.filter { $0.key != main })
        } else {
            result = try modelIO(data, name: main)
        }
        // Unique scene id (importing the same file twice keeps both).
        let base = result.document.id
        var id = base, n = 2
        while Scene3DStore.shared.meta(id) != nil { id = "\(base)-\(n)"; n += 1 }
        if id != base { result = rename(result, to: id) }
        let version = Scene3DStore.shared.saveImport(result, note: main)
        return (id, version, result.warnings)
    }

    static func rename(_ r: Scene3DImporter.Result, to id: String) -> Scene3DImporter.Result {
        var out = r
        out.document.id = id
        return out
    }

    /// USD, USDZ and PLY through Model I/O (world transforms baked in, base colors kept).
    static func modelIO(_ data: Data, name: String) throws -> Scene3DImporter.Result {
        let ext = (name as NSString).pathExtension.lowercased()
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("import-\(UUID().uuidString).\(ext)")
        try data.write(to: tmp)
        defer { try? FileManager.default.removeItem(at: tmp) }
        guard MDLAsset.canImportFileExtension(ext) else { throw ExportError(message: String(localized: "\(ext.uppercased()) files cannot be read on this iPhone")) }
        let asset = MDLAsset(url: tmp)
        let id = Scene3DDocument.sanitize((name as NSString).deletingPathExtension.lowercased().replacingOccurrences(of: " ", with: "-"))
        var doc = Scene3DDocument(id: id, title: (name as NSString).deletingPathExtension)
        doc.objects.append(Scene3DObject(id: id, name: doc.title, type: .group))
        var meshes: [String: Scene3DMesh] = [:]
        var warnings: [String] = []
        let list = asset.childObjects(of: MDLMesh.self).compactMap { $0 as? MDLMesh }
        for (i, m) in list.enumerated() {
            guard let pos = m.vertexAttributeData(forAttributeNamed: MDLVertexAttributePosition, as: .float3) else { continue }
            let normal = m.vertexAttributeData(forAttributeNamed: MDLVertexAttributeNormal, as: .float3)
            let uv = m.vertexAttributeData(forAttributeNamed: MDLVertexAttributeTextureCoordinate, as: .float2)
            let count = m.vertexCount
            let world = Scene3DMath.double(MDLTransform.globalTransform(with: m, atTime: 0))
            var base = Scene3DMesh()
            base.positions = (0..<count).map { k in let p = pos.map.bytes.advanced(by: k * pos.stride).assumingMemoryBound(to: Float.self); return SIMD3(p[0], p[1], p[2]) }
            if let normal { base.normals = (0..<count).map { k in let p = normal.map.bytes.advanced(by: k * normal.stride).assumingMemoryBound(to: Float.self); return SIMD3(p[0], p[1], p[2]) } }
            if let uv { base.uvs = (0..<count).map { k in let p = uv.map.bytes.advanced(by: k * uv.stride).assumingMemoryBound(to: Float.self); return SIMD2(p[0], p[1]) } }
            for (s, sub) in ((m.submeshes as? [MDLSubmesh]) ?? []).enumerated() where sub.geometryType == .triangles {
                var mesh = base
                let buffer = sub.indexBuffer(asIndexType: .uInt32)
                let raw = buffer.map().bytes.assumingMemoryBound(to: UInt32.self)
                mesh.indices = (0..<sub.indexCount).map { raw[$0] }
                mesh.sanitize()
                mesh = mesh.transformed(world)
                guard !mesh.isEmpty else { continue }
                let ref = "\(id)-\(i)-\(s).bin"
                var o = Scene3DObject(id: "\(id)/mesh-\(i)-\(s)", name: m.name.isEmpty ? doc.title : m.name, type: .mesh, parent: id)
                o.meshRef = ref
                if let prop = sub.material?.property(with: .baseColor) {
                    if prop.type == .float3 { let c = prop.float3Value; o.color = Scene3DColor(r: Double(c.x), g: Double(c.y), b: Double(c.z)).hex }
                    else if prop.type == .float4 { let c = prop.float4Value; o.color = Scene3DColor(r: Double(c.x), g: Double(c.y), b: Double(c.z)).hex }
                    else if prop.type == .color, let c = prop.color, let comps = c.components, comps.count >= 3 {
                        o.color = Scene3DColor(r: Double(comps[0]), g: Double(comps[1]), b: Double(comps[2])).hex
                    } else if prop.type == .texture || prop.type == .string || prop.type == .URL { warnings.append(String(localized: "Textures from USD files are not applied yet; base colors are used")) }
                }
                if let rough = sub.material?.property(with: .roughness), rough.type == .float { o.roughness = Double(rough.floatValue) }
                if let metal = sub.material?.property(with: .metallic), metal.type == .float { o.metallic = Double(metal.floatValue) }
                meshes[ref] = mesh
                doc.objects.append(o)
            }
        }
        guard !meshes.isEmpty else { throw ExportError(message: String(localized: "The file contains no readable triangle meshes")) }
        let tris = meshes.values.reduce(0) { $0 + $1.triangleCount }
        guard tris <= Scene3DImporter.maxTriangles else {
            throw ExportError(message: String(localized: "The model has \(tris) triangles – the limit on the iPhone is \(Scene3DImporter.maxTriangles)."))
        }
        doc.lights = Scene3DParser.defaultLights()
        return Scene3DImporter.Result(document: doc, meshes: meshes, textures: [:], warnings: Array(Set(warnings)))
    }
}
