import SwiftUI
import AppKit

struct SettingsView: View {
    @EnvironmentObject var settingsManager: SettingsManager
    @StateObject private var backendPM = BackendProcessManager.shared
    @StateObject private var hubManager = ModelHubManager { SettingsManager.shared.settings }
    @Environment(\.dismiss) private var dismiss

    // Tabs
    enum Tab: Hashable { case general, models, prompt, behavior }
    @State private var tab: Tab = .general

    // Shared state
    @State private var error: String? = nil
    @State private var checking = false

    // Legacy removed: using ModelHubManager
    @State private var loadingModels = false // used for refresh button disabled state during manual refresh
    @State private var modelSearch: String = ""
    @State private var hubSubTab = 0 // 0 installed 1 recommended


    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            content
            Divider()
            footer
            // Invisible observer to drive download polling logic
            _downloadObserver.hidden()
        }
        .frame(minWidth: 860, minHeight: 580) // further widened
    .task { await hubManager.refreshHealth(); autoSelectIfNeeded() }
            .task { if !backendPM.isRunning && !backendPM.lastHealthOK { await backendPM.manualHealthCheck(settings: settingsManager.settings) } }
            // If the first health failed (backend aún no listo) reintentar cuando levante
            .onChange(of: backendPM.lastHealthOK) { _, nowOK in
                guard nowOK else { return }
                Task { if hubManager.items.isEmpty || !hubManager.items.contains(where: { $0.recommended }) { await hubManager.refreshHealth(); autoSelectIfNeeded() } }
            }
            .controlSize(.small)
    }

    private var header: some View {
        HStack(spacing: 16) {
            Picker("", selection: $tab) {
                Text("General").tag(Tab.general)
                Text("Models").tag(Tab.models)
                Text("Prompt").tag(Tab.prompt)
                Text("Behavior").tag(Tab.behavior)
            }
            .pickerStyle(.segmented)
            // removed .frame(maxWidth: 620) to allow full width usage
            Spacer()
            Button { dismiss() } label: { Image(systemName: "xmark.circle.fill") }
                .buttonStyle(.borderless)
                .help("Close settings")
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 10)
    }

    @ViewBuilder private var content: some View {
        Group {
            switch tab {
            case .general: generalTab
            case .models: modelsTab
            case .prompt: promptTab
            case .behavior: behaviorTab
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(nsColor: .textBackgroundColor).opacity(0.4))
    }

    private var footer: some View {
        HStack(spacing: 12) {
            if let err = error { Text(err).foregroundColor(.red).font(.caption).lineLimit(1) }
            Spacer()
            Button("Test API") { Task { await testHealth() } }.disabled(checking)
            if checking { ProgressView() }
            Button("Save") { persist() }.keyboardShortcut(.return)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.bar)
    }

    // MARK: - Tabs Implementation
    private var generalTab: some View {
        VStack(alignment: .leading, spacing: 16) {
            backendMini
            Divider()
            hotkeyMini
        }
    }

    private var backendMini: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Backend", systemImage: "server.rack")
                .font(.headline)
            TextField("Backend URL", text: $settingsManager.settings.backendURL)
                .textFieldStyle(.roundedBorder)
            HStack(spacing: 8) {
                let remoteOnline = !backendPM.isRunning && backendPM.lastHealthOK
                Circle()
                    .fill(backendPM.isRunning ? (backendPM.lastHealthOK ? Color.green : Color.orange) : (remoteOnline ? Color.green : Color.red))
                    .frame(width: 8, height: 8)
                Text(backendPM.isRunning ? (backendPM.lastHealthOK ? "Local running" : "Starting…") : (remoteOnline ? "Remote" : "Stopped"))
                    .font(.caption).foregroundColor(.secondary)
                Spacer()
                if backendPM.isRunning { Button("Stop") { backendPM.stop() } } else { Button("Start") { backendPM.start(settings: settingsManager.settings) } }
                Button("Health") { Task { await backendPM.manualHealthCheck(settings: settingsManager.settings) } }
            }
            Toggle("Auto start backend", isOn: $settingsManager.settings.autoStartBackend)
                .onChange(of: settingsManager.settings.autoStartBackend) { _, newVal in
                    if newVal { backendPM.ensureStarted(settings: settingsManager.settings) } else { backendPM.stop() }
                }
            DisclosureGroup("Advanced backend script path") {
                TextField("backend_py/app.py", text: $settingsManager.settings.backendScriptPath)
                    .textFieldStyle(.roundedBorder)
                if !settingsManager.settings.backendScriptPath.isEmpty {
                    Button("Clear path") { settingsManager.settings.backendScriptPath = "" }
                        .buttonStyle(.link)
                }
            }
        }
    }

    private var hotkeyMini: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Global Shortcut", systemImage: "command")
                .font(.headline)
            HStack(spacing: 8) {
                TextField("cmd+shift+o", text: $settingsManager.settings.hotkeyShortcut)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(validateHotkey)
                    .onChange(of: settingsManager.settings.hotkeyShortcut) { (newVal: String) in
                        let trimmed = newVal.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !trimmed.isEmpty else { return }
                        HotkeyManager.shared.register(hotkey: trimmed)
                    }
                Button("Reset") { settingsManager.settings.hotkeyShortcut = "cmd+shift+o"; validateHotkey() }
            }
            Text("Format: cmd/shift/option/ctrl + key (e.g. cmd+shift+o).")
                .font(.caption2).foregroundColor(.secondary)
        }
    }

    private var modelsTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Model Hub (Ollama)", systemImage: "shippingbox")
                .font(.headline)
            Picker("", selection: $hubSubTab) {
                Text("Installed").tag(0)
                Text("Recommended").tag(1)
            }
            .pickerStyle(.segmented)
            .frame(width: 240)
            if hubSubTab == 0 { installedModelsView } else { recommendedModelsView }
        }
    }

    private var installedModelsView: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                TextField("Search…", text: $modelSearch)
                    .textFieldStyle(.roundedBorder)
                Button("Refresh") { Task { loadingModels = true; await hubManager.refreshHealth(); loadingModels = false } }.disabled(loadingModels)
                if loadingModels || hubManager.isPolling { ProgressView() }
            }
            let installedItems = hubManager.items.filter { item in
                switch item.state {
                case .installed, .deleting, .verifyingDelete, .error, .downloading, .verifyingPull: return true
                case .missing: return false
                }
            }.map { $0 }
            let filtered = installedItems.filter { modelSearch.isEmpty ? true : $0.id.localizedCaseInsensitiveContains(modelSearch) }
            ScrollView { LazyVStack(alignment: .leading, spacing: 4) { ForEach(filtered) { item in installedRow(item) } } }
                .frame(maxHeight: 260)
            if hubManager.lastHealthError != nil { Text("Health error: \(hubManager.lastHealthError!)").font(.caption2).foregroundColor(.red) }
        }
    }

    @ViewBuilder private func installedRow(_ item: ModelHubManager.Item) -> some View {
        let model = item.id
        let selected = settingsManager.settings.selectedModel == model
        HStack(spacing: 8) {
            Button { settingsManager.settings.selectedModel = model } label: {
                HStack(spacing: 6) {
                    Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                        .foregroundColor(selected ? .accentColor : .secondary)
                    Text(model).font(.system(.caption, design: .monospaced))
                    if let sz = item.sizeBytes { Text(formatSize(sz)).font(.caption2).foregroundColor(.secondary) }
                    stateBadge(item.state)
                }
            }.buttonStyle(.plain)
            Spacer()
            actionButtons(item)
        }
        .padding(.horizontal, 6).padding(.vertical, 4)
        .background(selected ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 6))
    }

    private var recommendedModelsView: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Text("Suggested Models")
                    .font(.headline)
                Spacer()
                Button { hubManager.ensureCuratedPlaceholdersIfEmpty(); Task { await hubManager.refreshHealth(); autoSelectIfNeeded() } } label: { Image(systemName: "arrow.clockwise") }
                    .help("Refresh")
                Button("Download all") { hubManager.pullAllRecommendedMissing() }
                    .disabled(!hubManager.items.contains { $0.recommended && isMissing($0) })
                if let agg = overallDownloadAggregate() {
                    VStack(alignment: .leading, spacing: 2) {
                        ProgressView(value: min(max(agg.0, 0.0), 1.0))
                            .frame(width: 120)
                        HStack(spacing: 6) {
                            Text(String(format: "%.0f%%", agg.0*100)).font(.caption2).foregroundColor(.secondary)
                            if let eta = agg.1 { Text("ETA " + eta).font(.caption2).foregroundColor(.secondary) }
                        }
                    }.frame(width: 140)
                }
            }
            if let err = hubManager.lastHealthError {
                Text("Health error: \(err)").font(.caption2).foregroundColor(.red)
            }
            let recs = hubManager.items.filter { $0.recommended }.sorted { $0.id < $1.id }
            if recs.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("(Empty) — using curated placeholders").font(.caption).foregroundColor(.secondary)
                    Button("Load placeholders") { hubManager.ensureCuratedPlaceholdersIfEmpty() }
                }
            } else {
                Grid(horizontalSpacing: 8, verticalSpacing: 4) {
                    GridRow {
                        Text("Model").font(.caption.bold())
                        Text("State").font(.caption.bold())
                        Text("Action").font(.caption.bold())
                        Spacer(minLength: 0)
                    }
                    Divider()
                    ForEach(recs) { item in
                        GridRow {
                            HStack(spacing: 6) {
                                Text(item.id).font(.system(.caption, design: .monospaced))
                                if settingsManager.settings.selectedModel == item.id { Image(systemName: "checkmark.circle.fill").foregroundColor(.accentColor).font(.caption) }
                            }
                            stateBadge(item.state)
                            recommendedActionButtons(item)
                            Spacer(minLength: 0)
                        }
                    }
                }
                .frame(maxHeight: 320)
            }
        }
    }

    @ViewBuilder private func recommendedRow(_ item: ModelHubManager.Item) -> some View {
        let name = item.id
        // removed unused 'installed' variable (was triggering warning)
        let selected = settingsManager.settings.selectedModel == name
        let (tipo, lat, loss) = inferredRecommendationMeta(name)
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(name).font(.system(.caption, design: .monospaced)).foregroundColor(selected ? .accentColor : .primary)
                    if selected { Image(systemName: "checkmark.circle.fill").font(.caption).foregroundColor(.accentColor) }
                }
                HStack(spacing: 6) {
                    chip(tipo, color: .blue)
                    chip(lat, color: .green)
                    chip("Loss: \(loss)", color: .orange)
                }
            }
            Spacer()
            recommendedActionButtons(item)
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
    }

    private var promptTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("System Prompt", systemImage: "text.alignleft")
                .font(.headline)
            TextEditor(text: $settingsManager.settings.systemPrompt)
                .font(.system(.body, design: .monospaced))
                .frame(minHeight: 200)
                .padding(6)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.primary.opacity(0.08)))
            HStack(spacing: 12) {
                Button("Reset") { resetPrompt() }
                Text("\(settingsManager.settings.systemPrompt.count) chars")
                    .font(.caption2).foregroundColor(.secondary)
                Spacer()
            }
            Text("Prepended to user text to guide optimization.")
                .font(.caption).foregroundColor(.secondary)
        }
    }

    private var behaviorTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Behavior", systemImage: "slider.horizontal.3")
                .font(.headline)
            Toggle("Replace Automatically", isOn: $settingsManager.settings.replaceAutomatically)
            Toggle("Show Notifications", isOn: $settingsManager.settings.showNotifications)
            Toggle("Restore Clipboard After Replace", isOn: $settingsManager.settings.restoreClipboardAfterReplace)
            Divider()
            Text("• Replace Automatically avoids manual copy/paste.\n• Show Notifications displays the source (Ollama / fallback).\n• Restore Clipboard preserves your clipboard.\n• Optimization uses a single REST call to reduce complexity and latency.")
                .font(.caption2).foregroundColor(.secondary)
        }
    }

    // MARK: - Actions
    private func testHealth() async {
        checking = true; error = nil; defer { checking = false }
    do { let resp = try await OllamaClient.shared.health(settings: settingsManager.settings); if !resp.ollama_connected { error = "Backend has no models or is unreachable" } } catch { self.error = error.localizedDescription }
    }
    private func persist() { settingsManager.forceSave(); dismiss() }
    private func resetPrompt() { settingsManager.settings.systemPrompt = AppSettings.default.systemPrompt }
    private func validateHotkey() {
        var hk = settingsManager.settings.hotkeyShortcut.lowercased().replacingOccurrences(of: " ", with: "")
        while hk.contains("++") { hk = hk.replacingOccurrences(of: "++", with: "+") }
        if hk.hasPrefix("+") { hk.removeFirst() }
        if hk.hasSuffix("+") { hk.removeLast() }
        let parts = hk.split(separator: "+").map(String.init)
        if parts.isEmpty || parts.last?.count != 1 { return }
        settingsManager.settings.hotkeyShortcut = hk
        HotkeyManager.shared.register(hotkey: hk)
    }

    // MARK: - Small UI Helpers
    private func formatSize(_ bytes: Int) -> String { String(format: "%.2fGB", Double(bytes) / 1_073_741_824.0) }
    private func chip(_ text: String, color: Color) -> some View { Text(text).font(.caption2).padding(.vertical, 2).padding(.horizontal, 6).background(color.opacity(0.18), in: Capsule()) }

    // State mapping helpers
    @ViewBuilder private func stateBadge(_ state: ModelHubManager.ModelState) -> some View {
        switch state {
        case .downloading: badge("Downloading", .blue)
        case .verifyingPull: badge("Verifying", .orange)
        case .deleting: badge("Deleting", .red)
        case .verifyingDelete: badge("Confirming", .orange)
        case .error(let msg, _): badge("Error", .red).help(msg)
        default: EmptyView()
        }
    }
    private func badge(_ text: String, _ color: Color) -> some View { Text(text).font(.caption2).padding(.horizontal, 4).padding(.vertical, 2).background(color.opacity(0.18), in: RoundedRectangle(cornerRadius: 4)) }

    @ViewBuilder private func actionButtons(_ item: ModelHubManager.Item) -> some View {
        switch item.state {
        case .installed:
            Button(role: .destructive) { hubManager.delete(item.id) } label: { Image(systemName: "trash") }
                .buttonStyle(.borderless)
        case .downloading, .verifyingPull:
            downloadBlock(for: item.id)
        case .deleting, .verifyingDelete:
            ProgressView().controlSize(.mini)
        case .error(_, let last):
            HStack(spacing: 4) {
                Button("Retry") { hubManager.retry(item.id) }
                if last == .pull { Button(role: .destructive) { hubManager.delete(item.id) } label: { Image(systemName: "trash") }.buttonStyle(.borderless) }
            }
        case .missing:
            Button("Download") { hubManager.pull(item.id) }
        }
    }

    @ViewBuilder private func recommendedActionButtons(_ item: ModelHubManager.Item) -> some View {
        switch item.state {
        case .installed:
            if settingsManager.settings.selectedModel == item.id {
                Button("Active"){}.disabled(true)
            } else { Button("Select") { settingsManager.settings.selectedModel = item.id } }
        case .missing:
            Button("Download") { hubManager.pull(item.id) }
        case .downloading, .verifyingPull:
            downloadBlock(for: item.id)
        case .deleting, .verifyingDelete: ProgressView()
        case .error: Button("Retry") { hubManager.retry(item.id) }
        }
    }

    private func inferredRecommendationMeta(_ name: String) -> (String,String,String) {
        // Simple heuristic mapping based on known subset; fallback defaults
    if name.contains("1b") || name.contains("2b") { return ("Ultra-light", "≈0.8x", "Medium") }
    if name.contains("3.8b") || name.contains("2b") { return ("Light", "≈1.0x", "Low") }
    if name.contains("7b") || name.contains("8b") { return ("Balanced", "≈2.4x", "Very Low") }
    return ("Unknown", "≈?", "?")
    }

    // State helpers
    private func isMissing(_ item: ModelHubManager.Item) -> Bool { if case .missing = item.state { return true } else { return false } }
    private func isDownloading(_ item: ModelHubManager.Item) -> Bool { if case .downloading = item.state { return true } else { return false } }
    private func isVerifyingPull(_ item: ModelHubManager.Item) -> Bool { if case .verifyingPull = item.state { return true } else { return false } }

    private func autoSelectIfNeeded() {
        // If no selection, pick first installed else first recommended placeholder
        if settingsManager.settings.selectedModel.isEmpty {
            if let installed = hubManager.items.first(where: { if case .installed = $0.state { return true } else { return false } }) {
                settingsManager.settings.selectedModel = installed.id
            } else if let recommended = hubManager.items.first(where: { $0.recommended }) {
                settingsManager.settings.selectedModel = recommended.id
            }
        }
        // If no installed models yet, auto switch to recommended tab
        let anyInstalled = hubManager.items.contains { if case .installed = $0.state { return true } else { return false } }
        if !anyInstalled { hubSubTab = 1 }
    }

    // MARK: - Download progress (client polling)
    @State private var downloadProgress: [String: Double] = [:]
    @State private var progressTimer: Timer? = nil
    @State private var fastPoll: Bool = true
    @State private var fastPollStart: Date = .init()
    @State private var smoothDisplayProgress: [String: Double] = [:] // animated / eased value separate from raw percent
    private let fastPollDuration: TimeInterval = 6.0
    private let fastPollInterval: TimeInterval = 0.3
    private let normalPollInterval: TimeInterval = 0.9
    // Metadata para ETA
    private struct DownloadMeta { var start: Date; var last: Date; var completed: Double?; var total: Double?; var percent: Double? }
    @State private var downloadMeta: [String: DownloadMeta] = [:]
    // Track which models have already triggered a completion notification
    @State private var notifiedCompleted: Set<String> = []
    // Keep previous snapshot of items to detect transitions with single-parameter onChange
    @State private var previousItems: [ModelHubManager.Item] = []

    private func startProgressPolling() {
        progressTimer?.invalidate()
        fastPoll = true
        fastPollStart = Date()
        progressTimer = Timer.scheduledTimer(withTimeInterval: fastPollInterval, repeats: true) { _ in
            Task { await pollProgressOnce(); await MainActor.run { adaptPollingIfNeeded() } }
        }
    }
    private func stopProgressPollingIfIdle() {
        // Consider both downloading and verifyingPull as active so progress bar persists during verification
        let active = hubManager.items.contains { item in
            switch item.state { case .downloading, .verifyingPull: return true; default: return false }
        }
        if !active { progressTimer?.invalidate(); progressTimer = nil }
    }
    @MainActor private func adaptPollingIfNeeded() {
        guard fastPoll else { return }
        if Date().timeIntervalSince(fastPollStart) > fastPollDuration {
            fastPoll = false
            // Switch timer to normal interval
            progressTimer?.invalidate()
            progressTimer = Timer.scheduledTimer(withTimeInterval: normalPollInterval, repeats: true) { _ in
                Task { await pollProgressOnce() }
            }
        }
    }
    private func pollProgressOnce() async {
        let activeModels = hubManager.items.filter { item in
            switch item.state { case .downloading, .verifyingPull: return true; default: return false }
        }
        guard !activeModels.isEmpty else { stopProgressPollingIfIdle(); return }
        for item in activeModels { await fetchSingleProgress(model: item.id) }
    }
    private func fetchSingleProgress(model: String) async {
        guard let url = URL(string: settingsManager.settings.backendURL + "/api/pull_progress/" + model) else { return }
        do {
            let (data, response) = try await URLSession.shared.data(from: url)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { return }
            if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                let now = Date()
                var percentVal: Double? = nil
                var completedVal: Double? = nil
                var totalVal: Double? = nil
                if let percent = json["percent"] as? Double { percentVal = percent }
                if let completed = json["completed"] as? Double { completedVal = completed }
                if let total = json["total"] as? Double, total > 0 { totalVal = total }
                // Derivar percent si no vino explícito
                if percentVal == nil, let c = completedVal, let t = totalVal, t > 0 { percentVal = c / t }
                let clamped = percentVal.map { min(max($0, 0.0005), 0.999) }
                await MainActor.run {
                    if downloadMeta[model] == nil { downloadMeta[model] = DownloadMeta(start: now, last: now, completed: completedVal, total: totalVal, percent: clamped) }
                    else {
                        downloadMeta[model]!.last = now
                        downloadMeta[model]!.completed = completedVal ?? downloadMeta[model]!.completed
                        downloadMeta[model]!.total = totalVal ?? downloadMeta[model]!.total
                        downloadMeta[model]!.percent = clamped ?? downloadMeta[model]!.percent
                    }
                    if let p = clamped { downloadProgress[model] = p }
                    else { downloadProgress[model] = 0.03 }
                    applySmoothing(for: model)
                    if let status = json["status"] as? String, status == "success" {
                        downloadProgress[model] = 1.0
                        if var meta = downloadMeta[model] { meta.percent = 1.0; downloadMeta[model] = meta }
                        applySmoothing(for: model, forceTo: 1.0)
                    }
                }
            }
        } catch { }
    }
    @MainActor private func applySmoothing(for model: String, forceTo: Double? = nil) {
        let target = forceTo ?? downloadProgress[model] ?? 0.0
        let current = smoothDisplayProgress[model] ?? 0.0
        // If big jump (e.g., synthetic 0.05 -> real 0.6) ease over a few frames using animation
        let delta = target - current
        if forceTo == 1.0 {
            withAnimation(.easeOut(duration: 0.6)) { smoothDisplayProgress[model] = target }
            return
        }
        if abs(delta) < 0.02 { // tiny update: set directly
            smoothDisplayProgress[model] = target
        } else {
            // partial catch-up to create visual motion
            let step = current + delta * 0.45
            withAnimation(.easeOut(duration: 0.35)) { smoothDisplayProgress[model] = min(step, target) }
        }
    }
    // Start polling when a download begins
    @MainActor private func observeDownloads() {
        if hubManager.items.contains(where: { item in
            switch item.state { case .downloading, .verifyingPull: return true; default: return false }
        }) {
            if progressTimer == nil { startProgressPolling() }
        } else { stopProgressPollingIfIdle() }
    }
    // Hook into health refresh cycle with onChange
    @ViewBuilder private var _downloadObserver: some View {
        EmptyView()
            .onChange(of: hubManager.items) { (newItems: [ModelHubManager.Item]) in
                checkCompletions(old: previousItems, new: newItems)
                previousItems = newItems
                observeDownloads()
            }
            .onAppear { previousItems = hubManager.items; observeDownloads() }
    }

    // Detect transitions to installed to trigger a one-time completion notification
    private func checkCompletions(old: [ModelHubManager.Item], new: [ModelHubManager.Item]) {
        for item in new {
            guard case .installed = item.state else { continue }
            if notifiedCompleted.contains(item.id) { continue }
            if let prev = old.first(where: { $0.id == item.id }) {
                switch prev.state {
                case .downloading, .verifyingPull:
                    notifiedCompleted.insert(item.id)
                    downloadProgress[item.id] = 1.0
                    if var meta = downloadMeta[item.id] { meta.percent = 1.0; downloadMeta[item.id] = meta }
                    NotificationManager.shared.show("Model \(item.id) downloaded successfully.")
                default: continue
                }
            }
        }
    }
}

