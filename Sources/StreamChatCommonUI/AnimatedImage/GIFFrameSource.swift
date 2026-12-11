//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import ImageIO
import StreamChat
import UIKit
import UniformTypeIdentifiers

// The metadata is parsed once at init and immutable afterwards. Every buffer over a source
// decodes on its serial `decodeQueue`, so a cancelled buffer's last decode never overlaps the
// next buffer's. The image source holds ImageIO's canvas at the GIF's full size, so it can be
// discarded, and the next decode creates it again from the data.
final class GIFFrameSource: @unchecked Sendable {
    let decodeQueue = DispatchQueue(label: "io.getstream.StreamChatCommonUI.GIFFrameSource", qos: .userInitiated)
    let frameCount: Int
    let frameDelays: [TimeInterval]
    let bytesPerFrame: Int
    let pixelSize: CGSize
    let decodedPixelSize: CGSize

    private static let defaultDelay: TimeInterval = 0.1
    // Browsers treat delays at or below this as "as fast as possible" and replace them.
    private static let minimumDelay: TimeInterval = 0.01
    static let maximumPixelSize = 4096

    private let data: Data
    private let imageSource: AllocatedUnfairLock<CGImageSource?>
    private let maxPixelSize: Int
    private let canvasMask: GIFCanvasMask?

    init?(data: Data, targetPixelSize: CGSize?, maximumPixelSize: Int = GIFFrameSource.maximumPixelSize) {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              Self.isGIF(source),
              let pixelSize = Self.pixelSize(of: source) else { return nil }
        let frameCount = CGImageSourceGetCount(source)
        guard frameCount > 0 else { return nil }

        self.data = data
        imageSource = AllocatedUnfairLock(source)
        self.frameCount = frameCount
        frameDelays = (0..<frameCount).map { Self.delay(of: source, at: $0) }

        self.pixelSize = pixelSize
        maxPixelSize = Self.maxPixelSize(
            pixelSize: pixelSize,
            targetPixelSize: targetPixelSize,
            maximumPixelSize: maximumPixelSize
        )
        decodedPixelSize = Self.decodedSize(pixelSize: pixelSize, maxPixelSize: maxPixelSize)
        bytesPerFrame = Int(decodedPixelSize.width * decodedPixelSize.height) * 4

        let canvasMask = GIFCanvasMask(data: data)
        if let canvasMask, canvasMask.needsMasking, canvasMask.frameCount == frameCount, canvasMask.canvasSize == pixelSize {
            self.canvasMask = canvasMask
        } else {
            self.canvasMask = nil
        }
    }

    static func decodedPixelSize(pixelSize: CGSize, targetPixelSize: CGSize?) -> CGSize {
        decodedSize(
            pixelSize: pixelSize,
            maxPixelSize: maxPixelSize(pixelSize: pixelSize, targetPixelSize: targetPixelSize, maximumPixelSize: maximumPixelSize)
        )
    }

    var hasImageSource: Bool {
        imageSource.withLock { $0 != nil }
    }

    func discardImageSource() {
        imageSource.withLock { $0 = nil }
    }

    func decodeFrame(at index: Int) -> UIImage? {
        guard index >= 0, index < frameCount,
              let source = imageSource.withLock({ source in
                  if source == nil {
                      source = CGImageSourceCreateWithData(data as CFData, nil)
                  }
                  return source
              }) else { return nil }
        // A thumbnail, even at the native size, is a bitmap of its own, while an image at index
        // stays tied to the source's decoder.
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, index, options as CFDictionary) else { return nil }
        let frame = canvasMask?.paintedRects(at: index).flatMap { masked(cgImage, to: $0) } ?? cgImage
        return UIImage(cgImage: frame, scale: 1, orientation: .up)
    }

    // MARK: - Private

    // Clears the pixels no frame has painted, which ImageIO fills with black in an opaque frame.
    private func masked(_ image: CGImage, to paintedRects: [CGRect]) -> CGImage? {
        guard [.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo),
              let context = CGContext(
                  data: nil,
                  width: image.width,
                  height: image.height,
                  bitsPerComponent: 8,
                  bytesPerRow: 0,
                  space: image.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpaceCreateDeviceRGB(),
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else { return nil }
        let scaleX = CGFloat(image.width) / pixelSize.width
        let scaleY = CGFloat(image.height) / pixelSize.height
        let clipRects = paintedRects.map { rect in
            let minX = (rect.minX * scaleX).rounded()
            let maxX = (rect.maxX * scaleX).rounded()
            let minY = (CGFloat(image.height) - rect.maxY * scaleY).rounded()
            let maxY = (CGFloat(image.height) - rect.minY * scaleY).rounded()
            return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
        }.filter { !$0.isEmpty }
        if !clipRects.isEmpty {
            context.clip(to: clipRects)
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        return context.makeImage()
    }

    private static func isGIF(_ source: CGImageSource) -> Bool {
        guard let uti = CGImageSourceGetType(source) as String? else { return false }
        if #available(iOS 14, *) {
            return uti == UTType.gif.identifier
        } else {
            return uti == "com.compuserve.gif"
        }
    }

    private static func delay(of source: CGImageSource, at index: Int) -> TimeInterval {
        let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
        let gifProperties = properties?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
        let unclamped = (gifProperties?[kCGImagePropertyGIFUnclampedDelayTime] as? NSNumber)?.doubleValue
        let clamped = (gifProperties?[kCGImagePropertyGIFDelayTime] as? NSNumber)?.doubleValue
        guard let delay = unclamped ?? clamped, delay > minimumDelay else { return defaultDelay }
        return delay
    }

    private static func pixelSize(of source: CGImageSource) -> CGSize? {
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue,
              let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue,
              width > 0, height > 0 else {
            return nil
        }
        return CGSize(width: width, height: height)
    }

    // The longest side the decoded frames may have. With a target, the frames cover it, as with
    // aspect fill, without upscaling.
    private static func maxPixelSize(pixelSize: CGSize, targetPixelSize: CGSize?, maximumPixelSize: Int) -> Int {
        let nativeLongestSide = max(pixelSize.width, pixelSize.height)
        guard let targetPixelSize, targetPixelSize != .zero else {
            return min(Int(nativeLongestSide.rounded()), maximumPixelSize)
        }
        let fillScale = min(1, max(targetPixelSize.width / pixelSize.width, targetPixelSize.height / pixelSize.height))
        let longestSide = min(nativeLongestSide * fillScale, CGFloat(maximumPixelSize))
        return max(1, Int(longestSide.rounded()))
    }

    private static func decodedSize(pixelSize: CGSize, maxPixelSize: Int) -> CGSize {
        let longestSide = max(pixelSize.width, pixelSize.height)
        guard longestSide > CGFloat(maxPixelSize) else { return pixelSize }
        let scale = CGFloat(maxPixelSize) / longestSide
        return CGSize(width: (pixelSize.width * scale).rounded(), height: (pixelSize.height * scale).rounded())
    }
}
