import AmpliFiKit
import SwiftUI

struct DevicesView: View {
    @Environment(RouterModel.self) private var model
    @State private var query = ""
    @State private var filter = Filter.all
    @State private var selection: Set<ClientDevice.ID> = []
    @State private var order = [KeyPathComparator(\ClientDevice.name, comparator: .localizedStandard)]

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
        let rows = rows
        Table(rows, selection: $selection, sortOrder: $order) {
            TableColumn("Name", value: \.name, comparator: .localizedStandard) { d in
                Text(d.name).help(d.hostName ?? d.name)
            }
            .width(min: 120, ideal: 210)
            TableColumn("IP Address", value: \.ipOrder) { d in
                Text(d.ip?.description ?? "—").monospacedDigit()
            }
            .width(min: 95, ideal: 110)
            TableColumn("MAC Address", value: \.mac) { d in
                Text(d.mac.description).font(.body.monospaced())
            }
            .width(min: 140, ideal: 155)
            TableColumn("Connection", value: \.connectionText) { Text($0.connectionText) }
                .width(min: 80, ideal: 145)
            TableColumn("Unit", value: \.unitText) { Text($0.unitText) }
                .width(min: 60, ideal: 100)
            TableColumn("Signal", value: \.signalOrder) { d in
                Text(d.signalText).monospacedDigit()
            }
            .width(min: 55, ideal: 70)
            TableColumn("Usage", value: \.usageOrder) { d in
                Text(d.usageText).monospacedDigit().help(d.usageHelp)
            }
            .width(min: 60, ideal: 80)
        }
        .contextMenu(forSelectionType: ClientDevice.ID.self) { ids in
            Button("Copy IP Address") { copy(ids) { $0.ip?.description } }
            Button("Copy MAC Address") { copy(ids) { $0.mac.description } }
            Button("Copy Name") { copy(ids) { $0.name } }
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
        .searchable(text: $query, prompt: "Name, IP or MAC")
        .toolbar {
            Picker("Connection", selection: $filter) {
                ForEach(Filter.allCases, id: \.self) { Text($0.rawValue) }
            }
            .pickerStyle(.segmented)
        }
        .navigationTitle("Devices")
        .navigationSubtitle(rows.count == model.devices.count ? "\(rows.count) connected" : "\(rows.count) of \(model.devices.count)")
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
    var ipOrder: UInt32 { ip?.value ?? .max }
    var signalOrder: Int { signal ?? .min }
    var usageOrder: Int64 { totalBytes ?? -1 }
    var unitText: String { unitName ?? "—" }
    var connectionText: String { [connection.description, network].compactMap(\.self).joined(separator: " · ") }
    /// The router reports dBm on some firmware and a score on others.
    var signalText: String { signal.map { $0 < 0 ? "\($0) dBm" : "\($0)" } ?? "—" }
    var usageText: String { totalBytes?.formatted(.byteCount(style: .file)) ?? "—" }
    var usageHelp: String {
        guard totalBytes != nil else { return "The router only counts usage for Wi-Fi devices." }
        let down = (bytesToDevice ?? 0).formatted(.byteCount(style: .file))
        let up = (bytesFromDevice ?? 0).formatted(.byteCount(style: .file))
        return "Since it joined: \(down) down, \(up) up"
    }
}
