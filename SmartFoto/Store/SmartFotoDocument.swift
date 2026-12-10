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
        try self.init(packageWrapper: configuration.file)
    }

    /// Reads a `.smartfoto` package from its directory `FileWrapper`. Photo data
    /// comes from the wrappers' contents, which are memory-mapped from the file.
    init(packageWrapper wrapper: FileWrapper) throws {
        guard let children = wrapper.fileWrappers,
              let bookData = children[Package.book]?.regularFileContents
        else {
            throw CocoaError(.fileReadCorruptFile)
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        self.project = try decoder.decode(BookProject.self, from: bookData)
        self.pendingAssetData = Self.fileContents(of: children[Package.assets])
        self.pendingThumbnailData = Self.fileContents(of: children[Package.thumbnails])
    }

    private static func fileContents(of directory: FileWrapper?) -> [String: Data] {
        var result: [String: Data] = [:]
        for (name, fw) in directory?.fileWrappers ?? [:] {
            if let data = fw.regularFileContents { result[name] = data }
        }
        return result
    }

    // MARK: - Write to disk

    /// Package entry names.
    private enum Package {
        static let book = "book.json"
        static let assets = "Assets"
        static let thumbnails = "Thumbnails"
    }

    /// Serialises the document to a `.smartfoto` package directory `FileWrapper`.
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        try packageWrapper(updating: configuration.existingFile)
    }

    /// Builds the package wrapper for a save.
    ///
    /// When `existing` (the wrapper from the last open or save) is given, it is
    /// updated in place rather than rebuilt: `book.json` is replaced, photos that
    /// are no longer in the document are removed, new ones are added, and every
    /// other photo keeps its existing wrapper. On a safe save the system then
    /// hard-links those unchanged files from the old package instead of copying
    /// them, so saving a large book costs about the size of `book.json` plus
    /// whatever was imported since the last save.
    ///
    /// This relies on photo files never changing content under the same name
    /// (`AssetImporter` names each one with a fresh UUID).
    func packageWrapper(updating existing: FileWrapper?) throws -> FileWrapper {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let bookData = try encoder.encode(project)

        let root = (existing?.isDirectory == true) ? existing! : FileWrapper(directoryWithFileWrappers: [:])
        Self.replaceChild(named: Package.book, in: root,
                          with: FileWrapper(regularFileWithContents: bookData))
        Self.sync(directory: Package.assets, in: root, to: pendingAssetData)
        Self.sync(directory: Package.thumbnails, in: root, to: pendingThumbnailData)
        return root
    }

    /// Replaces (or adds) the child `name` of `directory`. An existing child must
    /// be removed first: adding a second wrapper with the same name would make
    /// `FileWrapper` invent a unique name for it.
    private static func replaceChild(named name: String, in directory: FileWrapper, with child: FileWrapper) {
        if let old = directory.fileWrappers?[name] { directory.removeFileWrapper(old) }
        child.preferredFilename = name
        directory.addFileWrapper(child)
    }

    /// Makes the subdirectory `name` of `root` hold exactly `files`, keeping the
    /// wrappers of files that are already there.
    private static func sync(directory name: String, in root: FileWrapper, to files: [String: Data]) {
        let dir: FileWrapper
        if let current = root.fileWrappers?[name], current.isDirectory {
            dir = current
        } else {
            dir = FileWrapper(directoryWithFileWrappers: [:])
            replaceChild(named: name, in: root, with: dir)
        }
        for (fileName, wrapper) in dir.fileWrappers ?? [:] where files[fileName] == nil {
            dir.removeFileWrapper(wrapper)
        }
        let present = dir.fileWrappers ?? [:]
        for (fileName, data) in files where present[fileName] == nil {
            let fw = FileWrapper(regularFileWithContents: data)
            fw.preferredFilename = fileName
            dir.addFileWrapper(fw)
        }
    }
}
