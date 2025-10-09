import SwiftUI

struct MainView: View {
    @EnvironmentObject var settingsManager: SettingsManager
    @State private var testInput: String = ""
    @State private var testOutput: String? = nil
    @State private var testDuration: Double? = nil
    @State private var testSource: String? = nil
    @State private var optimizing = false
    // streaming removed (single REST path)
    @State private var errorMessage: String? = nil
    @State private var showSettings: Bool = false
    @FocusState private var testFocused: Bool
    @State private var showQuickSetup: Bool = false

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    quickSetupSection
                    testOptimizerSection
                }
                .padding(24)
            }
        }
        .background(BlurView(radius: 14).ignoresSafeArea())
        .onAppear { testFocused = true }
        .frame(minWidth: 760, minHeight: 520)
        .sheet(isPresented: $showSettings) {
            SettingsView()
                .environmentObject(settingsManager)
                .frame(minWidth: 860, minHeight: 560) // widened
        }
        .overlay(onboardingOverlay)
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "sparkles")
                .font(.system(size: 18, weight: .semibold))
                .foregroundColor(.accentColor)
            VStack(alignment: .leading, spacing: 2) {
                Text("Promptlo").font(.headline)
                Text("Prompt Optimization Workspace").font(.caption).foregroundColor(.secondary)
            }
            Spacer()
            Button(action: { showSettings = true }) {
                Image(systemName: "gearshape.fill")
                    .imageScale(.medium)
                    .foregroundColor(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    // MARK: - Sections
    private var quickSetupSection: some View {
        GroupBox {
            DisclosureGroup("Quick Setup", isExpanded: $showQuickSetup) {
                VStack(alignment: .leading, spacing: 12) {
                    stepRow(ok: true, text: "Backend URL: \(settingsManager.settings.backendURL)")
                    stepRow(ok: true, text: "Selected model: \(settingsManager.settings.selectedModel)")
                    stepRow(ok: !settingsManager.settings.systemPrompt.isEmpty, text: "System Prompt configured")
                    stepRow(ok: true, text: "Hotkey: \(settingsManager.settings.hotkeyShortcut)")
                    HStack {
                        Button("Open Settings") { showSettings = true }
                        Spacer()
                    }
                }
                .font(.caption)
            }
        }
    }

    private var testOptimizerSection: some View {
    GroupBox("Test Optimizer") {
            VStack(alignment: .leading, spacing: 12) {
                if let err = errorMessage { Text(err).foregroundColor(.red).font(.caption) }
                Text("Model: \(settingsManager.settings.selectedModel)")
                    .font(.caption)
                    .foregroundColor(.secondary)
                DisclosureGroup("Current System Prompt") {
                    ScrollView {
                        Text(settingsManager.settings.systemPrompt)
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                            .padding(4)
                    }.frame(maxHeight: 120)
                }
                TextEditor(text: $testInput)
                    .font(.system(.body, design: .monospaced))
                    .frame(minHeight: 120)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .focused($testFocused)
                HStack(spacing: 12) {
                    // WebSocket button removed
                    Button(action: runTestOptimize) {
                        if optimizing { ProgressView().controlSize(.small) }
                        Text(optimizing ? "Processing…" : "Optimize (REST)")
                    }
                    .disabled(optimizing || testInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    // Botón de prueba WebSocket eliminado (streaming retirado)
                    // Button(action: runTestOptimizeWebSocket) {
                    //     Label("Test WebSocket Optimize", systemImage: "bolt.horizontal.circle")
                    // }
                    Button("Clear") { testInput = ""; testOutput = nil; testDuration = nil; testSource = nil }
                        .disabled(optimizing)
                    Spacer()
                }
                if let out = testOutput {
                    Divider()
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 16) {
                            if let d = testDuration { Text(String(format: "%.1f ms", d * 1000)).font(.caption).foregroundColor(.secondary) }
                            if let src = testSource { Text(src).font(.caption2).padding(4).background(Color.secondary.opacity(0.15), in: RoundedRectangle(cornerRadius: 4)) }
                            Text("Chars: \(out.count)").font(.caption2).foregroundColor(.secondary)
                        }
                        ScrollView {
                            Text(out)
                                .font(.system(.body, design: .monospaced))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }.frame(maxHeight: 220)
                    }
                }
            }
            .padding(4)
        }
    }

    private func stepRow(ok: Bool, text: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: ok ? "checkmark.circle.fill" : "circle")
                .foregroundColor(ok ? .green : .gray)
                .font(.system(size: 12))
            Text(text)
        }
    }

    private func runTestOptimize() {
        let text = testInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
    optimizing = true; errorMessage = nil; testOutput = nil; testDuration = nil; testSource = nil
        let sys = settingsManager.settings.systemPrompt
        Task {
            do {
                let result = try await OllamaClient.shared.optimizeDetailed(text: text, systemPrompt: sys, settings: settingsManager.settings)
                if result.success, let out = result.optimized_text {
                    testOutput = out
                    testSource = result.source
                    testDuration = result.processing_time
                } else {
                    errorMessage = result.error ?? "Unknown error"
                }
            } catch {
                errorMessage = error.localizedDescription
            }
            optimizing = false
        }
    }

    // runTestOptimizeWebSocket removed
        // private func runTestOptimizeWebSocket() {
        //     let text = testInput.trimmingCharacters(in: .whitespacesAndNewlines)
        //     guard !text.isEmpty else { return }
        //     optimizing = true; streaming = true; errorMessage = nil; testOutput = ""; testDuration = nil; testSource = "ws"; let sys = settingsManager.settings.systemPrompt
        //     let start = Date()
        //     OllamaClient.shared.optimizeWebSocket(text: text, systemPrompt: sys, settings: settingsManager.settings) { result in
        //         DispatchQueue.main.async {
        //             switch result {
        //             case .success(let maybe):
        //                 if let chunk = maybe { testOutput?.append(chunk) }
        //                 else { testDuration = Date().timeIntervalSince(start); optimizing = false; streaming = false }
        //             case .failure(let e):
        //                 errorMessage = e.localizedDescription
        //                 optimizing = false; streaming = false
        //             }
        //         }
        //     }
        // }
}

