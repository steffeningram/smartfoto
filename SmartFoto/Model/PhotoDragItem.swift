import Foundation

// MARK: - PhotoDragItem

/// The payload carried by a photo drag, whether it originates from the photo tray
/// or from a photo already placed on a page.
///
/// ### Transport
/// We serialise to/from a JSON **String** and use SwiftUI's built-in `String`
/// `Transferable` conformance (`.draggable(item.encoded)` /
/// `.dropDestination(for: String.self)`). String transport is reliable and needs no
/// custom exported `UTType` in `Info.plist`. `decode(_:)` also accepts a bare
/// comma-separated list of asset UUIDs (the legacy tray payload) so older drags and
/// any stray text drops still resolve to a tray drag.
struct PhotoDragItem: Codable {

    /// Where the drag started — determines whether a drop fills/arranges (tray) or
    /// moves/swaps (an existing placed photo).
    enum Source: Codable, Equatable {
        case tray
        case frame(spreadIndex: Int, side: PageSide, frameIndex: Int)
    }

    var assetIDs: [UUID]
    var source: Source

    // MARK: - Convenience

    static func tray(_ assetIDs: [UUID]) -> PhotoDragItem {
        PhotoDragItem(assetIDs: assetIDs, source: .tray)
    }

    static func frame(assetID: UUID, spreadIndex: Int, side: PageSide, frameIndex: Int) -> PhotoDragItem {
        PhotoDragItem(assetIDs: [assetID],
                      source: .frame(spreadIndex: spreadIndex, side: side, frameIndex: frameIndex))
    }

    // MARK: - String transport

    /// JSON string suitable for `.draggable(_:)`.
    var encoded: String {
        guard let data = try? JSONEncoder().encode(self),
              let string = String(data: data, encoding: .utf8) else {
            // Fallback to the bare-UUID form so the drag still carries something.
            return assetIDs.map(\.uuidString).joined(separator: ",")
        }
        return string
    }

    /// Decodes the first usable payload from a list of dropped strings. Accepts both
    /// the JSON form and a legacy comma-separated UUID list (treated as a tray drag).
    static func decode(_ items: [String]) -> PhotoDragItem? {
        for item in items {
            if let data = item.data(using: .utf8),
               let decoded = try? JSONDecoder().decode(PhotoDragItem.self, from: data) {
                return decoded
            }
            // Legacy: comma-separated UUIDs from the old tray payload.
            let ids = item
                .split(separator: ",")
                .compactMap { UUID(uuidString: $0.trimmingCharacters(in: .whitespaces)) }
            if !ids.isEmpty { return .tray(ids) }
        }
        return nil
    }
}
