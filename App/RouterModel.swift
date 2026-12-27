import SwiftUI
import AmpliFiKit
import Foundation
import Observation

@MainActor @Observable
final class RouterModel {
    /// Commands for the selected device, set by the device list for the menu bar.
    var deviceMenu: (() -> AnyView)?

    enum Section: Hashable { case overview, traffic, devices, speedTest }
    var section: Section? = .overview
    /// The unit shown on the Traffic screen; nil for all of them.
    var trafficUnit: String?

    /// Wi-Fi speeds at one moment.
    struct TrafficSample {
        let date: Date
        let devices: [MACAddress: Throughput]
        let units: [String: Throughput]
    }

    enum Phase: Equatable {
        case signedOut
        case connecting
        case connected
        /// Was signed in; trying again on its own.
        case reconnecting(String)
    }

    struct Sample: Identifiable {
        let id = UUID()
        let date: Date
        let throughput: Throughput
    }

    private(set) var phase = Phase.signedOut
    private(set) var signInError: String?
    /// Shown while connected when one part of the data could not be read.
    private(set) var dataError: String?
    private(set) var discovered: [DiscoveredUnit] = []
    private(set) var isScanning = false
    private(set) var units: [MeshUnit] = []
    private(set) var devices: [ClientDevice] = []
    private(set) var internet: InternetStatus?
    private(set) var samples: [Sample] = []
    private(set) var updated: Date?
    private(set) var traffic: [TrafficSample] = []
    private(set) var speedTest: SpeedTest?
    private(set) var speedTestError: String?
    private(set) var isTestingSpeed = false
    private(set) var speedHistory: [SpeedTest] = UserDefaults.standard.data(forKey: "speedHistory")
        .flatMap { try? JSONDecoder().decode([SpeedTest].self, from: $0) } ?? []
    private var tracker = TrafficTracker()
    private(set) var host = UserDefaults.standard.string(forKey: "host") ?? ""

    private var client: RouterClient?
    private var polling: Task<Void, Never>?

    var router: MeshUnit? { units.first { $0.role == .router } }

    /// Signs in with the saved password, if there is one.
    func start() async {
        guard phase == .signedOut, polling == nil else { return }
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-demo") { return showDemo() }
        if ProcessInfo.processInfo.arguments.contains("-signin") { return }
        #endif
        if !host.isEmpty, let password = Keychain.password(for: host) {
            run(host: host, password: password, save: false)
        }
        // Keep looking: the first scan finds nothing until Local Network access is allowed.
        repeat {
            await scan()
            try? await Task.sleep(for: .seconds(3))
        } while discovered.isEmpty && !Task.isCancelled
    }

    func scan() async {
        guard !isScanning else { return }
        isScanning = true
        let found = await Discovery.scan()
        if !found.isEmpty { discovered = found }
        isScanning = false
    }

    func signIn(host: String, password: String) {
        run(host: host.trimmingCharacters(in: .whitespaces), password: password, save: true)
    }

    func signOut() {
        polling?.cancel()
        polling = nil
        Keychain.delete(for: host)
        disconnect()
        clear()
        signInError = nil
        phase = .signedOut
    }

    func rename(_ device: ClientDevice, to name: String) async throws {
        try await connected().rename(device.mac, to: name)
        try await refreshDevices()
    }

    func setPaused(_ device: ClientDevice, _ paused: Bool) async throws {
        try await connected().setPaused(device.mac, paused)
        try await refreshDevices()
    }

    private func connected() throws -> RouterClient {
        guard let client, phase == .connected else { throw RouterError.disconnected }
        return client
    }

    private func refreshDevices() async throws { devices = try await connected().clients(units: units) }

    private func recordTraffic() {
        let speeds = tracker.update(devices, at: .now)
        guard !speeds.isEmpty else { return }
        var units: [String: Throughput] = [:]
        for d in devices {
            guard let unit = d.unitName, let s = speeds[d.id] else { continue }
            units[unit, default: Throughput(downKbps: 0, upKbps: 0)].downKbps += s.downKbps
            units[unit]?.upKbps += s.upKbps
        }
        traffic.append(TrafficSample(date: .now, devices: speeds, units: units))
        traffic.removeAll { $0.date < .now.addingTimeInterval(-300) }
    }

    func points(unit: String) -> [Sample] {
        traffic.compactMap { s in s.units[unit].map { Sample(date: s.date, throughput: $0) } }
    }

