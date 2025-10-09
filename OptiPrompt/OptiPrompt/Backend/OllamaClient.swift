import Foundation

/// Encapsula las llamadas al backend que orquesta Ollama u otro motor LLM.
/// Future-proof: separamos de `BackendService` para poder ampliar con streaming, cancelación, etc.
final class OllamaClient {
    static let shared = OllamaClient(); private init() {}

    // Eliminado soporte WebSocket/streaming: simplificado a solo REST para MVP.

    // Explicit nonisolated model types to avoid accidental main actor inference (Swift 6 compatibility)
    nonisolated struct OptimizePayload: Codable {
        let text: String
        let system_prompt: String
        let model: String?
    }
    nonisolated struct OptimizeResult: Codable {
        let success: Bool
        let optimized_text: String?
        let model: String
        let processing_time: Double
        let source: String?
        let pulled: Bool?
        let error: String?
    }
    nonisolated struct HealthResult: Codable {
        let status: String
        let ollama_connected: Bool
        let ollama_url: String
        let available_models: [String]
        let model_sizes: [String: Int]?
        let recommended: [String]?
    }
    nonisolated struct ModelActionRequest: Codable { let model: String }
    nonisolated struct ModelActionResponse: Codable { let success: Bool; let model: String; let action: String; let detail: String? }

    enum ClientError: LocalizedError {
        case invalidURL
        case badStatus(Int)
        case logical(String)
        case decoding(Error)
        case network(Error)
        var errorDescription: String? {
            switch self {
            case .invalidURL: return "Invalid backend URL"
            case .badStatus(let c): return "HTTP status: \(c)"
            case .logical(let m): return m
            case .decoding(let e): return "Decoding: \(e.localizedDescription)"
            case .network(let e): return "Network: \(e.localizedDescription)"
            }
        }
    }

    // (Streaming/SSE eliminado)

    // MARK: Optimize
    func optimize(text: String, systemPrompt: String, settings: AppSettings) async throws -> String {
        guard let url = URL(string: settings.backendURL + "/api/optimize") else { throw ClientError.invalidURL }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let payload = OptimizePayload(text: text, system_prompt: systemPrompt, model: settings.selectedModel)
    let debugEnabled = ProcessInfo.processInfo.environment["PROMPTLO_DEBUG"] == "1"
        do {
            req.httpBody = try JSONEncoder().encode(payload)
            if debugEnabled {
                if let body = req.httpBody, let json = String(data: body, encoding: .utf8) {
                    print("[OllamaClient][DEBUG] Request payload: \(json)")
                }
            }
        } catch {
            if debugEnabled { print("[OllamaClient][DEBUG] Failed to encode payload: \(error)") }
            throw error
        }
        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard let http = resp as? HTTPURLResponse else { throw ClientError.network(NSError(domain: "NoHTTP", code: -1)) }
            guard http.statusCode == 200 else { throw ClientError.badStatus(http.statusCode) }
            let decoded: OptimizeResult
            do {
                decoded = try JSONDecoder().decode(OptimizeResult.self, from: data)
                if debugEnabled, let raw = String(data: data, encoding: .utf8) {
                    print("[OllamaClient][DEBUG] Response raw: \(raw)")
                }
            } catch {
                if debugEnabled, let raw = String(data: data, encoding: .utf8) { print("[OllamaClient][DEBUG] Decode fail. Raw: \(raw)") }
                throw ClientError.decoding(error)
            }
            guard decoded.success, let out = decoded.optimized_text else { throw ClientError.logical(decoded.error ?? "Unknown error") }
            return out
        } catch {
            if let e = error as? ClientError { throw e }
            throw ClientError.network(error)
        }
    }

    // MARK: Health
    func health(settings: AppSettings) async throws -> HealthResult {
        guard let url = URL(string: settings.backendURL + "/api/health") else { throw ClientError.invalidURL }
        do {
            let (data, resp) = try await URLSession.shared.data(from: url)
            guard let http = resp as? HTTPURLResponse, http.statusCode == 200 else {
                let code = (resp as? HTTPURLResponse)?.statusCode ?? -1
                throw ClientError.badStatus(code)
            }
            do { return try JSONDecoder().decode(HealthResult.self, from: data) } catch { throw ClientError.decoding(error) }
        } catch {
            if let e = error as? ClientError { throw e }
            throw ClientError.network(error)
        }
    }

    // Detailed version returning metadata
    func optimizeDetailed(text: String, systemPrompt: String, settings: AppSettings) async throws -> OptimizeResult {
        guard let url = URL(string: settings.backendURL + "/api/optimize") else { throw ClientError.invalidURL }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let payload = OptimizePayload(text: text, system_prompt: systemPrompt, model: settings.selectedModel)
    let debugEnabled = ProcessInfo.processInfo.environment["PROMPTLO_DEBUG"] == "1"
        req.httpBody = try JSONEncoder().encode(payload)
        if debugEnabled, let body = req.httpBody, let json = String(data: body, encoding: .utf8) {
            print("[OllamaClient][DEBUG] Request payload: \(json)")
        }
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse else { throw ClientError.network(NSError(domain: "NoHTTP", code: -1)) }
        guard http.statusCode == 200 else { throw ClientError.badStatus(http.statusCode) }
        let decoded = try JSONDecoder().decode(OptimizeResult.self, from: data)
        return decoded
    }

    // MARK: Model Management
    private func postModelAction(endpoint: String, model: String, settings: AppSettings) async throws -> ModelActionResponse {
        guard let url = URL(string: settings.backendURL + endpoint) else { throw ClientError.invalidURL }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let payload = ModelActionRequest(model: model)
        req.httpBody = try JSONEncoder().encode(payload)
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse else { throw ClientError.network(NSError(domain: "NoHTTP", code: -1)) }
        guard http.statusCode == 200 else { throw ClientError.badStatus(http.statusCode) }
        do { return try JSONDecoder().decode(ModelActionResponse.self, from: data) } catch { throw ClientError.decoding(error) }
    }

    func pullModel(model: String, settings: AppSettings) async throws -> ModelActionResponse {
        try await postModelAction(endpoint: "/api/pull_model", model: model, settings: settings)
    }
    func deleteModel(model: String, settings: AppSettings) async throws -> ModelActionResponse {
        do {
            return try await postModelAction(endpoint: "/api/delete_model", model: model, settings: settings)
        } catch ClientError.badStatus(let code) where code == 404 {
            // Intentar variantes DELETE
            if let primary = URL(string: settings.backendURL + "/api/delete_model/\(model)") {
                var req = URLRequest(url: primary); req.httpMethod = "DELETE"
                let (data, resp) = try await URLSession.shared.data(for: req)
                if let http = resp as? HTTPURLResponse, http.statusCode == 200 {
                    if let decoded = try? JSONDecoder().decode(ModelActionResponse.self, from: data) { return decoded }
                }
            }
            if let query = URL(string: settings.backendURL + "/api/delete_model?model=\(model)") {
                var req = URLRequest(url: query); req.httpMethod = "DELETE"
                let (data, resp) = try await URLSession.shared.data(for: req)
                if let http = resp as? HTTPURLResponse, http.statusCode == 200 {
                    if let decoded = try? JSONDecoder().decode(ModelActionResponse.self, from: data) { return decoded }
                }
            }
            throw ClientError.badStatus(404)
        }
    }

    // cancelActiveWebSocket/streaming methods eliminados
}
