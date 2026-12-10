//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import ImageIO
import UIKit

enum GIFFixtures {
    // Consecutive frames get different colors, so a delivered frame can be identified by its pixels.
    static let frameColors: [UIColor] = [.red, .green, .blue, .yellow, .magenta, .cyan]

    static let corruptData = Data("this is not an image".utf8)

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

    static func singleFrameGIFData(size: CGSize = CGSize(width: 4, height: 4)) -> Data {
        gifData(frameDelays: [0.1], size: size)
    }

    // A GIF header without any complete frame.
    static func truncatedGIFData() -> Data {
        Data(gifData(frameDelays: [0.1, 0.1]).prefix(24))
    }

    static func pngData(size: CGSize = CGSize(width: 4, height: 4)) -> Data {
        solidColorImage(size: size, color: .red).pngData() ?? Data()
    }

    // A zero logical screen width: ImageIO still counts the frames but reports no pixel size.
    static func gifDataWithoutPixelSize() -> Data {
        var data = gifData(frameDelays: [0.1, 0.1])
        data[6] = 0
        data[7] = 0
        return data
    }

    // MARK: - Hand-encoded GIFs

    // A frame of one color from the 4-color table: 0 black, 1 red, 2 green, 3 blue.
    struct Frame {
        var rect: CGRect
        var disposal: UInt8 = 1
        var colorIndex: UInt8 = 1
        // Marks the black color index as transparent, which the frame itself never uses.
        var hasTransparency = false
    }

    // Writes the image data without compression: a clear code before every pixel keeps the codes
    // at 3 bits and the LZW table empty. `includesExtraBlocks` adds an application extension, a
    // comment extension and local color tables.
    static func gifData(canvasSize: CGSize, frames: [Frame], includesExtraBlocks: Bool = false) -> Data {
        let palette: [UInt8] = [0, 0, 0, 255, 0, 0, 0, 255, 0, 0, 0, 255]
        func le16(_ value: CGFloat) -> [UInt8] { [UInt8(Int(value) & 0xff), UInt8(Int(value) >> 8 & 0xff)] }

        var bytes = [UInt8]("GIF89a".utf8) + le16(canvasSize.width) + le16(canvasSize.height) + [0xf1, 0, 0] + palette
        if includesExtraBlocks {
            bytes += [0x21, 0xff, 0x0b] + [UInt8]("NETSCAPE2.0".utf8) + [0x03, 0x01, 0x00, 0x00, 0x00]
            bytes += [0x21, 0xfe, 0x05] + [UInt8]("hello".utf8) + [0x00]
        }
        for frame in frames {
            bytes += [0x21, 0xf9, 0x04, frame.disposal << 2 | (frame.hasTransparency ? 1 : 0), 10, 0, 0, 0]
            bytes += [0x2c] + le16(frame.rect.minX) + le16(frame.rect.minY)
            bytes += le16(frame.rect.width) + le16(frame.rect.height)
            bytes += includesExtraBlocks ? [0x81] + palette : [0x00]

            var codes = [UInt8]()
            var bitBuffer = 0
            var bitCount = 0
            func emit(_ code: Int) {
                bitBuffer |= code << bitCount
                bitCount += 3
                while bitCount >= 8 {
                    codes.append(UInt8(bitBuffer & 0xff))
                    bitBuffer >>= 8
                    bitCount -= 8
                }
            }
            for _ in 0..<Int(frame.rect.width * frame.rect.height) {
                emit(4)
                emit(Int(frame.colorIndex))
            }
            emit(5)
            if bitCount > 0 { codes.append(UInt8(bitBuffer & 0xff)) }

            bytes.append(2)
            var offset = 0
            while offset < codes.count {
                let length = min(255, codes.count - offset)
                bytes.append(UInt8(length))
                bytes += codes[offset..<(offset + length)]
                offset += length
            }
            bytes.append(0)
        }
        bytes.append(0x3b)
        return Data(bytes)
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

    static func pixel(of image: UIImage) -> (red: UInt8, green: UInt8, blue: UInt8)? {
        guard let cgImage = image.cgImage else { return nil }
        var bytes = [UInt8](repeating: 0, count: 4)
        guard let context = CGContext(
            data: &bytes,
            width: 1,
            height: 1,
            bitsPerComponent: 8,
            bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return (bytes[0], bytes[1], bytes[2])
    }

    static func isFrame(_ image: UIImage, at index: Int) -> Bool {
        let expectedColor = frameColors[index % frameColors.count]
        guard let actual = pixel(of: image),
              let expected = pixel(of: solidColorImage(size: CGSize(width: 1, height: 1), color: expectedColor)) else {
            return false
        }
        return actual == expected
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