    func points(device: MACAddress) -> [Sample] {
        traffic.compactMap { s in s.devices[device].map { Sample(date: s.date, throughput: $0) } }
    }

    func currentSpeed(_ device: MACAddress) -> Throughput {
        traffic.last?.devices[device] ?? Throughput(downKbps: 0, upKbps: 0)
    }

    func runSpeedTest() async {
        guard !isTestingSpeed else { return }
        isTestingSpeed = true
        speedTestError = nil
        speedTest = SpeedTest(phase: .preparing)
        defer { isTestingSpeed = false }
        do {
            let client = try connected()
            let previous = try await client.speedTest()
            try await client.startSpeedTest()
            let started = Date.now
            var ran = false
            while true {
                try await Task.sleep(for: .seconds(1))
                let status = try await client.speedTest()
                let elapsed = Date.now.timeIntervalSince(started)
                if status.phase != .idle {
                    ran = true
                    speedTest = status
                } else if ran || (status.date != previous.date && status.date != nil) {
                    guard status.succeeded != false else { throw RouterError.refused(code: 0, message: "the speed test failed") }
                    speedTest = status
                    remember(status)
                    return
                } else if elapsed > 20 {
                    throw RouterError.refused(code: 0, message: "the speed test did not start")
                }
                if elapsed > 120 { throw RouterError.timedOut }
            }
        } catch {
            speedTest = nil
            speedTestError = error.localizedDescription
        }
    }

    private func remember(_ test: SpeedTest) {
        guard test.succeeded == true, test.downKbps > 0, let date = test.date, !speedHistory.contains(where: { $0.date == date }) else { return }
        speedHistory = Array((speedHistory + [test]).sorted { $0.date ?? .distantPast < $1.date ?? .distantPast }.suffix(100))
        UserDefaults.standard.set(try? JSONEncoder().encode(speedHistory), forKey: "speedHistory")
    }

    func diagnostics() async throws -> String {
        try await connected().diagnostics()
    }

    private func disconnect() {
        if let client { Task { await client.close() } }
        client = nil
    }

    private func clear() {
        units = []
        devices = []
        internet = nil
        samples = []
        traffic = []
        tracker = TrafficTracker()
        speedTest = nil
        speedTestError = nil
        updated = nil
        dataError = nil
    }

    private func run(host: String, password: String, save: Bool) {
        polling?.cancel()
        disconnect()
        clear()
        signInError = nil
        phase = .connecting
        polling = Task {
            var wasConnected = !save
            var delay = 2.0
            while !Task.isCancelled {
                do {
                    let client = try await RouterClient.signIn(host: host, password: password)
                    guard !Task.isCancelled else { return await client.close() }
                    self.client = client
                    if save && !wasConnected {
                        self.host = host
                        UserDefaults.standard.set(host, forKey: "host")
                        do { try Keychain.save(password, for: host) } catch { dataError = error.localizedDescription }
                    }
                    wasConnected = true
                    phase = .connected
                    delay = 2
                    try await poll(client)
                } catch {
                    guard !Task.isCancelled else { return }
                    disconnect()
                    // Never retry a rejected password: repeated failures could lock the router.
                    if error as? RouterError == .wrongPassword || !wasConnected {
                        signInError = error.localizedDescription
                        phase = .signedOut
                        polling = nil
                        return
                    }
                    phase = .reconnecting(error.localizedDescription)
                    try? await Task.sleep(for: .seconds(delay))
                    delay = min(delay * 2, 60)
                }
            }
        }
    }

    /// Throughput and devices every 3 s, units every 9 s, internet every 60 s.
    private func poll(_ client: RouterClient) async throws {
        var tick = 0
        while !Task.isCancelled {
            var problem: String?
            /// A refusal or an odd reply spoils one part; anything else ends the session.
            func part(_ name: String, _ work: () async throws -> Void) async throws {
                do { try await work() } catch let error as RouterError {
                    switch error {
                    case .refused, .protocolViolation: problem = "\(name): \(error.localizedDescription)"
                    default: throw error
                    }
                }
            }
            try await part("Throughput") {
                let now = try await client.throughput()
                samples.append(Sample(date: .now, throughput: now))
                samples.removeAll { $0.date < .now.addingTimeInterval(-300) }
            }
            if tick % 3 == 0 {
                try await part("Units") { units = try await client.units(host: host, discovered: discovered) }
            }
            try await part("Devices") {
                devices = try await client.clients(units: units)
                recordTraffic()
            }
            if tick == 0, let last = try? await client.speedTest(), last.phase == .idle { remember(last) }
            if tick % 3 == 0 || problem != nil { dataError = problem }
            if tick % 20 == 0 {
                try await part("Internet") { internet = try await client.internet() }
                dataError = problem ?? dataError
            }
            updated = .now
            tick += 1
            try await Task.sleep(for: .seconds(3))
        }
    }

