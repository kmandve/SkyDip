import AppKit
import MiniSkydiveKit
import Vision

/// Vision's fast recognizer supports a subset of the languages available
/// for accurate recognition. Background previews always stay on the fast path.
struct WindowOCR {
    let languages: [String]
    let accurate: Bool

    init(preferred: [String], fast: [String], detailed: [String]) {
        let wanted = Array(preferred.prefix(2))
        let useDetailed = wanted.contains { tag in
            let locale = Locale(identifier: tag)
            return SkyDipLanguages.match(locale, among: fast) == nil &&
                   SkyDipLanguages.match(locale, among: detailed) != nil
        }
        accurate = useDetailed
        let supported = useDetailed ? detailed : fast
        var tags: [String] = []
        for tag in wanted + ["en-US"] {
            guard let match = SkyDipLanguages.match(Locale(identifier: tag), among: supported),
                  !tags.contains(match) else { continue }
            tags.append(match)
        }
        languages = tags
    }

    private static func supported(_ level: VNRequestTextRecognitionLevel) -> [String] {
        let query = VNRecognizeTextRequest()
        query.recognitionLevel = level
        return (try? query.supportedRecognitionLanguages()) ?? []
    }

    // Supported language sets are fixed for this OS/Vision revision.
    private static let fast = supported(.fast)
    static let preview = WindowOCR(preferred: Locale.preferredLanguages, fast: fast, detailed: [])
    static let full = WindowOCR(preferred: Locale.preferredLanguages, fast: fast, detailed: supported(.accurate))

    func request() -> VNRecognizeTextRequest {
        let result = VNRecognizeTextRequest()
        result.recognitionLevel = accurate ? .accurate : .fast
        if !languages.isEmpty { result.recognitionLanguages = languages }
        result.usesLanguageCorrection = false
        return result
    }
}

extension Captured {
    /// Preview thumbnails can miss a changed digit. An explicit request always
    /// captures again and may reuse OCR only for byte-identical window pixels.
    func identicalPixels(to other: Captured) -> Bool {
        let a = image, b = other.image
        guard source == other.source, windowID == other.windowID,
              a.width == b.width, a.height == b.height,
              a.bitmapInfo == b.bitmapInfo, a.bytesPerRow == b.bytesPerRow,
              a.bitsPerPixel == b.bitsPerPixel, a.bitsPerComponent == b.bitsPerComponent,
              a.decode == nil, b.decode == nil, let ca = a.colorSpace, let cb = b.colorSpace,
              CFEqual(ca, cb), let left = a.dataProvider?.data, let right = b.dataProvider?.data,
              CFDataGetLength(left) == a.bytesPerRow * a.height else { return false }
        return CFEqual(left, right)
    }

    /// Cancel superseded previews even while Vision is working on them.
    func readRegions(preview: Bool) async throws -> (rows: [(String, CGRect)], complete: Bool) {
        let request = (preview ? WindowOCR.preview : WindowOCR.full).request()
        return try await withTaskCancellationHandler {
            let limit = preview ? 50 : 160
            let rows = try textRegions(request, limit: limit)
            return (rows, (request.results?.count ?? 0) <= limit)
        } onCancel: {
            request.cancel()
        }
    }
}
