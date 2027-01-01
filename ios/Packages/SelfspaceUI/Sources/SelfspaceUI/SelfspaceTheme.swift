import SwiftUI

public enum SelfspaceAppearance: String, Codable, Sendable, CaseIterable {
    case system
    case light
    case dark

    public var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

public enum SelfspaceSurfaceStyle: String, Codable, Sendable {
    case glass
    case solid
    case bordered
}

public enum SelfspaceFontDesign: String, Codable, Sendable {
    case system
    case rounded
    case mono
    case serif

    public var swiftUIDesign: Font.Design {
        switch self {
        case .system: return .default
        case .rounded: return .rounded
        case .mono: return .monospaced
        case .serif: return .serif
        }
    }
}

public enum SelfspaceDensity: String, Codable, Sendable {
    case compact
    case comfortable
    case spacious

    public var rowVerticalPadding: CGFloat {
        switch self {
        case .compact: return 8
        case .comfortable: return 12
        case .spacious: return 16
        }
    }

    public var horizontalPadding: CGFloat {
        switch self {
        case .compact: return 14
        case .comfortable: return 16
        case .spacious: return 20
        }
    }
}

public struct SelfspaceCornerRadius: Codable, Sendable, Equatable {
    public var card: CGFloat
    public var sheet: CGFloat
    public var pill: CGFloat

    public init(card: CGFloat = 16, sheet: CGFloat = 28, pill: CGFloat = 999) {
        self.card = card
        self.sheet = sheet
        self.pill = pill
    }
}

public struct SelfspacePalette: Codable, Sendable, Equatable {
    public var background: String
    public var surface: String
    public var surfaceSecondary: String
    public var textPrimary: String
    public var textSecondary: String
    public var accent: String
    public var accentSecondary: String
    public var onAccent: String
    public var divider: String
    public var danger: String
    public var success: String
    public var warning: String
    public var memberPins: [String]?

    public init(
        background: String,
        surface: String,
        surfaceSecondary: String,
        textPrimary: String,
        textSecondary: String,
        accent: String,
        accentSecondary: String,
        onAccent: String,
        divider: String,
        danger: String,
        success: String,
        warning: String,
        memberPins: [String]? = nil
    ) {
        self.background = background
        self.surface = surface
        self.surfaceSecondary = surfaceSecondary
        self.textPrimary = textPrimary
        self.textSecondary = textSecondary
        self.accent = accent
        self.accentSecondary = accentSecondary
        self.onAccent = onAccent
        self.divider = divider
        self.danger = danger
        self.success = success
        self.warning = warning
        self.memberPins = memberPins
    }

    public func pinColor(at index: Int) -> Color {
        let pool = (memberPins?.isEmpty == false) ? memberPins! : [accentSecondary, accent]
        return Color(hex: pool[abs(index) % pool.count])
    }
}

public struct SelfspaceTheme: Codable, Sendable, Equatable, Identifiable {
    public var schemaVersion: Int
    public var id: String
    public var name: String
    public var appearance: SelfspaceAppearance
    public var surfaceStyle: SelfspaceSurfaceStyle
    public var borderWidth: CGFloat
    public var cornerRadius: SelfspaceCornerRadius
    public var fontDesign: SelfspaceFontDesign
    public var density: SelfspaceDensity
    public var light: SelfspacePalette
    public var dark: SelfspacePalette

    public init(
        schemaVersion: Int = 1,
        id: String,
        name: String,
        appearance: SelfspaceAppearance = .system,
        surfaceStyle: SelfspaceSurfaceStyle = .glass,
        borderWidth: CGFloat = 0.5,
        cornerRadius: SelfspaceCornerRadius = SelfspaceCornerRadius(),
        fontDesign: SelfspaceFontDesign = .system,
        density: SelfspaceDensity = .comfortable,
        light: SelfspacePalette,
        dark: SelfspacePalette
    ) {
        self.schemaVersion = schemaVersion
        self.id = id
        self.name = name
        self.appearance = appearance
        self.surfaceStyle = surfaceStyle
        self.borderWidth = borderWidth
        self.cornerRadius = cornerRadius
        self.fontDesign = fontDesign
        self.density = density
        self.light = light
        self.dark = dark
    }

    public func palette(for colorScheme: ColorScheme) -> SelfspacePalette {
        colorScheme == .dark ? dark : light
    }

