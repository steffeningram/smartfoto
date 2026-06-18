import Foundation
import CoreGraphics

/// A photo slot within a page, at the position described by the parent LayoutTemplate.
struct PhotoFrame: Codable, Identifiable {

    // MARK: - Properties

    let id: UUID
    /// Zero-based index matching this frame to the corresponding rect in `LayoutTemplate.frameRects`.
    var slotIndex: Int
    /// The asset placed in this frame, or `nil` if the slot is empty.
    var assetID: UUID?
    /// Pan/zoom/rotation of the photo within the frame.
    var transform: PhotoTransform

    // MARK: - Initialiser

    init(id: UUID = UUID(),
         slotIndex: Int,
         assetID: UUID? = nil,
         transform: PhotoTransform = .identity) {
        self.id = id
        self.slotIndex = slotIndex
        self.assetID = assetID
        self.transform = transform
    }

    // MARK: - Convenience

    /// Creates an empty frame for a given slot index with the identity transform.
    static func makeEmpty(slotIndex: Int) -> PhotoFrame {
        PhotoFrame(slotIndex: slotIndex)
    }
}

// MARK: - PhotoTransform

/// Affine-like transform applied to the placed photo inside its frame.
///
/// All values are relative: scale is a multiplier (1.0 = fit), offsets are
/// fractions of the frame dimension, rotation is in degrees clockwise.
///
/// // TODO: M4 canvas editing will use transform to drive GeometryEffect/CGAffineTransform
struct PhotoTransform: Codable, Equatable {
    /// Relative scale multiplier (1.0 = exact fit).
    var scale: Double
    /// Normalized offset from frame center in [-1, 1].
    var offsetX: Double
    /// Normalized offset from frame center in [-1, 1].
    var offsetY: Double
    /// Rotation in degrees, clockwise positive.
    var rotation: Double

    init(scale: Double = 1.0, offsetX: Double = 0.0,
         offsetY: Double = 0.0, rotation: Double = 0.0) {
        self.scale = scale
        self.offsetX = offsetX
        self.offsetY = offsetY
        self.rotation = rotation
    }

    static let identity = PhotoTransform()
}
