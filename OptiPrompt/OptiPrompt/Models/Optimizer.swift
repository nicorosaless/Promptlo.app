import Foundation

struct Optimizer: Codable, Identifiable, Equatable, Hashable {
    var id: UUID = UUID()
    var name: String
    var systemPrompt: String
    var hotkey: String? // e.g. "cmd+shift+f" or symbolic
    var isActive: Bool = true
    var createdAt: Date = Date()
    var lastUsed: Date? = nil
}

extension Optimizer {
    static let examples: [Optimizer] = [
        Optimizer(name: "Make Formal", systemPrompt: "Rewrite the following text in a formal, professional tone:", hotkey: "cmd+shift+f"),
        Optimizer(name: "Simplify", systemPrompt: "Simplify the following text using plain language:", hotkey: "cmd+shift+s"),
        Optimizer(name: "Expand", systemPrompt: "Expand the following text with more detail:", hotkey: nil)
    ]
}
