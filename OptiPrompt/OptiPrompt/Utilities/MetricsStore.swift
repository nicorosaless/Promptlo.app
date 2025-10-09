import Foundation
import Combine

// Thread-safe simple ring buffer metrics store for recent optimization latencies.
final class MetricsStore: ObservableObject {
    static let shared = MetricsStore(); private init() {}

    struct Sample: Codable, Identifiable {
        let id: UUID
        let date: Date
        let total: TimeInterval
        let ttfb: TimeInterval
        let model: String
        let fallback: Bool
        init(id: UUID = UUID(), date: Date, total: TimeInterval, ttfb: TimeInterval, model: String, fallback: Bool) {
            self.id = id; self.date = date; self.total = total; self.ttfb = ttfb; self.model = model; self.fallback = fallback
        }
    }

    @Published private(set) var samples: [Sample] = []
    private let queue = DispatchQueue(label: "metrics.store.queue", qos: .utility)
    private let maxSamples = 50

    func record(total: TimeInterval, ttfb: TimeInterval, model: String, fallback: Bool) {
        let sample = Sample(date: Date(), total: total, ttfb: ttfb, model: model, fallback: fallback)
        queue.async { [weak self] in
            guard let self = self else { return }
            var new = self.samples
            new.append(sample)
            if new.count > self.maxSamples { new.removeFirst(new.count - self.maxSamples) }
            DispatchQueue.main.async { self.samples = new }
        }
    }

    var averageTotal: TimeInterval { samples.isEmpty ? 0 : samples.map { $0.total }.reduce(0,+) / Double(samples.count) }
    var averageTTFB: TimeInterval { samples.isEmpty ? 0 : samples.map { $0.ttfb }.reduce(0,+) / Double(samples.count) }
}
