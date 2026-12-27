import AmpliFiKit
import SwiftUI

extension Color {
    static let download = adaptive(light: 0x008C7E, dark: 0x1FA896)
    static let upload = adaptive(light: 0xB85C00, dark: 0xD0812A)

    private static func adaptive(light: UInt32, dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let hex = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: Double(hex >> 16 & 0xff) / 255, green: Double(hex >> 8 & 0xff) / 255,
                           blue: Double(hex & 0xff) / 255, alpha: 1)
        })
    }
}

extension Int {
    /// This many kbps, in words.
    var speedText: String {
        self < 1000 ? "\(self) kbps" : (Double(self) / 1000).formatted(.number.precision(.fractionLength(self < 100_000 ? 1 : 0))) + " Mbps"
    }
}

extension View {
    func card() -> some View {
        background(Color.primary.opacity(0.045), in: .rect(cornerRadius: 14))
            .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(.separator.opacity(0.5)) }
    }
}

extension ClientDevice {
    /// A guess from the device's name, for decoration only.
    var symbol: String {
        let text = "\(name) \(hostName ?? "")".lowercased()
        let guesses: [(String, [String])] = [
            ("printer.fill", ["printer", "hp5", "officejet", "laserjet", "epson", "brother", "canon"]),
            ("applewatch", ["watch"]),
            ("ipad", ["ipad", "tablet"]),
            ("iphone", ["iphone", "phone", "pixel", "galaxy"]),
            ("hifispeaker.fill", ["sonos", "homepod", "speaker", "echo"]),
            ("web.camera.fill", ["cam", "hl_pan", "doorbell"]),
            ("tv.fill", ["tv", "tizen", "samsung", "roku", "chromecast"]),
            ("externaldrive.fill", ["nas", "syn", "diskstation"]),
            ("macmini.fill", ["mac-mini", "mac mini", "macmini"]),
            ("laptopcomputer", ["mac", "laptop", "book"]),
            ("desktopcomputer", ["desktop", "pc"]),
        ]
        return guesses.first { $0.1.contains { text.contains($0) } }?.0 ?? (connection == .wired ? "cable.connector.horizontal" : "dot.radiowaves.left.and.right")
    }
}
