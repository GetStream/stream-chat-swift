//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import ImageIO
@testable import StreamChatCommonUI
import UIKit
import XCTest

final class GIFFrameSource_Tests: XCTestCase {
    func test_init_withDataThatIsNotAGIF_returnsNil() {
        XCTAssertNil(GIFFrameSource(data: Data("not an image".utf8), targetPixelSize: nil))
        XCTAssertNil(GIFFrameSource(data: GIFFixtures.pngData(), targetPixelSize: nil))
    }

    func test_decodeFrame_returnsEachFrame() throws {
        let source = try XCTUnwrap(GIFFrameSource(data: GIFFixtures.gifData(frameDelays: [0.1, 0.1, 0.1]), targetPixelSize: nil))

        XCTAssertEqual(source.frameCount, 3)
        for index in 0..<3 {
            let frame = try XCTUnwrap(source.decodeFrame(at: index))
            XCTAssertTrue(GIFFixtures.isFrame(frame, at: index), "frame \(index) has unexpected pixels")
        }
    }

    func test_decodeFrame_withTargetSize_coversItWithoutUpscaling() {
        let data = GIFFixtures.gifData(frameDelays: [0.1, 0.1], size: CGSize(width: 40, height: 20))

        let smaller = GIFFrameSource(data: data, targetPixelSize: CGSize(width: 10, height: 10))
        let larger = GIFFrameSource(data: data, targetPixelSize: CGSize(width: 400, height: 400))

        XCTAssertEqual(smaller?.decodeFrame(at: 0)?.size, CGSize(width: 20, height: 10))
        XCTAssertEqual(smaller?.bytesPerFrame, 20 * 10 * 4)
        XCTAssertEqual(larger?.decodeFrame(at: 0)?.size, CGSize(width: 40, height: 20))
    }

    func test_decodedPixelSize_neverExceedsTheMaximum() {
        let data = GIFFixtures.gifData(frameDelays: [0.1, 0.1], size: CGSize(width: 5000, height: 10))

        XCTAssertEqual(GIFFrameSource(data: data, targetPixelSize: nil)?.decodedPixelSize.width, 4096)
    }

    func test_decodeFrame_afterDiscardImageSource_decodesFromTheData() throws {
        let source = try XCTUnwrap(GIFFrameSource(data: GIFFixtures.gifData(frameDelays: [0.1, 0.1]), targetPixelSize: nil))
        source.discardImageSource()
        XCTAssertFalse(source.hasImageSource)

        let frame = try XCTUnwrap(source.decodeFrame(at: 1))

        XCTAssertTrue(GIFFixtures.isFrame(frame, at: 1))
        XCTAssertTrue(source.hasImageSource)
    }
}

enum GIFFixtures {
    /// Consecutive frames get different colors, so a delivered frame can be identified by its pixels.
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

    /// The pixel at a top-left based position, premultiplied.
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
