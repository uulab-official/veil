import Compression
import CoreGraphics
import Foundation
import ImageIO

/// Keeps one composited surface per mirrored window and applies incoming tiles to it.
///
/// This is what makes dirty-rect tiles possible: the guest sends only the region that changed, and the
/// authoritative full-window image lives here. It also removes the host's per-frame full-surface PNG
/// decode, because only the tile is decoded.
///
/// A tile that cannot be safely composited is rejected rather than approximated. Drawing a tile onto a
/// surface of the wrong size, or onto no surface at all, produces a plausible-looking but wrong window,
/// which is far harder to diagnose than a window that visibly waits for a key frame.
public final class WindowFrameCompositor: @unchecked Sendable {
    public enum ApplyResult: Equatable, Sendable {
        /// The surface now reflects this tile.
        case composited(generation: Int)
        /// The tile could not be applied and a key frame is required before this window can be shown.
        case needsKeyFrame(reason: RejectionReason)
    }

    public enum RejectionReason: String, Equatable, Sendable {
        /// A tile arrived before any key frame, so there is nothing to composite onto.
        case noSurface
        /// The declared surface size changed without a key frame to re-establish it.
        case surfaceSizeChanged
        /// The tile payload could not be decoded as an image.
        case undecodablePayload
        /// The decoded image dimensions disagree with the declared rectangle.
        case payloadRectMismatch
        /// A delta skipped or repeated a sequence number, so the retained surface is no longer a
        /// trustworthy base for this update.
        case sequenceGap
    }

    /// A window's pixels, kept in two bitmaps that take turns.
    ///
    /// Handing out an image of a bitmap context shares its pixels until the context is drawn into again, and
    /// that next draw copied the whole surface: every frame shown cost a full-window copy on the main thread.
    /// Tiles now go into one bitmap while the image last shown comes from the other, so a draw never touches
    /// pixels an image still shares. Bringing the drawing bitmap up to date copies only the rectangles the
    /// other one received since, which for typing or a blinking caret is a few hundred pixels.
    private struct Surface {
        var buffers: [CGContext?]
        /// The bitmap tiles go into.
        var drawIndex: Int
        var width: Int
        var height: Int
        var sequence: Int
        var generation: Int
        /// Rectangles (guest coordinates, top-left origin) the other bitmap has and the drawing one lacks.
        var missingFromDrawBuffer: [TileRect]
        /// Rectangles drawn since the last image was handed out.
        var drawnSincePresent: [TileRect]
        /// The image last handed out, while nothing was drawn since.
        var presented: CGImage?
        /// The image of the other bitmap, kept until the drawing bitmap has copied what it lacks from it.
        var syncSource: CGImage?

        var fullRect: TileRect {
            TileRect(x: 0, y: 0, width: width, height: height)
        }
    }

    struct TileRect: Equatable {
        var x: Int
        var y: Int
        var width: Int
        var height: Int

        func contains(_ other: TileRect) -> Bool {
            other.x >= x && other.y >= y
                && other.x + other.width <= x + width
                && other.y + other.height <= y + height
        }

        func union(_ other: TileRect) -> TileRect {
            let minX = min(x, other.x)
            let minY = min(y, other.y)
            return TileRect(
                x: minX,
                y: minY,
                width: max(x + width, other.x + other.width) - minX,
                height: max(y + height, other.y + other.height) - minY
            )
        }
    }

    /// Past this many rectangles, a list collapses to the one rectangle around them all.
    static let rectangleListLimit = 32

    /// How many window surfaces are kept at once.
    ///
    /// Each surface is a full-resolution bitmap, so the count is a memory bound, not a preference. Callers do
    /// not all provide one: the app path only composites tiles whose window id matches a tracked mirror
    /// session, but `veil-vmctl frame-pipeline-measure` composites straight off the guest channel with no such
    /// gate. A guest inventing a fresh window id per message would otherwise allocate a new surface for each.
    ///
    /// 16 is twice the per-app window bound, so it is above anything the app path can produce while still
    /// bounding the diagnostic path.
    public static let maximumSurfaceCount = 16

