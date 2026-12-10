import SwiftUI

/// Tokens de design/plantilla/t_rmina_sistema_de_dise_o.md (solo tema oscuro).
enum Theme {
    // MARK: Colores
    static let primary = Color(hex: 0xFB923C)
    static let onPrimary = Color(hex: 0x1A120B)
    static let primaryContainer = Color(hex: 0xEA580C)
    static let onPrimaryContainer = Color(hex: 0x232120)
    static let secondary = Color(hex: 0x60A5FA)
    static let onSecondary = Color(hex: 0x0A192F)
    static let secondaryContainer = Color(hex: 0x1E3A5F)
    static let onSecondaryContainer = Color(hex: 0xDBEAFE)
    static let tertiary = Color(hex: 0x3B82F6)
    static let onTertiary = Color(hex: 0x1E1E1E)
    static let tertiaryContainer = Color(hex: 0x1D3557)
    static let onTertiaryContainer = Color(hex: 0xBFDBFE)
    static let error = Color(hex: 0xF87171)
    static let onError = Color(hex: 0x3B0A0A)
    static let errorContainer = Color(hex: 0x451216)
    static let onErrorContainer = Color(hex: 0xFECACA)
    static let success = Color(hex: 0x22C55E)
    static let onSuccess = Color(hex: 0x052E16)
    static let successContainer = Color(hex: 0x143523)
    static let onSuccessContainer = Color(hex: 0x86EFAC)
    static let warning = Color(hex: 0xF59E0B)
    static let onWarning = Color(hex: 0x1A120B)
    static let warningContainer = Color(hex: 0x3B280A)
    static let onWarningContainer = Color(hex: 0xFDE68A)
    static let background = Color(hex: 0x14161D)
    static let onBackground = Color(hex: 0xF3F4F6)
    static let surface = Color(hex: 0x14161D)
    static let surfaceDim = Color(hex: 0x0F1117)
    static let surfaceBright = Color(hex: 0x252936)
    static let surfaceContainerLowest = Color(hex: 0x1D202A)
    static let surfaceContainerLow = Color(hex: 0x181B24)
    static let surfaceContainer = Color(hex: 0x232734)
    static let surfaceContainerHigh = Color(hex: 0x2A2F3E)
    static let surfaceContainerHighest = Color(hex: 0x323849)
    static let onSurface = Color(hex: 0xF3F4F6)
    static let surfaceVariant = Color(hex: 0x2A2F3E)
    static let onSurfaceVariant = Color(hex: 0xA1A7B8)
    static let outline = Color(hex: 0x5A6175)
    static let outlineVariant = Color(hex: 0x2E3342)
    static let terminalSurface = Color(hex: 0x101218)
    static let onTerminalSurface = Color(hex: 0xF3F4F6)
    static let terminalDim = Color(hex: 0x1D202A)
    static let terminalMuted = Color(hex: 0x9CA3AF)
    static let terminalAccent = Color(hex: 0xFB923C)
    static let terminalPrompt = Color(hex: 0x60A5FA)
    static let terminalSuccess = Color(hex: 0x4ADE80)
    // Tipos de archivo y sintaxis (spec etapa 2, 6.4)
    static let fileConfig = Color(hex: 0x60A5FA)
    static let fileCode = Color(hex: 0xA78BFA)
    static let fileData = Color(hex: 0x22D3EE)
    static let fileArchive = Color(hex: 0xF472B6)
    static let fileImage = Color(hex: 0xFACC15)
    static let syntaxString = Color(hex: 0xFDBA74)
    static let syntaxComment = Color(hex: 0x6B7280)
    // Tipos de conexión
    static let connSSH = Color(hex: 0xFB923C)
    static let connVNC = Color(hex: 0xE879F9)
    static let connRDP = Color(hex: 0x60A5FA)
    // Monitor
    static let monitorCPU = Color(hex: 0x38BDF8)
    static let monitorRAM = Color(hex: 0xA78BFA)
    static let monitorDisk = Color(hex: 0x2DD4BF)

    // MARK: Tipografía
    enum TextRole {
        case headlineLg, headlineMd, headlineSm, titleMd, bodyLg, bodyMd, bodySm
        case labelLg, labelMd, labelSm, monoMd, monoSm
    }

    private static func spec(_ role: TextRole) -> (family: String, size: CGFloat, weight: Font.Weight, fallback: Font.Design) {
        switch role {
        case .headlineLg: ("Outfit", 28, .semibold, .default)
        case .headlineMd: ("Outfit", 22, .semibold, .default)
        case .headlineSm: ("Outfit", 18, .semibold, .default)
        case .titleMd: ("Public Sans", 15, .semibold, .default)
        case .bodyLg: ("Public Sans", 15, .regular, .default)
        case .bodyMd: ("Public Sans", 13, .regular, .default)
        case .bodySm: ("Public Sans", 12, .regular, .default)
        case .labelLg: ("Public Sans", 13, .semibold, .default)
        case .labelMd: ("Public Sans", 12, .medium, .default)
        case .labelSm: ("Public Sans", 11, .semibold, .default)
        case .monoMd: ("Fira Code", 13, .regular, .monospaced)
        case .monoSm: ("Fira Code", 12, .regular, .monospaced)
        }
    }

    static func font(_ role: TextRole) -> Font {
        let s = spec(role)
        if NSFont(name: s.family, size: s.size) != nil {
            return .custom(s.family, size: s.size).weight(s.weight)
        }
        return .system(size: s.size, weight: s.weight, design: s.fallback)
    }

    /// Tamaños pequeños de la fila del monitor (Public Sans; Fira Code para cifras).
    static func monitorFont(_ size: CGFloat, weight: Font.Weight = .semibold, mono: Bool = false) -> Font {
        let family = mono ? "Fira Code" : "Public Sans"
        if NSFont(name: family, size: size) != nil { return .custom(family, size: size).weight(weight) }
        return .system(size: size, weight: weight, design: mono ? .monospaced : .default)
    }

    static func nsFont(_ role: TextRole) -> NSFont {
        let s = spec(role)
        return NSFont(name: s.family, size: s.size)
            ?? (s.fallback == .monospaced ? .monospacedSystemFont(ofSize: s.size, weight: .regular)
                                          : .systemFont(ofSize: s.size))
    }

    /// Fuente de la terminal: una Nerd Font instalada (los temas de Oh My Posh usan sus íconos);
    /// si no hay ninguna, Fira Code de la plantilla.
    static func terminalFont(size: CGFloat = 13) -> NSFont {
        let families = ["FiraCode Nerd Font Mono", "JetBrainsMono Nerd Font Mono", "MesloLGS Nerd Font Mono",
                        "FiraCode Nerd Font", "JetBrainsMono Nerd Font"]
        for family in families {
            if let font = NSFontManager.shared.font(withFamily: family, traits: [], weight: 5, size: size) {
                return font
            }
        }
        return NSFont(name: "Fira Code", size: size) ?? .monospacedSystemFont(ofSize: size, weight: .regular)
    }

    // MARK: Forma y movimiento
    enum radius {
        static let sm: CGFloat = 4
        static let `default`: CGFloat = 6
        static let md: CGFloat = 8
        static let lg: CGFloat = 12
    }

    static let stateChange = Animation.easeOut(duration: 0.1)
    static let surfaceEnter = Animation.timingCurve(0.2, 0, 0, 1, duration: 0.2)
    static let surfaceExit = Animation.timingCurve(0.3, 0, 1, 1, duration: 0.15)
}

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
    }
}

extension NSColor {
    convenience init(hex: UInt32) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
                  green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}
