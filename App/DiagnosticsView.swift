import SwiftUI
import UniformTypeIdentifiers

/// Shows what the router sends, with identifying text already removed, so it
/// can be read before it is saved or shared.
struct DiagnosticsView: View {
    @Environment(RouterModel.self) private var model
    @State private var text: String?
    @State private var error: String?
    @State private var saving = false

    var body: some View {
        Group {
            if let text {
                TextEditor(text: .constant(text)).font(.callout.monospaced())
            } else if let error {
                ContentUnavailableView("Diagnostics Unavailable", systemImage: "exclamationmark.triangle", description: Text(error))
            } else {
                ProgressView("Asking the router…").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: model.phase) { if model.phase == .connected { await load() } }
        .toolbar {
            Button("Reload", systemImage: "arrow.clockwise") { Task { await load() } }
            Button("Save…", systemImage: "square.and.arrow.down") { saving = true }.disabled(text == nil)
        }
        .fileExporter(isPresented: $saving, item: text, contentTypes: [.plainText],
                      defaultFilename: "amplifi-diagnostics.txt") { result in
            if case .failure(let e) = result { NSAlert(error: e).runModal() }
        }
    }

    private func load() async {
        text = nil
        error = nil
        do { text = try await model.diagnostics() } catch { self.error = error.localizedDescription }
    }
}
