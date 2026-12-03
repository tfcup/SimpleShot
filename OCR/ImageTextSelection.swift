import AppKit
import VisionKit

@MainActor
final class ImageTextSelection: NSImageView {
    private let overlay = ImageAnalysisOverlayView()
    private let preferences: CapturePreferences
    private var sourceImage: CGImage?
    private var cachedAnalysis: ImageAnalysis?
    private var cachedText: String?
    private var analysisTask: Task<Void, Never>?
    private var fullTextTask: Task<Void, Never>?
    private var hasFullTextFeedback = false

    var onStatus: ((String) -> Void)?
    var onCopy: ((String) -> Void)?
    var isCopyingFullText: Bool { fullTextTask != nil }

    init(preferences: CapturePreferences) {
        self.preferences = preferences
        super.init(frame: .zero)
        imageScaling = .scaleAxesIndependently
        isHidden = true

        // Let VisionKit track the displayed image bounds and handle selection gestures.
        overlay.trackingImageView = self
        overlay.preferredInteractionTypes = .textSelection
        overlay.autoresizingMask = [.width, .height]
        overlay.isHidden = true
        addSubview(overlay)
    }

    required init?(coder: NSCoder) { nil }

    func start(in image: CGImage) {
        guard isHidden else { return }
        useImage(image)
        cancelRequests()
        self.image = NSImage(cgImage: image, size: bounds.size)
        overlay.frame = bounds
        isHidden = false

        guard ImageAnalyzer.isSupported else {
            onStatus?(String(localized: "此 Mac 不支持原位选字 · 可以复制全文"))
            return
        }
        if let cachedAnalysis {
            present(cachedAnalysis)
            return
        }

        let language = preferences.ocrLanguage
        onStatus?(String(localized: "正在识别文字… · Esc 返回"))
        analysisTask = Task { [weak self] in
            do {
                let analysis = try await OCRService.analyzeLiveText(in: image, language: language)
                guard !Task.isCancelled, let self else { return }
                analysisTask = nil
                cachedAnalysis = analysis
                present(analysis)
            } catch {
                guard !Task.isCancelled, let self else { return }
                analysisTask = nil
                if !hasFullTextFeedback {
                    onStatus?(String(localized: "原位选字失败 · 可以复制全文"))
                }
            }
        }
    }

    func stop() {
        cancelRequests()
        overlay.analysis = nil
        overlay.isHidden = true
        isHidden = true
        image = nil
    }

    func reset() {
        stop()
        sourceImage = nil
        cachedAnalysis = nil
        cachedText = nil
    }

    func cancelRequests() {
        analysisTask?.cancel()
        analysisTask = nil
        cancelFullText()
        hasFullTextFeedback = false
    }

    func copySelectedText() {
        let text = overlay.selectedText
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            onStatus?(String(localized: "请先拖选文字，或点击「复制全文」"))
            return
        }
        cancelFullText()
        writeText(text, success: String(localized: "已复制所选文字 · 可以继续选字"))
    }

    func copyFullText(in image: CGImage) {
        useImage(image)
        guard fullTextTask == nil else { return }
        hasFullTextFeedback = true
        if let cachedText {
            copyFullTextResult(cachedText)
            return
        }

        let language = preferences.ocrLanguage
        let correctsLanguage = preferences.correctsOCRLanguage
        fullTextTask = Task { [weak self] in
            do {
                let result = try await OCRService.recognizeText(in: image, language: language,
                                                               usesLanguageCorrection: correctsLanguage)
                guard !Task.isCancelled, let self else { return }
                fullTextTask = nil
                cachedText = result.text
                copyFullTextResult(result.text)
            } catch {
                guard !Task.isCancelled, let self else { return }
                fullTextTask = nil
                onStatus?(String(localized: "全文识别失败 · 可重试"))
            }
        }
        onStatus?(String(localized: "正在识别全文… · Esc 可取消"))
    }

    private func useImage(_ image: CGImage) {
        guard sourceImage !== image else { return }
        reset()
        sourceImage = image
    }

    private func present(_ analysis: ImageAnalysis) {
        overlay.analysis = analysis
        overlay.isHidden = false
        overlay.setContentsRectNeedsUpdate()
        guard !hasFullTextFeedback else { return }
        onStatus?(analysis.hasResults(for: .text)
            ? String(localized: "拖动选字 · ⌘C 复制文字 · Esc 返回")
            : String(localized: "未识别到可选文字 · 可以复制全文"))
    }

    private func cancelFullText() {
        fullTextTask?.cancel()
        fullTextTask = nil
    }

    private func copyFullTextResult(_ text: String) {
        guard !text.isEmpty else {
            onStatus?(String(localized: "未识别到文字"))
            return
        }
        writeText(text, success: String(localized: "已复制全文"))
    }

    private func writeText(_ text: String, success: String) {
        let item = NSPasteboardItem()
        guard item.setString(text, forType: .string) else {
            onStatus?(String(localized: "无法复制文字 · 请重试"))
            return
        }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        guard pasteboard.writeObjects([item]) else {
            onStatus?(String(localized: "无法复制文字 · 请重试"))
            return
        }
        onCopy?(success)
    }
}
