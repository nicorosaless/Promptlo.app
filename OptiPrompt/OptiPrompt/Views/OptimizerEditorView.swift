import SwiftUI

struct OptimizerEditorView: View {
    @Binding var optimizer: Optimizer
    var onSave: (Optimizer) -> Void
    var body: some View {
        Form {
            TextField("Name", text: $optimizer.name)
            TextField("Hotkey", text: Binding(get: { optimizer.hotkey ?? "" }, set: { optimizer.hotkey = $0.isEmpty ? nil : $0 }))
            TextEditor(text: $optimizer.systemPrompt).frame(minHeight: 160)
            HStack { Spacer(); Button("Save") { onSave(optimizer) }.keyboardShortcut(.defaultAction) }
        }
        .padding(16)
    }
}
