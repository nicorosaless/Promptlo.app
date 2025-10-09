import AppKit

final class NotificationManager { static let shared = NotificationManager(); private init() {}
    func show(_ message: String) {
        guard SettingsManager.shared.settings.showNotifications else { return }
    let alert = NSAlert(); alert.messageText = "Promptlo"; alert.informativeText = message; alert.alertStyle = .informational
        DispatchQueue.main.async { alert.runModal() }
    }
}
