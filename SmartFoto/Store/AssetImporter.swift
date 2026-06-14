import Foundation
import CoreGraphics
import ImageIO

// MARK: - AssetImporter

/// Imports photo files from URLs into a `SmartFotoDocument`.
///
/// Each imported file is:
/// 1. Measured for pixel dimensions using ImageIO metadata.
/// 2. Inspected for an EXIF/TIFF capture date.
/// 3. Downscaled to a 256-px thumbnail.
/// 4. Stored in `document.pendingAssetData` and `document.pendingThumbnailData`
///    so they are flushed to the package on the next save.
///
/// // TODO: M4 will read full-res image data for canvas display
struct AssetImporter {

    // MARK: - Public API

    /// Imports images from `urls` into `document` and returns the created `Asset` records.
    ///
    /// - Parameters:
    ///   - urls:     File URLs of image files to import.
    ///   - document: The document to receive the new assets and their data blobs.
    /// - Returns:    The newly created `Asset` values (already appended to
    ///               `document.project.assets`).
    @discardableResult
    static func importAssets(
        from urls: [URL],
        into document: inout SmartFotoDocument
    ) async throws -> [Asset] {

        var imported: [Asset] = []

        for url in urls {
            guard let asset = try await importSingleAsset(from: url, into: &document) else {
                continue
            }
            imported.append(asset)
        }

        return imported
    }

    // MARK: - Private Helpers

    private static func importSingleAsset(
        from url: URL,
        into document: inout SmartFotoDocument
    ) async throws -> Asset? {

        // --- 1. Load raw data ---
        let data = try Data(contentsOf: url)

        // --- 2. Create CGImageSource ---
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            return nil
        }

        // --- 3. Read image properties ---
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]

        let pixelWidth:  Int
        let pixelHeight: Int

        if let w = properties[kCGImagePropertyPixelWidth]  as? Int,
           let h = properties[kCGImagePropertyPixelHeight] as? Int {
            pixelWidth  = w
            pixelHeight = h
        } else {
            // Fall back to creating the image itself to get dimensions
            guard let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
                return nil
            }
            pixelWidth  = cgImage.width
            pixelHeight = cgImage.height
        }

        // --- 4. Capture date ---
        let captureDate: Date? = extractCaptureDate(from: properties)

        // --- 5. Generate thumbnail ---
        let thumbnailOptions: [CFString: Any] = [
            kCGImageSourceThumbnailMaxPixelSize: 256,
            kCGImageSourceCreateThumbnailFromImageIfAbsent: true,
            kCGImageSourceCreateThumbnailWithTransform: true
        ]
        guard let thumbCGImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnailOptions as CFDictionary) else {
            return nil
        }

        guard let thumbnailData = jpegData(from: thumbCGImage) else {
            return nil
        }

        // --- 6. Build Asset record ---
        let assetID      = UUID()
        let ext          = url.pathExtension.lowercased().isEmpty ? "jpg" : url.pathExtension.lowercased()
        let relPath      = "\(assetID.uuidString).\(ext)"
        let thumbRelPath = "\(assetID.uuidString).jpg"

        let asset = Asset(
            id: assetID,
            originalFileName: url.lastPathComponent,
            relativePath: relPath,
            thumbnailRelativePath: thumbRelPath,
            pixelWidth: pixelWidth,
            pixelHeight: pixelHeight,
            captureDate: captureDate
        )

        // --- 7. Stash data in document ---
        document.pendingAssetData[assetID]      = data
        document.pendingThumbnailData[assetID]  = thumbnailData
        document.project.assets.append(asset)

        return asset
    }

    // MARK: - Date Parsing

    private static func extractCaptureDate(from properties: [CFString: Any]) -> Date? {
        // Try EXIF dictionary first, then TIFF
        let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any]
        let tiff  = properties[kCGImagePropertyTIFFDictionary]  as? [CFString: Any]

        let rawDate: String? =
            (exif?[kCGImagePropertyExifDateTimeOriginal] as? String) ??
            (tiff?[kCGImagePropertyTIFFDateTime]          as? String)

        guard let raw = rawDate else { return nil }

        let formatter = DateFormatter()
        formatter.locale     = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        return formatter.date(from: raw)
    }

    // MARK: - JPEG Encoding

    /// Encodes a `CGImage` as JPEG data (quality 0.85).
    private static func jpegData(from image: CGImage) -> Data? {
        let data       = NSMutableData()
        let uti        = "public.jpeg" as CFString
        let options: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: 0.85
        ]
        guard let destination = CGImageDestinationCreateWithData(data, uti, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(destination, image, options as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }
}
