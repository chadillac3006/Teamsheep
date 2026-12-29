import CoreImage
import CoreVideo
import ImageIO

/// Turns one screen picture (as ReplayKit hands it over) into the bytes FrameBridge carries: turned upright,
/// shrunk so the short side is at most [shortSide] (and the long one [longSide]), as NV12, tightly packed, with the header
/// in front. A phone's screen comes as 720 x 1564 or so; larger ones would take the extension over the memory iOS allows it.
final class FrameConverter {
    private let context = CIContext(options: [.useSoftwareRenderer: false, .cacheIntermediates: false])
    private var pool: CVPixelBufferPool?
    private var poolSize = (w: 0, h: 0)
    private let shortSide: CGFloat, longSide: CGFloat

    init(shortSide: CGFloat = 720, longSide: CGFloat = 1600) { self.shortSide = shortSide; self.longSide = longSide }

    func packet(from source: CVPixelBuffer, orientation: CGImagePropertyOrientation?) -> (bytes: [UInt8], width: Int, height: Int)? {
        var image = CIImage(cvPixelBuffer: source)
        if let o = orientation { image = image.oriented(o) }
        let size = image.extent.size
        guard size.width >= 2, size.height >= 2 else { return nil }
        let scale = min(1, longSide / max(size.width, size.height), shortSide / min(size.width, size.height))
        let w = max(2, Int(size.width * scale) / 2 * 2)
        let h = max(2, Int(size.height * scale) / 2 * 2)
        image = image
            .transformed(by: CGAffineTransform(translationX: -image.extent.origin.x, y: -image.extent.origin.y))
            .transformed(by: CGAffineTransform(scaleX: CGFloat(w) / size.width, y: CGFloat(h) / size.height))

        guard let out = buffer(w, h) else { return nil }
        context.render(image, to: out)

        CVPixelBufferLockBaseAddress(out, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(out, .readOnly) }
        var bytes = FrameBridge.header(width: w, height: h, count: w * h * 3 / 2)
        bytes.reserveCapacity(16 + w * h * 3 / 2)
        for plane in 0..<2 {
            guard let base = CVPixelBufferGetBaseAddressOfPlane(out, plane) else { return nil }
            let rows = CVPixelBufferGetHeightOfPlane(out, plane)
            let stride = CVPixelBufferGetBytesPerRowOfPlane(out, plane)
            for r in 0..<rows {
                bytes.append(contentsOf: UnsafeRawBufferPointer(start: base + r * stride, count: w)) // chroma: w/2 pairs
            }
        }
        return (bytes, w, h)
    }

    private func buffer(_ w: Int, _ h: Int) -> CVPixelBuffer? {
        if pool == nil || poolSize != (w, h) {
            let attrs: [String: Any] = [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
                kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h,
                kCVPixelBufferIOSurfacePropertiesKey as String: [:],
            ]
            var p: CVPixelBufferPool?
            CVPixelBufferPoolCreate(nil, nil, attrs as CFDictionary, &p)
            pool = p; poolSize = (w, h)
        }
        var b: CVPixelBuffer?
        if let pool = pool { CVPixelBufferPoolCreatePixelBuffer(nil, pool, &b) }
        return b
    }
}
