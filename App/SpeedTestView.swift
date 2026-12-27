import AmpliFiKit
import Charts
import SwiftUI

struct SpeedTestView: View {
    @Environment(RouterModel.self) private var model

    private var shown: SpeedTest? { model.isTestingSpeed ? model.speedTest : model.speedTest ?? model.speedHistory.last }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                dials
                if model.speedHistory.count > 1 { history }
            }
            .padding(20)
            .frame(maxWidth: 900)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("Speed Test")
        .navigationSubtitle(subtitle)
    }

    private var subtitle: String {
        if model.isTestingSpeed { return "Testing" }
        return shown?.date.map { "Last tested \($0.formatted(date: .abbreviated, time: .shortened))" } ?? "Not tested yet"
    }

    private var dials: some View {
        let phase = model.isTestingSpeed ? shown?.phase : nil
        return VStack(spacing: 20) {
            HStack(spacing: 40) {
                Dial(name: "Download", icon: "arrow.down", kbps: shown?.downKbps ?? 0, color: .download, isActive: phase == .download)
                Dial(name: "Upload", icon: "arrow.up", kbps: shown?.upKbps ?? 0, color: .upload, isActive: phase == .upload)
            }
            HStack(spacing: 24) {
                LabeledContent("Ping", value: shown?.latency.map { "\($0) ms" } ?? "—")
                if let server = shown?.server { LabeledContent("Server", value: server) }
            }
            .fixedSize()
            .monospacedDigit()
            if model.isTestingSpeed {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(phaseText(phase))
                }
                .frame(height: 28)
            } else {
                Button(model.speedHistory.isEmpty ? "Start Speed Test" : "Test Again") { Task { await model.runSpeedTest() } }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(model.phase != .connected)
                    .frame(height: 28)
            }
            if let error = model.speedTestError {
                Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
            }
            Text("The router runs this test itself, so it measures your internet connection and not this Mac’s Wi-Fi. It can slow other devices for up to a minute.")
                .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 460)
        }
        .padding(24)
        .frame(maxWidth: .infinity)
        .card()
    }

    private func phaseText(_ phase: SpeedTest.Phase?) -> String {
        switch phase {
        case .ping: "Checking response time…"
        case .download: "Testing download…"
        case .upload: "Testing upload…"
        default: "Finding a test server…"
        }
    }

    /// Two charts, because upload is often a small fraction of download.
    private var history: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Past tests").font(.headline)
            HStack(spacing: 24) {
                historyChart("Download", \.downKbps, .download)
                historyChart("Upload", \.upKbps, .upload)
            }
            Divider()
            Grid(alignment: .trailing, horizontalSpacing: 24, verticalSpacing: 6) {
                GridRow {
                    Text("When").gridColumnAlignment(.leading)
                    Text("Download"); Text("Upload"); Text("Ping")
                }
                .foregroundStyle(.secondary)
                ForEach(model.speedHistory.suffix(10).reversed(), id: \.self) { t in
                    GridRow {
                        Text(t.date?.formatted(date: .abbreviated, time: .shortened) ?? "—").frame(maxWidth: .infinity, alignment: .leading)
                        Text(t.downKbps.speedText); Text(t.upKbps.speedText); Text(t.latency.map { "\($0) ms" } ?? "—")
                    }
                }
            }
            .monospacedDigit()
        }
        .padding(20)
        .card()
    }

    private func historyChart(_ name: String, _ value: KeyPath<SpeedTest, Int>, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("\(name), Mbps").font(.callout).foregroundStyle(.secondary)
            Chart(model.speedHistory.suffix(20), id: \.self) { t in
                LineMark(x: .value("When", t.date ?? .now), y: .value(name, Double(t[keyPath: value]) / 1000))
                    .lineStyle(StrokeStyle(lineWidth: 2))
                PointMark(x: .value("When", t.date ?? .now), y: .value(name, Double(t[keyPath: value]) / 1000)).symbolSize(60)
            }
            .foregroundStyle(color)
            .chartYScale(domain: .automatic(includesZero: true))
            .chartXAxis { AxisMarks(values: .automatic(desiredCount: 3)) }
            .frame(height: 130)
        }
    }
}

private struct Dial: View {
    let name: String
    let icon: String
    let kbps: Int
    let color: Color
    let isActive: Bool

    var body: some View {
        let mbps = Double(kbps) / 1000
        let top = [50.0, 100, 250, 500, 1000, 2500, 5000].first { $0 >= mbps } ?? 10_000
        ZStack {
            arc(1).stroke(.quaternary, style: StrokeStyle(lineWidth: 12, lineCap: .round))
            if kbps > 0 {
                arc(mbps / top).stroke(color, style: StrokeStyle(lineWidth: 12, lineCap: .round))
                    .animation(.easeOut(duration: 0.6), value: kbps)
            }
            VStack(spacing: 2) {
                Text(kbps > 0 ? mbps.formatted(.number.precision(.fractionLength(mbps < 100 ? 1 : 0))) : "—")
                    .font(.system(size: 38, weight: .semibold, design: .rounded).monospacedDigit())
                    .contentTransition(.numericText())
                    .animation(.default, value: kbps)
                Text("Mbps").foregroundStyle(.secondary)
            }
            VStack {
                Spacer()
                Label { Text(name) } icon: { Image(systemName: icon).foregroundStyle(color) }
                    .fontWeight(isActive ? .bold : .medium)
            }
        }
        .frame(width: 180, height: 180)
        .overlay(alignment: .bottomLeading) { Text("0").modifier(Tick()).offset(x: 14) }
        .overlay(alignment: .bottomTrailing) { Text(Int(top).formatted()).modifier(Tick()).offset(x: 4) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityValue(kbps > 0 ? kbps.speedText : "Not measured")
    }

    private func arc(_ fraction: Double) -> some Shape {
        Circle().inset(by: 8).trim(from: 0, to: 0.72 * min(1, fraction)).rotation(.degrees(140.4))
    }

    private struct Tick: ViewModifier {
        func body(content: Content) -> some View { content.font(.caption).foregroundStyle(.secondary) }
    }
}
