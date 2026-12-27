import AmpliFiKit
import SwiftUI

/// Wi-Fi traffic for each unit, and the devices behind it.
struct TrafficView: View {
    @Environment(RouterModel.self) private var model
    @AppStorage("busiestByTotal") private var byTotal = false

    var body: some View {
        @Bindable var model = model
        let online = model.units.filter(\.isOnline)
        let shown = online.filter { model.trafficUnit == nil || $0.name == model.trafficUnit }
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Picker("Unit", selection: $model.trafficUnit) {
                    Text("All Units").tag(String?.none)
                    ForEach(online) { Text($0.name).tag(String?.some($0.name)) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()

                let points = shown.map { ($0, model.points(unit: $0.name)) }
                let top = max(1, (points.flatMap(\.1).map { Double(max($0.throughput.downKbps, $0.throughput.upKbps)) / 1000 }.max() ?? 1) * 1.1)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: shown.count > 1 ? 300 : 600), spacing: 16)], spacing: 16) {
                    ForEach(points, id: \.0.id) { unit, samples in
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text(unit.name).font(.headline).lineLimit(1)
                                Spacer()
                                SpeedLabels(speed: samples.last?.throughput)
                            }
                            TrafficChart(samples: samples, height: shown.count > 1 ? 130 : 220, topMbps: top)
                        }
                        .padding(16)
                        .card()
                    }
                }
                busiest(shown)
                Text("Covers Wi-Fi devices only, because the router doesn’t count wired ones. It includes traffic inside your home as well as the internet, so it won’t match the internet graph.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            .padding(20)
            .frame(maxWidth: 1000, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("Traffic")
        .navigationSubtitle("Last 5 minutes")
        .onChange(of: online.map(\.name)) { if shown.isEmpty { model.trafficUnit = nil } }
    }

    private struct Usage: Identifiable {
        let device: ClientDevice
        let down: Double
        let up: Double
        var id: MACAddress { device.id }
        var total: Double { down + up }
    }

    /// The eight busiest Wi-Fi devices, in bytes or kbps.
    private func usage(_ units: [MeshUnit]) -> [Usage] {
        let names = Set(units.map(\.name))
        var rows: [Usage] = []
        for d in model.devices {
            guard let unit = d.unitName, names.contains(unit), let down = d.bytesToDevice, let up = d.bytesFromDevice else { continue }
            let now = model.currentSpeed(d.id)
            rows.append(byTotal ? Usage(device: d, down: Double(down), up: Double(up))
                                : Usage(device: d, down: Double(now.downKbps), up: Double(now.upKbps)))
        }
        return Array(rows.filter { $0.total > 0 }.sorted { $0.total > $1.total }.prefix(8))
    }

    private func busiest(_ units: [MeshUnit]) -> some View {
        let rows = usage(units)
        let most = rows.first?.total ?? 1
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Busiest devices").font(.headline)
                Spacer()
                Picker("Measure", selection: $byTotal) {
                    Text("Right Now").tag(false)
                    Text("Total Data").tag(true)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            if rows.isEmpty { Text(byTotal ? "No data yet" : "Nothing is using the Wi-Fi right now").foregroundStyle(.secondary) }
            ForEach(rows) { row in
                BarRow(icon: row.device.symbol, name: row.device.name,
                       parts: [(row.down / most, .download), (row.up / most, .upload)],
                       value: byTotal ? Int64(row.total).formatted(.byteCount(style: .file)) : Int(row.total).speedText)
            }
            HStack(spacing: 14) {
                legend("Download", .download)
                legend("Upload", .upload)
            }
            .font(.callout)
        }
        .padding(16)
        .card()
    }

    private func legend(_ name: String, _ color: Color) -> some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 10, height: 10).accessibilityHidden(true)
            Text(name).foregroundStyle(.secondary)
        }
    }
}
