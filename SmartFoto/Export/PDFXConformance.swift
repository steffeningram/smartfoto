import CoreGraphics
import Foundation

// MARK: - PDFXConformance
//
// Builds the CGPDFContext auxiliaryInfo dictionary required to declare
// PDF/X-3:2002 conformance via Core Graphics.
//
// ### PDF/X-3 via Core Graphics — what this covers
//
// PDF/X-3:2002 requires, at minimum:
//   1. A GTS_PDFX OutputIntent with an embedded ICC destination output profile.
//   2. A TrimBox (or ArtBox) set on every page.
//   3. All content fully resolved (no transparency, no external references).
//   4. Fonts embedded.
//
// Core Graphics embeds fonts automatically when drawing with CTFont/NSFont into
// a CGPDFContext. The TrimBox (and BleedBox) is set per-page via page-info
// dictionaries in PDFExporter. The OutputIntent dictionary below satisfies item 1.
//
// ### Residual caveats
//
// - Transparency: CGPDFContext flattens transparency at PDF creation time when
//   drawing through the standard drawing calls used in PDFExporter, so blending
//   modes from normal compositing should not produce live-transparency objects.
//   However, any caller that explicitly sets blend modes other than `.normal`
//   (kCGBlendModeNormal) should avoid doing so, as CoreGraphics may not flatten
//   them to XObject form in all SDK versions.
//
// - GTS_PDFXVersion metadata: The PDF/X version string "PDF/X-3:2002" as an
//   XMP or Info dict entry is NOT automatically written by CGPDFContext; this
//   would require injecting XMP metadata via a post-processing step. Preflight
//   tools may report the file as "PDF/X-3 candidate" rather than fully
//   conforming. Run veraPDF or Acrobat Preflight to confirm.
//
// - Color management: all content is assumed to be drawn in the sRGB color space
//   declared in the output intent. If any asset image has an embedded ICC profile
//   other than sRGB, CGPDFContext will embed it but the file may technically
//   require a PDF/X-4 workflow (device-independent color). For Blurb submission
//   this is typically acceptable since Blurb performs its own color conversion.
//
// ### Verification
//
// 1. Open the exported PDF in Apple Preview → Cmd+I → General → "PDF version" entry.
// 2. Open in Adobe Acrobat Pro → Preflight → "PDF/X-3 compliant" profile.
// 3. Run `verapdf --flavour 3b <file.pdf>` for an open-source report.
// 4. Check that page 0 MediaBox size equals (trimWidth + 2*bleed) × (trimHeight + 2*bleed)
//    in points (72 pts/inch). TrimBox should be inset by bleed*72 on each side.

enum PDFXConformance {

    // MARK: - Public API

    /// Returns the `auxiliaryInfo` dictionary to pass as the third argument to
    /// `CGContext(url:mediaBox:auxiliaryInfo:)` (or `CGDataConsumer` variant).
    ///
    /// Keys are the `kCGPDFContext*` CFString constants. The dictionary is typed
    /// as `[String: Any]` because `CGContext` accepts `CFDictionary` via toll-free
    /// bridge — SwiftUI/AppKit callers can pass it directly as `[AnyHashable: Any]`
    /// or bridge with `as CFDictionary`.
    ///
    /// - Parameter title: The document title written to the PDF Info dictionary.
    /// - Returns: A dictionary suitable for the CGPDFContext `auxiliaryInfo` parameter.
    static func outputIntentAuxiliaryInfo(title: String) -> [String: Any] {
        var info: [String: Any] = [:]

        // Document metadata
        info[kCGPDFContextTitle as String] = title as CFString
        info[kCGPDFContextAuthor as String] = "SmartFoto" as CFString
        info[kCGPDFContextCreator as String] = "SmartFoto PDF/X-3 Exporter" as CFString

        // Output intent — this is the key structure for PDF/X conformance.
        // Core Graphics reads this dict and writes a /OutputIntents entry in the
        // PDF catalog. The combination of GTS_PDFX subtype + embedded ICC profile
        // satisfies the PDF/X-3 output-intent requirement.
        if let outputIntent = buildOutputIntent() {
            info[kCGPDFContextOutputIntent as String] = outputIntent
        }

        return info
    }

    // MARK: - Private

    /// Builds the OutputIntent sub-dictionary with the embedded sRGB ICC profile.
    private static func buildOutputIntent() -> CFDictionary? {
        // Obtain the sRGB ICC profile data at runtime so we don't need to bundle
        // a separate .icc file. CGColorSpace.sRGB is the same profile used for all
        // drawing in PDFExporter.
        guard
            let srgb = CGColorSpace(name: CGColorSpace.sRGB),
            let iccData: CFData = srgb.copyICCData()
        else {
            // Fallback: return without the embedded profile. The PDF is still
            // generated but will not be verifiable as PDF/X-3.
            return nil
        }

        // The kCGPDFX* keys are CFString constants declared in <CoreGraphics/CGPDFContext.h>.
        // They map directly to the /OutputIntents PDF dictionary entries.
        var intent: [String: Any] = [:]

        // Subtype: must be "GTS_PDFX" for PDF/X conformance.
        intent[kCGPDFXOutputIntentSubtype as String] = "GTS_PDFX" as CFString

        // OutputConditionIdentifier: a short name for the target color space.
        // Using the ICC registry name for sRGB IEC 61966-2.1.
        intent[kCGPDFXOutputConditionIdentifier as String] =
            "sRGB IEC61966-2.1" as CFString

        // OutputCondition: human-readable description of the condition.
        intent[kCGPDFXOutputCondition as String] =
            "sRGB Color Space (IEC 61966-2.1)" as CFString

        // RegistryName: URL of the ICC registry that issued the profile name.
        intent[kCGPDFXRegistryName as String] =
            "http://www.color.org" as CFString

        // DestOutputProfile: the raw ICC profile data embedded in the PDF.
        // CGPDFContext writes this as a stream object referenced from OutputIntents.
        intent[kCGPDFXDestinationOutputProfile as String] = iccData

        return intent as CFDictionary
    }
}
