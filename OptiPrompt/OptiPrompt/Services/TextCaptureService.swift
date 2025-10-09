import AppKit
import Carbon // For kVK_ANSI_* key codes

final class TextCaptureService {
    static let shared = TextCaptureService(); private init() {}
    private var clipboardCache: String?
    private var streamingOriginalText: String?
    var isStreaming: Bool = false // Accessible from OptimizationPipeline

    func captureSelection(delay: useconds_t = 120_000) async -> String? {
        let pb = NSPasteboard.general
        // Put a unique marker in clipboard to detect if Cmd+C actually copied something
    let marker = "PROMPTLO_SELECTION_MARKER_\(UUID().uuidString)"
        pb.clearContents()
        pb.setString(marker, forType: .string)
        simulateKey(key: CGKeyCode(kVK_ANSI_C), flags: [.maskCommand])
        usleep(delay)
        var copied = pb.string(forType: .string)
        // If clipboard still has our marker, no selection was copied in first attempt.
        if copied == marker {
            // First fast fallback: select all then copy
            simulateKey(key: CGKeyCode(kVK_ANSI_A), flags: [.maskCommand])
            usleep(35_000)
            simulateKey(key: CGKeyCode(kVK_ANSI_C), flags: [.maskCommand])
            let startFast = CFAbsoluteTimeGetCurrent()
            repeat {
                usleep(35_000)
                copied = pb.string(forType: .string)
                if copied != marker { break }
            } while (CFAbsoluteTimeGetCurrent() - startFast) < 0.4

            if copied == marker {
                // Second slower fallback (some Electron apps need >400ms): retry full sequence once
                simulateKey(key: CGKeyCode(kVK_ANSI_A), flags: [.maskCommand])
                usleep(60_000)
                simulateKey(key: CGKeyCode(kVK_ANSI_C), flags: [.maskCommand])
                let startSlow = CFAbsoluteTimeGetCurrent()
                repeat {
                    usleep(50_000)
                    copied = pb.string(forType: .string)
                    if copied != marker { break }
                } while (CFAbsoluteTimeGetCurrent() - startSlow) < 0.8
                if copied == marker { return nil }
            }
        }
        // Do not treat whitespace-only as empty: only nil or zero-length
        if copied == nil || copied?.isEmpty == true { return nil }
        // Restore clipboard if needed
        if SettingsManager.shared.settings.restoreClipboardAfterReplace, let copied {
            clipboardCache = copied
        }
        // Reset streaming state for new session
        streamingOriginalText = copied
        isStreaming = false
        return copied
    }

    func replaceSelection(with text: String, delay: useconds_t = 150_000) async {
        let pb = NSPasteboard.general
        let previous = pb.string(forType: .string)
        
        if !isStreaming {
            // First time: normal replace
            pb.clearContents()
            pb.setString(text, forType: .string)
            simulateKey(key: CGKeyCode(kVK_ANSI_V), flags: [.maskCommand])
            usleep(delay)
            isStreaming = true
        } else {
            // (Legacy) incremental streaming path: select all inserted text and replace
            // Use Cmd+Shift+← to select to line start, then paste
            simulateKey(key: CGKeyCode(kVK_LeftArrow), flags: [.maskCommand, .maskShift])
            usleep(30_000) // 30ms
            
            pb.clearContents()
            pb.setString(text, forType: .string)
            simulateKey(key: CGKeyCode(kVK_ANSI_V), flags: [.maskCommand])
            usleep(delay)
        }
        
        if SettingsManager.shared.settings.restoreClipboardAfterReplace {
            pb.clearContents()
            if let cache = clipboardCache { pb.setString(cache, forType: .string); clipboardCache = nil }
            else if let previous { pb.setString(previous, forType: .string) }
        }
    }

    private func simulateKey(key: CGKeyCode, flags: CGEventFlags) {
        guard let src = CGEventSource(stateID: .combinedSessionState) else { return }
        let kd = CGEvent(keyboardEventSource: src, virtualKey: key, keyDown: true); kd?.flags = flags
        let ku = CGEvent(keyboardEventSource: src, virtualKey: key, keyDown: false); ku?.flags = flags
        kd?.post(tap: .cghidEventTap); ku?.post(tap: .cghidEventTap)
    }
}
