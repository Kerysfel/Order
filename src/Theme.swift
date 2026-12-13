import SwiftUI

// The property wrapper also supports toolchains whose SwiftUI macros cannot run.
typealias PlannerState<Value> = SwiftUI.State<Value>

enum PlannerAccent: String, CaseIterable, Identifiable {
    case blue, graphite, violet, green
    var id: Self { self }

    var title: String {
        switch self {
        case .blue: "Синий"
        case .graphite: "Графит"
        case .violet: "Фиолетовый"
        case .green: "Зелёный"
        }
    }

    func color(dark: Bool) -> Color {
        switch self {
        case .blue: Color(hex: dark ? "#9ABFFF" : "#2554A9")
        case .graphite: Color(hex: dark ? "#C5CCD8" : "#48576D")
        case .violet: Color(hex: dark ? "#C7B4FA" : "#6944A6")
        case .green: Color(hex: dark ? "#A1D4BD" : "#286B53")
        }
    }

    func soft(dark: Bool) -> Color {
        switch self {
        case .blue: Color(hex: dark ? "#253652" : "#DFEAFE")
        case .graphite: Color(hex: dark ? "#303947" : "#E4E9F0")
        case .violet: Color(hex: dark ? "#3A3153" : "#EDE5FB")
        case .green: Color(hex: dark ? "#253D35" : "#DDEFE6")
        }
    }
}

struct PlannerPalette {
    let dark: Bool
    let accentStyle: PlannerAccent
    var nav: Color { Color(hex: dark ? "#1A202B" : "#E9EDF4") }
    var background: Color { Color(hex: dark ? "#141923" : "#F5F7FB") }
    var surface: Color { Color(hex: dark ? "#202734" : "#FFFFFF") }
    var border: Color { Color(hex: dark ? "#353F50" : "#D8E0EC") }
    var text: Color { Color(hex: dark ? "#E9EDF4" : "#1C283B") }
    var muted: Color { Color(hex: dark ? "#B2BDD0" : "#4D5C71") }
    var faint: Color { Color(hex: dark ? "#9CAAC0" : "#5D6A7E") }
    var accent: Color { accentStyle.color(dark: dark) }
    var accentSoft: Color { accentStyle.soft(dark: dark) }
    var hero: Color { accentSoft }
    var danger: Color { Color(hex: dark ? "#FFA496" : "#A13730") }
    var success: Color { Color(hex: dark ? "#A3D3AC" : "#315F3D") }

    func project(_ value: String) -> Color {
        switch value.lowercased() {
        case "#424242": Color(hex: dark ? "#A8A4AA" : "#66616B")
        case "#ffeb3b": Color(hex: dark ? "#EDD16D" : "#8A6812")
        default: Color(hex: value)
        }
    }
}

extension Color {
    init(hex value: String) {
        let cleaned = value.hasPrefix("#") ? String(value.dropFirst()) : value
        let rgb = UInt64(cleaned, radix: 16) ?? 0x9974C8
        self.init(red: Double(rgb >> 16 & 255) / 255, green: Double(rgb >> 8 & 255) / 255,
                  blue: Double(rgb & 255) / 255)
    }
}

struct BrandMark: View {
    var size: CGFloat = 34
    let palette: PlannerPalette

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.26)
            .fill(palette.accent)
            .overlay {
                VStack(alignment: .leading, spacing: size * 0.105) {
                    Capsule().frame(width: size * 0.36, height: size * 0.063)
                    Capsule().frame(width: size * 0.49, height: size * 0.063)
                    Capsule().frame(width: size * 0.29, height: size * 0.063)
                }
                .foregroundStyle(palette.background)
                .rotationEffect(.degrees(-11))
            }
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

struct IconControl: View {
    let icon: String
    let label: String
    let palette: PlannerPalette
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(palette.text)
                .frame(width: 31, height: 30)
                .background(palette.surface, in: RoundedRectangle(cornerRadius: 7))
                .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(palette.border, lineWidth: 1) }
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }
}
