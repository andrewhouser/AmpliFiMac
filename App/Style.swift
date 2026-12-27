import AmpliFiKit
import SwiftUI

extension Color {
    static let download = adaptive(light: 0x0A857A, dark: 0x3AD9C3)
    static let upload = adaptive(light: 0xB85C00, dark: 0xFFB259)

    private static func adaptive(light: UInt32, dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let hex = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: Double(hex >> 16 & 0xff) / 255, green: Double(hex >> 8 & 0xff) / 255,
                           blue: Double(hex & 0xff) / 255, alpha: 1)
        })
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
