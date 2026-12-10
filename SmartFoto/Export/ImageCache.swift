import CoreGraphics
import CoreText
import Foundation
import ImageIO

// MARK: - ImageCache

/// Per-export decode cache: each asset is decoded at most once per size (an
/// asset reused across many pages was previously re-decoded every draw). EXIF
/// orientation is applied by ImageIO via the thumbnail-with-transform path,
/// which is correct for all eight orientations — including the mirrored ones
/// that a hand-rolled affine transform got wrong.
final class ImageCache {
    /// Decoded images by asset key, then by long-edge pixel size.
    private var images: [String: [Int: CGImage]] = [:]

    /// Returns the orientation-corrected image for `key` with a long edge of
    /// `maxPixelSize`, decoding and caching it on first request.
    ///
    /// - Parameter maxPixelSize: the long edge to decode at (the image's largest
    ///   dimension for full resolution). `0` (unknown) falls back to a plain
    ///   full-size decode without orientation correction.
    func orientedImage(forKey key: String, data: Data, maxPixelSize: Int) -> CGImage? {
        if let cached = images[key]?[maxPixelSize] { return cached }
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }

        let image: CGImage?
        if maxPixelSize > 0 {
            let opts: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
            ]
            image = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
                 ?? CGImageSourceCreateImageAtIndex(src, 0, nil)
        } else {
            image = CGImageSourceCreateImageAtIndex(src, 0, nil)
        }

        if let image { images[key, default: [:]][maxPixelSize] = image }
        return image
    }

    /// Drops every decoded size of an image once no later page needs it.
    func evict(_ key: String) {
        images[key] = nil
    }
}
