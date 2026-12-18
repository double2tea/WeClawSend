import AppKit
import SwiftUI

/// 高级简约：墨色标识 + 中性灰表面，强调色克制使用。
enum Brand {
    static let name = "WeClaw Send"
    static let shortName = "WeClaw"
    static let bundleID = "com.chacha.WeClawSend"
    static let websiteURL = URL(string: "https://weclaw-send.pages.dev/")!
    static let githubURL = URL(string: "https://github.com/double2tea/WeClawSend")!
    static let portfolioURL = URL(string: "https://zeezhi.pages.dev/from/weclaw-app")!
    static let supportEmailURL = URL(string: "mailto:double_tea@foxmail.com")!
    static let feedbackURL = URL(string: "https://my.feishu.cn/docx/ZBq3dUnj1o55Q3xfJrpc9hfRnlh")!

    /// 主强调：深墨，随深浅色微调
    static let accent = adaptiveColor(
        light: NSColor(srgbRed: 28 / 255, green: 28 / 255, blue: 30 / 255, alpha: 1),
        dark: NSColor(srgbRed: 245 / 255, green: 245 / 255, blue: 247 / 255, alpha: 1)
    )
    /// 按钮填充（浅色模式用墨色，保证对比）
    static let action = Color(red: 28 / 255, green: 28 / 255, blue: 30 / 255)
    /// 系统控件强调色：跟随用户外观与辅助功能设置。
    static let controlAccent = Color(nsColor: .controlAccentColor)

    /// Logo：纯墨底 + 白飞机
    static let logoTop = Color(red: 42 / 255, green: 42 / 255, blue: 46 / 255)
    static let logoMid = Color(red: 28 / 255, green: 28 / 255, blue: 30 / 255)
    static let logoBottom = Color(red: 18 / 255, green: 18 / 255, blue: 20 / 255)
    static let logoInk = Color.white

    // Opaque, appearance-aware bases keep labels readable over any desktop.
    static let panelSurface = Color(nsColor: .windowBackgroundColor)
    static let popoverSurface = adaptiveColor(
        light: NSColor(srgbRed: 0.99, green: 0.99, blue: 0.995, alpha: 1),
        dark: NSColor(srgbRed: 0.12, green: 0.12, blue: 0.13, alpha: 1)
    )
    static let floatingSurface = Color(nsColor: .controlBackgroundColor)
    static let surface = adaptiveColor(
        light: NSColor(srgbRed: 0.94, green: 0.945, blue: 0.955, alpha: 1),
        dark: NSColor(srgbRed: 0.17, green: 0.175, blue: 0.19, alpha: 1)
    )
    static let surfaceElevated = adaptiveColor(
        light: NSColor(srgbRed: 0.90, green: 0.91, blue: 0.925, alpha: 1),
        dark: NSColor(srgbRed: 0.22, green: 0.23, blue: 0.25, alpha: 1)
    )
    static let hairline = Color.primary.opacity(0.14)
    static let tabPillFill = adaptiveColor(
        light: NSColor.white,
        dark: NSColor(srgbRed: 0.28, green: 0.29, blue: 0.32, alpha: 1)
    )
    static let tabPillBorder = adaptiveColor(
        light: NSColor.black.withAlphaComponent(0.07),
        dark: NSColor.white.withAlphaComponent(0.12)
    )

    static let success = adaptiveColor(
        light: NSColor(srgbRed: 0.13, green: 0.40, blue: 0.27, alpha: 1),
        dark: NSColor(srgbRed: 0.49, green: 0.86, blue: 0.66, alpha: 1)
    )
    static let danger = adaptiveColor(
        light: NSColor(srgbRed: 0.69, green: 0.15, blue: 0.12, alpha: 1),
        dark: NSColor(srgbRed: 1.00, green: 0.56, blue: 0.53, alpha: 1)
    )
    static let warning = adaptiveColor(
        light: NSColor(srgbRed: 0.53, green: 0.33, blue: 0.09, alpha: 1),
        dark: NSColor(srgbRed: 0.96, green: 0.78, blue: 0.46, alpha: 1)
    )

    static let fileInk = Color.secondary
    static let fileVideo = Color.secondary
    static let fileAudio = Color.secondary
    static let fileDoc = Color.secondary

    static let panelWidth: CGFloat = 396
    static let panelHeight: CGFloat = 520
    static let pageInset: CGFloat = 16
    static let headerHeight: CGFloat = 50
    static let radiusWindow: CGFloat = 20
    static let radiusCard: CGFloat = 12
    static let radiusControl: CGFloat = 10
    static let radiusChip: CGFloat = 100

