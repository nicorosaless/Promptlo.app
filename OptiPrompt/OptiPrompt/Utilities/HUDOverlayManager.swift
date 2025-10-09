import AppKit

// Simple HUD overlay (floating panel) to show non-blocking status messages without interrupting user flow.
final class HUDOverlayManager {
    static let shared = HUDOverlayManager(); private init() {}

    private var window: NSWindow?
    private var label: NSTextField?
    private var hideWorkItem: DispatchWorkItem?

    /// Show a transient progress message (e.g., "Optimizando…") immediately.
    func showProgress(_ message: String) {
        DispatchQueue.main.async { [weak self] in
            self?.hideWorkItem?.cancel()
            self?.ensureWindow()
            self?.set(text: message)
            self?.animateInIfNeeded()
        }
    }

    /// Update the HUD with a final success message and schedule auto-hide.
    func showResult(_ message: String, autoHideAfter seconds: TimeInterval = 1.8) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.ensureWindow()
            self.set(text: message)
            self.animateInIfNeeded()
            self.scheduleHide(after: seconds)
        }
    }

    /// Hide immediately (e.g., on cancellation or error).
    func hide() {
        DispatchQueue.main.async { [weak self] in
            guard let self, let win = self.window else { return }
            self.hideWorkItem?.cancel()
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.18
                win.animator().alphaValue = 0
            } completionHandler: {
                win.orderOut(nil)
            }
        }
    }

    // MARK: - Internal helpers
    private func ensureWindow() {
        if window != nil { return }
        let padding: CGFloat = 14
        let label = NSTextField(labelWithString: "")
        label.textColor = .white
        label.font = .systemFont(ofSize: 14, weight: .medium)
        label.alignment = .center
        label.lineBreakMode = .byTruncatingTail
        label.translatesAutoresizingMaskIntoConstraints = false

        let content = NSView(frame: NSRect(x: 0, y: 0, width: 260, height: 52))
        content.wantsLayer = true
        content.layer?.cornerRadius = 12
        content.layer?.backgroundColor = NSColor(calibratedWhite: 0.08, alpha: 0.88).cgColor
        content.addSubview(label)

        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: padding),
            label.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -padding),
            label.centerYAnchor.constraint(equalTo: content.centerYAnchor)
        ])

        let win = NSWindow(contentRect: content.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        win.isReleasedWhenClosed = false
        win.backgroundColor = .clear
        win.isOpaque = false
        win.hasShadow = true
        win.level = .statusBar // Keep above normal windows but below modal sheets
        win.ignoresMouseEvents = true
        win.contentView = content
        win.alphaValue = 0

        positionWindow(win)
        win.orderFrontRegardless()

        self.window = win
        self.label = label
    }

    private func positionWindow(_ win: NSWindow) {
        if let screen = NSScreen.main {
            let size = win.frame.size
            let x = screen.visibleFrame.midX - size.width / 2
            let y = screen.visibleFrame.midY - size.height / 2
            win.setFrameOrigin(NSPoint(x: x, y: y))
        }
    }

    private func set(text: String) {
        label?.stringValue = text
    }

    private func animateInIfNeeded() {
        guard let win = window, win.alphaValue < 0.95 else { return }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.18
            win.animator().alphaValue = 1
        }
    }

    private func scheduleHide(after seconds: TimeInterval) {
        hideWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.hide() }
        hideWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }
}
