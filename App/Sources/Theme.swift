import SwiftUI

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xff) / 255, green: Double((hex >> 8) & 0xff) / 255, blue: Double(hex & 0xff) / 255, opacity: opacity)
    }

    /// Alpha first, then red, green and blue (as the Android app writes its colours).
    fileprivate init(argb v: UInt32) { self.init(hex: v & 0xffffff, opacity: Double(v >> 24) / 255) }
}

/// The app's colours, one set per theme, as alpha-red-green-blue numbers. They are PocketTS's, so both apps look alike.
struct TsColors: Equatable {
    var page: UInt32 = 0xFF121212
    var header: UInt32 = 0xFF1A1B1E
    var panel: UInt32 = 0xFF2B2D31
    var card: UInt32 = 0xFF1E1F22
    var button: UInt32 = 0xFF2B2D31
    var buttonBorder: UInt32 = 0x1AFFFFFF
    var hairline: UInt32 = 0x0DFFFFFF
    var row: UInt32 = 0x08FFFFFF
    var input: UInt32 = 0xFF383A40
    var subtle: UInt32 = 0x05FFFFFF
    var line: UInt32 = 0x14FFFFFF
    var selected: UInt32 = 0x12FFFFFF
    var separator: UInt32 = 0xFF111214
    var avatar: UInt32 = 0xFF3F4147
    var text: UInt32 = 0xFFDBDEE1
    var title: UInt32 = 0xFFF2F3F5
    var bright: UInt32 = 0xFFF8FAFC
    var username: UInt32 = 0xFFCBD5E1
    var muted: UInt32 = 0xFF9AA1AA
    var event: UInt32 = 0xFF949BA4
    var tab: UInt32 = 0xFF94A3B8
    var placeholder: UInt32 = 0xFF8E9297
    var typed: UInt32 = 0xFFFFFFFF
    var redText: UInt32 = 0xFFF87171
    var errorBg: UInt32 = 0xFF3A1D20
    var errorText: UInt32 = 0xFFFECACA
    var accent: UInt32 = 0xFF3B82F6
    var accentFill: UInt32 = 0xFF2563EB
    var talking: UInt32 = 0xFF38BDF8
    var sender: UInt32 = 0xFF93C5FD
    var red: UInt32 = 0xFFEF4444
    var redButton: UInt32 = 0xFFDA373C
    var green: UInt32 = 0xFF22C55E
    var amber: UInt32 = 0xFFF59E0B
    var afk: UInt32 = 0xFFFDE047
    var afkBg: UInt32 = 0x33EAB308
    var afkBorder: UInt32 = 0x4DEAB308
    var you: UInt32 = 0xFFC084FC
    var youBorder: UInt32 = 0xFFA855F7
    var share: UInt32 = 0xFF23A559
    var watch: UInt32 = 0xFF15803D
    var whisper: UInt32 = 0xFFF59E0B
    var spacerRepeat: UInt32 = 0xFF94A3B8
    var spacerLine: UInt32 = 0x7394A3B8
    var info: UInt32 = 0xFF1E3A5F
    var popTop: UInt32 = 0xFF31333A
    var popBottom: UInt32 = 0xFF24252A
    var popEdge: UInt32 = 0x1AFFFFFF
    var popField: UInt32 = 0x0AFFFFFF

    static let dark = TsColors()

    /// The same screens in light greys and white; the colours that mean something are a shade darker, so they read on white.
    static let light = TsColors(
        page: 0xFFF2F3F5, header: 0xFFFFFFFF, panel: 0xFFFFFFFF, card: 0xFFEBEDF0, button: 0xFFFFFFFF,
        buttonBorder: 0x26000000, hairline: 0x12000000, row: 0x06000000, input: 0xFFEBEDF0, subtle: 0x05000000,
        line: 0x17000000, selected: 0x14000000, separator: 0xFFE1E3E6, avatar: 0xFFD5D8DD, text: 0xFF2E3338,
        title: 0xFF060607, bright: 0xFF060607, username: 0xFF313338, muted: 0xFF5C5E66, event: 0xFF5C5E66,
        tab: 0xFF5C5E66, placeholder: 0xFF63656E, typed: 0xFF060607, redText: 0xFFC62828, errorBg: 0xFFFDECEC,
        errorText: 0xFF8A1C1C, accent: 0xFF1D4ED8, accentFill: 0xFF2563EB, talking: 0xFF0369A1, sender: 0xFF1D4ED8,
        red: 0xFFDC2626, redButton: 0xFFDA373C, green: 0xFF15803D, amber: 0xFF92400E, afk: 0xFF854D0E,
        afkBg: 0x29EAB308, afkBorder: 0x66CA8A04, you: 0xFF9333EA, youBorder: 0xFFA855F7, share: 0xFF15803D,
        watch: 0xFF15803D, whisper: 0xFF92400E, spacerRepeat: 0xFF63656E, spacerLine: 0x806D6F78, info: 0xFFDBEAFE,
        popTop: 0xFFFFFFFF, popBottom: 0xFFF7F8FA, popEdge: 0x1F000000, popField: 0x0A000000
    )

    /// The most a background picture shows through the boxes, so their text still reads over a busy one.
    static let mostThrough = 0.3

    /// The same colours with a background picture behind them: the page is clear, so the gaps between the boxes show the
    /// picture as it is, and the boxes let [show] (0 - 0.3) of it through.
    func overPicture(_ show: Double) -> TsColors {
        let solid = UInt32((255 * (1 - min(max(show, 0), Self.mostThrough))).rounded())
        func box(_ c: UInt32) -> UInt32 { (c & 0xffffff) | (solid << 24) }
        var o = self
        o.page = page & 0xffffff
        o.header = box(header)
        o.panel = box(panel)
        o.card = box(card)
        o.button = box(button)
        o.input = box(input)
        o.avatar = box(avatar)
        o.errorBg = box(errorBg)
        o.separator = box(separator)
        return o
    }
}

