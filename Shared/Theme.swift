import SwiftUI
import UIKit

// Shared look for the app + widget, matching the "modern" dark/lime design
// mockups (Home / Add-Edit / Widget concepts).
enum Theme {
    static let background = Color(red: 0x0B / 255.0, green: 0x0D / 255.0, blue: 0x10 / 255.0)
    static let card = Color(red: 0x15 / 255.0, green: 0x18 / 255.0, blue: 0x1D / 255.0)
    // Fallback/default accent — used by the widget (which can't see the
    // app's chosen color without a shared container) and as the starting
    // value before the user picks something else in the app.
    static let defaultAccentHex = "B4FF39"
    static let accent = Color(hex: defaultAccentHex)
    static let textSecondary = Color.white.opacity(0.55)
}

// Lets the user's chosen accent color be stored as a plain hex string in
// @AppStorage (UserDefaults), rather than something only Codable/Color can
// hold directly.
extension Color {
    init(hex: String) {
        var sanitized = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        sanitized = sanitized.replacingOccurrences(of: "#", with: "")
        var rgb: UInt64 = 0
        Scanner(string: sanitized).scanHexInt64(&rgb)
        let r = Double((rgb >> 16) & 0xFF) / 255.0
        let g = Double((rgb >> 8) & 0xFF) / 255.0
        let b = Double(rgb & 0xFF) / 255.0
        self.init(red: r, green: g, blue: b)
    }

    func toHex() -> String {
        let c = UIColor(self)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        c.getRed(&r, green: &g, blue: &b, alpha: &a)
        return String(format: "%02X%02X%02X", Int(r * 255), Int(g * 255), Int(b * 255))
    }
}

// Picks a system symbol that roughly matches what the habit is about, so
// cards don't all look identical. Falls back to a generic dumbbell.
func habitIcon(for name: String) -> String {
    let n = name.lowercased()
    if n.contains("gym") || n.contains("workout") || n.contains("lift") { return "dumbbell.fill" }
    if n.contains("read") || n.contains("book") { return "book.fill" }
    if n.contains("stretch") || n.contains("yoga") { return "figure.cooldown" }
    if n.contains("run") || n.contains("jog") { return "figure.run" }
    if n.contains("walk") { return "figure.walk" }
    if n.contains("water") || n.contains("drink") { return "drop.fill" }
    if n.contains("sleep") || n.contains("bed") { return "moon.stars.fill" }
    if n.contains("meditat") { return "brain.head.profile" }
    return "checkmark.seal.fill"
}
