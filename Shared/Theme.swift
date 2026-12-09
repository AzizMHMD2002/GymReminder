import SwiftUI

// Shared look for the app + widget, matching the "modern" dark/lime design
// mockups (Home / Add-Edit / Widget concepts).
enum Theme {
    static let background = Color(red: 0x0B / 255.0, green: 0x0D / 255.0, blue: 0x10 / 255.0)
    static let card = Color(red: 0x15 / 255.0, green: 0x18 / 255.0, blue: 0x1D / 255.0)
    static let accent = Color(red: 0xB4 / 255.0, green: 0xFF / 255.0, blue: 0x39 / 255.0)
    static let textSecondary = Color.white.opacity(0.55)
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
