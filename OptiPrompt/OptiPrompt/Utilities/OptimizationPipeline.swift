import Foundation
import AppKit // For NSPasteboard
import ApplicationServices // For AXIsProcessTrusted

final class OptimizationPipeline {
    static let shared = OptimizationPipeline(); private init() {}

    // Streaming eliminado: variables de throttling ya no necesarias
    private var lastPermissionWarn: Date? = nil
    private let permissionWarnCooldown: TimeInterval = 8.0
    private var hadSuccessfulCapture: Bool = false

    func runFromSelection() async {
        let trusted = AccessibilityHelper.isTrusted()
        print("[Optimization] Hotkey start trusted=\(trusted) hadSuccess=\(hadSuccessfulCapture)")
        HUDOverlayManager.shared.showProgress("Optimizing…")
        var selected = await TextCaptureService.shared.captureSelection(delay: 55_000)
        if selected == nil {
            // quick retry
            selected = await TextCaptureService.shared.captureSelection(delay: 80_000)
        }
        guard let sel = selected else {
            if !trusted && !hadSuccessfulCapture { // Only show permission guidance early on
                let now = Date(); let recentlyWarned = lastPermissionWarn.map { now.timeIntervalSince($0) < permissionWarnCooldown } ?? false
                if !recentlyWarned {
                    lastPermissionWarn = now
                    AccessibilityHelper.requestIfNeeded()
                    NotificationManager.shared.show("Grant Accessibility permission to capture and replace text. System Settings → Privacy & Security → Accessibility → enable Promptlo.")
                }
            } else {
                NotificationManager.shared.show("Failed to capture selection. Select text and retry.")
            }
            HUDOverlayManager.shared.hide(); return
        }
        hadSuccessfulCapture = true
        await processSelection(sel)
    }

    private func processSelection(_ selected: String) async {
        let trimmed = selected.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            NotificationManager.shared.show("Empty selection.")
            HUDOverlayManager.shared.hide(); return
        }
        let maxChars = 8000
        let input = trimmed.count > maxChars ? String(trimmed.prefix(maxChars)) : trimmed
        if input.count < trimmed.count { HUDOverlayManager.shared.showProgress("Truncated to \(maxChars) chars…") }
        let settings = SettingsManager.shared.settings
        let systemPromptCurrent = settings.systemPrompt
        let start = Date()
        do {
            let out = try await OllamaClient.shared.optimize(text: input, systemPrompt: systemPromptCurrent, settings: settings)
            if settings.replaceAutomatically { await TextCaptureService.shared.replaceSelection(with: out) }
            let total = Date().timeIntervalSince(start)
            MetricsStore.shared.record(total: total, ttfb: total, model: settings.selectedModel, fallback: false)
        } catch {
            NotificationManager.shared.show("Error: \(error.localizedDescription)")
        }
        HUDOverlayManager.shared.hide()
        print("[Optimization] Hotkey pipeline end (single REST)")
    }
}

// MARK: - Cleaning
// Incremental cleaning removed (no streaming chunks)