    #if DEBUG
    /// Invented data for checking the layout without a router: run with `-demo`.
    private func showDemo() {
        if ProcessInfo.processInfo.arguments.contains("-light") { NSApp.appearance = NSAppearance(named: .aqua) }
        if ProcessInfo.processInfo.arguments.contains("-dark") { NSApp.appearance = NSAppearance(named: .darkAqua) }
        func mac(_ last: UInt8) -> MACAddress { MACAddress(bytes: [2, 0, 0, 0, 0, last])! }
        units = [
            MeshUnit(id: mac(1), name: "Home", role: .router, isOnline: true, ip: IPv4Address("192.0.2.1"),
                     model: "AFi-ALN-R", firmware: "AFi-ALN-R.4.0.8.0", uptime: .seconds(924_000)),
            MeshUnit(id: mac(2), name: "Office", role: .meshPoint, isOnline: true, ip: IPv4Address("192.0.2.2"),
                     firmware: "AFi-ALN-R.4.0.8.0", uptime: .seconds(7_300), backhaulBand: .ghz5, backhaulSignal: -61),
            MeshUnit(id: mac(3), name: "Attic", role: .meshPoint, isOnline: false, model: "AFi-ALN-R"),
        ]
        let names = ["Laptop", "Phone", "Living Room TV", "Speaker", "Front Camera", "3D Printer", "Tablet", "Watch", "NAS"]
        devices = (0..<40).map { i in
            let wired = i % 4 == 0
            return ClientDevice(
                id: MACAddress(bytes: [2, 0xaa, 0, 0, 0, UInt8(i)])!, name: i < names.count ? names[i] : "Device \(i + 1)",
                ip: IPv4Address("192.0.2.\(i + 10)"), connection: wired ? .wired : .wifi(i % 3 == 0 ? .ghz2 : .ghz5),
                network: i % 7 == 1 && !wired ? "IoT" : nil, unitName: i % 2 == 0 ? "Home" : "Office",
                signal: wired ? nil : 100 - i, bytesFromDevice: wired ? nil : min(Int64(i) * 9_000_000, ClientDevice.byteCounterLimit),
                bytesToDevice: wired ? nil : min(Int64(i) * 170_000_000, ClientDevice.byteCounterLimit))
        }
        internet = InternetStatus(health: .online, provider: "Example ISP")
        devices[6].isPaused = true
        samples = (0..<100).map { i in
            Sample(date: .now.addingTimeInterval(Double(i - 100) * 3), throughput: Throughput(
                downKbps: Int(40_000 + 30_000 * sin(Double(i) / 9)), upKbps: Int(9_000 + 4_000 * cos(Double(i) / 6))))
        }
        traffic = (0..<100).map { i in
            var speeds: [MACAddress: Throughput] = [:]
            var units: [String: Throughput] = [:]
            for (n, d) in devices.enumerated() where d.connection.isWiFi {
                let wave = max(0, sin(Double(i) / Double(5 + n % 7) + Double(n)))
                let s = Throughput(downKbps: Int(wave * 24_000 / Double(n + 1)), upKbps: Int(wave * 5_000 / Double(n + 1)))
                speeds[d.id] = s
                units[d.unitName!, default: Throughput(downKbps: 0, upKbps: 0)].downKbps += s.downKbps
                units[d.unitName!]?.upKbps += s.upKbps
            }
            return TrafficSample(date: .now.addingTimeInterval(Double(i - 100) * 3), devices: speeds, units: units)
        }
        speedHistory = (0..<8).map { i in
            SpeedTest(phase: .idle, succeeded: true, latency: 9 + i % 4, downKbps: 780_000 + i * 17_000 % 120_000, upKbps: 38_000 + i * 900 % 4_000,
                      date: .now.addingTimeInterval(Double(i - 8) * 86_400), server: "Example ISP, Springfield")
        }
        updated = .now
        phase = .connected
    }
    #endif
}
