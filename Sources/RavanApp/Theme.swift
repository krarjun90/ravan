import AppKit
import SwiftUI

enum Look: Equatable {
    case gold, white, transparent
}

enum DrawerStyle: String, CaseIterable {
    case automatic, gold, white, transparent

    var title: String { rawValue.capitalized }

    func look(systemIsDark: Bool) -> Look {
        switch self {
        case .automatic: systemIsDark ? .gold : .white
        case .gold: .gold
        case .white: .white
        case .transparent: .transparent
        }
    }
}

struct Theme {
    let ground: Color
    let openRow: Color
    let line: Color
    let text: Color
    let soft: Color
    let fill: Color
    let fillHover: Color
    let edge: Color
    let field: Color
    let suggestsInGold: Bool
    let appearance: NSAppearance?

    static let goldFill = LinearGradient(colors: [Color(hex: 0xF6D48A), Color(hex: 0xD9A040)], startPoint: .top, endPoint: .bottom)
    static let ink = Color(hex: 0x231204)

    private static let gold = Theme(ground: Color(hex: 0x15110C), openRow: Color(hex: 0x1F1912), line: Color(hex: 0x372C1D), text: Color(hex: 0xF5E9D0),
                                    soft: Color(hex: 0xB09E80), fill: Color(hex: 0x2C2419), fillHover: Color(hex: 0x3B3021), edge: Color(hex: 0x4C3D28),
                                    field: Color(hex: 0x0F0C08), suggestsInGold: true, appearance: NSAppearance(named: .darkAqua))
    private static let white = Theme(ground: .white, openRow: .white, line: Color(hex: 0xE6E6E8), text: Color(hex: 0x1D1D1F),
                                     soft: Color(hex: 0x6A6A70), fill: Color(hex: 0xF2F2F4), fillHover: Color(hex: 0xE8E8EB), edge: Color(hex: 0xDEDEE2),
                                     field: .white, suggestsInGold: true, appearance: NSAppearance(named: .aqua))
    private static let transparent = Theme(ground: .clear, openRow: .primary.opacity(0.05), line: .primary.opacity(0.15), text: .primary,
                                           soft: .primary.opacity(0.7), fill: .primary.opacity(0.1), fillHover: .primary.opacity(0.16), edge: .clear,
                                           field: Color(nsColor: .textBackgroundColor), suggestsInGold: false, appearance: nil)

    static func of(_ look: Look) -> Theme {
        switch look {
        case .gold: gold
        case .white: white
        case .transparent: transparent
        }
    }
}

struct DrawerShape: Shape {
    static let radius: CGFloat = 18
    let arrowX: CGFloat?

    func path(in rect: CGRect) -> Path {
        let body = rect.insetBy(dx: -0.5, dy: -0.5)
        let x = min(max(arrowX ?? body.midX, body.minX + 40), body.maxX - 40)
        let base = body.minY + 1
        let tip = body.minY - 11.5
        var arrow = Path()
        arrow.move(to: CGPoint(x: x - 21, y: base))
        arrow.addCurve(to: CGPoint(x: x - 4, y: tip + 1.5), control1: CGPoint(x: x - 12, y: base), control2: CGPoint(x: x - 9, y: tip + 5))
        arrow.addQuadCurve(to: CGPoint(x: x + 4, y: tip + 1.5), control: CGPoint(x: x, y: tip - 1))
        arrow.addCurve(to: CGPoint(x: x + 21, y: base), control1: CGPoint(x: x + 9, y: tip + 5), control2: CGPoint(x: x + 12, y: base))
        arrow.closeSubpath()
        return Path(roundedRect: body, cornerRadius: Self.radius, style: .continuous).union(arrow)
    }
}

private extension Color {
    init(hex: UInt32) {
        self.init(.sRGB, red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255)
    }
}

struct ChoiceButtonStyle: ButtonStyle {
    let theme: Theme
    let isSuggested: Bool
    @State private var isHovered = false

    private var isGold: Bool { isSuggested && theme.suggestsInGold }

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
            .foregroundStyle(isGold ? Theme.ink : theme.text)
            .background {
                RoundedRectangle(cornerRadius: 10)
                    .fill(isGold ? AnyShapeStyle(Theme.goldFill) : AnyShapeStyle(isHovered ? theme.fillHover : theme.fill))
                    .strokeBorder(isGold ? .clear : theme.edge)
            }
            .brightness(configuration.isPressed ? -0.08 : isGold && isHovered ? 0.05 : 0)
            .contentShape(Rectangle())
            .onHover { isHovered = $0 }
    }
}

struct SmallButtonStyle: ButtonStyle {
    let theme: Theme
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13))
            .padding(.horizontal, 12)
            .frame(height: 28)
            .foregroundStyle(theme.text)
            .background(RoundedRectangle(cornerRadius: 8).fill(configuration.isPressed ? theme.fillHover : theme.fill).strokeBorder(theme.edge))
            .opacity(isEnabled ? 1 : 0.4)
            .contentShape(Rectangle())
    }
}
