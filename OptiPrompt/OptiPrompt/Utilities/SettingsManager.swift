import Foundation
import Combine

final class SettingsManager: ObservableObject {
    static let shared = SettingsManager(); private init() { self.settings = StorageService.shared.loadSettings(); setupAutosave() }
    @Published var settings: AppSettings

    private var cancellables = Set<AnyCancellable>()
    private let saveQueue = DispatchQueue(label: "settings.save.queue")

    private func setupAutosave() {
        // Debounce 0.4s para evitar escribir en cada pulsación de teclado.
        $settings
            .removeDuplicates(by: { lhs, rhs in
                // Comparación rápida por JSON (barato para tamaño pequeño) para evitar guardados redundantes.
                (try? JSONEncoder().encode(lhs)) == (try? JSONEncoder().encode(rhs))
            })
            .debounce(for: .milliseconds(400), scheduler: DispatchQueue.main)
            .sink { newVal in
                self.saveQueue.async { StorageService.shared.saveSettings(newVal) }
            }
            .store(in: &cancellables)
    }

    func forceSave() { StorageService.shared.saveSettings(settings) }
    func reset() { settings = .default }
}
