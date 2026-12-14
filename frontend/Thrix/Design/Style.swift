import CoreText
import SwiftUI

// The design bible's colours, type and buttons.

extension Color {
    static let ink = Color(hex: 0x111111)
    static let paper = Color(hex: 0xF4F3F0)
    static let muted = Color(hex: 0x5F5F5F)
    static let hairline = Color(hex: 0xEEEEEE)
    static let outline = Color(hex: 0xDDDDDD)
    /// Dashed outlines and input borders.
    static let line = Color(hex: 0x8C8A85)
    /// Where a photo will be, once it loads.
    static let blank = Color(hex: 0xE6E3DC)
    static let off = Color(hex: 0xD3D1CC)
    /// Behind an icon in a card.
    static let well = Color(hex: 0xEEEDE9)
    /// Days and arrows that can't be picked.
    static let unavailable = Color(hex: 0xC4C2BD)
    static let danger = Color(hex: 0xB33525)
    /// Map pins: the same red as `danger`, named for what it marks.
    static let pin = Color(hex: 0xB33525)
    static let dangerOutline = Color(hex: 0xF0C9C2)

    private init(hex: UInt32) {
        self.init(
            red: Double(hex >> 16 & 0xFF) / 255,
            green: Double(hex >> 8 & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255)
    }
}

extension Font {
    /// Manrope, growing with the person's text size setting.
    static func manrope(_ size: CGFloat, _ weight: Font.Weight) -> Font {
        .custom("Manrope", size: size, relativeTo: .body).weight(weight)
    }

    static let display = manrope(30, .semibold)
    static let title20 = manrope(20, .semibold)
    static let cardTitle = manrope(18, .semibold)
    static let button = manrope(17, .bold)
    static let body15 = manrope(15, .medium)
    static let label = manrope(15, .bold)
    static let small = manrope(13, .regular)

    /// Call once, before any text is drawn.
    static func registerManrope() {
        guard let url = Bundle.main.url(forResource: "Manrope", withExtension: "ttf") else { return }
        CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
    }
}

/// The one black pill per screen, for its main action.
struct MainButtonStyle: ButtonStyle {
    var font = Font.button
    var height: CGFloat = 62
    var padding: CGFloat = 20

    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(font)
            .padding(.horizontal, padding)
            .frame(maxWidth: .infinity, minHeight: height)
            .foregroundStyle(isEnabled ? .white : .muted)
            .background(isEnabled ? Color.ink : .off, in: .capsule)
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

/// A button's words, or a spinner while it works. With `keepsWords`, the words stay
/// beside the spinner, for a button that says how far it's got.
struct BusyLabel: View {
    let text: String
    let isBusy: Bool
    var keepsWords = false

    init(_ text: String, isBusy: Bool, keepsWords: Bool = false) {
        self.text = text
        self.isBusy = isBusy
        self.keepsWords = keepsWords
    }

    var body: some View {
        if isBusy, keepsWords {
            HStack(spacing: 10) {
                ProgressView()
                Text(text)
            }
        } else if isBusy {
            ProgressView().accessibilityLabel(text)
        } else {
            Text(text)
        }
    }
}

/// A white pill, for everything else.
struct PlainPillButtonStyle: ButtonStyle {
    var font = Font.manrope(15, .semibold)
    var height: CGFloat = 54
    var color = Color.ink
    var border = Color.outline

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(font)
            .padding(.horizontal, 20)
            .frame(maxWidth: .infinity, minHeight: height)
            .foregroundStyle(color)
            .background(.white, in: .capsule)
            .overlay(Capsule().strokeBorder(border))
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

/// A round icon button, such as Back.
struct IconButtonStyle: ButtonStyle {
    var size: CGFloat = 46

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: size * 18 / 46, weight: .medium))
            .foregroundStyle(Color.ink)
            .frame(width: size, height: size)
            .background(.white, in: .circle)
            .overlay(Circle().strokeBorder(.black.opacity(0.06)))
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

/// The big heading at the top of a screen.
struct DisplayHeading: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.display)
            .kerning(-0.6)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A line of red text, also read out by VoiceOver when it appears.
struct ProblemLine: View {
    let text: String
    var font = Font.small

    var body: some View {
        Text(text)
            .font(font)
            .foregroundStyle(Color.danger)
            .onAppear { AccessibilityNotification.Announcement(text).post() }
    }
}

extension View {
    /// A white card with rounded corners.
    func card() -> some View {
        background(.white, in: .rect(cornerRadius: 28))
            .overlay(RoundedRectangle(cornerRadius: 28).strokeBorder(.black.opacity(0.05)))
    }
}
