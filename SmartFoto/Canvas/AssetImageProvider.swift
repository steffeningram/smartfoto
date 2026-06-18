import AppKit
import Foundation

// MARK: - AssetImageProvider

/// Resolves an `NSImage` for display given a `SmartFotoDocument` and an `Asset`.
///
/// ### Resolution Order
/// 1. **In-memory cache** – avoids repeated decompression of the same data.
/// 2. **`document.pendingThumbnailData`** – freshly imported assets whose data
///    has not yet been flushed to the package (thumbnail preferred for canvas display).
/// 3. **`document.pendingAssetData`** – full-resolution data for the same session.
///
/// The document reloads `pendingThumbnailData`/`pendingAssetData` from the package
/// on open (`SmartFotoDocument.init(configuration:)`), so images survive save/reopen.
///
/// ### Cache invalidation
/// The cache key includes a fingerprint of the backing data (its byte count), so if
/// an asset's bytes change — e.g. the photo is replaced and the document reopened —
/// the lookup misses the stale entry and re-decodes, instead of returning the old
/// image for the same `projectID:assetID`.
final class AssetImageProvider {

    // MARK: - Singleton

    /// Shared provider. Its cache is per-process and survives document swaps —
    /// keys include document-ID, asset-ID, and a data fingerprint to avoid both
    /// cross-document collisions and stale hits after the data changes.
    static let shared = AssetImageProvider()

    // MARK: - Cache

    /// Simple NSCache-backed store; the OS evicts entries under memory pressure.
    private let cache = NSCache<NSString, NSImage>()

    private init() {
        cache.countLimit = 200   // ~200 thumbnail images ≈ fine for on-screen use
    }

    // MARK: - Public API

    /// Returns an `NSImage` for `asset` inside `document`, or `nil` if no image
    /// data is available.
    ///
    /// Prefer the thumbnail for on-screen canvas display (fast to decode, small
    /// memory footprint). The full-res asset data is only loaded as a fallback.
    func image(for asset: Asset, in document: SmartFotoDocument) -> NSImage? {
        let projectID = document.project.id

        // Prefer thumbnail data (smaller, faster to display).
        if let thumbData = document.pendingThumbnailData[asset.thumbnailRelativePath] {
            let key = cacheKey(projectID: projectID, assetID: asset.id, fingerprint: thumbData.count)
            if let cached = cache.object(forKey: key) { return cached }
            if let image = NSImage(data: thumbData) {
                cache.setObject(image, forKey: key)
                return image
            }
        }

        // Fall back to full-resolution pending data.
        if let fullData = document.pendingAssetData[asset.relativePath] {
            let key = cacheKey(projectID: projectID, assetID: asset.id, fingerprint: fullData.count)
            if let cached = cache.object(forKey: key) { return cached }
            if let image = NSImage(data: fullData) {
                cache.setObject(image, forKey: key)
                return image
            }
        }

        return nil
    }

    /// Purges the entire cache.
    func invalidateAll() {
        cache.removeAllObjects()
    }

    // MARK: - Private

    private func cacheKey(projectID: UUID, assetID: UUID, fingerprint: Int) -> NSString {
        "\(projectID.uuidString):\(assetID.uuidString):\(fingerprint)" as NSString
    }
}
