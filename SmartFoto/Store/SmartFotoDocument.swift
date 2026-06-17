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
///   book.json            ← encoded BookProject
///   Assets/
///     <uuid>_<name>      ← full-resolution original images
///   Thumbnails/
///     <uuid>_thumb.jpg   ← JPEG thumbnails
/// ```
struct SmartFotoDocument: FileDocument {

    // MARK: - FileDocument Conformance

    static var readableContentTypes: [UTType] { [.smartFotoProject] }
    static var writableContentTypes: [UTType] { [.smartFotoProject] }

    // MARK: - Properties

    /// The in-memory project model.
    var project: BookProject

    /// Full-resolution image data keyed by `Asset.relativePath` filename.
    /// Accumulated by `AssetImporter` and flushed to the package on save.
    var pendingAssetData: [String: Data] = [:]

    /// Thumbnail JPEG data keyed by `Asset.thumbnailRelativePath` filename.
    /// Accumulated by `AssetImporter` and flushed to the package on save.
    var pendingThumbnailData: [String: Data] = [:]

    /// True only for documents created fresh via `init()` (a new DocumentGroup
    /// document), false for documents opened from disk. Drives the one-time
    /// New Book setup sheet. Purely in-memory session state — never persisted.
    var isNewlyCreated: Bool = false

    // MARK: - New document

    /// Creates a new, empty document (used by `DocumentGroup(newDocument:)`).
    /// `NewBookSheet` will replace the default spec immediately on first open.
    init() {
        let defaultSpec = BookSpec(
            blurbSizeID: "standard-portrait-8x10",
            coverType: .softcover,
            paperType: .standard
        )
        self.project = BookProject.new(spec: defaultSpec)
        self.isNewlyCreated = true
    }

    // MARK: - Read from disk

    /// Reads a `.smartfoto` package from disk.
    init(configuration: ReadConfiguration) throws {
        guard let wrapper = configuration.file.fileWrappers else {
            throw CocoaError(.fileReadCorruptFile)
        }

        // Locate and decode book.json
        guard
            let bookWrapper = wrapper["book.json"],
            let bookData = bookWrapper.regularFileContents
        else {
            throw CocoaError(.fileReadCorruptFile)
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        self.project = try decoder.decode(BookProject.self, from: bookData)

        // Restore asset data blobs from Assets/ subdirectory
        var assetData: [String: Data] = [:]
        if let assetsWrapper = wrapper["Assets"],
           let assetFiles = assetsWrapper.fileWrappers {
            for (name, fw) in assetFiles {
                if let data = fw.regularFileContents {
                    assetData[name] = data
                }
            }
        }

        // Restore thumbnail data blobs from Thumbnails/ subdirectory
        var thumbData: [String: Data] = [:]
        if let thumbsWrapper = wrapper["Thumbnails"],
           let thumbFiles = thumbsWrapper.fileWrappers {
            for (name, fw) in thumbFiles {
                if let data = fw.regularFileContents {
                    thumbData[name] = data
                }
            }
        }

        self.pendingAssetData = assetData
        self.pendingThumbnailData = thumbData
    }

    // MARK: - Write to disk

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
        let assetsDir = FileWrapper(directoryWithFileWrappers: [:])
        assetsDir.preferredFilename = "Assets"
        for (name, data) in pendingAssetData {
            let fw = FileWrapper(regularFileWithContents: data)
            fw.preferredFilename = name
            assetsDir.addFileWrapper(fw)
        }

        // Thumbnails/ subdirectory
        let thumbsDir = FileWrapper(directoryWithFileWrappers: [:])
        thumbsDir.preferredFilename = "Thumbnails"
        for (name, data) in pendingThumbnailData {
            let fw = FileWrapper(regularFileWithContents: data)
            fw.preferredFilename = name
            thumbsDir.addFileWrapper(fw)
        }

        // Package directory
        let rootWrapper = FileWrapper(directoryWithFileWrappers: [:])
        rootWrapper.addFileWrapper(bookWrapper)
        rootWrapper.addFileWrapper(assetsDir)
        rootWrapper.addFileWrapper(thumbsDir)
        return rootWrapper
    }
}
