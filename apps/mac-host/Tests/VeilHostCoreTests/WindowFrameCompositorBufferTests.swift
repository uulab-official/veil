import Compression
import CoreGraphics
import Foundation
import Testing

@testable import VeilHostCore

/// The compositor keeps each window in two bitmaps that take turns. These tests check that what it hands out
/// is always exactly what one bitmap receiving every tile would show.
@Suite("Window frame compositor buffers")
struct WindowFrameCompositorBufferTests {
    private static let width = 24
    private static let height = 16

    @Test("Images match a single-buffer reference through any order of tiles and presents")
    func matchesReference() throws {
        var generator = SeededGenerator(seed: 0x5EED)
        for round in 0..<20 {
            let compositor = WindowFrameCompositor()
            var reference = [UInt32](repeating: 0, count: Self.width * Self.height)
            var sequence = 1
            let keyColor = UInt32.random(in: 0...0xFFFFFF, using: &generator)
            try #require(compositor.apply(Self.tile(sequence: sequence, keyFrame: true, x: 0, y: 0, w: Self.width, h: Self.height, color: keyColor)) == .composited(generation: 1))
            Self.paint(&reference, x: 0, y: 0, w: Self.width, h: Self.height, color: keyColor)

            for _ in 0..<60 {
                if Int.random(in: 0..<3, using: &generator) == 0 {
                    let image = try #require(compositor.image(for: "w"))
                    #expect(Self.pixels(of: image) == reference, "round \(round)")
                    if Bool.random(using: &generator) {
                        // A second look without drawing between must hand out the same picture.
                        #expect(Self.pixels(of: try #require(compositor.image(for: "w"))) == reference)
                    }
                    continue
                }
                sequence += 1
                let keyFrame = Int.random(in: 0..<15, using: &generator) == 0
                let x = keyFrame ? 0 : Int.random(in: 0..<Self.width, using: &generator)
                let y = keyFrame ? 0 : Int.random(in: 0..<Self.height, using: &generator)
                let w = keyFrame ? Self.width : Int.random(in: 1...(Self.width - x), using: &generator)
                let h = keyFrame ? Self.height : Int.random(in: 1...(Self.height - y), using: &generator)
                let color = UInt32.random(in: 0...0xFFFFFF, using: &generator)
                let result = compositor.apply(Self.tile(sequence: sequence, keyFrame: keyFrame, x: x, y: y, w: w, h: h, color: color))
                guard case .composited = result else {
                    Issue.record("tile was not composited: \(result)")
                    return
                }
                Self.paint(&reference, x: x, y: y, w: w, h: h, color: color)
            }
            #expect(Self.pixels(of: try #require(compositor.image(for: "w"))) == reference, "round \(round)")
        }
    }

    @Test("An image handed out keeps its pixels while later tiles arrive")
    func handedOutImageIsStable() throws {
        let compositor = WindowFrameCompositor()
        _ = compositor.apply(Self.tile(sequence: 1, keyFrame: true, x: 0, y: 0, w: Self.width, h: Self.height, color: 0x112233))
        let first = try #require(compositor.image(for: "w"))
        let before = Self.pixels(of: first)

        _ = compositor.apply(Self.tile(sequence: 2, keyFrame: false, x: 2, y: 3, w: 5, h: 4, color: 0xAABBCC))
        _ = compositor.image(for: "w")
        _ = compositor.apply(Self.tile(sequence: 3, keyFrame: false, x: 0, y: 0, w: 4, h: 4, color: 0x445566))

        #expect(Self.pixels(of: first) == before)
    }

    // MARK: Helpers

    private static func tile(sequence: Int, keyFrame: Bool, x: Int, y: Int, w: Int, h: Int, color: UInt32) -> WindowFrameTile {
        WindowFrameTile(
            windowId: "w",
            sequence: sequence,
            surfaceWidth: width,
            surfaceHeight: height,
            scale: 1,
            isKeyFrame: keyFrame,
            rect: WindowFrameTileRect(x: x, y: y, width: w, height: h),
            payload: deflate(bgra(count: w * h, color: color)),
            payloadFormat: VeilFrameChannelCodec.bgraDeflateFormat
        )
    }

    /// `color` as 0xRRGGBB, laid out as the codec's B, G, R, unused bytes.
    private static func bgra(count: Int, color: UInt32) -> Data {
        var bytes = Data(capacity: count * 4)
        for _ in 0..<count {
            bytes.append(contentsOf: [UInt8(color & 0xFF), UInt8((color >> 8) & 0xFF), UInt8((color >> 16) & 0xFF), 0xFF])
        }
        return bytes
    }

    private static func deflate(_ data: Data) -> Data {
        var output = Data(count: data.count + 1024)
        let written = output.withUnsafeMutableBytes { destination in
            data.withUnsafeBytes { source in
                compression_encode_buffer(
                    destination.bindMemory(to: UInt8.self).baseAddress!, destination.count,
                    source.bindMemory(to: UInt8.self).baseAddress!, data.count,
                    nil, COMPRESSION_ZLIB
                )
            }
        }
        return output.prefix(written)
    }

    private static func paint(_ pixels: inout [UInt32], x: Int, y: Int, w: Int, h: Int, color: UInt32) {
        for row in y..<(y + h) {
            for column in x..<(x + w) {
                pixels[row * width + column] = color
            }
        }
    }

    /// The image's pixels as 0xRRGGBB, top row first.
    private static func pixels(of image: CGImage) -> [UInt32] {
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        bytes.withUnsafeMutableBytes { buffer in
            let context = CGContext(
                data: buffer.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
            )!
            context.setBlendMode(.copy)
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        return (0..<(width * height)).map { (index: Int) -> UInt32 in
            // One term per line: a single chained expression took the CI compiler too long to type-check.
            let blue: UInt32 = UInt32(bytes[index * 4])
            let green: UInt32 = UInt32(bytes[index * 4 + 1])
            let red: UInt32 = UInt32(bytes[index * 4 + 2])
            return blue | (green << 8) | (red << 16)
        }
    }
}

/// A small deterministic generator, so a failure repeats.
struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }
}

@Suite("Coalesced main actor flush")
@MainActor
struct CoalescedMainActorFlushTests {
    @Test("Keys marked together are flushed once each, in order")
    func flushesEachKeyOnce() async {
        var flushed: [String] = []
        let flush = CoalescedMainActorFlush<String> { flushed.append($0) }

        flush.mark("a")
        flush.mark("b")
        flush.mark("a")
        #expect(flushed.isEmpty)
        for _ in 0..<20 where flushed.isEmpty {
            await Task.yield()
        }
        #expect(flushed == ["a", "b"])

        flush.mark("a")
        for _ in 0..<20 where flushed.count < 3 {
            await Task.yield()
        }
        #expect(flushed == ["a", "b", "a"])
    }
}
