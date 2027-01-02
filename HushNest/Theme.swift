import SwiftUI

enum Palette {
    static let accent = Color("AccentColor")
    static let background = Color("LaunchBackground")
    static let card = Color("CardBackground")
    static let onAccent = Color("OnAccent")
    static let ink = Color.primary
}

struct NestCard<Content: View>: View {
    @Environment(\.nestTheme) private var theme
    let content: Content
    /// 以统一的间距和材质包裹卡片内容。
    init(@ViewBuilder content: () -> Content) { self.content = content() }
    var body: some View {
        content.padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(theme.card, in: RoundedRectangle(cornerRadius: 16))
    }
}

struct NestButtonStyle: ButtonStyle {
    @Environment(\.nestTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var secondary = false
    /// 保留系统按钮语义，同时为按下状态提供清晰的视觉反馈。
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.headline)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 16).padding(.vertical, 16)
            .frame(maxWidth: .infinity, minHeight: 54)
            .foregroundStyle(secondary ? theme.accent : Palette.onAccent)
            .background(secondary ? theme.accent.opacity(0.1) : theme.accent, in: RoundedRectangle(cornerRadius: 14))
            .opacity(configuration.isPressed ? 0.72 : 1)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.98 : 1)
            .contentShape(RoundedRectangle(cornerRadius: 14))
    }
}

struct SectionCaption: View {
    @Environment(\.nestTheme) private var theme
    let title: String
    let subtitle: String
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.headline)
            Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
                .lineSpacing(3).fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct NestThemeKey: EnvironmentKey { static let defaultValue = AppTheme.forest }
extension EnvironmentValues {
    var nestTheme: AppTheme {
        get { self[NestThemeKey.self] }
        set { self[NestThemeKey.self] = newValue }
    }
}

extension AppTheme {
    var accent: Color {
        switch self {
        case .forest: Palette.accent
        case .ocean: adaptive(light: 0x235B78, dark: 0x9DCFE8)
        case .dusk: adaptive(light: 0x69507E, dark: 0xD6B9EB)
        case .rose: adaptive(light: 0x8B455B, dark: 0xF0B8C8)
        }
    }
    var background: Color {
        switch self {
        case .forest: Palette.background
        case .ocean: adaptive(light: 0xF1F6F8, dark: 0x101C24)
        case .dusk: adaptive(light: 0xF6F2F8, dark: 0x1D1726)
        case .rose: adaptive(light: 0xFAF2F3, dark: 0x25181D)
        }
    }
    var card: Color { self == .forest ? Palette.card : adaptive(light: 0xFFFFFF, dark: 0x2B2D34) }

    /// 依系统明暗外观提供主题颜色，保持前景文字可读。
    private func adaptive(light: UInt32, dark: UInt32) -> Color {
        #if os(macOS)
        Color(nsColor: NSColor(name: nil) { appearance in
            let hex = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat((hex >> 16) & 255) / 255,
                           green: CGFloat((hex >> 8) & 255) / 255,
                           blue: CGFloat(hex & 255) / 255, alpha: 1)
        })
        #else
        Color(uiColor: UIColor { traits in
            let hex = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat((hex >> 16) & 255) / 255,
                           green: CGFloat((hex >> 8) & 255) / 255,
                           blue: CGFloat(hex & 255) / 255, alpha: 1)
        })
        #endif
    }
}

extension View {
    /// Mac 使用原生工具栏与固定的可读宽度，移动设备沿用紧凑标题。
    func nestTitle(_ title: String) -> some View {
        #if os(macOS)
        navigationTitle(title).frame(minWidth: 500, idealWidth: 550, minHeight: 400, idealHeight: 530)
        #else
        navigationTitle(title).navigationBarTitleDisplayMode(.inline)
        #endif
    }
}

/// 表盘中的日轮和山脊仅作装饰，进度沿外圈顺时针标示。
struct RestDial: View {
    @Environment(\.nestTheme) private var theme
    var progress: Double = 1

    var body: some View {
        Canvas { context, size in
            let scale = size.width / 300
            context.scaleBy(x: scale, y: scale)
            let center = CGPoint(x: 150, y: 150)
            let ink = theme.accent
            let rim = CGRect(x: 5, y: 5, width: 290, height: 290)
            context.fill(Path(ellipseIn: rim), with: .color(theme.card))
            context.stroke(Path(ellipseIn: rim), with: .color(ink.opacity(0.16)), lineWidth: 2)
            var arc = Path()
            arc.addArc(center: center, radius: 145, startAngle: .degrees(-90),
                       endAngle: .degrees(360 * progress - 90), clockwise: false)
            context.stroke(arc, with: .color(ink), lineWidth: 2)
            for i in 0..<60 {
                let angle = Double(i) * .pi / 30
                let major = i.isMultiple(of: 5)
                var tick = Path()
                tick.move(to: CGPoint(x: 150 + 136 * cos(angle), y: 150 + 136 * sin(angle)))
                tick.addLine(to: CGPoint(x: 150 + (major ? 125 : 131) * cos(angle), y: 150 + (major ? 125 : 131) * sin(angle)))
                context.stroke(tick, with: .color(ink.opacity(major ? 0.8 : 0.38)), lineWidth: major ? 2 : 1)
            }
            let gold = Color(red: 0.92, green: 0.60, blue: 0.27)
            let angle = 2 * Double.pi * progress
            context.fill(Path(ellipseIn: CGRect(x: 145 + 145 * sin(angle), y: 145 - 145 * cos(angle), width: 10, height: 10)), with: .color(gold))
            context.clip(to: Path(ellipseIn: CGRect(x: 30, y: 30, width: 240, height: 240)))
            context.fill(Path(ellipseIn: CGRect(x: 148, y: 185, width: 36, height: 36)), with: .color(gold))
            for (height, left, right, opacity) in [(201.0, 160.0, 242.0, 0.22), (215, 262, 153, 0.46), (236, 182, 286, 0.85)] {
                var ridge = Path()
                ridge.move(to: CGPoint(x: 30, y: height))
                ridge.addQuadCurve(to: CGPoint(x: 150, y: height), control: CGPoint(x: 75, y: left))
                ridge.addQuadCurve(to: CGPoint(x: 270, y: height), control: CGPoint(x: 223, y: right))
                ridge.addLine(to: CGPoint(x: 270, y: 275))
                ridge.addLine(to: CGPoint(x: 30, y: 275))
                context.fill(ridge, with: .color(theme.card))
                context.fill(ridge, with: .color(ink.opacity(opacity)))
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }
}
