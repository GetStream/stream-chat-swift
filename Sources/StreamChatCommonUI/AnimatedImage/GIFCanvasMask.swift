//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import CoreGraphics
import Foundation

// The part of the canvas that frames have painted when each frame shows, read from the GIF's
// block structure without decoding the image data. ImageIO fills the rest of an opaque GIF with
// black, while browsers leave it transparent. Rects use the GIF's top-left origin.
struct GIFCanvasMask: Sendable {
    // Bounds the work and memory for unusual or hostile frame layouts.
    private static let maximumRectCount = 64

    let canvasSize: CGSize
    let frameCount: Int
    let needsMasking: Bool

    // `nil` where the frame's painted region covers the whole canvas.
    private let paintedRects: [[CGRect]?]

    init?(data: Data) {
        guard let frames = data.withUnsafeBytes({ Self.frames(in: $0) }) else { return nil }
        let canvas = CGRect(origin: .zero, size: frames.canvasSize)
        var painted = [CGRect]()
        var paintedRects = [[CGRect]?]()
        for frame in frames.frames {
            let before = painted
            let frameRect = frame.rect.intersection(canvas)
            var shown = painted.filter { !frameRect.contains($0) }
            if !frameRect.isEmpty {
                shown.append(frameRect)
            }
            guard shown.count <= Self.maximumRectCount else { return nil }
            paintedRects.append(shown.contains(canvas) ? nil : shown)

            switch frame.disposal {
            case 2:
                painted = shown.flatMap { Self.subtract(frame.rect, from: $0) }
                guard painted.count <= Self.maximumRectCount else { return nil }
            case 3:
                painted = before
            default:
                painted = shown
            }
        }
        canvasSize = frames.canvasSize
        frameCount = paintedRects.count
        needsMasking = paintedRects.contains { $0 != nil }
        self.paintedRects = paintedRects
    }

    func paintedRects(at index: Int) -> [CGRect]? {
        guard paintedRects.indices.contains(index) else { return nil }
        return paintedRects[index]
    }

    // MARK: - Private

    private struct Frame {
        let rect: CGRect
        let disposal: UInt8
    }

    private static func frames(in bytes: UnsafeRawBufferPointer) -> (canvasSize: CGSize, frames: [Frame])? {
        var reader = Reader(bytes: bytes)
        guard let signature = reader.read(6), signature.starts(with: Array("GIF".utf8)),
              let width = reader.readUInt16(),
              let height = reader.readUInt16(),
              let packed = reader.readByte(),
              reader.skip(2) else { return nil }
        if packed & 0x80 != 0 {
            guard reader.skip(colorTableSize(packed)) else { return nil }
        }

        var frames = [Frame]()
        var disposal: UInt8 = 0
        while let introducer = reader.readByte() {
            switch introducer {
            case 0x21:
                guard let label = reader.readByte() else { return nil }
                if label == 0xf9 {
                    guard let size = reader.readByte(), size >= 1,
                          let fields = reader.read(Int(size))?.first else { return nil }
                    disposal = fields >> 2 & 0x07
                }
                guard reader.skipSubBlocks() else { return nil }
            case 0x2c:
                guard let x = reader.readUInt16(),
                      let y = reader.readUInt16(),
                      let frameWidth = reader.readUInt16(),
                      let frameHeight = reader.readUInt16(),
                      let packed = reader.readByte() else { return nil }
                if packed & 0x80 != 0 {
                    guard reader.skip(colorTableSize(packed)) else { return nil }
                }
                guard reader.skip(1), reader.skipSubBlocks() else { return nil }
                let rect = CGRect(x: x, y: y, width: frameWidth, height: frameHeight)
                frames.append(Frame(rect: rect, disposal: disposal))
                disposal = 0
            case 0x3b:
                return (CGSize(width: width, height: height), frames)
            default:
                return nil
            }
        }
        return nil
    }

    private static func colorTableSize(_ packed: UInt8) -> Int {
        3 << (Int(packed & 0x07) + 1)
    }

    // The parts of `rect` outside `hole`, as up to 4 rects.
    private static func subtract(_ hole: CGRect, from rect: CGRect) -> [CGRect] {
        let overlap = rect.intersection(hole)
        guard !overlap.isEmpty else { return [rect] }
        let pieces = [
            CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: overlap.minY - rect.minY),
            CGRect(x: rect.minX, y: overlap.maxY, width: rect.width, height: rect.maxY - overlap.maxY),
            CGRect(x: rect.minX, y: overlap.minY, width: overlap.minX - rect.minX, height: overlap.height),
            CGRect(x: overlap.maxX, y: overlap.minY, width: rect.maxX - overlap.maxX, height: overlap.height)
        ]
        return pieces.filter { $0.width > 0 && $0.height > 0 }
    }

    private struct Reader {
        let bytes: UnsafeRawBufferPointer
        var offset = 0

        mutating func readByte() -> UInt8? {
            guard offset < bytes.count else { return nil }
            defer { offset += 1 }
            return bytes[offset]
        }

        mutating func readUInt16() -> Int? {
            guard let low = readByte(), let high = readByte() else { return nil }
            return Int(high) << 8 | Int(low)
        }

        mutating func read(_ count: Int) -> Slice<UnsafeRawBufferPointer>? {
            guard count >= 0, offset + count <= bytes.count else { return nil }
            defer { offset += count }
            return bytes[offset..<(offset + count)]
        }

        mutating func skip(_ count: Int) -> Bool {
            read(count) != nil
        }

        mutating func skipSubBlocks() -> Bool {
            while let size = readByte() {
                if size == 0 { return true }
                guard skip(Int(size)) else { return false }
            }
            return false
        }
    }
}
