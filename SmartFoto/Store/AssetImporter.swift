import Foundation
import CoreGraphics
import ImageIO
import CryptoKit

// MARK: - ImportResult

/// A file that could not be imported, and why — surfaced to the user after import.
struct SkippedImport: Equatable {
    let fileName: String
    let reason: String
}

/// Result of importing a set of image files into the document.
struct ImportResult {
    /// Newly created Asset records.
    var assets: [Asset]
    /// Raw image data keyed by `Asset.relativePath` filename (for `pendingAssetData`).
    var assetData: [String: Data]
    /// Thumbnail image data keyed by `Asset.thumbnailRelativePath` filename (for `pendingThumbnailData`).
    var thumbnailData: [String: Data]
    /// Files that were not imported, with a user-facing reason.
    var skipped: [SkippedImport] = []
}

// MARK: - AssetImporter

/// Imports image files from the given URLs into an in-memory `ImportResult`.
///
/// The caller is responsible for merging the result into `SmartFotoDocument`:
/// ```swift
/// let result = AssetImporter.importAssets(from: urls)
/// document.project.assets.append(contentsOf: result.assets)
/// document.pendingAssetData.merge(result.assetData) { _, new in new }
/// document.pendingThumbnailData.merge(result.thumbnailData) { _, new in new }
/// ```
///
/// Since `SmartFotoDocument` is a value type, we return data blobs rather
/// than writing directly into the document.
enum AssetImporter {

    static let thumbnailMaxDimension: Int = 400

    /// Imports images from file URLs and returns an `ImportResult`.
    ///
    /// - Parameter urls: File URLs of images to import (must be accessible).
    /// - Returns: `ImportResult` with new `Asset` records and their data blobs.
    static func importAssets(
        from urls: [URL],
        analyze: Bool = false,
        existingHashes: Set<String> = [],
        progress: ((_ completed: Int, _ total: Int) -> Void)? = nil
    ) -> ImportResult {
        var assets: [Asset] = []
        var assetData: [String: Data] = [:]
        var thumbnailData: [String: Data] = [:]
        var skipped: [SkippedImport] = []
        var seenHashes = existingHashes

        let total = urls.count
        // Reused per import; `PhotoAnalyzer` is stateless so this is cheap.
        let analyzer = analyze ? PhotoAnalyzer() : nil

        for (index, url) in urls.enumerated() {
            // Report progress for every URL, including ones we skip below.
            defer { progress?(index + 1, total) }

            guard let data = readMapped(url) else {
                skipped.append(SkippedImport(fileName: url.lastPathComponent,
                                             reason: "Couldn't read the file"))
                continue
            }

            // Skip re-imports of byte-identical files, both against assets
            // already in the document and duplicates within this same batch.
            let contentHash = SHA256.hash(data: data)
                .map { String(format: "%02x", $0) }.joined()
            guard !seenHashes.contains(contentHash) else {
                skipped.append(SkippedImport(fileName: url.lastPathComponent,
                                             reason: "Already imported"))
                continue
            }

            let assetID = UUID()
            let fileName = url.lastPathComponent
            let assetFileName = "\(assetID.uuidString)_\(fileName)"
            let thumbFileName = "\(assetID.uuidString)_thumb.jpg"

            // Read image metadata via ImageIO
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                  CGImageSourceGetCount(source) > 0 else {
                skipped.append(SkippedImport(fileName: url.lastPathComponent,
                                             reason: "Not a readable image"))
                continue
            }

            let pixelWidth: Int
            let pixelHeight: Int
            var captureDate: Date? = nil

            if let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] {
                // Storage dims from ImageIO; EXIF orientations 5–8 store the
                // image rotated 90°, so report DISPLAY dims (swap w/h) to match
                // the oriented decode used by canvas thumbnails and export.
                let rawW = (props[kCGImagePropertyPixelWidth]  as? Int) ?? 0
                let rawH = (props[kCGImagePropertyPixelHeight] as? Int) ?? 0
                let orientation = (props[kCGImagePropertyOrientation] as? NSNumber)?.uint32Value ?? 1
                let swapped = (5...8).contains(orientation)
                pixelWidth  = swapped ? rawH : rawW
                pixelHeight = swapped ? rawW : rawH

                // Try EXIF date first, then TIFF
                if let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any],
                   let dateStr = exif[kCGImagePropertyExifDateTimeOriginal] as? String {
                    captureDate = parseExifDate(dateStr)
                } else if let tiff = props[kCGImagePropertyTIFFDictionary] as? [CFString: Any],
                          let dateStr = tiff[kCGImagePropertyTIFFDateTime] as? String {
                    captureDate = parseExifDate(dateStr)
                }
            } else {
                pixelWidth = 0
                pixelHeight = 0
            }

