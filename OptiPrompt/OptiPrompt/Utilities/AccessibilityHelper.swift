import AppKit

enum AccessibilityHelper {
	/// Returns whether this process currently has Accessibility trust.
	static func isTrusted() -> Bool { AXIsProcessTrusted() }

	/// Prompts the system dialog (only shows if not already authorized) and returns current trust (may still be false immediately after prompting).
	@discardableResult
	static func requestIfNeeded() -> Bool {
		let options: NSDictionary = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as NSString: true]
		return AXIsProcessTrustedWithOptions(options)
	}

	/// Open the System Settings pane for Accessibility via URL (best effort).
	static func openAccessibilityPreferences() {
		let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
		NSWorkspace.shared.open(url)
	}
}