    private let lock = NSLock()
    private var surfacesByWindowId: [String: Surface] = [:]
    /// Least-recently-composited first. Kept alongside the dictionary so the bound can evict rather than
    /// refuse: a window whose surface was evicted asks for a key frame through the existing `.noSurface`
    /// path, which is already how a window that has never had a surface behaves.
    private var surfaceOrder: [String] = []
    private let decodeImage: @Sendable (Data) -> CGImage?

    public init(decodeImage: @escaping @Sendable (Data) -> CGImage? = WindowFrameCompositor.decodePNG) {
        self.decodeImage = decodeImage
    }

    /// Decodes a tile's payload. Safe on any thread, so a caller can decode before taking its frame to the
    /// main thread.
    public func decode(_ tile: WindowFrameTile) -> CGImage? {
        tile.payloadFormat == VeilFrameChannelCodec.bgraDeflateFormat
            ? Self.decodeBGRADeflate(tile.payload, width: tile.rect.width, height: tile.rect.height)
            : decodeImage(tile.payload)
    }

    /// What `decode(_:)` gives for a compositor with the default PNG decoder.
    public static func decodePixels(of tile: WindowFrameTile) -> CGImage? {
        tile.payloadFormat == VeilFrameChannelCodec.bgraDeflateFormat
            ? decodeBGRADeflate(tile.payload, width: tile.rect.width, height: tile.rect.height)
            : decodePNG(tile.payload)
    }

    /// Applies a tile, creating or replacing the surface when the tile is a key frame.
    @discardableResult
    public func apply(_ tile: WindowFrameTile) -> ApplyResult {
        apply(tile, decoded: decode(tile))
    }

    /// Applies a tile whose payload `decode(_:)` already turned into `decoded`, nil when it could not.
    @discardableResult
    public func apply(_ tile: WindowFrameTile, decoded: CGImage?) -> ApplyResult {
        guard let image = decoded else {
            // Later deltas depend on every earlier update. Once one is lost, retaining the old base
            // would let unrelated updates make an incomplete picture appear healthy indefinitely.
            forget(windowId: tile.windowId)
            return .needsKeyFrame(reason: .undecodablePayload)
        }

        // The rectangle is what tells the compositor where to draw. If the payload's real size disagrees,
        // one of the two is wrong and scaling to fit would silently distort the window.
        guard image.width == tile.rect.width, image.height == tile.rect.height else {
            forget(windowId: tile.windowId)
            return .needsKeyFrame(reason: .payloadRectMismatch)
        }

        lock.lock()
        defer { lock.unlock() }

        var surface = surfacesByWindowId[tile.windowId]

        if tile.isKeyFrame {
            if var existing = surface, existing.width == tile.surfaceWidth, existing.height == tile.surfaceHeight {
                // Same size: the bitmaps are reused rather than allocated again for every key frame.
                existing.sequence = tile.sequence
                surface = existing
            } else {
                guard let context = Self.makeContext(width: tile.surfaceWidth, height: tile.surfaceHeight) else {
                    surfacesByWindowId.removeValue(forKey: tile.windowId)
                    surfaceOrder.removeAll { $0 == tile.windowId }
                    return .needsKeyFrame(reason: .noSurface)
                }
                // Evicted before allocating, so the peak is the bound rather than the bound plus one.
                if surface == nil {
                    evictOldestSurfacesIfNeeded(makingRoomFor: tile.windowId)
                }
                surface = Surface(
                    buffers: [context, nil],
                    drawIndex: 0,
                    width: tile.surfaceWidth,
                    height: tile.surfaceHeight,
                    sequence: tile.sequence,
                    generation: (surface?.generation ?? 0),
                    missingFromDrawBuffer: [],
                    drawnSincePresent: [],
                    presented: nil,
                    syncSource: nil
                )
            }
        }

        guard var existing = surface else {
            return .needsKeyFrame(reason: .noSurface)
        }

        guard existing.width == tile.surfaceWidth, existing.height == tile.surfaceHeight else {
            // A resize invalidates every retained pixel. Dropping the surface forces the guest's next key
            // frame to re-establish it instead of compositing onto a mismatched buffer.
            surfacesByWindowId.removeValue(forKey: tile.windowId)
            surfaceOrder.removeAll { $0 == tile.windowId }
            return .needsKeyFrame(reason: .surfaceSizeChanged)
        }

        if !tile.isKeyFrame {
            // Deltas are patches against the immediately preceding surface. If one was lost, applying a
            // later patch would leave a plausible-looking but permanently wrong window. Key frames reset
            // the sequence base above; only deltas need this strict adjacency check.
            guard tile.sequence == existing.sequence + 1 else {
                surfacesByWindowId.removeValue(forKey: tile.windowId)
                surfaceOrder.removeAll { $0 == tile.windowId }
                return .needsKeyFrame(reason: .sequenceGap)
            }
        }

        let tileRect = TileRect(x: tile.rect.x, y: tile.rect.y, width: tile.rect.width, height: tile.rect.height)
        guard let context = Self.prepareDrawBuffer(&existing, coveredBy: tile.isKeyFrame ? existing.fullRect : tileRect) else {
            surfacesByWindowId.removeValue(forKey: tile.windowId)
            surfaceOrder.removeAll { $0 == tile.windowId }
            return .needsKeyFrame(reason: .noSurface)
        }
        Self.draw(image, at: tileRect, into: context, surfaceHeight: existing.height)
        Self.append(tileRect, to: &existing.drawnSincePresent, within: existing.fullRect)
        existing.presented = nil
        existing.sequence = tile.sequence
        existing.generation += 1
        surfacesByWindowId[tile.windowId] = existing
        touchSurfaceOrder(tile.windowId)
        return .composited(generation: existing.generation)
    }

