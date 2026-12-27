import AmpliFiKit
import SwiftUI

struct DevicesView: View {
    @Environment(RouterModel.self) private var model
    @State private var query = ""
    @State private var filter = Filter.all
    @State private var selection: Set<ClientDevice.ID> = []
    @State private var order = [KeyPathComparator(\ClientDevice.name, comparator: .localizedStandard)]

    @State private var renaming: ClientDevice?
    @State private var newName = ""
    @State private var pausing: ClientDevice?
    @State private var failure: String?

    @AppStorage("showInspector") private var showInspector = true

    enum Filter: String, CaseIterable { case all = "All", wifi = "Wi-Fi", wired = "Ethernet" }

    private var rows: [ClientDevice] {
        model.devices.filter { d in
            switch filter {
            case .all: true
            case .wifi: d.connection.isWiFi
            case .wired: d.connection == .wired
            }
        }
        .filter { $0.matches(query) }
        .sorted(using: order)
    }

    var body: some View {
        dialogs(on: list(rows))
            .searchable(text: $query, prompt: "Name, IP or MAC")
            .toolbar {
                Picker("Connection", selection: $filter) {
                    ForEach(Filter.allCases, id: \.self) { Text($0.rawValue) }
                }
                .pickerStyle(.segmented)
                Button("Device Details", systemImage: "sidebar.trailing") { showInspector.toggle() }
            }
            .inspector(isPresented: $showInspector) {
                DeviceInspector(device: selection.count == 1 ? model.devices.first { selection.contains($0.id) } : nil)
                    .inspectorColumnWidth(min: 240, ideal: 270, max: 360)
            }
            .onChange(of: [selection, Set(model.devices.filter(\.isPaused).map(\.id))], initial: true) {
                model.deviceMenu = selection.isEmpty ? nil : { AnyView(menu(selection)) }
            }
            .onDisappear { model.deviceMenu = nil }
            .navigationTitle("Devices")
            .navigationSubtitle(rows.count == model.devices.count ? "\(rows.count) connected" : "\(rows.count) of \(model.devices.count)")
    }

    private func list(_ rows: [ClientDevice]) -> some View {
        Table(rows, selection: $selection, sortOrder: $order) {
            TableColumn("Name", value: \.name, comparator: .localizedStandard) { d in
                HStack(spacing: 8) {
                    Image(systemName: d.symbol)
                        .foregroundStyle(d.isPaused ? Color.secondary : Color.download)
                        .frame(width: 22)
                        .accessibilityHidden(true)
                    Text(d.name)
                    if d.isPaused {
                        Image(systemName: "pause.circle.fill").foregroundStyle(.orange).accessibilityLabel("Internet paused")
                    }
                }
                .padding(.vertical, 4)
                .help(d.isPaused ? "Internet paused" : d.hostName ?? d.name)
            }
            .width(min: 100, ideal: 170)
            TableColumn("IP Address", value: \.ipOrder) { d in
                Text(d.ip?.description ?? "—").monospacedDigit()
            }
            .width(105)
            TableColumn("MAC Address", value: \.mac) { d in
                Text(d.mac.description).font(.callout.monospaced())
            }
            .width(130)
            TableColumn("Connection", value: \.connectionText) { Text($0.connectionText) }
                .width(min: 80, ideal: 100)
            TableColumn("Unit", value: \.unitText) { Text($0.unitText) }
                .width(min: 60, ideal: 85)
            TableColumn("Signal", value: \.signalOrder) { d in
                HStack(spacing: 5) {
                    if let signal = d.signal, signal >= 0 {
                        Image(systemName: "wifi", variableValue: Double(signal) / 100)
                            .foregroundStyle(signal >= 60 ? .green : signal >= 35 ? .yellow : .orange)
                            .accessibilityHidden(true)
                    }
                    Text(d.signalText).monospacedDigit()
                }
            }
            .width(66)
            TableColumn("Down", value: \.downOrder) { usage($0.bytesToDevice) }
                .width(66)
            TableColumn("Up", value: \.upOrder) { usage($0.bytesFromDevice) }
                .width(66)
        }
        .contextMenu(forSelectionType: ClientDevice.ID.self) { ids in
            menu(ids)
        } primaryAction: { ids in
            copy(ids) { $0.ip?.description }
        }
        .onCopyCommand {
            let text = values(selection) { $0.ip?.description }
            return text.isEmpty ? [] : [NSItemProvider(object: text as NSString)]
        }
        .overlay {
            if rows.isEmpty {
                if model.updated == nil {
                    ProgressView("Loading devices…")
                } else if query.isEmpty {
                    ContentUnavailableView("No Devices", systemImage: "laptopcomputer.slash")
                } else {
                    ContentUnavailableView.search(text: query)
                }
            }
        }
    }

