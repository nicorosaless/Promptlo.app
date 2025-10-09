import AppKit

class AppDelegate: NSObject, NSApplicationDelegate, HotkeyManagerDelegate {
    private var statusItem: NSStatusItem?
    private let settingsManager = SettingsManager.shared

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupStatusItem()
        HotkeyManager.shared.delegate = self
        AccessibilityHelper.requestIfNeeded()
        registerGlobalHotkey()
        ensureBackendAndModel()
    }

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem?.button {
            button.image = NSImage(systemSymbolName: "sparkles", accessibilityDescription: "Promptlo")
            button.action = #selector(openMainWindow)
            button.target = self
        }
        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: "Optimize Selection", action: #selector(optimizeSelection), keyEquivalent: ""))
    menu.addItem(NSMenuItem(title: "Open Promptlo", action: #selector(openMainWindow), keyEquivalent: "o"))
        menu.addItem(NSMenuItem(title: "Settings…", action: #selector(openSettings), keyEquivalent: ","))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit", action: #selector(quit), keyEquivalent: "q"))
        statusItem?.menu = menu
    }

    private func registerGlobalHotkey() {
        let shortcut = settingsManager.settings.hotkeyShortcut
        HotkeyManager.shared.validateAndRegister(shortcut)
    }

    @objc private func openMainWindow() {
        NSApp.activate(ignoringOtherApps: true)
        if let window = NSApp.windows.first { window.makeKeyAndOrderFront(nil) }
    }

    @objc private func openSettings() { NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil) }
    @objc private func quit() { NSApp.terminate(nil) }
    @objc private func optimizeSelection() { Task { await OptimizationPipeline.shared.runFromSelection() } }

    // MARK: HotkeyManagerDelegate
    func hotkeyTriggered() {
        Task { await OptimizationPipeline.shared.runFromSelection() }
    }

    func applicationWillTerminate(_ notification: Notification) {
        BackendProcessManager.shared.stop()
    }

    private func ensureBackendAndModel() {
        let s = settingsManager.settings
        BackendProcessManager.shared.ensureStarted(settings: s)
        Task { @MainActor in
            // Pequeño retraso para permitir que arranque el proceso si está autoStart activado.
            try? await Task.sleep(nanoseconds: 600_000_000)
            do {
                let health = try await OllamaClient.shared.health(settings: settingsManager.settings)
                if (health.available_models.isEmpty) {
                    // Forzar onboarding si no hay modelos disponibles.
                    settingsManager.settings.showOnboarding = true
                } else {
                    // Elegir recomendado si el seleccionado actual no existe.
                    if !health.available_models.contains(settingsManager.settings.selectedModel) {
                        if let rec = (health.recommended ?? []).first ?? health.available_models.first {
                            settingsManager.settings.selectedModel = rec
                        }
                    }
                }
                // Después de una salud OK, dispara prewarm si aún no se ha hecho y no está deshabilitado por env var.
                if ProcessInfo.processInfo.environment["PROMPTLO_DISABLE_PREWARM"] == nil {
                    await BackendProcessManager.shared.runPrewarm(settings: settingsManager.settings)
                }
            } catch {
                // si no hay salud todavía, onboarding queda como esté.
            }
        }
    }
}
