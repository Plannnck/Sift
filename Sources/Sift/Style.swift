import SwiftUI
import SiftCore

extension Color {
    init(_ rgb: UInt32) {
        self.init(.sRGB, red: Double((rgb >> 16) & 255) / 255, green: Double((rgb >> 8) & 255) / 255,
                  blue: Double(rgb & 255) / 255, opacity: 1)
    }
    static func pair(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            NSColor(Color(appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light))
        })
    }
    static let ink = pair(0x142F3A, 0xEFF8F8)
    static let muted = pair(0x576D78, 0xACBFCA)
    static let canvas = pair(0xF4F7F8, 0x152328)
    static let paper = pair(0xFFFFFF, 0x203138)
    static let line = pair(0xE1E8EB, 0x33464E)
    static let tide = pair(0x04746F, 0x67E0CB)
    static let ocean = pair(0x316BCD, 0x8FBDFE)
    static let iris = pair(0x7751C9, 0xC2A4FF)
    static let coral = pair(0xCA4C59, 0xFF8C9C)
    static let copper = pair(0x975904, 0xFFBB66)
}

func bytes(_ n: Int64) -> String {
    ByteCountFormatter.string(fromByteCount: n, countStyle: .file)
}

func percent(_ fraction: Double?) -> String {
    guard let fraction else { return "—" }
    return "\(Int((fraction * 100).rounded()))%"
}

func quantity(_ count: Int, _ noun: String) -> String { "\(count) \(noun)" + (count == 1 ? "" : "s") }

extension View {
    func card(_ radius: CGFloat = 15) -> some View {
        self.background(Color.paper, in: RoundedRectangle(cornerRadius: radius))
            .overlay(RoundedRectangle(cornerRadius: radius).strokeBorder(Color.line, lineWidth: 0.7))
            .shadow(color: .black.opacity(0.028), radius: 2, y: 1)
    }
    func captionStyle() -> some View {
        font(.system(size: 12)).foregroundStyle(Color.muted).lineSpacing(2)
    }
}

struct Glyph: View {
    let symbol: String
    let color: Color
    var size: CGFloat = 34
    var body: some View {
        Image(systemName: symbol).font(.system(size: size * 0.48, weight: .medium))
            .foregroundStyle(color)
            .frame(width: size, height: size)
            .background(color.opacity(0.115), in: RoundedRectangle(cornerRadius: size * 0.32))
    }
}

struct IconButton: View {
    let symbol: String, label: String
    let action: () -> Void
    @State private var hovered = false
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 15, weight: .medium))
                .foregroundStyle(hovered ? Color.ink : Color.muted)
                .frame(width: 28, height: 28)
                .background(hovered ? Color.muted.opacity(0.1) : .clear, in: Circle())
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hovered = $0 }.accessibilityLabel(label).help(label)
    }
}

struct Primary: View {
    let label: String, symbol: String
    var destructive = false
    let action: () -> Void
    @Environment(\.isEnabled) private var enabled
    @State private var hover = false
    var body: some View {
        let colors = destructive ? [Color(0xBB3949), Color(0xAC3443)] : [Color(0x07827A), Color(0x076C70)]
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: symbol).font(.system(size: 14, weight: .semibold))
                Text(label).font(.system(size: 14, weight: .semibold))
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity).frame(height: 42)
            .background(LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing),
                        in: RoundedRectangle(cornerRadius: 12))
            .brightness(hover && enabled ? 0.045 : 0)
            .shadow(color: colors[1].opacity(0.14), radius: 3, y: 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).opacity(enabled ? 1 : 0.48).onHover { hover = $0 }
    }
}

struct Shortcut: View {
    let symbol: String, color: Color, title: String, detail: String
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 11) {
                Glyph(symbol: symbol, color: color)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(Color.ink)
                    Text(detail).captionStyle().lineLimit(1).minimumScaleFactor(0.9)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.muted)
            }
            .padding(.horizontal, 14).frame(height: 58)
            .background(hover ? color.opacity(0.065) : .clear).contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hover = $0 }
    }
}

struct Meter: View {
    let value: Double
    var color: Color = .tide
    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(color.opacity(0.16))
                Capsule().fill(color).frame(width: proxy.size.width * max(0, min(1, value)))
            }
        }.frame(height: 6).accessibilityHidden(true)
    }
}

struct Note: View {
    let text: String
    var symbol = "info.circle"
    var tint: Color = .muted
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: symbol).foregroundStyle(tint)
            Text(text).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
        }.captionStyle()
    }
}