// MARK: - Onboarding
private extension MainView {
    var onboardingOverlay: some View {
        Group {
            if settingsManager.settings.showOnboarding {
                ZStack {
                    Color.black.opacity(0.55).ignoresSafeArea()
                    VStack(spacing: 18) {
                        Image(systemName: "wand.and.stars")
                            .font(.system(size: 46))
                            .foregroundStyle(.linearGradient(colors: [.accentColor, .pink], startPoint: .topLeading, endPoint: .bottomTrailing))
                        Text("Welcome to Promptlo")
                            .font(.title2.bold())
                        Text("This assistant uses local models via Ollama.\n1. Install Ollama if you haven't yet.\n2. Download a small model (<2GB) such as gemma2:2b.\n3. Select it in Settings > Backend.\n4. Use the global hotkey to optimize any selected text.")
                            .multilineTextAlignment(.center)
                            .font(.callout)
                            .foregroundColor(.secondary)
                            .frame(maxWidth: 460)
                        HStack(spacing: 14) {
                            Link("Install Ollama", destination: URL(string: "https://ollama.com/download")!)
                            Button("Done") {
                                settingsManager.settings.showOnboarding = false
                            }
                            .keyboardShortcut(.defaultAction)
                        }
                        .padding(.top, 4)
                    }
                    .padding(32)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
                    .shadow(radius: 30, y: 12)
                    .transition(.scale.combined(with: .opacity))
                }
            }
        }
        .animation(.easeInOut(duration: 0.25), value: settingsManager.settings.showOnboarding)
    }
}

// MARK: - Visual Effect Helpers
private struct BlurView: NSViewRepresentable {
    let radius: CGFloat
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = .underWindowBackground
        v.blendingMode = .withinWindow
        v.state = .active
        return v
    }
    func updateNSView(_ nsView: NSVisualEffectView, context: Context) { }
}

private struct VisualEffectView: NSViewRepresentable {
    let material: NSVisualEffectView.Material
    let blendingMode: NSVisualEffectView.BlendingMode
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView(); v.material = material; v.blendingMode = blendingMode; v.state = .active; return v
    }
    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

// MARK: - Copy Button
private struct CopyButton: View {
    let text: String
    @State private var copied = false
    var body: some View {
        Button(action: copy) {
            Image(systemName: copied ? "checkmark" : "doc.on.doc")
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(copied ? .green : .secondary)
                .padding(6)
                .background(.ultraThinMaterial, in: Circle())
        }
        .buttonStyle(.plain)
        .help("Copiar")
        .onChange(of: copied) { _, newValue in
            if newValue { DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { copied = false } }
        }
    }
    private func copy() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        copied = true
    }
}

// MARK: - Keyboard Shortcut Catcher (NSViewRepresentable)
private struct KeyboardShortcutCatcher: NSViewRepresentable {
    let onCommandL: () -> Void
    let onCommandEnter: () -> Void
    func makeNSView(context: Context) -> NSEventCatcherView {
        let v = NSEventCatcherView()
        v.onCommandL = onCommandL
        v.onCommandEnter = onCommandEnter
        return v
    }
    func updateNSView(_ nsView: NSEventCatcherView, context: Context) {}
}

private final class NSEventCatcherView: NSView {
    var onCommandL: (() -> Void)?
    var onCommandEnter: (() -> Void)?
    override var acceptsFirstResponder: Bool { true }
    override func keyDown(with event: NSEvent) {
        if event.modifierFlags.contains(.command) {
            if event.charactersIgnoringModifiers == "l" {
                onCommandL?(); return
            }
            if event.keyCode == 36 { // Return
                onCommandEnter?(); return
            }
        }
        super.keyDown(with: event)
    }
}

// MARK: - Helpers
private extension MainView {}
