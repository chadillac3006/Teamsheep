import SwiftUI

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xff) / 255, green: Double((hex >> 8) & 0xff) / 255, blue: Double(hex & 0xff) / 255, opacity: opacity)
    }
}

/// The colours of the Android app's dark theme (WebTS's), so both look alike.
enum Ts {
    static let page = Color(hex: 0x121212)
    static let header = Color(hex: 0x1A1B1E)
    static let panel = Color(hex: 0x2B2D31)
    static let card = Color(hex: 0x1E1F22)
    static let button = Color(hex: 0x2B2D31)
    static let buttonBorder = Color.white.opacity(0.10)
    static let hairline = Color.white.opacity(0.05)
    static let row = Color.white.opacity(0.03)
    static let input = Color(hex: 0x383A40)
    static let subtle = Color.white.opacity(0.02)
    static let line = Color.white.opacity(0.08)
    static let selected = Color.white.opacity(0.07)
    static let separator = Color(hex: 0x111214)
    static let avatar = Color(hex: 0x3F4147)

    static let text = Color(hex: 0xDBDEE1)
    static let title = Color(hex: 0xF2F3F5)
    static let bright = Color(hex: 0xF8FAFC)
    static let username = Color(hex: 0xCBD5E1)
    static let muted = Color(hex: 0x9AA1AA)
    static let event = Color(hex: 0x949BA4)
    static let tab = Color(hex: 0x94A3B8)
    static let placeholder = Color(hex: 0x8E9297)
    static let redText = Color(hex: 0xF87171)
    static let errorBg = Color(hex: 0x3A1D20)
    static let errorText = Color(hex: 0xFECACA)

    static let accent = Color(hex: 0x3B82F6)
    static let accentFill = Color(hex: 0x2563EB)
    static let talking = Color(hex: 0x38BDF8)
    static let sender = Color(hex: 0x93C5FD)
    static let red = Color(hex: 0xEF4444)
    static let redButton = Color(hex: 0xDA373C)
    static let green = Color(hex: 0x22C55E)
    static let amber = Color(hex: 0xF59E0B)
    static let afk = Color(hex: 0xFDE047)
    static let you = Color(hex: 0xC084FC)
    static let youBorder = Color(hex: 0xA855F7)
    static let share = Color(hex: 0x23A559)
    static let watch = Color(hex: 0x15803D)
    static let whisper = Color(hex: 0xF59E0B)
}

extension View {
    /// A rounded box with a hairline edge, as the Android app's cards.
    func tsCard(_ fill: Color = Ts.card, radius: CGFloat = 12, border: Color = Ts.hairline) -> some View {
        self.background(RoundedRectangle(cornerRadius: radius).fill(fill))
            .overlay(RoundedRectangle(cornerRadius: radius).stroke(border, lineWidth: 1))
    }
}
