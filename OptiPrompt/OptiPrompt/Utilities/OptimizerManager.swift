import Foundation
import Combine

final class OptimizerManager: ObservableObject {
    static let shared = OptimizerManager(); private init() { self.optimizers = StorageService.shared.loadOptimizers() }
    @Published var optimizers: [Optimizer] { didSet { StorageService.shared.saveOptimizers(optimizers) } }
    @Published var selected: Optimizer? = nil
    func add(_ optimizer: Optimizer) { optimizers.append(optimizer) }
    func delete(_ optimizer: Optimizer) { optimizers.removeAll { $0.id == optimizer.id } }
    func update(_ optimizer: Optimizer) { if let idx = optimizers.firstIndex(where: { $0.id == optimizer.id }) { optimizers[idx] = optimizer } }
}