    /// Single built-in default Selfspace theme: lifted Prussian Blue / Deep Navy / Yale Blue / Cerulean / Warm White.
    public static let defaultPrussian = SelfspaceTheme(
        schemaVersion: 1,
        id: "selfspace.default.prussian",
        name: "Prussian Blue",
        appearance: .system,
        surfaceStyle: .glass,
        borderWidth: 0.5,
        cornerRadius: SelfspaceCornerRadius(card: 16, sheet: 28, pill: 999),
        fontDesign: .system,
        density: .comfortable,
        light: SelfspacePalette(
            background: "#FEFCFB",
            surface: "#EDF2F7",
            surfaceSecondary: "#FEFCFB",
            textPrimary: "#0E1838",
            textSecondary: "#2F4568",
            accent: "#1996BA",
            accentSecondary: "#0D5291",
            onAccent: "#FFFFFF",
            divider: "#C7D5E4",
            danger: "#B5281F",
            success: "#1282A2",
            warning: "#8E4E00",
            memberPins: ["#0D5291", "#1996BA", "#0B2C66", "#2B6DA3"]
        ),
        dark: SelfspacePalette(
            background: "#0E1838",
            surface: "#0B2C66",
            surfaceSecondary: "#104D8A",
            textPrimary: "#FEFCFB",
            textSecondary: "#D4E1F2",
            accent: "#1996BA",
            accentSecondary: "#0D5291",
            onAccent: "#FFFFFF",
            divider: "#2A4F8C",
            danger: "#FF7162",
            success: "#55C2E3",
            warning: "#FFB778",
            memberPins: ["#1996BA", "#0D5291", "#55C2E3", "#2F6EA3"]
        )
    )
}

@MainActor
public final class SelfspaceThemeStore: ObservableObject {
    @Published public private(set) var currentTheme: SelfspaceTheme
    @Published public var appearanceOverride: SelfspaceAppearance

    private let storageKey = "org.selfspace.theme.json.v1"
    private let appearanceKey = "org.selfspace.appearance.v1"

    public init() {
        let loadedTheme: SelfspaceTheme
        if let data = UserDefaults.standard.data(forKey: storageKey),
           let decoded = try? JSONDecoder().decode(SelfspaceTheme.self, from: data),
           decoded.schemaVersion == 1 {
            loadedTheme = decoded
        } else {
            loadedTheme = .defaultPrussian
        }
        self.currentTheme = loadedTheme

        if let raw = UserDefaults.standard.string(forKey: appearanceKey),
           let parsed = SelfspaceAppearance(rawValue: raw) {
            self.appearanceOverride = parsed
        } else {
            self.appearanceOverride = loadedTheme.appearance
        }
    }

    public func setAppearance(_ appearance: SelfspaceAppearance) {
        appearanceOverride = appearance
        UserDefaults.standard.set(appearance.rawValue, forKey: appearanceKey)
    }

    public func importTheme(from url: URL) throws {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: url)
        try importTheme(data: data)
    }

    public func importTheme(data: Data) throws {
        let decoded = try JSONDecoder().decode(SelfspaceTheme.self, from: data)
        guard decoded.schemaVersion == 1 else {
            throw NSError(domain: "SelfspaceUI", code: 1, userInfo: [NSLocalizedDescriptionKey: "Unsupported theme schema version."])
        }
        UserDefaults.standard.set(data, forKey: storageKey)
        currentTheme = decoded
    }

    public func resetToDefault() {
        UserDefaults.standard.removeObject(forKey: storageKey)
        currentTheme = .defaultPrussian
    }
}

private struct SelfspaceThemeKey: EnvironmentKey {
    static let defaultValue: SelfspaceTheme = .defaultPrussian
}

public extension EnvironmentValues {
    var selfspaceTheme: SelfspaceTheme {
        get { self[SelfspaceThemeKey.self] }
        set { self[SelfspaceThemeKey.self] = newValue }
    }
}

public extension Color {
    init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&int)
        let r, g, b, a: UInt64
        switch cleaned.count {
        case 6:
            (r, g, b, a) = ((int >> 16) & 0xFF, (int >> 8) & 0xFF, int & 0xFF, 255)
        case 8:
            (r, g, b, a) = ((int >> 24) & 0xFF, (int >> 16) & 0xFF, (int >> 8) & 0xFF, int & 0xFF)
        default:
            (r, g, b, a) = (18, 130, 162, 255)
        }
        self.init(
            .sRGB,
            red: Double(r) / 255.0,
            green: Double(g) / 255.0,
            blue: Double(b) / 255.0,
            opacity: Double(a) / 255.0
        )
    }
}

/// Reusable themed container surface honoring `surfaceStyle` (`glass`, `solid`, `bordered`).
public struct SelfspaceSurfaceBackground: View {
    let palette: SelfspacePalette
    let theme: SelfspaceTheme
    let cornerRadius: CGFloat
    let useSecondary: Bool

    public init(palette: SelfspacePalette, theme: SelfspaceTheme, cornerRadius: CGFloat, useSecondary: Bool = false) {
        self.palette = palette
        self.theme = theme
        self.cornerRadius = cornerRadius
        self.useSecondary = useSecondary
    }

    public var body: some View {
        let fill = Color(hex: useSecondary ? palette.surfaceSecondary : palette.surface)
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

        switch theme.surfaceStyle {
        case .glass:
            shape
                .fill(.ultraThinMaterial)
                .overlay(shape.fill(fill.opacity(0.78)))
                .overlay(shape.stroke(Color(hex: palette.divider).opacity(0.45), lineWidth: max(0.5, theme.borderWidth)))
        case .solid:
            shape
                .fill(fill)
        case .bordered:
            shape
                .fill(fill)
                .overlay(shape.stroke(Color(hex: palette.divider), lineWidth: max(1.0, theme.borderWidth)))
        }
    }
}
