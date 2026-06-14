import Foundation

/// Metadata for a photo asset imported into the book project.
///
/// The actual image data is stored in the `.smartfoto` package under
/// `Assets/<relativePath>`, with a lower-resolution thumbnail at
/// `Thumbnails/<thumbnailRelativePath>`.
struct Asset: Codable, Identifiable {

    // MARK: - Properties

    var id: UUID
    /// The original file name as imported (e.g. `"IMG_1234.jpg"`).
    var originalFileName: String
    /// Path relative to the `Assets/` directory inside the package.
    var relativePath: String
    /// Path relative to the `Thumbnails/` directory inside the package.
    var thumbnailRelativePath: String
    /// Native pixel width of the original image.
    var pixelWidth: Int
    /// Native pixel height of the original image.
    var pixelHeight: Int
    /// EXIF or TIFF capture date, if available.
    var captureDate: Date?

    // MARK: - Initialiser

    init(id: UUID = UUID(),
         originalFileName: String,
         relativePath: String,
         thumbnailRelativePath: String,
         pixelWidth: Int,
         pixelHeight: Int,
         captureDate: Date? = nil) {
        self.id = id
        self.originalFileName = originalFileName
        self.relativePath = relativePath
        self.thumbnailRelativePath = thumbnailRelativePath
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.captureDate = captureDate
    }

    // MARK: - DPI Calculation

    /// Returns the effective DPI when this asset fills a frame of the given physical dimensions.
    ///
    /// - Parameters:
    ///   - frameWidthInches:  The print width of the frame in inches.
    ///   - frameHeightInches: The print height of the frame in inches.
    /// - Returns: The lower of the horizontal and vertical DPI values.
    ///
    /// A DPI of 300 or above is considered press-ready for Blurb books.
    func dpi(frameWidthInches: Double, frameHeightInches: Double) -> Double {
        guard frameWidthInches > 0, frameHeightInches > 0 else { return 0 }
        let horizontalDPI = Double(pixelWidth) / frameWidthInches
        let verticalDPI   = Double(pixelHeight) / frameHeightInches
        return min(horizontalDPI, verticalDPI)
    }
}