    enum Motion {
        static let hover = Animation.easeOut(duration: 0.14)
        static let quick = Animation.smooth(duration: 0.16, extraBounce: 0)
        static let page = Animation.easeOut(duration: 0.18)
        static let panelDuration: TimeInterval = 0.20
        static let panel = Animation.timingCurve(0.32, 0.72, 0, 1, duration: panelDuration)
        static var windowTiming: CAMediaTimingFunction {
            CAMediaTimingFunction(controlPoints: 0.32, 0.72, 0, 1)
        }
    }

    private static func adaptiveColor(light: NSColor, dark: NSColor) -> Color {
        Color(
            nsColor: NSColor(name: nil) { appearance in
                appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            }
        )
    }

    static var menuBarImage: NSImage {
        if let image = Bundle.main.image(forResource: "MenuBarIcon") {
            let copy = image.copy() as? NSImage ?? image
            copy.isTemplate = true
            copy.size = NSSize(width: 19, height: 19)
            return copy
        }
        let fallback = NSImage(
            systemSymbolName: "paperplane.fill",
            accessibilityDescription: Brand.name
        ) ?? NSImage()
        fallback.isTemplate = true
        return fallback
    }

    static let githubMarkImage: NSImage = {
        let svg = #"<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24"><path d="M10.226 17.284c-2.965-.36-5.054-2.493-5.054-5.256 0-1.123.404-2.336 1.078-3.144-.292-.741-.247-2.314.09-2.965.898-.112 2.111.36 2.83 1.01.853-.269 1.752-.404 2.853-.404 1.1 0 1.999.135 2.807.382.696-.629 1.932-1.1 2.83-.988.315.606.36 2.179.067 2.942.72.854 1.101 2 1.101 3.167 0 2.763-2.089 4.852-5.098 5.234.763.494 1.28 1.572 1.28 2.807v2.336c0 .674.561 1.056 1.235.786 4.066-1.55 7.255-5.615 7.255-10.646C23.5 6.188 18.334 1 11.978 1 5.62 1 .5 6.188.5 12.545c0 4.986 3.167 9.12 7.435 10.669.606.225 1.19-.18 1.19-.786V20.63a2.9 2.9 0 0 1-1.078.224c-1.483 0-2.359-.808-2.987-2.313-.247-.607-.517-.966-1.034-1.033-.27-.023-.359-.135-.359-.27 0-.27.45-.471.898-.471.652 0 1.213.404 1.797 1.235.45.651.921.943 1.483.943.561 0 .92-.202 1.437-.719.382-.381.674-.718.944-.943"/></svg>"#
        guard let image = NSImage(data: Data(svg.utf8)) else {
            preconditionFailure("无法加载 GitHub 图标")
        }
        image.isTemplate = true
        return image
    }()
}

/// 顶栏小标识：仅此一处使用实心品牌标。
struct BrandMark: View {
    var size: CGFloat = 32
    var cornerRadius: CGFloat = 8

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [Brand.logoTop, Brand.logoBottom],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
            BrandPlaneGlyph(size: size * 0.58)
                .foregroundStyle(Brand.logoInk)
                .offset(x: size * 0.015, y: size * 0.01)
        }
        .frame(width: size, height: size)
        .accessibilityLabel(Brand.name)
    }
}

struct BrandPlaneGlyph: View {
    var size: CGFloat = 18

    var body: some View {
        BrandPlaneShape()
            .fill(style: FillStyle(eoFill: false, antialiased: true))
            .frame(width: size, height: size)
    }
}

private struct BrandPlaneShape: Shape {
    func path(in rect: CGRect) -> Path {
        let cx = rect.midX
        let cy = rect.midY
        let s = min(rect.width, rect.height)
        let ang = -14.0 * Double.pi / 180
        let cosA = CGFloat(Darwin.cos(ang))
        let sinA = CGFloat(Darwin.sin(ang))

        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            let xr = x * cosA - y * sinA
            let yr = x * sinA + y * cosA
            return CGPoint(x: cx + xr * s, y: cy + yr * s)
        }