    /// The bitmap a tile covering `covered` goes into, brought up to date with the other bitmap first.
    /// Called under `lock`.
    private static func prepareDrawBuffer(_ surface: inout Surface, coveredBy covered: TileRect) -> CGContext? {
        if surface.buffers[surface.drawIndex] == nil {
            surface.buffers[surface.drawIndex] = makeContext(width: surface.width, height: surface.height)
        }
        guard let context = surface.buffers[surface.drawIndex] else {
            return nil
        }
        if !surface.missingFromDrawBuffer.isEmpty {
            // A tile that covers everything missing replaces it anyway, so nothing is copied for a key frame.
            let needsCopy = surface.missingFromDrawBuffer.contains { !covered.contains($0) }
            if needsCopy, let source = surface.syncSource {
                for rect in surface.missingFromDrawBuffer {
                    let cropRect = CGRect(x: rect.x, y: rect.y, width: rect.width, height: rect.height)
                    if let piece = source.cropping(to: cropRect) {
                        draw(piece, at: rect, into: context, surfaceHeight: surface.height)
                    }
                }
            }
            surface.missingFromDrawBuffer.removeAll()
        }
        // Released so the other bitmap shares its pixels with nothing when tiles go into it again.
        surface.syncSource = nil
        return context
    }

    private static func draw(_ image: CGImage, at rect: TileRect, into context: CGContext, surfaceHeight: Int) {
        // CoreGraphics origin is bottom-left; guest rectangles are top-left. Flipping here keeps the tile
        // coordinate space identical to what Windows reported.
        let drawRect = CGRect(
            x: CGFloat(rect.x),
            y: CGFloat(surfaceHeight - rect.y - rect.height),
            width: CGFloat(rect.width),
            height: CGFloat(rect.height)
        )
        // Replace rather than blend: a tile is the new truth for its rectangle, and source-over would let
        // a partially transparent capture leave the previous content showing through.
        context.setBlendMode(.copy)
        context.draw(image, in: drawRect)
    }

    private static func append(_ rect: TileRect, to list: inout [TileRect], within full: TileRect) {
        if rect == full || list.first == full {
            list = [full]
            return
        }
        list.append(rect)
        if list.count > rectangleListLimit {
            list = [list.dropFirst().reduce(list[0]) { $0.union($1) }]
        }
    }

    /// Marks a window as most recently composited. Called under `lock`.
    private func touchSurfaceOrder(_ windowId: String) {
        surfaceOrder.removeAll { $0 == windowId }
        surfaceOrder.append(windowId)
    }

