import SwiftUI

@main
struct AmpliFiMacApp: App {
    @State private var model = RouterModel()

    var body: some Scene {
        Window("AmpliFiMac", id: "main") {
            RootView()
                .environment(model)
                .frame(minWidth: 760, minHeight: 460)
                .task { await model.start() }
        }
        .defaultSize(width: 1140, height: 640)
        .commands { RouterCommands(model: model) }
    }
}

struct RouterCommands: Commands {
    let model: RouterModel

    var body: some Commands {
        CommandMenu("Router") {
            Button("Export Diagnostics…") { Task { await export() } }
                .disabled(model.phase != .connected)
            Divider()
            Button("Sign Out") { model.signOut() }
                .disabled(model.phase == .signedOut)
        }
    }

    private func export() async {
        do {
            let text = try await model.diagnostics()
            let panel = NSSavePanel()
            panel.nameFieldStringValue = "amplifi-diagnostics.txt"
            guard panel.runModal() == .OK, let url = panel.url else { return }
            try text.write(to: url, atomically: true, encoding: .utf8)
        } catch {
            NSAlert(error: error).runModal()
        }
    }
}

struct RootView: View {
    @Environment(RouterModel.self) private var model
    @State private var section: Section? = .devices

    enum Section: Hashable { case overview, devices }

    var body: some View {
        if model.phase == .signedOut || (model.phase == .connecting && model.units.isEmpty) {
            SignInView()
        } else {
            NavigationSplitView {
                List(selection: $section) {
                    Label("Overview", systemImage: "wifi.router").tag(Section.overview)
                    Label("Devices", systemImage: "laptopcomputer.and.iphone")
                        .badge(model.devices.count)
                        .tag(Section.devices)
                }
                .navigationSplitViewColumnWidth(min: 160, ideal: 180)
            } detail: {
                VStack(spacing: 0) {
                    StatusBanner()
                    switch section ?? .devices {
                    case .overview: OverviewView()
                    case .devices: DevicesView()
                    }
                }
            }
        }
    }
}

private struct StatusBanner: View {
    @Environment(RouterModel.self) private var model

    private var message: (text: String, icon: String)? {
        if case .reconnecting(let why) = model.phase { return ("Reconnecting. \(why)", "wifi.exclamationmark") }
        return model.dataError.map { ($0, "exclamationmark.triangle") }
    }

    var body: some View {
        if let message {
            Label(message.text, systemImage: message.icon)
                .font(.callout)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(.yellow.opacity(0.18))
        }
    }
}
