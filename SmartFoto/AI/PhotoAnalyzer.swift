import Foundation
import CoreGraphics
import ImageIO
import Vision
import Accelerate

/// On-device photo analysis. Turns a `CGImage` into `PhotoMetrics` (sharpness,
/// faces, saliency, megapixels) plus a `VNFeaturePrintObservation` used later
/// for duplicate detection. All requests run synchronously on the calling
/// (background) thread via a single `VNImageRequestHandler`.
struct PhotoAnalyzer {

    /// Bumped whenever analysis changes in a way worth re-running on photos
    /// analysed earlier. 2: aesthetics score + face capture quality.
    static let analysisVersion = 2

    /// What import persists on an `Asset`.
    struct ImportAnalysis {
        var score: Double
        var featurePrint: [Float]?
        var focalPoint: CGPoint?
        var aestheticScore: Double?
        var faceQuality: Double?
    }

    struct Output {
        let metrics: PhotoMetrics
        let featurePrint: VNFeaturePrintObservation?
        let focalPoint: CGPoint?
    }

    /// Analyses a single image. `megapixels` is taken from the supplied
    /// `pixelWidth`/`pixelHeight` (the asset's true resolution), while the
    /// Vision passes and sharpness run on `cgImage`, which may be a thumbnail.
    func analyze(cgImage: CGImage, pixelWidth: Int, pixelHeight: Int) -> Output {
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])

        let faceRequest = VNDetectFaceRectanglesRequest()
        let saliencyRequest = VNGenerateAttentionBasedSaliencyImageRequest()
        let featureRequest = VNGenerateImageFeaturePrintRequest()

        var requests: [VNRequest] = [faceRequest, saliencyRequest, featureRequest]
        var aestheticsRequest: VNRequest?
        if #available(macOS 15.0, *) {
            let request = VNCalculateImageAestheticsScoresRequest()
            requests.append(request)
            aestheticsRequest = request
        }
        try? handler.perform(requests)

        let faces = faceRequest.results ?? []

        // Rate the faces already found (eyes closed, blur, …).
        var faceQuality: Double?
        if !faces.isEmpty {
            let qualityRequest = VNDetectFaceCaptureQualityRequest()
            qualityRequest.inputFaceObservations = faces
            try? handler.perform([qualityRequest])
            var weighted = 0.0, area = 0.0
            for face in qualityRequest.results ?? [] {
                guard let q = face.faceCaptureQuality else { continue }
                let a = Double(face.boundingBox.width * face.boundingBox.height)
                weighted += Double(q) * a
                area += a
            }
            if area > 0 { faceQuality = weighted / area }
        }

        var aesthetic: Double?
        if #available(macOS 15.0, *),
           let obs = (aestheticsRequest as? VNCalculateImageAestheticsScoresRequest)?.results?.first {
            aesthetic = Double(obs.overallScore)
        }
        let faceArea = faces.reduce(0.0) { $0 + Double($1.boundingBox.width * $1.boundingBox.height) }

        var saliencyCoverage = 0.0
        if let obs = saliencyRequest.results?.first as? VNSaliencyImageObservation,
           let objects = obs.salientObjects {
            saliencyCoverage = objects.reduce(0.0) {
                $0 + Double($1.boundingBox.width * $1.boundingBox.height)
            }
            saliencyCoverage = min(1.0, saliencyCoverage)
        }

        let featurePrint = featureRequest.results?.first as? VNFeaturePrintObservation

        // Focal point: area-weighted centroid of faces (top-left origin), else the
        // largest salient object's centre, else nil.
        var focalPoint: CGPoint? = nil
        if !faces.isEmpty {
            var sx = 0.0, sy = 0.0, area = 0.0
            for f in faces {
                let b = f.boundingBox
                let a = Double(b.width * b.height)
                sx += Double(b.midX) * a
                sy += (1.0 - Double(b.midY)) * a
                area += a
            }
            if area > 0 { focalPoint = CGPoint(x: sx / area, y: sy / area) }
        } else if let obj = (saliencyRequest.results?.first as? VNSaliencyImageObservation)?
                    .salientObjects?.max(by: { $0.boundingBox.width * $0.boundingBox.height
                                              < $1.boundingBox.width * $1.boundingBox.height }) {
            let b = obj.boundingBox
            focalPoint = CGPoint(x: Double(b.midX), y: 1.0 - Double(b.midY))
        }

        let megapixels = Double(pixelWidth * pixelHeight) / 1_000_000.0
        let sharpness = Self.sharpness(of: cgImage)

        let metrics = PhotoMetrics(
            sharpness: sharpness,
            faceCount: faces.count,
            faceAreaFraction: min(1.0, faceArea),
            saliencyCoverage: saliencyCoverage,
            megapixels: megapixels,
            aesthetic: aesthetic,
            faceQuality: faceQuality
        )
        return Output(metrics: metrics, featurePrint: featurePrint, focalPoint: focalPoint)
    }

    /// Distance between two feature prints (smaller = more similar). Returns a
    /// large value if either is missing so missing-data items never merge.
    static func distance(_ a: VNFeaturePrintObservation?, _ b: VNFeaturePrintObservation?) -> Float {
        guard let a, let b else { return .greatestFiniteMagnitude }
        var d: Float = .greatestFiniteMagnitude
        try? a.computeDistance(&d, to: b)
        return d
    }

    /// Extracts the raw float feature vector from an observation, for persisting
    /// on `Asset.featurePrint` so duplicate detection needs no re-analysis later.
    static func featureVector(_ obs: VNFeaturePrintObservation?) -> [Float]? {
        guard let obs, obs.elementType == .float, obs.elementCount > 0 else { return nil }
        let count = obs.elementCount
        // `Data` gives no alignment guarantee, so read each element with an
        // unaligned load rather than binding the raw buffer to `Float`.
        return obs.data.withUnsafeBytes { raw -> [Float] in
            (0..<count).map { raw.loadUnaligned(fromByteOffset: $0 * MemoryLayout<Float>.stride, as: Float.self) }
        }
    }

    /// Euclidean distance between two persisted feature vectors (smaller = more
    /// similar), mirroring `VNFeaturePrintObservation.computeDistance` (which is
    /// an L2 distance over the same float vectors). Returns a large value if
    /// either vector is missing or their lengths differ, so such items never merge.
    static func vectorDistance(_ a: [Float]?, _ b: [Float]?) -> Float {
        guard let a, let b, a.count == b.count, !a.isEmpty else { return .greatestFiniteMagnitude }
        return vDSP.distanceSquared(a, b).squareRoot()
    }

    /// Convenience for the importer: decodes image bytes and returns the
    /// composite quality score, the persistable feature vector, and the focal
    /// point for smart cropping. On decode failure returns a *neutral* score
    /// (and nil vector/focal-point) — not zero — so the asset still clears the
    /// auto-build quality gate and is placed rather than being dropped as "low
    /// quality". The photo is never silently dropped.
    func analyzeForImport(imageData: Data, pixelWidth: Int, pixelHeight: Int) -> ImportAnalysis {
        guard let src = CGImageSourceCreateWithData(imageData as CFData, nil),
              let cg = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
            return ImportAnalysis(score: 0.5)
        }
        let out = analyze(cgImage: cg, pixelWidth: pixelWidth, pixelHeight: pixelHeight)
        return ImportAnalysis(score: PhotoScoring.composite(out.metrics),
                              featurePrint: Self.featureVector(out.featurePrint),
                              focalPoint: out.focalPoint,
                              aestheticScore: out.metrics.aesthetic,
                              faceQuality: out.metrics.faceQuality)
    }

    /// Downsamples to a small grayscale buffer and runs `SharpnessScorer`.
    private static func sharpness(of cgImage: CGImage) -> Double {
        let side = 64
        let bytesPerRow = side
        var buffer = [UInt8](repeating: 0, count: side * side)
        let colorSpace = CGColorSpaceCreateDeviceGray()
        guard let ctx = CGContext(
            data: &buffer, width: side, height: side, bitsPerComponent: 8,
            bytesPerRow: bytesPerRow, space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else { return 0 }
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: side, height: side))
        let gray = buffer.map { Double($0) / 255.0 }
        return SharpnessScorer.normalized(gray: gray, width: side, height: side)
    }
}
