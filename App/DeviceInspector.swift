import AmpliFiKit
import SwiftUI

struct DeviceInspector: View {
    @Environment(RouterModel.self) private var model
    let device: ClientDevice?

    var body: some View {
        if let device {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 10) {
                        Image(systemName: device.symbol).font(.title).foregroundStyle(Color.download).accessibilityHidden(true)
                        VStack(alignment: .leading) {
                            Text(device.name).font(.headline)
                            Text(device.isPaused ? "Internet paused" : device.connection.description).foregroundStyle(.secondary)
                        }
                    }
                    if device.bytesToDevice != nil {
                        let points = model.points(device: device.id)
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Traffic, last 5 minutes").font(.subheadline.weight(.medium))
                            SpeedLabels(speed: points.last?.throughput)
                            TrafficChart(samples: points, height: 140)
                        }
                    } else {
                        Text("The router doesn’t count traffic for wired devices.").foregroundStyle(.secondary)
                    }
                    Divider()
                    Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
                        row("IP", device.ip?.description)
                        row("MAC", device.mac.description)
                        row("Host name", device.hostName)
                        row("Unit", device.unitName)
                        row("Signal", device.signal.map { $0 < 0 ? "\($0) dBm" : "\($0)%" })
                        row("Downloaded", device.bytesToDevice?.formatted(.byteCount(style: .file)))
                        row("Uploaded", device.bytesFromDevice?.formatted(.byteCount(style: .file)))
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            ContentUnavailableView("Select a Device", systemImage: "laptopcomputer.and.iphone", description: Text("Its traffic and details appear here."))
        }
    }

    @ViewBuilder private func row(_ name: String, _ value: String?) -> some View {
        if let value {
            GridRow {
                Text(name).foregroundStyle(.secondary)
                Text(value).textSelection(.enabled)
            }
        }
    }
}
