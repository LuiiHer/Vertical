import Foundation
import CoreGraphics
import ImageIO

enum AdaptiveFavicon: Int {
    case original, lightGlyph, darkGlyph

    private static let queue = DispatchQueue(label: "com.vertical.favicon-classification", qos: .utility)
    private static let byteLimit = 512 * 1024
    private static var cache: [String: (value: Self, bytes: Int)] = [:]
    private static var order: [String] = []
    private static var bytes = 0

    static func trimCache() {
        queue.async {
            cache.removeAll()
            order.removeAll()
            bytes = 0
        }
    }

    static func classify(_ uri: String) async -> Self {
        guard uri.utf8.count <= 131_072, uri.hasPrefix("data:image/") else { return .original }
        return await withCheckedContinuation { continuation in
            queue.async {
                if LocalFaviconHelper.isScopedPresentation(uri) {
                    continuation.resume(returning: classifyUncached(uri))
                    return
                }
                if let entry = cache[uri] {
                    continuation.resume(returning: entry.value)
                    return
                }
                let result = classifyUncached(uri)
                let cost = uri.utf16.count * 2 + MemoryLayout<Self>.stride
                while !order.isEmpty && (order.count >= 150 || bytes + cost > byteLimit) {
                    bytes -= cache.removeValue(forKey: order.removeFirst())?.bytes ?? 0
                }
                cache[uri] = (result, cost)
                order.append(uri)
                bytes += cost
                continuation.resume(returning: result)
            }
        }
    }

    private static func classifyUncached(_ uri: String) -> Self {
        guard let comma = uri.firstIndex(of: ","), uri[..<comma].hasSuffix(";base64"),
              let data = Data(base64Encoded: String(uri[uri.index(after: comma)...])),
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) == 1,
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: 32
              ] as CFDictionary) else { return .original }
        let width = image.width, height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        return pixels.withUnsafeMutableBytes { buffer in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(data: buffer.baseAddress, width: width, height: height,
                                          bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
                                          bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue |
                                            CGImageAlphaInfo.premultipliedLast.rawValue) else { return .original }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            var clear = 0, light = 0, dark = 0, samples = 0, clearEdge = 0, edge = 0
            for pixel in 0..<(width * height) {
                let offset = pixel * 4
                let alpha = Int(buffer[offset + 3])
                if pixel < width || pixel >= width * (height - 1) || pixel % width == 0 || pixel % width == width - 1 {
                    edge += 1
                    if alpha <= 12 { clearEdge += 1 }
                }
                if alpha <= 12 { clear += 1 }
                guard alpha >= 128 else { continue }
                samples += 1
                let red = Int(buffer[offset]) * 255 / alpha
                let green = Int(buffer[offset + 1]) * 255 / alpha
                let blue = Int(buffer[offset + 2]) * 255 / alpha
                let low = min(red, green, blue)
                let high = max(red, green, blue)
                guard high - low <= 16 else { return .original }
                if low >= 220 { light += 1 }
                if high <= 38 { dark += 1 }
            }
            // Preserve tiles, including rounded tiles with transparent corners.
            guard clear * 4 >= width * height, clearEdge * 4 >= edge * 3, samples >= 4 else { return .original }
            if light == samples { return .lightGlyph }
            if dark == samples { return .darkGlyph }
            return .original
        }
    }

    static func tint(_ glyph: Self, backgrounds: ClosedRange<Double>) -> Self {
        switch glyph {
        case .lightGlyph:
            return 1.05 / (backgrounds.upperBound + 0.05) < 3
                && (backgrounds.lowerBound + 0.05) / 0.05 >= 4.5 ? .darkGlyph : .original
        case .darkGlyph:
            return (backgrounds.lowerBound + 0.05) / 0.05 < 3
                && 1.05 / (backgrounds.upperBound + 0.05) >= 4.5 ? .lightGlyph : .original
        case .original:
            return .original
        }
    }
}
