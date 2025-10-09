import Foundation

final class StorageService {
    static let shared = StorageService(); private init() { }

    private let optimizersKey = "optimizers"               // legacy UserDefaults key
    private let settingsKey = "app_settings"               // legacy UserDefaults key
    private let settingsFileName = "AppSettings.json"      // new file storage
    private let encoder: JSONEncoder = {
        let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted]; return e
    }()
    private let decoder = JSONDecoder()

    // MARK: - Public API
    func saveOptimizers(_ list: [Optimizer]) {
        do { let data = try encoder.encode(list); UserDefaults.standard.set(data, forKey: optimizersKey) } catch { print("[Storage] encode optimizers: \(error)") }
    }

    func loadOptimizers() -> [Optimizer] {
        guard let data = UserDefaults.standard.data(forKey: optimizersKey) else { return Optimizer.examples }
        do { return try decoder.decode([Optimizer].self, from: data) } catch { print("[Storage] decode optimizers: \(error)"); return Optimizer.examples }
    }

    func saveSettings(_ settings: AppSettings) {
        // Escribimos a archivo + mantenemos copia en UserDefaults por retro compatibilidad mínima.
        do {
            let data = try encoder.encode(settings)
            try data.write(to: settingsFileURL(), options: .atomic)
            UserDefaults.standard.set(data, forKey: settingsKey)
        } catch {
            print("[Storage] saveSettings error: \(error)")
        }
    }

    func loadSettings() -> AppSettings {
        // 1. Intentar archivo nuevo
        if let fileSettings = loadSettingsFromFile() {
            return migrateIfNeeded(fileSettings)
        }
        // 2. Intentar legacy UserDefaults y migrar
        if let legacy = loadSettingsFromUserDefaults() {
            saveSettings(legacy) // persist to file
            return migrateIfNeeded(legacy)
        }
        return .default
    }

    // MARK: - Private helpers
    private func loadSettingsFromUserDefaults() -> AppSettings? {
        guard let data = UserDefaults.standard.data(forKey: settingsKey) else { return nil }
        do { return try decoder.decode(AppSettings.self, from: data) } catch { print("[Storage] decode legacy settings: \(error)"); return nil }
    }

    private func loadSettingsFromFile() -> AppSettings? {
        do {
            let url = try settingsFileURL()
            guard FileManager.default.fileExists(atPath: url.path) else { return nil }
            let data = try Data(contentsOf: url)
            return try decoder.decode(AppSettings.self, from: data)
        } catch {
            print("[Storage] load file settings: \(error)")
            return nil
        }
    }

    private func settingsFileURL() throws -> URL {
        // Esta llamada puede lanzar; el caller debe envolver en do/catch.
        return try appSupportBase().appendingPathComponent(settingsFileName, isDirectory: false)
    }

    private func appSupportBase() throws -> URL {
        let fm = FileManager.default
        let root = try fm.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let newBase = root.appendingPathComponent("Promptlo", isDirectory: true)
        let oldBase = root.appendingPathComponent("OptiPrompt", isDirectory: true)
        if fm.fileExists(atPath: oldBase.path) && !fm.fileExists(atPath: newBase.path) {
            do { try fm.moveItem(at: oldBase, to: newBase); print("[Storage] Migrated OptiPrompt -> Promptlo") } catch { print("[Storage] Migration failed: \(error)") }
        }
        if !fm.fileExists(atPath: newBase.path) {
            try fm.createDirectory(at: newBase, withIntermediateDirectories: true)
        }
        return newBase
    }

    private func migrateIfNeeded(_ settings: AppSettings) -> AppSettings {
        let s = settings
        // Futuras migraciones basadas en schemaVersion.
        // if s.schemaVersion < 2 { ...; s.schemaVersion = 2 }
        return s
    }
}
