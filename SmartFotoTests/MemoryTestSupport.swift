import Foundation
import CoreGraphics
import ImageIO
import Darwin
@testable import SmartFoto

/// Helpers for tests that measure real memory use. Test photos are random
/// noise: solid-colour images compress to a few KB and would hide problems
/// that scale with photo size.
enum MemoryTestSupport {

    /// A random-noise JPEG (≈17 MB at 6000×4000, quality 0.6).
    static func noiseJPEG(width: Int, height: Int, quality: Double = 0.6) -> Data {
        var buf = [UInt8](repeating: 0, count: width * height * 4)
        arc4random_buf(&buf, buf.count)
        let ctx = CGContext(data: &buf, width: width, height: height, bitsPerComponent: 8,
                            bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        let out = NSMutableData()
        let dest = CGImageDestinationCreateWithData(out, "public.jpeg" as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, ctx.makeImage()!,
                                   [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        CGImageDestinationFinalize(dest)
        return out as Data
    }

    /// Writes `count` noise JPEGs into a fresh temporary directory.
    static func writeNoiseJPEGs(count: Int, width: Int = 6000, height: Int = 4000) -> [URL] {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("SmartFotoMemTest-\(UUID().uuidString)", isDirectory: true)
        try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return (0..<count).map { i in
            let url = dir.appendingPathComponent("IMG_\(i).jpg")
            try! noiseJPEG(width: width, height: height).write(to: url)
            return url
        }
    }

    /// The process's current physical footprint in MiB (what Activity Monitor shows).
    static func currentFootprintMB() -> Double {
        var info = rusage_info_v4()
        let rc = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0)
            }
        }
        precondition(rc == 0)
        return Double(info.ri_phys_footprint) / 1_048_576
    }

    /// Bytes currently allocated on the heap (all malloc zones), in MiB. Unlike
    /// the footprint, this can't be masked by freed buffers being reused, so it
    /// measures exactly what a result is holding on to. Memory-mapped file data
    /// is not on the heap and doesn't count.
    static func liveHeapMB() -> Double {
        var stats = malloc_statistics_t()
        malloc_zone_statistics(nil, &stats)
        return Double(stats.size_in_use) / 1_048_576
    }

    /// A document with one photo per interior page, its full-res data
    /// memory-mapped the way an opened document's is.
    static func documentWithPhotos(_ urls: [URL]) -> SmartFotoDocument {
        var doc = SmartFotoDocument()
        doc.project = BookProject.new(spec: BookSpec(blurbSizeID: "standard-portrait-8x10",
                                                     coverType: .softcover, paperType: .standard))
        var interiorPage = 0
        for url in urls {
            let source = CGImageSourceCreateWithURL(url as CFURL, nil)!
            let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as! [CFString: Any]
            let asset = Asset(originalFileName: url.lastPathComponent,
                              relativePath: "\(UUID().uuidString)_\(url.lastPathComponent)",
                              thumbnailRelativePath: "\(UUID().uuidString)_thumb.jpg",
                              pixelWidth: props[kCGImagePropertyPixelWidth] as! Int,
                              pixelHeight: props[kCGImagePropertyPixelHeight] as! Int)
            doc.project.assets.append(asset)
            doc.pendingAssetData[asset.relativePath] = try! Data(contentsOf: url, options: .alwaysMapped)

            let spread = 1 + interiorPage / 2
            if spread >= doc.project.spreads.count { doc.project.spreads.append(.makeBlank()) }
            if interiorPage % 2 == 0 {
                doc.project.spreads[spread].leftPage.frames[0].assetID = asset.id
            } else {
                doc.project.spreads[spread].rightPage.frames[0].assetID = asset.id
            }
            interiorPage += 1
        }
        return doc
    }
}
