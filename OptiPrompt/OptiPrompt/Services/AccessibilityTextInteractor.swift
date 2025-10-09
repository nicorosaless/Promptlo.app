import Foundation
import ApplicationServices
import AppKit

/// Interactor to use the macOS Accessibility API and edit text directly without relying on the clipboard.
/// Goal: (future) enable reliable incremental streaming outside the app when the focused element exposes kAXValueAttribute.
/// Fallback: if not possible, we keep using `TextCaptureService` (clipboard + single final paste).
final class AccessibilityTextInteractor {
    static let shared = AccessibilityTextInteractor(); private init() {}

    struct FocusContext {
        let element: AXUIElement
        let originalValue: String
        let originalSelectedRange: CFRange?
    }

    private(set) var activeContext: FocusContext?

    /// Attempt to capture the focused text element and its current selection/value.
    /// Does not alter the clipboard. Returns selected text (or full value if no selection attribute) or nil if unavailable.
    func captureFocusedSelection() -> String? {
        guard AXIsProcessTrusted() else { return nil }
        let systemWide = AXUIElementCreateSystemWide()
        var focusedObj: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(systemWide, kAXFocusedUIElementAttribute as CFString, &focusedObj)
        guard err == .success, let focused = focusedObj else { return nil }
        let element: AXUIElement = unsafeBitCast(focused, to: AXUIElement.self)

    // Get full value
        var rawValue: AnyObject?
        let valueErr = AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &rawValue)
        guard valueErr == .success, let valueStr = rawValue as? String else { return nil }

    // Ensure the attribute is writable; otherwise return nil to force clipboard fallback.
        var settable = DarwinBoolean(false)
        if AXUIElementIsAttributeSettable(element, kAXValueAttribute as CFString, &settable) != .success || settable.boolValue == false {
            return nil
        }
    // Minimal non-destructive write attempt (same value) to validate permissions.
        let probeStatus = AXUIElementSetAttributeValue(element, kAXValueAttribute as CFString, valueStr as CFTypeRef)
        if probeStatus != .success { return nil }

        var selectionText: String? = nil
        var selectionRange: CFRange? = nil
    // Try to get selected range
    if let range = copySelectedTextRange(element: element) {
            selectionRange = range
            if let sel = substring(valueStr, range: range) { selectionText = sel }
        }
    // If selected text range failed, try direct selected text attribute
        if selectionText == nil {
            var selObj: AnyObject?
            let selErr = AXUIElementCopyAttributeValue(element, kAXSelectedTextAttribute as CFString, &selObj)
            if selErr == .success, let s = selObj as? String, !s.isEmpty { selectionText = s }
        }
    // If still none, use full value (no specific selection)
        let final = selectionText ?? valueStr
        activeContext = FocusContext(element: element, originalValue: valueStr, originalSelectedRange: selectionRange)
        return final
    }

    /// Indicates if we can perform direct incremental editing.
    var canDirectEdit: Bool { activeContext != nil }

    /// Replace the selected text (or entire value if no range) with the provided content.
    /// Simplicity: replace the whole value and place cursor at end.
    @discardableResult
    func setIncrementalValue(_ new: String) -> Bool {
        guard let ctx = activeContext else { return false }
        let status = AXUIElementSetAttributeValue(ctx.element, kAXValueAttribute as CFString, new as CFTypeRef)
        if status != .success { return false }
        var endRange = CFRange(location: new.utf16.count, length: 0)
        if let axVal = AXValueCreate(.cfRange, &endRange) {
            AXUIElementSetAttributeValue(ctx.element, kAXSelectedTextRangeAttribute as CFString, axVal)
        }
        return true
    }

    /// Clear active context (e.g., at end of streaming or cancellation).
    func clearContext() { activeContext = nil }

    // MARK: - Helpers
    private func copySelectedTextRange(element: AXUIElement) -> CFRange? {
        var rangeObj: AnyObject?
        let status = AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &rangeObj)
        guard status == .success, let axVal = rangeObj, CFGetTypeID(axVal) == AXValueGetTypeID(), AXValueGetType(axVal as! AXValue) == .cfRange else { return nil }
        var range = CFRange(location: 0, length: 0)
        if AXValueGetValue(axVal as! AXValue, .cfRange, &range) { return range }
        return nil
    }

    private func substring(_ str: String, range: CFRange) -> String? {
        guard range.location >= 0, range.length >= 0 else { return nil }
        let utf16 = str.utf16
        guard let start = utf16.index(utf16.startIndex, offsetBy: range.location, limitedBy: utf16.endIndex) else { return nil }
        guard let end = utf16.index(start, offsetBy: range.length, limitedBy: utf16.endIndex) else { return nil }
        return String(utf16[start..<end])
    }
}
