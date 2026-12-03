import SwiftUI

enum Theme {
    // Asphalt base, one cobalt accent, one colour per kind of data.
    static let bg = Color(red: 0.051, green: 0.063, blue: 0.082)
    static let surface = Color(red: 0.090, green: 0.110, blue: 0.141)
    static let line = Color(red: 0.149, green: 0.176, blue: 0.220)
    static let accent = Color(red: 0.357, green: 0.486, blue: 1.0)
    static let danger = Color(red: 1.0, green: 0.36, blue: 0.40)

    static let pace = Color(red: 0.208, green: 0.839, blue: 0.722)
    static let hr = Color(red: 1.0, green: 0.36, blue: 0.42)
    static let elev = Color(red: 0.902, green: 0.710, blue: 0.400)
    static let cad = Color(red: 0.690, green: 0.549, blue: 1.0)
    static let pow = Color(red: 1.0, green: 0.824, blue: 0.290)

    static let zones: [Color] = [
        Color(red: 0.56, green: 0.62, blue: 0.70),
        Color(red: 0.30, green: 0.62, blue: 1.0),
        Color(red: 0.25, green: 0.82, blue: 0.50),
        Color(red: 1.0, green: 0.68, blue: 0.25),
        Color(red: 1.0, green: 0.36, blue: 0.40)
    ]

    /// Cold (0) to hot (1) colour for route heat maps.
    static func heat(_ t: Double) -> Color {
        Color(hue: 0.62 * (1 - min(max(t, 0), 1)), saturation: 0.85, brightness: 1.0)
    }
}

extension View {
    func card() -> some View {
        self.padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.surface)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

struct SolidButton: ButtonStyle {
    var color: Color = Theme.accent

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(Color.white)
            .padding(.vertical, 16)
            .frame(maxWidth: .infinity)
            .background(color.opacity(configuration.isPressed ? 0.7 : 1))
            .clipShape(Capsule())
    }
}

struct StatTile: View {
    let title: String
    let value: String
    var unit: String = ""
    var color: Color = .white

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.footnote)
                .foregroundStyle(Color.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value)
                    .font(.system(size: 32, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(color)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                if !unit.isEmpty {
                    Text(unit)
                        .font(.footnote)
                        .foregroundStyle(Color.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct SettingSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step: Double = 1
    var unit: String = "s"
    var offAtZero = true

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                Spacer()
                Text(label)
                    .foregroundStyle(Color.secondary)
                    .monospacedDigit()
            }
            Slider(value: $value, in: range, step: step)
        }
    }

    private var label: String {
        if offAtZero && value == 0 { return "Off" }
        let text = value.rounded() == value ? String(Int(value)) : String(format: "%.1f", value)
        return "\(text) \(unit)"
    }
}
