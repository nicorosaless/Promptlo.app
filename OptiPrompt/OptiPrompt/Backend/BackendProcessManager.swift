import Foundation
import Combine

/// Lanza y monitoriza el backend Python local si está habilitado en ajustes.
/// Estrategia simple: comprueba /api/health; si no responde, intenta ejecutar `python backend_py/app.py`.
/// NOTA: En producción se recomienda empaquetar intérprete/venv.
@MainActor
final class BackendProcessManager: ObservableObject {
    static let shared = BackendProcessManager(); private init() {}

    private var process: Process?
    private var stdoutPipe: Pipe?
    private var stderrPipe: Pipe?
    private let queue = DispatchQueue(label: "backend.process.manager")

    // Public state (optional for UI binding). Having at least one @Published member
    // allows compiler to synthesize the required `objectWillChange` publisher.
    @Published private(set) var isRunning: Bool = false
    @Published private(set) var lastHealthOK: Bool = false
        @Published private(set) var lastError: String? = nil
    @Published private(set) var didPrewarm: Bool = false

        // Resolución flexible del script para entorno desarrollo (app en DerivedData) o ejecución directa desde bundle.
        private func resolveScriptPath(customPath: String?) -> String? {
            let fm = FileManager.default
            if let cp = customPath, !cp.trimmingCharacters(in: .whitespaces).isEmpty, fm.fileExists(atPath: cp) {
                return (cp as NSString).standardizingPath
            }
            if let res = Bundle.main.resourcePath {
                let embedded = (res as NSString).appendingPathComponent("backend_py/app.py")
                if fm.fileExists(atPath: embedded) { return (embedded as NSString).standardizingPath }
            }
            // 1. Relative to bundle (cuando se ejecuta dentro de Xcode build Products)
            let candidate1 = Bundle.main.bundlePath + "/../backend_py/app.py"
            if fm.fileExists(atPath: candidate1) { return (candidate1 as NSString).standardizingPath }
            // 2. Buscar ascendiendo algunos niveles
            var path = Bundle.main.bundlePath
            for _ in 0..<4 {
                path = (path as NSString).deletingLastPathComponent
                let candidate = path + "/backend_py/app.py"
                if fm.fileExists(atPath: candidate) { return (candidate as NSString).standardizingPath }
            }
            return nil
        }

    func ensureStarted(settings: AppSettings) {
        guard settings.autoStartBackend else { return }
        Task { [weak self] in
            guard let self else { return }
            let ok = await self.checkHealth(settings: settings)
            if !ok { await MainActor.run { self.start(settings: settings) } }
        }
    }

    func start(settings: AppSettings) {
        if process?.isRunning == true { return }
        guard let scriptPath = resolveScriptPath(customPath: settings.backendScriptPath) else {
            let msg = "No se encontró backend_py/app.py. Solución: (1) Arrastra la carpeta backend_py al proyecto marcando 'Create folder references' y asegúrate que el target la incluye en 'Copy Bundle Resources', o (2) Añade un Run Script phase que haga: rsync -a ${SRCROOT}/backend_py \"${BUILT_PRODUCTS_DIR}/${FULL_PRODUCT_NAME}/Contents/Resources/\". Luego rebuild."
            lastError = msg
            print("[BackendProcess] \(msg)")
            return
        }
        // Determinar intérprete Python (orden de preferencia: venv embebido -> venv externo persistente -> /usr/bin/env python3)
        var pythonExec: String? = nil
        var usesExternal = false
        if let res = Bundle.main.resourcePath {
            let embeddedVenvPy = (res as NSString).appendingPathComponent("backend_py/venv/bin/python")
            if FileManager.default.fileExists(atPath: embeddedVenvPy) {
                pythonExec = embeddedVenvPy
            }
        }
        if pythonExec == nil {
            // venv externo en Application Support
            if let reqPath = resolveRequirementsPath(), let extPy = externalVenvInterpreter(requirementsPath: reqPath) {
                pythonExec = extPy
                usesExternal = true
            } else if let reqPath = resolveRequirementsPath() {
                // Intentar crear venv externo de forma asíncrona y relanzar
                lastError = "Preparando entorno Python..."
                let scriptCopy = scriptPath
                let reqCopy = reqPath
                // Trabajo pesado fuera del MainActor; luego regresar para actualizar estado.
                Task.detached { [weak self] in
                    guard let self else { return }
                    let newPy = await self.createExternalVenvAsync(requirementsPath: reqCopy)
                    await MainActor.run {
                        if let interp = newPy {
                            self.lastError = nil
                            self.launchBackend(pythonExec: interp, scriptPath: scriptCopy, settings: settings)
                        } else {
                            self.lastError = "Fallo creando entorno Python. Abre Consola para más detalles y revisa requirements.txt."
                        }
                    }
                }
                return
            }
        }
        let exec = pythonExec ?? "/usr/bin/env"
        let args: [String]
        if exec == "/usr/bin/env" { args = ["python3", scriptPath] } else { args = [scriptPath] }
        if usesExternal { print("[BackendProcess] Usando venv externo") } else if exec != "/usr/bin/env" { print("[BackendProcess] Usando venv embebido") }
        launchBackend(pythonExec: exec, scriptPath: scriptPath, settings: settings, extraArgs: args.dropFirst(exec == "/usr/bin/env" ? 1 : 0))
    }

