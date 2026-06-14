import Foundation
import CoreGraphics

/// A photo slot within a page, at the position described by the parent LayoutTemplate.
struct PhotoFrame: Codable, Identifiable {

    // MARK: - Nested Types

    /// Affine-like transform applied to the placed photo inside its frame.
    ///
    /// All values are relative: scale is a multiplier (1.0 = fit), offsets are
    /// fractions of the frame dimension, rotation is in degrees.
    ///
    /// // TODO: M4 canvas editing will use transform to drive GeometryEffect/CGAffineTransform
    struct PhotoTransform: Codable, Equatable {
        var scale: CGFloat = 1.0
        var offsetX: CGFloat = 0.0
        var offsetY: CGFloat = 0.0
        /// Rotation in degrees, clockwise positive.
        var rotation: CGFloat = 0.0

        init(scale: CGFloat = 1.0, offsetX: CGFloat = 0.0,
             offsetY: CGFloat = 0.0, rotation: CGFloat = 0.0) {
            self.scale = scale
            self.offsetX = offsetX
            self.offsetY = offsetY
            self.rotation = rotation
        }
    }

    // MARK: - Properties

    var id: UUID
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
         transform: PhotoTransform = PhotoTransform()) {
        self.id = id
        self.slotIndex = slotIndex
        self.assetID = assetID
        self.transform = transform
    }

    // MARK: - Convenience

    /// An identity transform suitable for a freshly placed photo.
    static let identityTransform = PhotoTransform()
}
