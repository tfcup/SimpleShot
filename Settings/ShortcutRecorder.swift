import SwiftUI

struct ShortcutRecorder: NSViewRepresentable {
    let shortcut: CaptureShortcut
    let onRecord: (CaptureShortcut) -> Bool
    let onInvalid: () -> Void
    let onRecordingChange: (Bool) -> Void

    func makeNSView(context: Context) -> RecorderButton { RecorderButton(frame: .zero) }

    func updateNSView(_ button: RecorderButton, context: Context) {
        button.onRecord = onRecord
        button.onInvalid = onInvalid
        button.onRecordingChange = onRecordingChange
        button.shortcut = shortcut
    }

    @MainActor
    final class RecorderButton: NSButton {
        var onRecord: ((CaptureShortcut) -> Bool)?
        var onInvalid: (() -> Void)?
        var onRecordingChange: ((Bool) -> Void)?
        var shortcut: CaptureShortcut = .defaultShortcut { didSet { updateTitle() } }
        private var isRecording = false

        override var acceptsFirstResponder: Bool { true }

        override init(frame: CGRect) {
            super.init(frame: frame)
            bezelStyle = .rounded
            target = self
            action = #selector(toggleRecording)
            toolTip = String(localized: "录制截图快捷键")
            setAccessibilityLabel(String(localized: "录制截图快捷键"))
            updateTitle()
        }

        required init?(coder: NSCoder) { nil }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            NotificationCenter.default.removeObserver(self, name: NSWindow.didResignKeyNotification, object: window)
            if let newWindow {
                NotificationCenter.default.addObserver(self, selector: #selector(windowDidResignKey(_:)),
                                                       name: NSWindow.didResignKeyNotification, object: newWindow)
            } else {
                stopRecording()
            }
            super.viewWillMove(toWindow: newWindow)
        }

        override func resignFirstResponder() -> Bool {
            stopRecording()
            return super.resignFirstResponder()
        }

        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            guard isRecording, window?.firstResponder === self else { return super.performKeyEquivalent(with: event) }
            return handle(event)
        }

        override func keyDown(with event: NSEvent) {
            if !isRecording || !handle(event) { super.keyDown(with: event) }
        }

        @objc private func toggleRecording() {
            if isRecording {
                stopRecording()
            } else if window?.makeFirstResponder(self) == true {
                isRecording = true
                updateTitle()
                onRecordingChange?(true)
            }
        }

        @objc private func windowDidResignKey(_ notification: Notification) {
            stopRecording()
        }

        private func stopRecording() {
            guard isRecording else { return }
            isRecording = false
            updateTitle()
            onRecordingChange?(false)
        }

        private func handle(_ event: NSEvent) -> Bool {
            guard event.type == .keyDown else { return false }
            let modifiers = event.modifierFlags.intersection([.command, .shift, .control, .option])
            if modifiers.isEmpty {
                if event.keyCode == 53 {
                    stopRecording()
                    return true
                }
                if event.keyCode == 48 {
                    stopRecording()
                    return false
                }
            }
            guard !event.isARepeat else { return true }
            guard let candidate = CaptureShortcut(event: event) else {
                onInvalid?()
                return true
            }
            if onRecord?(candidate) == true {
                shortcut = candidate
                stopRecording()
            }
            return true
        }

        private func updateTitle() {
            title = isRecording ? String(localized: "按下新快捷键…") : shortcut.title
            setAccessibilityValue(title)
        }
    }
}
