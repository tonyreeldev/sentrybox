import Foundation

/// Con qué se abre una conexión VNC (spec 6.1b, fase 3: Sentrybox es el visor de todos).
public enum VNCLaunch {
    public enum Target: Equatable, Sendable {
        case builtIn
        case external(VNCViewer)
    }

    public static func decide(explicit: VNCViewer?, settingsDefault: VNCViewer, flavor: VNCFlavor,
                              installed: Set<VNCViewer>) -> Target {
        if let explicit { return explicit == .sentrybox ? .builtIn : .external(explicit) }
        if settingsDefault == .sentrybox { return .builtIn }
        // Predeterminado externo elegido a mano: comportamiento de la etapa 1.
        return .external(VNCDetect.suggestedViewer(for: flavor, installed: installed) ?? settingsDefault)
    }

    /// Solo hace falta sondear el tipo de servidor si se va a elegir un visor externo según el tipo.
    public static func needsDetection(explicit: VNCViewer?, settingsDefault: VNCViewer) -> Bool {
        explicit == nil && settingsDefault != .sentrybox
    }
}