    @ViewBuilder private func menu(_ ids: Set<ClientDevice.ID>) -> some View {
        Button("Copy IP Address") { copy(ids) { $0.ip?.description } }
        Button("Copy MAC Address") { copy(ids) { $0.mac.description } }
        Button("Copy Name") { copy(ids) { $0.name } }
        if ids.count == 1, let device = rows.first(where: { ids.contains($0.id) }) {
            Divider()
            Button("Rename…") {
                newName = device.name
                renaming = device
            }
            if device.isPaused {
                Button("Resume Internet") { change { try await model.setPaused(device, false) } }
            } else {
                Button("Pause Internet…") { pausing = device }
            }
        }
    }

    private func dialogs(on content: some View) -> some View {
        content
        .alert("Rename “\(renaming?.name ?? "")”", isPresented: isShowing($renaming), presenting: renaming) { device in
            TextField("Name", text: $newName)
            Button("Rename") {
                let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
                if !name.isEmpty && name != device.name { change { try await model.rename(device, to: name) } }
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in Text("The name is saved on the router.") }
        .confirmationDialog("Pause internet for “\(pausing?.name ?? "")”?", isPresented: isShowing($pausing), presenting: pausing) { device in
            Button("Pause Internet") { change { try await model.setPaused(device, true) } }
        } message: { device in
            Text((device.isThisMac ? "This is the Mac you are using. " : "")
                + "It stays offline until you choose Resume Internet.")
        }
        .alert("The change didn’t work", isPresented: isShowing($failure), presenting: failure) { _ in } message: { Text($0) }
    }

    private func change(_ work: @escaping () async throws -> Void) {
        Task { do { try await work() } catch { failure = error.localizedDescription } }
    }

    private func isShowing<T>(_ item: Binding<T?>) -> Binding<Bool> {
        Binding { item.wrappedValue != nil } set: { if !$0 { item.wrappedValue = nil } }
    }

    private func usage(_ bytes: Int64?) -> some View {
        let capped = bytes.map { $0 == ClientDevice.byteCounterLimit } ?? false
        return Text(bytes.map { (capped ? "≥ " : "") + $0.formatted(.byteCount(style: .file)) } ?? "—")
            .monospacedDigit()
            .help(bytes == nil ? "The router only counts usage for Wi-Fi devices."
                : capped ? "The router stops counting at this amount." : "As counted by the unit it is connected to")
    }

    private func values(_ ids: Set<ClientDevice.ID>, _ field: (ClientDevice) -> String?) -> String {
        rows.filter { ids.contains($0.id) }.compactMap(field).joined(separator: "\n")
    }

    private func copy(_ ids: Set<ClientDevice.ID>, _ field: (ClientDevice) -> String?) {
        let text = values(ids, field)
        guard !text.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

private extension ClientDevice {
    var isThisMac: Bool { ip.map { Host.current().addresses.contains($0.description) } ?? false }
    var ipOrder: UInt32 { ip?.value ?? .max }
    var signalOrder: Int { signal ?? .min }
    var downOrder: Int64 { bytesToDevice ?? -1 }
    var upOrder: Int64 { bytesFromDevice ?? -1 }
    var unitText: String { unitName ?? "—" }
    var connectionText: String { [connection.description, network].compactMap(\.self).joined(separator: " · ") }
    /// Alien 4.0.8 reports a 0–100 score. Negative values would be dBm.
    var signalText: String { signal.map { $0 < 0 ? "\($0) dBm" : "\($0)%" } ?? "—" }
}
