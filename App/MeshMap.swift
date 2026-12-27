import AmpliFiKit
import SwiftUI

/// The path from the internet through the router to each mesh point.
struct MeshMap: View {
    @Environment(RouterModel.self) private var model

    private let rowHeight: CGFloat = 148
    private let spacing: CGFloat = 12

    var body: some View {
        let points = model.units.filter { $0.id != model.router?.id }
        HStack(spacing: 0) {
            internet.frame(maxWidth: 190).frame(height: rowHeight)
            Links(colors: [healthColor], rowHeight: rowHeight, spacing: spacing).frame(width: 28, height: rowHeight)
            if let router = model.router {
                UnitCard(unit: router, devices: deviceCount(router)).frame(height: rowHeight)
            }
            if !points.isEmpty {
                Links(colors: points.map(\.linkColor), rowHeight: rowHeight, spacing: spacing)
                    .frame(width: 44, height: CGFloat(points.count) * (rowHeight + spacing) - spacing)
                VStack(spacing: spacing) {
                    ForEach(points) { UnitCard(unit: $0, devices: deviceCount($0)).frame(height: rowHeight) }
                }
            }
        }
    }

    private func deviceCount(_ unit: MeshUnit) -> Int { model.devices.count { $0.unitName == unit.name } }

    private var healthColor: Color {
        switch model.internet?.health {
        case .online: .green
        case .limited: .orange
        case .offline: .red
        case .unknown, nil: .secondary
        }
    }

    private var internet: some View {
        let text = switch model.internet?.health {
        case .online: "Internet is up"
        case .limited: "Internet has a problem"
        case .offline: "Internet is down"
        case .unknown: "Internet status unknown"
        case nil: "Checking the internet…"
        }
        let detail = [model.internet?.provider, model.internet?.health == .online ? nil : model.internet?.detail]
            .compactMap(\.self).joined(separator: " · ")
        return VStack(alignment: .leading, spacing: 3) {
            Image(systemName: model.internet?.health == .offline ? "network.slash" : "globe")
                .font(.title2).foregroundStyle(healthColor).accessibilityHidden(true)
            Spacer(minLength: 0)
            Text(text).font(.headline)
            Text(detail).font(.callout).foregroundStyle(.secondary).lineLimit(2).help(detail)
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .card()
        .accessibilityElement(children: .combine)
    }
}

private struct UnitCard: View {
    @Environment(RouterModel.self) private var model
    let unit: MeshUnit
    let devices: Int

    var body: some View {
        Button {
            model.trafficUnit = unit.isOnline ? unit.name : nil
            model.section = .traffic
        } label: { content }
            .buttonStyle(.plain)
            .accessibilityHint("Shows its traffic")
    }

    private var content: some View {
        let points = model.points(unit: unit.name)
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                Image(systemName: unit.role == .router ? "wifi.router.fill" : "dot.radiowaves.left.and.right")
                    .foregroundStyle(unit.isOnline ? Color.download : Color.secondary)
                    .accessibilityHidden(true)
                Text(unit.name).font(.headline).lineLimit(1)
                Spacer(minLength: 4)
                if unit.isOnline {
                    Label("\(devices)", systemImage: "laptopcomputer.and.iphone")
                        .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                        .fixedSize()
                        .help("\(devices) connected \(devices == 1 ? "device" : "devices")")
                        .accessibilityLabel("\(devices) devices")
                } else {
                    Text("Offline").font(.callout.weight(.medium)).foregroundStyle(.red)
                }
            }
            Spacer(minLength: 0)
            Text(unit.ip?.description ?? "No address").monospacedDigit()
            if unit.isOnline {
                HStack(spacing: 8) {
                    SpeedLabels(speed: points.last?.throughput).font(.caption)
                    Spacer(minLength: 0)
                }
                Sparkline(samples: points).frame(height: 18)
            }
            ForEach(details, id: \.self) { Text($0).font(.callout).foregroundStyle(.secondary).lineLimit(1) }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .card()
        .contentShape(.rect)
        .help([unit.firmware ?? unit.model, "Click to see its traffic"].compactMap(\.self).joined(separator: "\n"))
        .accessibilityElement(children: .combine)
    }

    private var details: [String] {
        var parts: [String] = []
        if let band = unit.backhaulBand {
            parts.append("\(band)" + (unit.backhaulSignal.map { $0 < 0 ? ", \($0) dBm" : ", \($0)" } ?? ""))
        }
        if let up = unit.uptime {
            parts.append("Up " + up.formatted(.units(allowed: [.days, .hours, .minutes], width: .narrow, maximumUnitCount: 2)))
        }
        return parts.isEmpty ? [unit.model].compactMap(\.self) : parts
    }
}

private extension MeshUnit {
    /// Rough strength of the link to the router.
    var linkColor: Color? {
        guard isOnline else { return nil }
        guard let signal = backhaulSignal, signal < 0 else { return .green }
        return signal >= -65 ? .green : signal >= -75 ? .yellow : .orange
    }
}

/// Curves from the middle of the left edge to the middle of each row. A nil color is a broken link.
private struct Links: View {
    let colors: [Color?]
    let rowHeight: CGFloat
    let spacing: CGFloat

    var body: some View {
        Canvas { context, size in
            for (i, color) in colors.enumerated() {
                let start = CGPoint(x: 0, y: size.height / 2)
                let end = CGPoint(x: size.width, y: CGFloat(i) * (rowHeight + spacing) + rowHeight / 2)
                var path = Path()
                path.move(to: start)
                path.addCurve(to: end, control1: CGPoint(x: size.width / 2, y: start.y), control2: CGPoint(x: size.width / 2, y: end.y))
                context.stroke(path, with: .color(color ?? .secondary),
                               style: StrokeStyle(lineWidth: 3, lineCap: .round, dash: color == nil ? [2, 7] : []))
            }
        }
        .accessibilityHidden(true)
    }
}