    func stop() {
        if let p = process, p.isRunning { p.terminate(); print("[BackendProcess] Terminated backend process") }
        process = nil
        isRunning = false
    }

    @discardableResult
    private func checkHealth(settings: AppSettings) async -> Bool {
        guard let url = URL(string: settings.backendURL + "/api/health") else { return false }
        var req = URLRequest(url: url); req.timeoutInterval = 1.5
        do {
            let (_, resp) = try await URLSession.shared.data(for: req)
            return (resp as? HTTPURLResponse)?.statusCode == 200
        } catch { return false }
    }

    private func envMerging(base: [String: String], custom: [String: String]) -> [String: String] {
        var merged = base; for (k,v) in custom { merged[k] = v }; return merged
    }

    private func capture(pipe: Pipe, tag: String) {
        pipe.fileHandleForReading.readabilityHandler = { handle in
            if let line = String(data: handle.availableData, encoding: .utf8), !line.isEmpty {
                print("[BackendProcess][\(tag)] \(line.trimmingCharacters(in: .whitespacesAndNewlines))")
            }
        }
    }

    private func extractPort(from urlString: String) -> String? {
        guard let url = URL(string: urlString), let port = url.port else { return nil }
        return String(port)
    }

    private func pollHealthReady(settings: AppSettings) async {
        let attempts = 12
        for attempt in 1...attempts {
            let delay: UInt64 = UInt64(Double(0.3) * pow(1.15, Double(attempt - 1)) * 1_000_000_000)
            try? await Task.sleep(nanoseconds: min(delay, 2_000_000_000))
            let ok = await checkHealth(settings: settings)
            if ok {
                lastHealthOK = true
                print("[BackendProcess] Backend healthy after attempt #\(attempt)")
                // Lanzar prewarm si procede
                if settings.autoStartBackend && !didPrewarm && ProcessInfo.processInfo.environment["PROMPTLO_DISABLE_PREWARM"] == nil {
                    Task { [weak self] in await self?.runPrewarm(settings: settings) }
                }
                return
            }
        }
        print("[BackendProcess] Backend did not become healthy tras \(attempts) intentos")
    }

    // MARK: - Prewarm
    // Exposed internally so App startup can trigger prewarm even when backend is remoto/no autoStart.
    func runPrewarm(settings: AppSettings) async {
        if didPrewarm { return }
        didPrewarm = true
        let t0 = Date()
        do {
            // Usar endpoint optimize con texto mínimo para forzar carga modelo
            guard let url = URL(string: settings.backendURL + "/api/optimize") else { return }
            var req = URLRequest(url: url); req.httpMethod = "POST"; req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            let payload: [String: Any] = [
                "text": "warmup",
                "system_prompt": "You are a helper just warming up the model.",
                "model": settings.selectedModel
            ]
            req.httpBody = try JSONSerialization.data(withJSONObject: payload)
            let (_, resp) = try await URLSession.shared.data(for: req)
            if (resp as? HTTPURLResponse)?.statusCode == 200 {
                let dt = Date().timeIntervalSince(t0)
                print("[BackendProcess][Prewarm] OK in \(String(format: "%.2f", dt))s model=\(settings.selectedModel)")
            } else {
                print("[BackendProcess][Prewarm] HTTP status distinto de 200")
            }
        } catch {
            print("[BackendProcess][Prewarm] Falló: \(error.localizedDescription)")
        }
    }

    // MARK: - External venv support

    nonisolated private func applicationSupportBase() -> URL? {
        // New folder name after rename
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        let newPath = base.appendingPathComponent("PromptloBackend", isDirectory: true)
        let oldPath = base.appendingPathComponent("OptiPromptBackend", isDirectory: true)
        let fm = FileManager.default
        // Migrate old folder if present and new one absent
        if fm.fileExists(atPath: oldPath.path) && !fm.fileExists(atPath: newPath.path) {
            do { try fm.moveItem(at: oldPath, to: newPath); print("[BackendProcess] Migrated OptiPromptBackend -> PromptloBackend") } catch {
                print("[BackendProcess] Migration failed: \(error)")
            }
        }
        return newPath
    }

    private func externalVenvInterpreter(requirementsPath: String) -> String? {
        guard let base = applicationSupportBase() else { return nil }
        let py = base.appendingPathComponent("venv/bin/python").path
        return FileManager.default.fileExists(atPath: py) ? py : nil
    }

