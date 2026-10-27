import XCTest
import CoreGraphics
import ImageIO
@testable import SmartFoto

/// Export embeds each photo at the resolution its frame needs for
/// `PDFExporter.targetExportDPI`, never more than the original, with the crop
/// unchanged.
final class ExportResolutionTests: XCTestCase {

    private func asset(_ w: Int, _ h: Int) -> Asset {
        Asset(originalFileName: "p.jpg", relativePath: "p.jpg", thumbnailRelativePath: "p_t.jpg",
              pixelWidth: w, pixelHeight: h)
    }

    // MARK: - decodeLongEdge

    func test_decodeLongEdge_capsAtTargetDPI() {
        // 2″ square frame: the visible crop of a 6000×4000 photo is 4000 px wide;
        // 300 DPI needs 600 px, so decode at 600/4000 of full size → 900 long edge.
        let size = PDFExporter.decodeLongEdge(asset: asset(6000, 4000), transform: .identity,
                                              frameSize: CGSize(width: 144, height: 144))
        XCTAssertEqual(size, 900)
    }

    func test_decodeLongEdge_neverUpscales() {
        // A full 8×10 page needs far more than a 600×400 photo has.
        let size = PDFExporter.decodeLongEdge(asset: asset(600, 400), transform: .identity,
                                              frameSize: CGSize(width: 576, height: 720))
        XCTAssertEqual(size, 600)
    }

    func test_decodeLongEdge_accountsForZoom() {
        // Zooming 2× halves the visible crop, so twice the pixels are needed.
        let size = PDFExporter.decodeLongEdge(asset: asset(6000, 4000),
                                              transform: PhotoTransform(scale: 2),
                                              frameSize: CGSize(width: 144, height: 144))
        XCTAssertEqual(size, 1800)
    }

    // MARK: - Exported PDF