    /// Drops least-recently-composited surfaces until there is room for one more. Called under `lock`.
    private func evictOldestSurfacesIfNeeded(makingRoomFor windowId: String) {
        while surfacesByWindowId.count >= Self.maximumSurfaceCount,
              let oldest = surfaceOrder.first(where: { $0 != windowId }) {
            surfacesByWindowId.removeValue(forKey: oldest)
            surfaceOrder.removeAll { $0 == oldest }
        }
    }

    /// Current composited image for a window, or `nil` when no key frame has established a surface.
    ///
    /// The next tiles go into the other bitmap, so this image keeps sharing its pixels without a copy.
    public func image(for windowId: String) -> CGImage? {
        lock.lock()
        defer { lock.unlock() }
        guard var surface = surfacesByWindowId[windowId] else {
            return nil
        }
        if let presented = surface.presented {
            return presented
        }
        guard let image = surface.buffers[surface.drawIndex]?.makeImage() else {
            return nil
        }
        // The other bitmap last matched the image handed out before this one; it lacks what was drawn since.
        // One never drawn into lacks everything.
        let other = 1 - surface.drawIndex
        surface.missingFromDrawBuffer = surface.buffers[other] == nil ? [surface.fullRect] : surface.drawnSincePresent
        surface.drawnSincePresent = []
        surface.drawIndex = other
        surface.presented = image
        surface.syncSource = image
        surfacesByWindowId[windowId] = surface
        return image
    }

    public func generation(for windowId: String) -> Int {
        lock.lock()
        defer { lock.unlock() }
        return surfacesByWindowId[windowId]?.generation ?? 0
    }

    public func hasSurface(for windowId: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return surfacesByWindowId[windowId] != nil
    }

    /// Releases a window's surface.
    ///
    /// Each surface is a full-resolution bitmap, so a closed window that kept one would hold megabytes for
    /// the rest of the process's lifetime.
    public func forget(windowId: String) {
        lock.lock()
        defer { lock.unlock() }
        surfacesByWindowId.removeValue(forKey: windowId)
        surfaceOrder.removeAll { $0 == windowId }
    }

    public func forgetAll() {
        lock.lock()
        defer { lock.unlock() }
        surfacesByWindowId.removeAll()
        surfaceOrder.removeAll()
    }

    private static func makeContext(width: Int, height: Int) -> CGContext? {
        guard width > 0,
              height > 0,
              width <= VeilFrameChannelCodec.maximumSurfaceDimension,
              height <= VeilFrameChannelCodec.maximumSurfaceDimension,
              // Repeated here rather than trusted from the codec, because this is the call that actually
              // allocates and `frame-pipeline-measure` reaches it through its own compositor.
              width * height <= VeilFrameChannelCodec.maximumSurfacePixelCount else {
            return nil
        }

        return CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        )
    }

    /// Inflates a `bgraDeflateFormat` payload into an image of exactly `width` by `height`, or nil when the
    /// payload does not inflate to that many pixels.
    public static func decodeBGRADeflate(_ data: Data, width: Int, height: Int) -> CGImage? {
        guard width > 0, height > 0, !data.isEmpty,
              width <= VeilFrameChannelCodec.maximumSurfaceDimension,
              height <= VeilFrameChannelCodec.maximumSurfaceDimension else {
            return nil
        }

        let byteCount = width * height * 4
        var pixels = Data(count: byteCount)
        let inflated = pixels.withUnsafeMutableBytes { destination in
            data.withUnsafeBytes { source in
                compression_decode_buffer(
                    destination.bindMemory(to: UInt8.self).baseAddress!,
                    byteCount,
                    source.bindMemory(to: UInt8.self).baseAddress!,
                    data.count,
                    nil,
                    COMPRESSION_ZLIB
                )
            }
        }
        guard inflated == byteCount,
              let provider = CGDataProvider(data: pixels as CFData) else {
            return nil
        }

        return CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            // GDI capture leaves the alpha byte unreliable, so it is ignored: a mirrored surface is opaque, and
            // popup transparency comes from clearing their black backdrop instead.
            bitmapInfo: CGBitmapInfo(
                rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
            ),
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        )
    }

    public static func decodePNG(_ data: Data) -> CGImage? {
        guard !data.isEmpty,
              let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            return nil
        }

        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }
}