        var path = Path()
        path.move(to: p(-0.50, 0.14))
        path.addLine(to: p(-0.22, 0.02))
        path.addLine(to: p(0.46, -0.30))
        path.addLine(to: p(0.10, 0.06))
        path.addLine(to: p(0.18, 0.44))
        path.addLine(to: p(-0.02, 0.12))
        path.addLine(to: p(-0.28, 0.20))
        path.closeSubpath()
        return path
    }
}

struct StatusChip: View {
    enum Kind {
        case ready, offline, busy, checking

        var color: Color {
            switch self {
            case .ready: Brand.success
            case .offline: Brand.danger
            case .busy: Brand.accent
            case .checking: Color.secondary
            }
        }
    }

    let kind: Kind
    let text: String

    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(kind.color)
                .frame(width: 6, height: 6)
            Text(text)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(
            Capsule(style: .continuous)
                .fill(Color.primary.opacity(0.04))
        )
    }
}

struct SectionCard<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: Brand.radiusCard, style: .continuous)
                .fill(Brand.surface)
        )
        .overlay {
            RoundedRectangle(cornerRadius: Brand.radiusCard, style: .continuous)
                .stroke(Brand.hairline, lineWidth: 1)
        }
    }
}

extension View {
    func matteChrome<S: Shape>(in shape: S, tint: Color? = nil) -> some View {
        background {
            shape.fill(Brand.floatingSurface)
                .overlay { shape.fill(tint?.opacity(0.10) ?? Brand.surface.opacity(0.75)) }
        }
    }
}


/// A common page header for popover destinations.
struct PanelPageHeader<Trailing: View>: View {
    let title: String
    var subtitle: String? = nil
    let back: () -> Void
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(spacing: 8) {
            Button(action: back) {
                Image(systemName: "chevron.left")
            }
            .buttonStyle(PanelActionStyle(role: .quiet, iconOnly: true))
            .accessibilityLabel("返回")
            .help("返回发送")

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 15, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            trailing()
        }
        .padding(.horizontal, Brand.pageInset)
        .frame(height: Brand.headerHeight)
    }
}

/// Quiet actions only gain a background on interaction; a filled control is reserved for the primary action.
struct PanelActionStyle: ButtonStyle {
    enum Role { case quiet, tonal, primary, warning }

    let role: Role
    var iconOnly = false

    func makeBody(configuration: Configuration) -> some View {
        Chrome(configuration: configuration, role: role, iconOnly: iconOnly)
    }

    private struct Chrome: View {
        let configuration: Configuration
        let role: Role
        let iconOnly: Bool
        @Environment(\.isEnabled) private var enabled
        @State private var hovered = false

        private var foreground: Color {
            if role == .primary && enabled { return Brand.panelSurface }
            if role == .warning { return Brand.warning }
            return iconOnly ? .secondary : .primary
        }

        private var background: Color {
            guard enabled else { return role == .primary ? Brand.surface : .clear }
            if role == .primary {
                return Brand.accent.opacity(configuration.isPressed ? 0.73 : hovered ? 0.88 : 1)
            }
            let tint = role == .warning ? Brand.warning : Color.primary
            if configuration.isPressed { return tint.opacity(0.16) }
            if hovered { return tint.opacity(0.10) }
            if role == .tonal || role == .warning { return tint.opacity(0.065) }
            return .clear
        }

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: 8)
            configuration.label
                .font(.system(size: iconOnly ? 12 : 11.5, weight: .semibold))
                .symbolRenderingMode(.monochrome)
                .foregroundStyle(foreground)
                .padding(.horizontal, iconOnly ? 0 : 9)
                .frame(minWidth: 29, minHeight: 29)
                .background(background, in: shape)
                .contentShape(shape)
                .opacity(enabled ? 1 : 0.48)
                .onHover { hovered = $0 }
        }
    }
}


/// Only mounted while work is active. SwiftUI cancels the delay when the task finishes.
struct InlineActivity: View {
    let label: String
    var showsLabel = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var visible = false

    var body: some View {
        HStack(spacing: 6) {
            ZStack {
                if visible {
                    if reduceMotion {
                        Image(systemName: "hourglass")
                    } else {
                        ProgressView().controlSize(.mini)
                    }
                }
            }
            .frame(width: 14, height: 14)
            if visible && showsLabel {
                Text(label).font(.system(size: 12))
            }
        }
        .foregroundStyle(.secondary)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityHidden(!visible)
        .allowsHitTesting(false)
        .task {
            visible = false
            do { try await Task.sleep(for: .milliseconds(240)) } catch { return }
            guard !Task.isCancelled else { return }
            visible = true
        }
    }
}
