import Foundation
import OSLog
import Vision
import VisionKit

enum OCRLanguagePreference: String, CaseIterable {
    case mixed, simplifiedChinese, traditionalChinese, english

    var title: LocalizedStringResource {
        switch self {
        case .mixed: "中英文混合"
        case .simplifiedChinese: "简体中文"
        case .traditionalChinese: "繁体中文"
        case .english: "英文"
        }
    }

    fileprivate var identifiers: [String] {
        switch self {
        case .mixed: ["zh-Hans", "zh-Hant", "en-US"]
        case .simplifiedChinese: ["zh-Hans"]
        case .traditionalChinese: ["zh-Hant"]
        case .english: ["en-US"]
        }
    }
}

enum OCRService {
    private static let signposter = OSSignposter(subsystem: "local.personal.simpleshot", category: "OCR")

    struct RecognizedText {
        struct Fragment {
            let text: String
            let confidence: Float
            let bounds: CGRect
        }

        let text: String
        let fragments: [Fragment]
    }

    /// Recognizes the original crop and orders fragments for horizontal, single-column text.
    static func recognizeText(in image: CGImage, language: OCRLanguagePreference = .mixed, usesLanguageCorrection: Bool = true) async throws -> RecognizedText {
        let interval = signposter.beginInterval("Vision OCR")
        defer { signposter.endInterval("Vision OCR", interval) }
        var request = RecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = usesLanguageCorrection
        let supported = request.supportedRecognitionLanguages
        let languages = language.identifiers.compactMap { identifier in
            let preferred = Locale.Language(identifier: identifier).maximalIdentifier
            return supported.first { $0.maximalIdentifier == preferred }
        }
        if !languages.isEmpty { request.recognitionLanguages = languages }

        let observations = try await request.perform(on: image, orientation: .up)
        try Task.checkCancellation()
        let fragments: [RecognizedText.Fragment] = observations.compactMap { observation in
            guard let candidate = observation.topCandidates(1).first else { return nil }
            let text = candidate.string.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return nil }
            return .init(text: text, confidence: candidate.confidence, bounds: observation.boundingBox.cgRect)
        }

        // Vision points upward. Group segments on the same line, then read left to right.
        var rows: [[RecognizedText.Fragment]] = []
        for fragment in fragments.sorted(by: { $0.bounds.midY > $1.bounds.midY }) {
            if let first = rows.last?.first,
               abs(fragment.bounds.midY - first.bounds.midY) <= min(fragment.bounds.height, first.bounds.height) / 2 {
                rows[rows.count - 1].append(fragment)
            } else {
                rows.append([fragment])
            }
        }
        let ordered = rows.map { $0.sorted(by: { $0.bounds.minX < $1.bounds.minX }) }
        let text = ordered.map { $0.map(\.text).joined(separator: " ") }.joined(separator: "\n")
        return RecognizedText(text: text, fragments: ordered.flatMap { $0 })
    }

    @MainActor
    static func analyzeLiveText(in image: CGImage, language: OCRLanguagePreference = .mixed) async throws -> ImageAnalysis {
        let interval = signposter.beginInterval("Live Text analysis")
        defer { signposter.endInterval("Live Text analysis", interval) }
        var configuration = ImageAnalyzer.Configuration(.text)
        let supported = ImageAnalyzer.supportedTextRecognitionLanguages
        configuration.locales = language.identifiers.filter(supported.contains)
        return try await ImageAnalyzer().analyze(image, orientation: .up, configuration: configuration)
    }
}
