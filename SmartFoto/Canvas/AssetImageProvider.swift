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
/// ### Known Limitation
/// After the user saves and reopens the document, `pendingThumbnailData` and
/// `pendingAssetData` are both empty (`SmartFotoDocument.init(configuration:)` does
/// not reload them). At that point this provider returns `nil` and `FrameView` shows
/// the placeholder.
///
/// // TODO: Wire a package-backed loader. The document currently does not retain the
/// // package `URL` after opening (FileDocument gives us a `FileWrapper`, not a URL).
/// // The fix is to store the package URL in `SmartFotoDocument` during `init(configuration:)`
/// // by reading `configuration.file`'s backing URL (if `FileWrapper.filename` is available),
/// // then loading from `<packageURL>/Thumbnails/<thumbnailRelativePath>` here.
final class AssetImageProvider {

    // MARK: - Singleton

    /// Shared provider. Its cache is per-process and survives document swaps —
    /// keys include both document-ID and asset-ID to avoid cross-document collisions.
    static let shared = AssetImageProvider()

    // MARK: - Cache

    private struct CacheKey: Hashable {
        let projectID: UUID
        let assetID: UUID
    }

    /// Simple NSCache-backed store; the OS evicts entries under memory pressure.
    private let cache = NSCache<NSString, NSImage>()

    private init() {
        cache.countLimit = 200   // ~200 thumbnail images ≈ fine for on-screen use
    }

    // MARK: - Public API

    /// Returns an `NSImage` for `asset` inside `document`, or `nil` if no image
    /// data is available (see class-level documentation for the limitation).
    ///
    /// Prefer the thumbnail for on-screen canvas display (fast to decode, small
    /// memory footprint). The full-res asset data is only loaded as a fallback.
    ///
    /// - Parameters:
    ///   - asset:    The `Asset` whose image is needed.
    ///   - document: The document that owns the asset and may hold pending data.
    /// - Returns: An `NSImage`, or `nil` when no data is available.
    func image(for asset: Asset, in document: SmartFotoDocument) -> NSImage? {
        let key = cacheKey(projectID: document.project.id, assetID: asset.id)
        if let cached = cache.object(forKey: key as NSString) {
            return cached
        }

        // Prefer thumbnail data (smaller, faster to display).
        // pendingThumbnailData is keyed by Asset.thumbnailRelativePath (a filename string).
        if let thumbData = document.pendingThumbnailData[asset.thumbnailRelativePath],
           let image = NSImage(data: thumbData) {
            cache.setObject(image, forKey: key as NSString)
            return image
        }

        // Fall back to full-resolution pending data.
        // pendingAssetData is keyed by Asset.relativePath (a filename string).
        if let fullData = document.pendingAssetData[asset.relativePath],
           let image = NSImage(data: fullData) {
            cache.setObject(image, forKey: key as NSString)
            return image
        }

        // No data available (post-save/reopen scenario — see TODO above)
        return nil
    }

    /// Removes a specific asset's entry from the cache (e.g. after re-import).
    func invalidate(assetID: UUID, projectID: UUID) {
        let key = cacheKey(projectID: projectID, assetID: assetID)
        cache.removeObject(forKey: key as NSString)
    }

    /// Purges the entire cache.
    func invalidateAll() {
        cache.removeAllObjects()
    }

    // MARK: - Private

    private func cacheKey(projectID: UUID, assetID: UUID) -> String {
        "\(projectID.uuidString):\(assetID.uuidString)"
    }
}