/// How the app looks (Settings, UI): the theme, the background picture and the size of what is drawn.
struct Look: Equatable, Hashable {
    enum Theme: String, Codable, CaseIterable { case dark = "Dark", light = "Light", auto = "Automatic" }

    var light = false
    var picture = 0          // which background picture (its number goes up with each new one); 0: none
    var show = 0.15          // how much of it is seen through the boxes
    var scale = 1.0
    var language = "en"      // here so that the screens are drawn again in another one

    static let sizes = [85, 100, 115, 125]   // per cent

    static func isLight(_ theme: Theme, phoneDark: Bool) -> Bool {
        switch theme {
        case .dark: return false
        case .light: return true
        case .auto: return !phoneDark
        }
    }
}

/// The colours and text sizes in use. Set from the settings (`Session`); the screens are drawn again when it changes.
enum Ts {
    static var look = Look() {
        didSet {
            base = look.light ? .light : .dark
            colors = look.picture != 0 ? base.overPicture(look.show) : base
        }
    }
    private(set) static var base = TsColors.dark
    private(set) static var colors = TsColors.dark

    /// The page's colour without a picture showing through (sheets, and behind the picture).
    static var solidPage: Color { Color(argb: base.page) }

    /// A length that grows with the size chosen in Settings.
    static func size(_ v: CGFloat) -> CGFloat { v * CGFloat(look.scale) }

    static var page: Color { Color(argb: colors.page) }
    static var header: Color { Color(argb: colors.header) }
    static var panel: Color { Color(argb: colors.panel) }
    static var card: Color { Color(argb: colors.card) }
    static var button: Color { Color(argb: colors.button) }
    static var buttonBorder: Color { Color(argb: colors.buttonBorder) }
    static var hairline: Color { Color(argb: colors.hairline) }
    static var row: Color { Color(argb: colors.row) }
    static var input: Color { Color(argb: colors.input) }
    static var subtle: Color { Color(argb: colors.subtle) }
    static var line: Color { Color(argb: colors.line) }
    static var selected: Color { Color(argb: colors.selected) }
    static var separator: Color { Color(argb: colors.separator) }
    static var avatar: Color { Color(argb: colors.avatar) }
    static var text: Color { Color(argb: colors.text) }
    static var title: Color { Color(argb: colors.title) }
    static var bright: Color { Color(argb: colors.bright) }
    static var username: Color { Color(argb: colors.username) }
    static var muted: Color { Color(argb: colors.muted) }
    static var event: Color { Color(argb: colors.event) }
    static var tab: Color { Color(argb: colors.tab) }
    static var placeholder: Color { Color(argb: colors.placeholder) }
    static var typed: Color { Color(argb: colors.typed) }
    static var redText: Color { Color(argb: colors.redText) }
    static var errorBg: Color { Color(argb: colors.errorBg) }
    static var errorText: Color { Color(argb: colors.errorText) }
    static var accent: Color { Color(argb: colors.accent) }
    static var accentFill: Color { Color(argb: colors.accentFill) }
    static var talking: Color { Color(argb: colors.talking) }
    static var sender: Color { Color(argb: colors.sender) }
    static var red: Color { Color(argb: colors.red) }
    static var redButton: Color { Color(argb: colors.redButton) }
    static var green: Color { Color(argb: colors.green) }
    static var amber: Color { Color(argb: colors.amber) }
    static var afk: Color { Color(argb: colors.afk) }
    static var afkBg: Color { Color(argb: colors.afkBg) }
    static var afkBorder: Color { Color(argb: colors.afkBorder) }
    static var you: Color { Color(argb: colors.you) }
    static var youBorder: Color { Color(argb: colors.youBorder) }
    static var share: Color { Color(argb: colors.share) }
    static var watch: Color { Color(argb: colors.watch) }
    static var whisper: Color { Color(argb: colors.whisper) }
    static var spacerRepeat: Color { Color(argb: colors.spacerRepeat) }
    static var spacerLine: Color { Color(argb: colors.spacerLine) }
    static var info: Color { Color(argb: colors.info) }
    static var popTop: Color { Color(argb: colors.popTop) }
    static var popBottom: Color { Color(argb: colors.popBottom) }
    static var popEdge: Color { Color(argb: colors.popEdge) }
    static var popField: Color { Color(argb: colors.popField) }
}

extension Font {
    /// A system font in the size chosen in Settings, UI.
    static func ts(_ size: CGFloat, weight: Font.Weight = .regular, design: Font.Design = .default) -> Font {
        .system(size: Ts.size(size), weight: weight, design: design)
    }
}

extension View {
    /// The keyboard, the menus and the status bar follow the app's theme.
    /// Arabic and Persian are mirrored, right to left.
    func tsScheme() -> some View {
        preferredColorScheme(Ts.look.light ? .light : .dark).environment(\.layoutDirection, Tr.rightToLeft ? .rightToLeft : .leftToRight)
    }

    /// A rounded box with a hairline edge, as the Android app's cards.
    func tsCard(_ fill: Color = Ts.card, radius: CGFloat = 12, border: Color = Ts.hairline) -> some View {
        self.background(RoundedRectangle(cornerRadius: radius).fill(fill))
            .overlay(RoundedRectangle(cornerRadius: radius).stroke(border, lineWidth: 1))
    }
}
