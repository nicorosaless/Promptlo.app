import Foundation

struct AppSettings: Codable {
    var schemaVersion: Int = 1
    var backendURL: String = "http://127.0.0.1:8080"
    var replaceAutomatically: Bool = true
    var showNotifications: Bool = true
    var restoreClipboardAfterReplace: Bool = true
    // Streaming removido: mantenemos solo modo REST
    var systemPrompt: String = """
Rewrite user prompts to maximize clarity, precision, and effectiveness for large language models.
Output plain text only. No Markdown, lists, or special formatting.
Start directly with the improved prompt.
Use clear, formal, unambiguous language.
Preserve intent while removing redundancy or vagueness.
Keep logical structure and concise phrasing.
Ensure the result is immediately usable by an LLM without further edits.
For code, use triple quotes or indentation (never Markdown fences).
"""
    var hotkeyShortcut: String = "cmd+shift+o" // formato normalizado
    var autoStartBackend: Bool = true
    var selectedModel: String = "gemma2:2b" // modelo preferido
    var showOnboarding: Bool = true
    var backendScriptPath: String = "" // ruta personalizada opcional a backend_py/app.py
}

extension AppSettings { static let `default` = AppSettings() }
