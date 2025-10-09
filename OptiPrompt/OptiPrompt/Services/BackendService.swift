import Foundation

enum BackendError: LocalizedError {
    case invalidURL
    case network(Error)
    case badStatus(Int)
    case decoding(Error)
    case logical(String)
    var errorDescription: String? {
        switch self {
        case .invalidURL: return "Invalid backend URL"
        case .network(let e): return "Network error: \(e.localizedDescription)"
        case .badStatus(let c): return "Server status \(c)"
        case .decoding(let e): return "Decoding: \(e.localizedDescription)"
        case .logical(let m): return m
        }
    }
}

@available(*, deprecated, message: "Use OllamaClient.shared instead")
final class BackendService {
    static let shared = BackendService(); private init() {}
    struct OptimizeRequest: Codable { let text: String; let systemPrompt: String; let model: String?; enum CodingKeys: String, CodingKey { case text; case systemPrompt = "system_prompt"; case model } }
    struct OptimizeResponse: Codable { let success: Bool; let optimizedText: String?; let model: String; let processingTime: Double; let error: String?; enum CodingKeys: String, CodingKey { case success; case optimizedText = "optimized_text"; case model; case processingTime = "processing_time"; case error } }
    struct HealthResponse: Codable { let status: String; let ollamaConnected: Bool; let ollamaUrl: String; let availableModels: [String]; enum CodingKeys: String, CodingKey { case status; case ollamaConnected = "ollama_connected"; case ollamaUrl = "ollama_url"; case availableModels = "available_models" } }

    func optimize(text: String, optimizer: Optimizer, settings: AppSettings) async throws -> String {
        guard let url = URL(string: settings.backendURL + "/api/optimize") else { throw BackendError.invalidURL }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"; req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body = OptimizeRequest(text: text, systemPrompt: optimizer.systemPrompt, model: nil)
        req.httpBody = try JSONEncoder().encode(body)
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse else { throw BackendError.network(NSError(domain: "NoHTTP", code: -1)) }
        guard http.statusCode == 200 else { throw BackendError.badStatus(http.statusCode) }
        let decoded = try JSONDecoder().decode(OptimizeResponse.self, from: data)
        guard decoded.success, let text = decoded.optimizedText else { throw BackendError.logical(decoded.error ?? "Unknown error") }
        return text
    }

    // New overload using a direct systemPrompt (after removing multiple optimizers concept in UI)
    func optimize(text: String, systemPrompt: String, settings: AppSettings) async throws -> String {
        try await OllamaClient.shared.optimize(text: text, systemPrompt: systemPrompt, settings: settings)
    }

    func health(settings: AppSettings) async throws -> HealthResponse {
        let h = try await OllamaClient.shared.health(settings: settings)
        return .init(status: h.status, ollamaConnected: h.ollama_connected, ollamaUrl: h.ollama_url, availableModels: h.available_models)
    }
}
