import Cocoa

/// 用户选择的主题模式
enum ThemeMode: String, Codable, CaseIterable {
    case light
    case dark
    case system

    var next: ThemeMode {
        switch self {
        case .light: return .dark
        case .dark: return .system
        case .system: return .light
        }
    }
}

/// 实际生效的主题
enum EffectiveTheme: String {
    case light
    case dark
}

/// 一套主题用到的全部颜色
struct ThemePalette {
    let effective: EffectiveTheme
    let panel: NSColor
    let sidebar: NSColor
    let elevated: NSColor
    let hover: NSColor
    let active: NSColor
    let input: NSColor
    let code: NSColor
    let borderSubtle: NSColor
    let borderStrong: NSColor
    /// 分隔线：取系统 separatorColor
    let separator: NSColor
    let textPrimary: NSColor
    let textSecondary: NSColor
    let textMuted: NSColor
    let accent: NSColor
    let accentSoft: NSColor
    let accentBorder: NSColor
    let success: NSColor
    let successSoft: NSColor
    let successBorder: NSColor
    let danger: NSColor
    let dangerSoft: NSColor
    let dangerBorder: NSColor
    let warning: NSColor
    let warningSoft: NSColor
    let warningBorder: NSColor
    let vermilion: NSColor
    let vermilionSoft: NSColor
    let vermilionBorder: NSColor
    // 毛玻璃弹框专用半透明层
    let glassOverlay: NSColor
    let glassBorder: NSColor
    let pillFill: NSColor
    let pillHoverFill: NSColor
    let pillBorder: NSColor
    let cardGlassFill: NSColor
    // 分段控件的轨道底色与选中段底色
    let segmentTrack: NSColor
    let segmentSelected: NSColor

    static let dark = ThemePalette(
        effective: .dark,
        panel: NSColor(hex: 0x1c1c1e),
        sidebar: NSColor(hex: 0x161618),
        elevated: NSColor(hex: 0x2c2c2e),
        hover: NSColor(white: 1, alpha: 0.07),
        active: NSColor(hex: 0x0a84ff, alpha: 0.22),
        input: NSColor(white: 1, alpha: 0.08),
        code: NSColor(white: 0, alpha: 0.22),
        borderSubtle: NSColor(white: 1, alpha: 0.09),
        borderStrong: NSColor(white: 1, alpha: 0.18),
        separator: .separatorColor,
        // 主文字取系统色；次要/弱化文字保留固定色——系统的 secondaryLabel/tertiaryLabel 是低透明度白色，
        // 毛玻璃被浅色背景提亮后会看不清
        textPrimary: .labelColor,
        textSecondary: NSColor(hex: 0xd0d0d5),
        textMuted: NSColor(hex: 0xbdbdc4),
        accent: NSColor(hex: 0x0a84ff),
        accentSoft: NSColor(hex: 0x0a84ff, alpha: 0.18),
        accentBorder: NSColor(hex: 0x0a84ff, alpha: 0.45),
        success: NSColor(hex: 0x30d158),
        successSoft: NSColor(hex: 0x30d158, alpha: 0.15),
        successBorder: NSColor(hex: 0x30d158, alpha: 0.34),
        danger: NSColor(hex: 0xff453a),
        dangerSoft: NSColor(hex: 0xff453a, alpha: 0.15),
        dangerBorder: NSColor(hex: 0xff453a, alpha: 0.36),
        warning: NSColor(hex: 0xffd60a),
        warningSoft: NSColor(hex: 0xffd60a, alpha: 0.15),
        warningBorder: NSColor(hex: 0xffd60a, alpha: 0.36),
        vermilion: NSColor(hex: 0xff6961),
        vermilionSoft: NSColor(hex: 0xff6961, alpha: 0.16),
        vermilionBorder: NSColor(hex: 0xff6961, alpha: 0.38),
        glassOverlay: NSColor(hex: 0x161618, alpha: 0.32),
        glassBorder: .separatorColor,
        pillFill: NSColor(white: 1, alpha: 0.09),
        pillHoverFill: NSColor(white: 1, alpha: 0.16),
        pillBorder: NSColor(white: 1, alpha: 0.12),
        cardGlassFill: NSColor(white: 0, alpha: 0.20),
        segmentTrack: NSColor(white: 1, alpha: 0.06),
        segmentSelected: NSColor(white: 1, alpha: 0.18)
    )

