import SwiftUI
import UniformTypeIdentifiers

// MARK: - UTType

extension UTType {
    /// The exported document type for SmartFoto project packages.
    static let smartFotoProject = UTType(exportedAs: "com.smartfoto.project")
}

// MARK: - SmartFotoDocument

/// A `FileDocument` that reads and writes `.smartfoto` package directories.
///
/// The on-disk layout of a `.smartfoto` package:
/// ```
/// MyBook.smartfoto/
///   book.json          ← encoded BookProject
///   Assets/
///     <uuid>.<ext>     ← full-resolution original images
///   Thumbnails/
///     <uuid>.<ext>     ← 256-px JPEG thumbnails
/// ```
struct SmartFotoDocument: FileDocument {

    // MARK: - FileDocument Conformance

    static var readableContentTypes: [UTType] { [.smartFotoProject] }

    // MARK: - Properties

    /// The in-memory project model.
    var project: BookProject

    /// Full-resolution image data pending flush to the package on next save.
    /// Keyed by `Asset.id`.
    var pendingAssetData: [UUID: Data] = [:]

    /// Thumbnail JPEG data pending flush to the package on next save.
    /// Keyed by `Asset.id`.
    var pendingThumbnailData: [UUID: Data] = [:]

    // MARK: - Initialisers

    /// Creates a new, empty document (used by `DocumentGroup(newDocument:)`).
    init() {
        self.project = BookProject()
    }

    /// Reads a `.smartfoto` package from disk.
    ///
    /// The package is a directory `FileWrapper`.  We locate the `book.json`
    /// child wrapper, decode its data as `BookProject`, and store the rest for
    /// writing back unmodified on the next save.
    init(configuration: ReadConfiguration) throws {
        guard
            configuration.file.isDirectory,
            let wrappers = configuration.file.fileWrappers
        else {
            throw CocoaError(.fileReadCorruptFile)
        }

        // Locate and decode book.json
        guard
            let bookWrapper = wrappers["book.json"],
            let bookData = bookWrapper.regularFileContents
        else {
            throw CocoaError(.fileReadCorruptFile)
        }

        self.project = try JSONDecoder().decode(BookProject.self, from: bookData)
    }

    // MARK: - Writing

    /// Serialises the document to a `.smartfoto` package directory `FileWrapper`.
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601

        let bookData = try encoder.encode(project)

        // book.json
        let bookWrapper = FileWrapper(regularFileWithContents: bookData)
        bookWrapper.preferredFilename = "book.json"

        // Assets/ subdirectory
        var assetWrappers: [String: FileWrapper] = [:]
        for asset in project.assets {
            if let data = pendingAssetData[asset.id] {
                let w = FileWrapper(regularFileWithContents: data)
                w.preferredFilename = asset.relativePath
                assetWrappers[asset.relativePath] = w
            }
        }
        let assetsDir = FileWrapper(directoryWithFileWrappers: assetWrappers)
        assetsDir.preferredFilename = "Assets"

        // Thumbnails/ subdirectory
        var thumbnailWrappers: [String: FileWrapper] = [:]
        for asset in project.assets {
            if let data = pendingThumbnailData[asset.id] {
                let w = FileWrapper(regularFileWithContents: data)
                w.preferredFilename = asset.thumbnailRelativePath
                thumbnailWrappers[asset.thumbnailRelativePath] = w
            }
        }
        let thumbsDir = FileWrapper(directoryWithFileWrappers: thumbnailWrappers)
        thumbsDir.preferredFilename = "Thumbnails"

        // Package directory
        let packageWrapper = FileWrapper(directoryWithFileWrappers: [
            "book.json":   bookWrapper,
            "Assets":      assetsDir,
            "Thumbnails":  thumbsDir
        ])
        return packageWrapper
    }
}
