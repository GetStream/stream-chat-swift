//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import ImageIO
import UIKit

enum GIFFixtures {
    // Consecutive frames get different colors, so a delivered frame can be identified by its pixels.
    static let frameColors: [UIColor] = [.red, .green, .blue, .yellow, .magenta, .cyan]

    static func gifData(frameDelays: [TimeInterval], size: CGSize = CGSize(width: 4, height: 4)) -> Data {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data,
            "com.compuserve.gif" as CFString,
            frameDelays.count,
            nil
        ) else {
            return Data()
        }
        for (index, delay) in frameDelays.enumerated() {
            guard let frame = solidColorImage(size: size, color: frameColors[index % frameColors.count]).cgImage else {
                continue
            }
            let frameProperties = [
                kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: delay]
            ]
            CGImageDestinationAddImage(destination, frame, frameProperties as CFDictionary)
        }
        CGImageDestinationFinalize(destination)
        return data as Data
    }

    static func pngData(size: CGSize = CGSize(width: 4, height: 4)) -> Data {
        solidColorImage(size: size, color: .red).pngData() ?? Data()
    }

    // The pixel at a top-left based position, premultiplied.
    static func rgba(of image: UIImage, x: Int, y: Int) -> [UInt8]? {
        guard let cgImage = image.cgImage else { return nil }
        let width = cgImage.width
        let height = cgImage.height
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        guard let context = CGContext(
            data: &bytes,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        let offset = (y * width + x) * 4
        return Array(bytes[offset..<(offset + 4)])
    }

    static func isFrame(_ image: UIImage, at index: Int) -> Bool {
        let expectedColor = frameColors[index % frameColors.count]
        let expected = rgba(of: solidColorImage(size: CGSize(width: 1, height: 1), color: expectedColor), x: 0, y: 0)
        return expected != nil && rgba(of: image, x: 0, y: 0) == expected
    }

    static func solidColorImage(size: CGSize, color: UIColor) -> UIImage {
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            color.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
    }
}