            guard pixelWidth > 0, pixelHeight > 0 else {
                skipped.append(SkippedImport(fileName: url.lastPathComponent,
                                             reason: "Image has no pixel dimensions"))
                continue
            }

            // Generate thumbnail
            let thumbOptions: [CFString: Any] = [
                kCGImageSourceThumbnailMaxPixelSize: thumbnailMaxDimension,
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true
            ]
            var thumbData_: Data? = nil
            if let thumbImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary) {
                thumbData_ = jpegData(from: thumbImage)
            }

            // On-device analysis at import time (off the main thread via the
            // caller). The score + feature print are persisted on the asset so
            // Auto Build needs no re-analysis. Run on the thumbnail when present
            // (fast, sufficient for scoring); fall back to the original bytes.
            var qualityScore: Double? = nil
            var featurePrint: [Float]? = nil
            var focalPoint: CGPoint? = nil
            if let analyzer {
                let result = analyzer.analyzeForImport(
                    imageData: thumbData_ ?? data,
                    pixelWidth: pixelWidth,
                    pixelHeight: pixelHeight
                )
                qualityScore = result.score
                featurePrint = result.featurePrint
                focalPoint = result.focalPoint
            }

            let asset = Asset(
                id: assetID,
                originalFileName: fileName,
                relativePath: assetFileName,
                thumbnailRelativePath: thumbFileName,
                pixelWidth: pixelWidth,
                pixelHeight: pixelHeight,
                captureDate: captureDate,
                qualityScore: qualityScore,
                featurePrint: featurePrint,
                focalPoint: focalPoint,
                contentHash: contentHash
            )

            seenHashes.insert(contentHash)
            assets.append(asset)
            assetData[assetFileName] = data
            if let td = thumbData_ {
                thumbnailData[thumbFileName] = td
            }
        }

        return ImportResult(assets: assets, assetData: assetData, thumbnailData: thumbnailData, skipped: skipped)
    }

    // MARK: - Helpers

    /// Reads `url` as memory-mapped (file-backed) data via a private clone, so
    /// imported photos cost no heap memory and later edits to the user's
    /// original can't change or truncate the document's copy. On APFS the clone
    /// is instant and shares disk blocks with the original; it is deleted right
    /// away because the mapping keeps the bytes readable. Falls back to a plain
    /// read when cloning or mapping isn't possible.
    private static func readMapped(_ url: URL) -> Data? {
        let fm = FileManager.default
        let staging = fm.temporaryDirectory.appendingPathComponent("SmartFotoStaging", isDirectory: true)
        let clone = staging.appendingPathComponent(UUID().uuidString)
        if (try? fm.createDirectory(at: staging, withIntermediateDirectories: true)) != nil,
           (try? fm.copyItem(at: url, to: clone)) != nil {
            defer { try? fm.removeItem(at: clone) }
            if let data = try? Data(contentsOf: clone, options: .alwaysMapped) { return data }
        }
        return try? Data(contentsOf: url)
    }

    private static func parseExifDate(_ string: String) -> Date? {
        // EXIF date format: "yyyy:MM:dd HH:mm:ss"
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return formatter.date(from: string)
    }

    private static func jpegData(from cgImage: CGImage) -> Data? {
        let mutableData = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            mutableData as CFMutableData,
            "public.jpeg" as CFString,
            1,
            nil
        ) else { return nil }
        let options: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: 0.82]
        CGImageDestinationAddImage(destination, cgImage, options as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return mutableData as Data
    }
}