    static let light = ThemePalette(
        effective: .light,
        panel: NSColor(hex: 0xf7f7f9),
        sidebar: NSColor(hex: 0xf0f1f4),
        elevated: NSColor(hex: 0xffffff),
        hover: NSColor(white: 0, alpha: 0.048),
        active: NSColor(hex: 0x007aff, alpha: 0.13),
        input: NSColor(white: 1, alpha: 0.68),
        code: NSColor(white: 1, alpha: 0.56),
        borderSubtle: NSColor(white: 0, alpha: 0.075),
        borderStrong: NSColor(white: 0, alpha: 0.15),
        separator: .separatorColor,
        // 主文字取系统色；次要/弱化文字用固定灰——系统的 secondaryLabel/tertiaryLabel 透明度较高，
        // 毛玻璃被背景拉暗后会看不清
        textPrimary: .labelColor,
        textSecondary: NSColor(hex: 0x38383d),
        textMuted: NSColor(hex: 0x45454b),
        accent: NSColor(hex: 0x007aff),
        accentSoft: NSColor(hex: 0x007aff, alpha: 0.12),
        accentBorder: NSColor(hex: 0x007aff, alpha: 0.36),
        success: NSColor(hex: 0x28cd41),
        successSoft: NSColor(hex: 0x28cd41, alpha: 0.14),
        successBorder: NSColor(hex: 0x28cd41, alpha: 0.34),
        danger: NSColor(hex: 0xff3b30),
        dangerSoft: NSColor(hex: 0xff3b30, alpha: 0.12),
        dangerBorder: NSColor(hex: 0xff3b30, alpha: 0.32),
        warning: NSColor(hex: 0xff9500),
        warningSoft: NSColor(hex: 0xff9500, alpha: 0.14),
        warningBorder: NSColor(hex: 0xff9500, alpha: 0.34),
        vermilion: NSColor(hex: 0xc92a2a),
        vermilionSoft: NSColor(hex: 0xc92a2a, alpha: 0.09),
        vermilionBorder: NSColor(hex: 0xc92a2a, alpha: 0.28),
        glassOverlay: NSColor(white: 1, alpha: 0.38),
        glassBorder: NSColor(white: 1, alpha: 0.65),
        pillFill: NSColor(white: 1, alpha: 0.56),
        pillHoverFill: NSColor(white: 1, alpha: 0.82),
        pillBorder: NSColor(white: 0, alpha: 0.06),
        cardGlassFill: NSColor(white: 1, alpha: 0.48),
        segmentTrack: NSColor(white: 0, alpha: 0.05),
        segmentSelected: NSColor(white: 1, alpha: 1)
    )

