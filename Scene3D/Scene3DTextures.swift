import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

/// Procedural textures (checker, bricks, wood …) drawn with Core Graphics. The same PNG is used by
/// the viewport and embedded in exports, so a brick wall stays a brick wall in Blender or Unity.
public enum Scene3DTextures {
    public static let size = 256

    public static func patternPNG(_ m: Scene3DMaterial) -> Data? {
        guard let pattern = m.pattern, let image = patternImage(pattern, base: m.color, accent: m.patternColor ?? darker(m.color)) else { return nil }
        return png(image)
    }

    static func darker(_ c: Scene3DColor) -> Scene3DColor { Scene3DColor(r: c.r * 0.6, g: c.g * 0.6, b: c.b * 0.6) }

    public static func patternImage(_ pattern: Scene3DPattern, base: Scene3DColor, accent: Scene3DColor) -> CGImage? {
        let n = size
        guard let ctx = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        func set(_ c: Scene3DColor) { ctx.setFillColor(red: c.r, green: c.g, blue: c.b, alpha: 1) }
        let s = CGFloat(n)
        set(base)
        ctx.fill(CGRect(x: 0, y: 0, width: s, height: s))
        set(accent)
        switch pattern {
        case .checker:
            for i in 0..<8 { for k in 0..<8 where (i + k) % 2 == 0 { ctx.fill(CGRect(x: CGFloat(i) * s / 8, y: CGFloat(k) * s / 8, width: s / 8, height: s / 8)) } }
        case .stripes:
            for i in stride(from: 0, to: 16, by: 2) { ctx.fill(CGRect(x: 0, y: CGFloat(i) * s / 16, width: s, height: s / 16)) }
        case .grid:
            let line: CGFloat = 6
            for i in 0..<8 {
                ctx.fill(CGRect(x: CGFloat(i) * s / 8, y: 0, width: line, height: s))
                ctx.fill(CGRect(x: 0, y: CGFloat(i) * s / 8, width: s, height: line))
            }
        case .tiles:
            let line: CGFloat = 4
            for i in 0..<4 {
                ctx.fill(CGRect(x: CGFloat(i) * s / 4, y: 0, width: line, height: s))
                ctx.fill(CGRect(x: 0, y: CGFloat(i) * s / 4, width: s, height: line))
            }
        case .bricks:
            let rows = 8, mortar: CGFloat = 5
            for r in 0..<rows {
                let y = CGFloat(r) * s / CGFloat(rows)
                ctx.fill(CGRect(x: 0, y: y, width: s, height: mortar))
                let offset: CGFloat = r % 2 == 0 ? 0 : s / 8
                for b in 0...4 { ctx.fill(CGRect(x: offset + CGFloat(b) * s / 4, y: y, width: mortar, height: s / CGFloat(rows))) }
            }
        case .noise:
            var rng = SplitMix(seed: 42)
            for _ in 0..<1_400 {
                let r = CGFloat(rng.range(2, 9))
                ctx.setAlpha(CGFloat(rng.range(0.25, 0.8)))
                ctx.fillEllipse(in: CGRect(x: CGFloat(rng.range(0, Double(n))), y: CGFloat(rng.range(0, Double(n))), width: r, height: r))
            }
            ctx.setAlpha(1)
        case .wood:
            var rng = SplitMix(seed: 7)
            ctx.setStrokeColor(red: accent.r, green: accent.g, blue: accent.b, alpha: 0.75)
            for i in 0..<28 {
                let y0 = CGFloat(i) * s / 28
                ctx.setLineWidth(CGFloat(rng.range(1, 3.5)))
                ctx.move(to: CGPoint(x: 0, y: y0))
                var x: CGFloat = 0
                while x < s { x += 16; ctx.addLine(to: CGPoint(x: x, y: y0 + CGFloat(sin(Double(x) / 40 + Double(i)) * 3))) }
                ctx.strokePath()
            }
        }
        return ctx.makeImage()
    }

    public static func png(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return data as Data
    }

    /// Downscales large imported textures (memory, GPU) and re-encodes as PNG or JPEG.
    public static func limited(_ data: Data, maxSize: Int = 2_048) -> Data {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int, let h = props[kCGImagePropertyPixelHeight] as? Int,
              max(w, h) > maxSize else { return data }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: maxSize,
                                        kCGImageSourceCreateThumbnailWithTransform: true]
        guard let thumb = CGImageSourceCreateThumbnailAtIndex(src, 0, options as CFDictionary), let out = png(thumb) else { return data }
        return out
    }

    /// sRGB (hex colors) ↔ linear (glTF, USD).
    public static func linear(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
    public static func srgb(_ c: Double) -> Double { c <= 0.0031308 ? c * 12.92 : 1.055 * pow(c, 1 / 2.4) - 0.055 }

    public static func isPNG(_ d: Data) -> Bool { d.starts(with: [0x89, 0x50, 0x4E, 0x47]) }
}
