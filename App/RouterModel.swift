import SwiftUI
import AmpliFiKit
import Foundation
import Observation

@MainActor @Observable
final class RouterModel {
    /// Commands for the selected device, set by the device list for the menu bar.
    var deviceMenu: (() -> AnyView)?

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

    /// Throughput every 3 s, devices and units every 9 s, internet every 60 s.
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
                try await part("Devices") { devices = try await client.clients(units: units) }
                dataError = problem
            }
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
        updated = .now
        phase = .connected
    }
    #endif
}