    /// 各记录类型对应的底色与前景色
    func typeColors(for kind: ClipKind?) -> (bg: NSColor, fg: NSColor) {
        switch (effective, kind) {
        case (.dark, .none):
            return (accentSoft, accent)
        case (.light, .none):
            return (accentSoft, accent)
        case (.dark, .some(.text)):
            return (NSColor(hex: 0x5b7cfa, alpha: 0.15), NSColor(hex: 0x7c9aff))
        case (.light, .some(.text)):
            return (NSColor(hex: 0xe8efff), NSColor(hex: 0x3566ff))
        case (.dark, .some(.image)):
            return (NSColor(hex: 0x38bdf8, alpha: 0.15), NSColor(hex: 0x38bdf8))
        case (.light, .some(.image)):
            return (NSColor(hex: 0xe0f2fe), NSColor(hex: 0x0284c7))
        case (.dark, .some(.file)):
            return (NSColor(hex: 0xf59e0b, alpha: 0.15), NSColor(hex: 0xfbbf24))
        case (.light, .some(.file)):
            return (NSColor(hex: 0xfef3c7), NSColor(hex: 0xd97706))
        case (.dark, .some(.link)):
            return (NSColor(hex: 0x10b981, alpha: 0.15), NSColor(hex: 0x34d399))
        case (.light, .some(.link)):
            return (NSColor(hex: 0xdcfce7), NSColor(hex: 0x059669))
        case (.dark, .some(.email)):
            return (NSColor(hex: 0xec4899, alpha: 0.15), NSColor(hex: 0xf472b6))
        case (.light, .some(.email)):
            return (NSColor(hex: 0xfce7f3), NSColor(hex: 0xdb2777))
        case (.dark, .some(.color)):
            return (NSColor(hex: 0xf43f5e, alpha: 0.15), NSColor(hex: 0xfb7185))
        case (.light, .some(.color)):
            return (NSColor(hex: 0xffe4e6), NSColor(hex: 0xe11d48))
        case (.dark, .some(.other)):
            return (NSColor(hex: 0xa855f7, alpha: 0.15), NSColor(hex: 0xc084fc))
        case (.light, .some(.other)):
            return (NSColor(hex: 0xf3e8ff), NSColor(hex: 0x9333ea))
        }
    }
}

/// 主题状态：模式持久化、跟随系统切换、变更通知
final class ThemeStore {
    private static let storageKey = "shiyi_theme_mode"
    private let defaults: UserDefaults
    var onChange: (() -> Void)?
    private var appearanceObservation: NSKeyValueObservation?
    private var distributedObserver: NSObjectProtocol?

    var mode: ThemeMode {
        get {
            guard let raw = defaults.string(forKey: Self.storageKey),
                  let mode = ThemeMode(rawValue: raw) else {
                return .system
            }
            return mode
        }
        set {
            defaults.set(newValue.rawValue, forKey: Self.storageKey)
            applyToApplication()
            onChange?()
        }
    }

    var systemIsDark: Bool {
        if let app = NSApp {
            let prev = app.appearance
            if mode == .system {
                return app.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            }
            _ = prev
        }
        return UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark"
    }

    var effectiveTheme: EffectiveTheme {
        switch mode {
        case .light: return .light
        case .dark: return .dark
        case .system: return systemIsDark ? .dark : .light
        }
    }

    var palette: ThemePalette {
        effectiveTheme == .dark ? .dark : .light
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// 监听系统外观变化，跟随系统时通知刷新
    func startObservingSystem() {
        applyToApplication()
        appearanceObservation = NSApp?.observe(\.effectiveAppearance, options: [.new]) { [weak self] _, _ in
            guard let self, self.mode == .system else { return }
            DispatchQueue.main.async { self.onChange?() }
        }
        distributedObserver = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("AppleInterfaceThemeChangedNotification"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self, self.mode == .system else { return }
            self.applyToApplication()
            self.onChange?()
        }
    }

    /// 把主题模式应用到应用外观
    func applyToApplication() {
        guard let app = NSApp else { return }
        switch mode {
        case .dark: app.appearance = NSAppearance(named: .darkAqua)
        case .light: app.appearance = NSAppearance(named: .aqua)
        case .system: app.appearance = nil
        }
    }

    func cycleMode() {
        mode = mode.next
    }

    deinit {
        appearanceObservation?.invalidate()
        if let distributedObserver {
            DistributedNotificationCenter.default().removeObserver(distributedObserver)
        }
    }
}

/// 十六进制颜色的便捷初始化
extension NSColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1.0) {
        let r = CGFloat((hex >> 16) & 0xff) / 255.0
        let g = CGFloat((hex >> 8) & 0xff) / 255.0
        let b = CGFloat(hex & 0xff) / 255.0
        self.init(srgbRed: r, green: g, blue: b, alpha: alpha)
    }
}
