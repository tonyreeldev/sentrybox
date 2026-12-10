import AppKit
import ServiceManagement

/// Cuándo se ve la ventana y el Dock (con servidores vigilados la app sigue en la barra de menús).
enum AppLifecycle {
    /// Como antes de las alertas: cerrar la ventana nunca cierra la app.
    static let shouldTerminateAfterLastWindowClosed = false

    /// Con la ventana a la vista siempre hay Dock y menú de la app (⌘Q, Edición…).
    static let policyWhenWindowShown: NSApplication.ActivationPolicy = .regular

    static func policyAfterLastWindowClosed(hasWatched: Bool) -> NSApplication.ActivationPolicy {
        hasWatched ? .accessory : .regular
    }

    /// Al iniciar sesión con vigilados arranca solo en la barra de menús; sin vigilados, con ventana (nunca invisible).
    static func showsWindowOnLaunch(launchedAtLogin: Bool, hasWatched: Bool) -> Bool {
        !(launchedAtLogin && hasWatched)
    }

    /// ¿La abrió macOS al iniciar sesión? (evento de apertura marcado como elemento de inicio).
    static func launchedAtLogin() -> Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent else { return false }
        return event.eventID == AEEventID(kAEOpenApplication)
            && event.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == AEEventClass(keyAELaunchedAsLogInItem)
    }
}

/// «Abrir al iniciar sesión» (desactivado por defecto).
enum LoginItem {
    static var isEnabled: Bool { SMAppService.mainApp.status == .enabled }

    static func set(_ on: Bool) throws {
        if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
    }
}
