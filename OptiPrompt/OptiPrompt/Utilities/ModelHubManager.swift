import Foundation
import SwiftUI
import Combine

@MainActor
final class ModelHubManager: ObservableObject {
    enum ModelState: Equatable {
        case missing
        case downloading(retries: Int)
        case verifyingPull(attempt: Int)
        case installed
        case deleting
        case verifyingDelete(attempt: Int)
        case error(message: String, lastAction: Action?)
    }
    enum Action { case pull, delete, verifyAppear, verifyDisappear }

    struct Item: Identifiable, Equatable {
        let id: String
        var state: ModelState
        var sizeBytes: Int?
        var recommended: Bool
    }

    @Published private(set) var items: [Item] = []
    @Published var isPolling = false
    @Published var lastHealthError: String? = nil
    private let curated: [String] = ["gemma2:2b","llama3.2:1b","llama3.1:8b","mistral:7b","phi3:3.8b"]

    // Config
    private let appearMaxAttempts = 20
    private let disappearMaxAttempts = 10
    private let pollInterval: TimeInterval = 0.4

    private var pollTimer: Task<Void, Never>? = nil
    private var settingsProvider: () -> AppSettings

    init(settingsProvider: @escaping () -> AppSettings) {
        self.settingsProvider = settingsProvider
    }

    func bootstrapInitial(health: OllamaClient.HealthResult) {
        let recommendedSet = Set((health.recommended ?? []) + curated)
        var map: [String: Item] = [:]
        for m in health.available_models {
            map[m] = Item(id: m, state: .installed, sizeBytes: health.model_sizes?[m], recommended: recommendedSet.contains(m))
        }
        // Add recommended missing ones as placeholders
        for r in recommendedSet where map[r] == nil { map[r] = Item(id: r, state: .missing, sizeBytes: nil, recommended: true) }
        items = map.values.sorted(by: sortRule)
    }

    private func sortRule(_ a: Item, _ b: Item) -> Bool {
        // Recommended first, then installed before missing, then name
        func rank(_ it: Item) -> Int {
            let rec = it.recommended ? 0 : 1
            let installed: Int
            switch it.state { case .installed: installed = 0; default: installed = 1 }
            return rec * 10 + installed
        }
        let ra = rank(a); let rb = rank(b)
        if ra != rb { return ra < rb }
        return a.id < b.id
    }

    func refreshHealth() async {
        do {
            let health = try await OllamaClient.shared.health(settings: settingsProvider())
            if items.isEmpty { bootstrapInitial(health: health) } else { applyHealth(health) }
            lastHealthError = nil
        } catch {
            lastHealthError = error.localizedDescription
        }
    }

    private func applyHealth(_ health: OllamaClient.HealthResult) {
        var existing = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
        let recommendedSet = Set((health.recommended ?? []) + curated)
        let availableSet = Set(health.available_models)

        // Update or insert available
        for model in availableSet {
            var item = existing[model] ?? Item(id: model, state: .missing, sizeBytes: nil, recommended: recommendedSet.contains(model))
            item.sizeBytes = health.model_sizes?[model]
            switch item.state {
            case .downloading, .verifyingPull: item.state = .installed
            case .deleting: fallthrough
            case .verifyingDelete: item.state = .installed // deletion must have failed silently, mark installed
            case .missing, .installed, .error: break
            }
            existing[model] = item
        }
        // Handle items that disappeared
        for (id, var item) in existing {
            if !availableSet.contains(id) {
                switch item.state {
                case .deleting, .verifyingDelete: // Good: removed
                    if item.recommended { item.state = .missing } else { existing.removeValue(forKey: id); continue }
                case .installed: // Unexpected disappearance -> treat as missing (maybe removal externally)
                    item.state = item.recommended ? .missing : .missing
                default: // downloading/verifyingPull still not present -> keep state
                    break
                }
                existing[id] = item
            }
        }
        // Add recommended placeholders missing entirely
        for r in recommendedSet where existing[r] == nil {
            existing[r] = Item(id: r, state: .missing, sizeBytes: nil, recommended: true)
        }
        items = existing.values.sorted(by: sortRule)
        schedulePollingIfNeeded()
    }

    func ensureCuratedPlaceholdersIfEmpty() {
        if items.isEmpty {
            items = curated.map { Item(id: $0, state: .missing, sizeBytes: nil, recommended: true) }
        } else {
            var current = Dictionary(uniqueKeysWithValues: items.map { ($0.id,$0) })
            for c in curated where current[c] == nil {
                current[c] = Item(id: c, state: .missing, sizeBytes: nil, recommended: true)
            }
            items = current.values.sorted(by: sortRule)
        }
    }

