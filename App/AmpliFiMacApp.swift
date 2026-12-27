import SwiftUI

@main
struct AmpliFiMacApp: App {
    @State private var model = RouterModel()

    var body: some Scene {
        Window("AmpliFiMac", id: "main") {
            RootView()
                .environment(model)
                .frame(minWidth: 820, minHeight: 460)
                .task { await model.start() }
        }
        .defaultSize(width: 1140, height: 640)
        .commands { RouterCommands(model: model) }

        Window("Diagnostics", id: "diagnostics") {
            DiagnosticsView().environment(model)
        }
        .defaultSize(width: 620, height: 640)
    }
}

struct RouterCommands: Commands {
    let model: RouterModel
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandMenu("Device") {
            if let menu = model.deviceMenu { menu() } else { Text("Select a Device") }
        }
        CommandMenu("Router") {
            Button("Show Diagnostics") { openWindow(id: "diagnostics") }
                .disabled(model.phase != .connected)
            Divider()
            Button("Sign Out") { model.signOut() }
                .disabled(model.phase == .signedOut)
        }
    }
}

struct RootView: View {
    @Environment(RouterModel.self) private var model

    var body: some View {
        @Bindable var model = model
        if model.phase == .signedOut || (model.phase == .connecting && model.units.isEmpty) {
            SignInView()
        } else {
            NavigationSplitView {
                List(selection: $model.section) {
                    Label("Overview", systemImage: "wifi.router").tag(RouterModel.Section.overview)
                    Label("Traffic", systemImage: "chart.xyaxis.line").tag(RouterModel.Section.traffic)
                    Label("Devices", systemImage: "laptopcomputer.and.iphone")
                        .badge(model.devices.count)
                        .tag(RouterModel.Section.devices)
                    Label("Speed Test", systemImage: "gauge.with.needle").tag(RouterModel.Section.speedTest)
                }
                .navigationSplitViewColumnWidth(min: 130, ideal: 150)
            } detail: {
                VStack(spacing: 0) {
                    StatusBanner()
                    switch model.section ?? .overview {
                    case .overview: OverviewView()
                    case .traffic: TrafficView()
                    case .devices: DevicesView()
                    case .speedTest: SpeedTestView()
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