// MARK: - Download Progress UI Extensions
extension SettingsView {
    private func humanSize(_ bytes: Double?) -> String? {
        guard let b = bytes, b > 0 else { return nil }
        if b < 1024 { return String(format: "%.0fB", b) }
        if b < 1024*1024 { return String(format: "%.1fKB", b/1024) }
        if b < 1024*1024*1024 { return String(format: "%.1fMB", b/(1024*1024)) }
        return String(format: "%.2fGB", b/(1024*1024*1024))
    }

    // Removed inline progress (moved to actionButtons)

    @ViewBuilder private func downloadBlock(for model: String) -> some View {
        let raw = downloadProgress[model]
        let p = smoothDisplayProgress[model] ?? raw
        let staging = (p == nil) || (p ?? 0) < 0.08 && (downloadMeta[model]?.percent == nil)
        VStack(alignment: .leading, spacing: 2) {
            if let p = p {
                ProgressView(value: min(max(p, 0.0), 0.999))
                    .frame(width: 120)
            } else {
                ProgressView().frame(width: 120)
            }
            HStack(spacing: 6) {
                if staging { Text("Preparing…").font(.caption2).foregroundColor(.secondary) }
                else if let p = p { Text(String(format: "%.0f%%", p*100)).font(.caption2).foregroundColor(.secondary) }
                if let meta = downloadMeta[model], let c = meta.completed, let t = meta.total, t > 0, let cStr = humanSize(c), let tStr = humanSize(t) {
                    Text("\(cStr)/\(tStr)").font(.caption2).foregroundColor(.secondary)
                }
                if let eta = etaString(for: model) { Text("ETA " + eta).font(.caption2).foregroundColor(.secondary).help("Estimated time remaining based on current average speed") }
            }
        }
        .frame(width: 150, alignment: .leading)
    }
    private func etaString(for model: String) -> String? {
        guard let meta = downloadMeta[model] else { return nil }
        guard let p = meta.percent, p > 0.01, p < 0.995 else { return nil }
        guard let completed = meta.completed, let total = meta.total, total > 0, completed > 32_768 else { return nil } // esperar algo de datos
    let elapsedSeconds: TimeInterval = meta.last.timeIntervalSince(meta.start)
    guard elapsedSeconds > 1.5 else { return nil }
    let speed = completed / elapsedSeconds // bytes/seg
        guard speed > 1.0 else { return nil }
        let remainingBytes = total - completed
        guard remainingBytes > 0 else { return nil }
        let etaSec = remainingBytes / speed
        return formatETA(etaSec)
    }
    private func formatETA(_ seconds: Double) -> String {
        if seconds < 5 { return "<5s" }
        if seconds < 60 { return "\(Int(seconds))s" }
        if seconds < 3600 {
            let m = Int(seconds) / 60; let s = Int(seconds) % 60
            return String(format: "%dm %02ds", m, s)
        }
        let h = Int(seconds) / 3600; let m = (Int(seconds) % 3600) / 60
        return "\(h)h \(m)m"
    }
    private func overallDownloadAggregate() -> (Double, String?)? {
    let activeModels = hubManager.items.filter { item in
        switch item.state { case .downloading, .verifyingPull: return true; default: return false }
    }
        guard !activeModels.isEmpty else { return nil }
        var sumCompleted: Double = 0
        var sumTotal: Double = 0
        for m in activeModels {
            if let meta = downloadMeta[m.id], let c = meta.completed, let t = meta.total, t > 0 { sumCompleted += c; sumTotal += t }
        }
        guard sumTotal > 0 else { return nil }
        let percent = sumCompleted / sumTotal
        let remaining = sumTotal - sumCompleted
        // rough ETA: average speed across models
        var speed: Double = 0
        var counted: Int = 0
        for m in activeModels {
            if let meta = downloadMeta[m.id], let c = meta.completed, c > 0 {
                let elapsedSeconds: TimeInterval = meta.last.timeIntervalSince(meta.start)
                if elapsedSeconds > 1.5 { speed += c / elapsedSeconds; counted += 1 }
            }
        }
        let avgSpeed = counted > 0 ? speed / Double(counted) : 0
        var etaStr: String? = nil
        if avgSpeed > 1, remaining > 0 { etaStr = formatETA(remaining / avgSpeed) }
        return (percent, etaStr)
    }
}