    // MARK: - User Actions
    func pull(_ model: String) {
        guard let idx = items.firstIndex(where: { $0.id == model }) else { return }
        switch items[idx].state {
        case .installed, .downloading, .verifyingPull: return
        case .deleting, .verifyingDelete: return
        case .error, .missing: break
        }
        items[idx].state = .downloading(retries: 0)
        Task { await performPull(model: model) }
    }

    func pullAllRecommendedMissing() {
        let targets = items.filter { item in
            guard item.recommended else { return false }
            if case .missing = item.state { return true }
            return false
        }
        for t in targets { pull(t.id) }
    }

    func retry(_ model: String) {
        guard let item = items.first(where: { $0.id == model }) else { return }
        switch item.state {
        case .error(_, let lastAction):
            if lastAction == .pull { pull(model) }
            else if lastAction == .delete { delete(model) }
            else if lastAction == .verifyAppear { startAppearVerification(model: model, attempt: 0) }
            else if lastAction == .verifyDisappear { startDisappearVerification(model: model, attempt: 0) }
        default: break
        }
    }

    func delete(_ model: String) {
        guard let idx = items.firstIndex(where: { $0.id == model }) else { return }
        switch items[idx].state {
        case .installed:
            items[idx].state = .deleting
            Task { await performDelete(model: model) }
        default: return
        }
    }

    // MARK: - Operations
    private func performPull(model: String) async {
        do {
            let res = try await OllamaClient.shared.pullModel(model: model, settings: settingsProvider())
            if !res.success { markError(model: model, msg: res.detail ?? "Pull failed", action: .pull); return }
            startAppearVerification(model: model, attempt: 0)
        } catch {
            markError(model: model, msg: error.localizedDescription, action: .pull)
        }
    }

    private func performDelete(model: String) async {
        do {
            let res = try await OllamaClient.shared.deleteModel(model: model, settings: settingsProvider())
            if !res.success { markError(model: model, msg: res.detail ?? "Delete failed", action: .delete); return }
            startDisappearVerification(model: model, attempt: 0)
        } catch {
            markError(model: model, msg: error.localizedDescription, action: .delete)
        }
    }

    private func startAppearVerification(model: String, attempt: Int) {
        guard let idx = items.firstIndex(where: { $0.id == model }) else { return }
        if attempt >= appearMaxAttempts {
            markError(model: model, msg: "Pull timeout", action: .verifyAppear); return
        }
        items[idx].state = .verifyingPull(attempt: attempt)
        schedulePollingIfNeeded()
    }

    private func startDisappearVerification(model: String, attempt: Int) {
        guard let idx = items.firstIndex(where: { $0.id == model }) else { return }
        if attempt >= disappearMaxAttempts {
            markError(model: model, msg: "Delete timeout", action: .verifyDisappear); return
        }
        items[idx].state = .verifyingDelete(attempt: attempt)
        schedulePollingIfNeeded()
    }

    private func markError(model: String, msg: String, action: Action) {
        guard let idx = items.firstIndex(where: { $0.id == model }) else { return }
        items[idx].state = .error(message: msg, lastAction: action)
    }

    // MARK: - Polling
    private func schedulePollingIfNeeded() {
        let needs = items.contains { i in
            switch i.state { case .verifyingPull, .verifyingDelete: return true; default: return false }
        }
        if needs && pollTimer == nil {
            isPolling = true
            pollTimer = Task { await pollLoop() }
        } else if !needs {
            pollTimer?.cancel(); pollTimer = nil; isPolling = false
        }
    }

    private func pollLoop() async {
        while !Task.isCancelled {
            // Sleep
            try? await Task.sleep(nanoseconds: UInt64(pollInterval * 1_000_000_000))
            if Task.isCancelled { break }
            await refreshHealth()
            // Increment attempts for verifying states still pending
            for i in items.indices {
                switch items[i].state {
                case .verifyingPull(let a): items[i].state = .verifyingPull(attempt: a + 1)
                case .verifyingDelete(let a): items[i].state = .verifyingDelete(attempt: a + 1)
                default: break
                }
            }
            schedulePollingIfNeeded()
            if pollTimer == nil { break }
        }
        await MainActor.run { self.isPolling = false }
    }
}