    private func resolveRequirementsPath() -> String? {
        let fm = FileManager.default
        if let res = Bundle.main.resourcePath {
            let embedded = (res as NSString).appendingPathComponent("backend_py/requirements.txt")
            if fm.fileExists(atPath: embedded) { return embedded }
        }
        // Ascender similar a script
        var path = Bundle.main.bundlePath
        for _ in 0..<4 {
            path = (path as NSString).deletingLastPathComponent
            let candidate = path + "/backend_py/requirements.txt"
            if fm.fileExists(atPath: candidate) { return candidate }
        }
        return nil
    }

    nonisolated private func createExternalVenv(requirementsPath: String) -> String? {
        guard let base = applicationSupportBase() else { return nil }
        let fm = FileManager.default
        do { if !fm.fileExists(atPath: base.path) { try fm.createDirectory(at: base, withIntermediateDirectories: true) } } catch {
            print("[BackendProcess] Error creando Application Support dir: \(error)"); return nil
        }
        let venvDir = base.appendingPathComponent("venv", isDirectory: true)
        let pyInterp = venvDir.appendingPathComponent("bin/python").path
        if !fm.fileExists(atPath: pyInterp) {
            print("[BackendProcess] Creando venv externo en \(venvDir.path)")
            if !runCommand("/usr/bin/python3", ["-m", "venv", venvDir.path]) {
                print("[BackendProcess] FALLO creando venv externo")
                return nil
            }
        }
        // Upgrade pip y dependencias
        // pip path no es usado directamente, se invoca a través de python -m pip
        _ = runCommand(pyInterp, ["-m", "pip", "install", "--upgrade", "pip"]) // best effort
        if !runCommand(pyInterp, ["-m", "pip", "install", "-r", requirementsPath]) {
            print("[BackendProcess] FALLO instalando dependencias del requirements.txt")
            return nil
        }
        return pyInterp
    }

    // Versión async para usar desde Task.detached con hop explícito.
    private func createExternalVenvAsync(requirementsPath: String) async -> String? {
        return createExternalVenv(requirementsPath: requirementsPath)
    }

    nonisolated private func runCommand(_ exec: String, _ args: [String]) -> Bool {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exec)
        p.arguments = args
        let pipe = Pipe(); p.standardOutput = pipe; p.standardError = pipe
        do { try p.run(); p.waitUntilExit() } catch { print("[BackendProcess] Error ejecutando comando \(exec): \(error)"); return false }
        if p.terminationStatus != 0 {
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            if let s = String(data: data, encoding: .utf8) { print("[BackendProcess] Comando fallo salida:\n\(s)") }
        }
        return p.terminationStatus == 0
    }

    private func launchBackend(pythonExec: String, scriptPath: String, settings: AppSettings, extraArgs: ArraySlice<String> = []) {
        let p = Process()
        var fullArgs: [String]
        if pythonExec == "/usr/bin/env" {
            fullArgs = ["python3", scriptPath]
        } else {
            fullArgs = [scriptPath]
        }
        if !extraArgs.isEmpty { fullArgs = Array(extraArgs) + fullArgs.suffix(from: 0) }
        p.executableURL = URL(fileURLWithPath: pythonExec)
        p.arguments = fullArgs
        p.environment = envMerging(base: ProcessInfo.processInfo.environment, custom: [
            "PORT": extractPort(from: settings.backendURL) ?? "8080"
        ])
        let out = Pipe(); let err = Pipe();
        p.standardOutput = out; p.standardError = err
        stdoutPipe = out; stderrPipe = err
        capture(pipe: out, tag: "OUT")
        capture(pipe: err, tag: "ERR")
        do {
            try p.run()
            process = p
            print("[BackendProcess] Launched python backend (pid \(p.processIdentifier)) usando \(pythonExec)")
            isRunning = true
            lastError = nil
            p.terminationHandler = { [weak self] proc in
                Task.detached { [weak self] in
                    guard let strongSelf = self else { return }
                    await MainActor.run {
                        if strongSelf.isRunning {
                            strongSelf.isRunning = false
                            var base = "Proceso backend terminó (code: \(proc.terminationStatus))"
                            if proc.terminationStatus != 0 && (strongSelf.lastHealthOK == false) {
                                base += " — revisa dependencias/requirements."
                            }
                            strongSelf.lastError = base
                            print("[BackendProcess] Proceso terminó con status \(proc.terminationStatus)")
                        }
                    }
                }
            }
            Task.detached { [weak self] in
                guard let strongSelf = self else { return }
                await strongSelf.pollHealthReady(settings: settings)
            }
        } catch {
            print("[BackendProcess] Failed launch: \(error)")
            lastError = "Error lanzando backend: \(error.localizedDescription)"
        }
    }

    // Expuesto para la UI (Health button) sin duplicar lógica.
    func manualHealthCheck(settings: AppSettings) async {
        let ok = await checkHealth(settings: settings)
        lastHealthOK = ok
        if !ok { lastError = "Health check falló" }
    }
}