    /// A 6000×4000 JPEG: left half red, right half blue.
    private func splitColorJPEG() -> Data {
        let w = 6000, h = 4000
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w / 2, height: h))
        ctx.setFillColor(CGColor(red: 0, green: 0, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: w / 2, y: 0, width: w / 2, height: h))
        let out = NSMutableData()
        let dest = CGImageDestinationCreateWithData(out, "public.jpeg" as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
        CGImageDestinationFinalize(dest)
        return out as Data
    }

    /// One interior page holding the split-colour photo in a full-bleed frame.
    private func exportSplitColorPage(transform: PhotoTransform) throws -> CGPDFPage {
        var doc = SmartFotoDocument()
        doc.project = BookProject.new(spec: BookSpec(blurbSizeID: "standard-portrait-8x10",
                                                     coverType: .softcover, paperType: .standard))
        let photo = asset(6000, 4000)
        doc.project.assets = [photo]
        doc.pendingAssetData[photo.relativePath] = splitColorJPEG()
        doc.project.spreads[1].leftPage.frames[0].assetID = photo.id
        doc.project.spreads[1].leftPage.frames[0].transform = transform

        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("ExportResolutionTests-\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: url) }
        try PDFExporter.export(document: doc, to: url)
        let pdf = try XCTUnwrap(CGPDFDocument(url as CFURL))
        return try XCTUnwrap(pdf.page(at: 1))
    }

    /// Pixel widths of the images embedded on `page`.
    private func embeddedImageWidths(_ page: CGPDFPage) -> [Int] {
        var widths: [Int] = []
        guard let pageDict = page.dictionary else { return [] }
        var resources: CGPDFDictionaryRef?
        var xobjects: CGPDFDictionaryRef?
        guard CGPDFDictionaryGetDictionary(pageDict, "Resources", &resources), let resources,
              CGPDFDictionaryGetDictionary(resources, "XObject", &xobjects), let xobjects else { return [] }
        CGPDFDictionaryApplyBlock(xobjects, { _, object, _ in
            var stream: CGPDFStreamRef?
            if CGPDFObjectGetValue(object, .stream, &stream), let stream,
               let dict = CGPDFStreamGetDictionary(stream) {
                var width: CGPDFInteger = 0
                if CGPDFDictionaryGetInteger(dict, "Width", &width) { widths.append(width) }
            }
            return true
        }, nil)
        return widths
    }

    func test_export_embedsPhotoAtTargetDPI() throws {
        let page = try exportSplitColorPage(transform: .identity)
        let widths = embeddedImageWidths(page)
        XCTAssertEqual(widths.count, 1)
        // The full-bleed frame is 8.25″ wide (trim + bleed): 2475 px at 300 DPI.
        // Embedding the full-resolution crop would be ~3220 px.
        let width = try XCTUnwrap(widths.first)
        XCTAssertEqual(Double(width), 2475, accuracy: 3)
    }

    func test_export_cropPositionUnchanged() throws {
        // Pan so the red/blue boundary sits off-centre, then check where it lands
        // on the rendered PDF page against the crop geometry the canvas uses.
        let transform = PhotoTransform(scale: 1.5, offsetX: 0.4, offsetY: 0)
        let page = try exportSplitColorPage(transform: transform)
        let media = page.getBoxRect(.mediaBox)

        // Render the page at 1 px per point.
        let w = Int(media.width), h = Int(media.height)
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                            space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.drawPDFPage(page)
        let pixels = ctx.data!.bindMemory(to: UInt8.self, capacity: w * h * 4)
        let row = h / 2
        let firstBlue = (0..<w).first { x in
            let p = (row * w + x) * 4
            return pixels[p + 2] > 128 && pixels[p] < 128
        }

        // Expected: the frame spans the whole media box (full bleed); the image's
        // x = 3000 boundary maps through the same sourceRect the canvas uses.
        let src = CanvasGeometry.sourceRect(transform: transform,
                                            imagePixelSize: CGSize(width: 6000, height: 4000),
                                            frameSize: media.size)
        let expected = (3000 - src.minX) / src.width * media.width
        XCTAssertEqual(Double(try XCTUnwrap(firstBlue)), Double(expected), accuracy: 2)
    }

    func test_export_placesPhotosWithTheBookSpacing() throws {
        // Airy spacing must move the photo on the printed page exactly as on
        // the canvas: its left edge sits at bleed + the airy margin.
        var doc = SmartFotoDocument()
        doc.project = BookProject.new(spec: BookSpec(blurbSizeID: "standard-portrait-8x10",
                                                     coverType: .softcover, paperType: .standard))
        doc.project.pageSpacing = .airy
        let photo = asset(6000, 4000)
        doc.project.assets = [photo]
        doc.pendingAssetData[photo.relativePath] = splitColorJPEG()
        var page = Page.makeBlank(templateID: LayoutTemplate.twoUpVerticalID)
        page.frames[0].assetID = photo.id
        doc.project.spreads[1].leftPage = page

        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("ExportSpacingTests-\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: url) }
        try PDFExporter.export(document: doc, to: url)
        let pdfPage = try XCTUnwrap(CGPDFDocument(url as CFURL)?.page(at: 1))
        let media = pdfPage.getBoxRect(.mediaBox)

        let w = Int(media.width), h = Int(media.height)
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                            space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.drawPDFPage(pdfPage)
        let pixels = ctx.data!.bindMemory(to: UInt8.self, capacity: w * h * 4)
        let row = h / 2
        let firstPhoto = (0..<w).first { x in
            let p = (row * w + x) * 4
            return pixels[p + 1] < 128  // red or blue, not white
        }

        let trimW = Double(doc.project.spec.trimSize.width) * 72
        let expected = doc.project.spec.bleed * 72 + PageSpacing.airy.margin * trimW
        XCTAssertEqual(Double(try XCTUnwrap(firstPhoto)), expected, accuracy: 2)
    }
}
