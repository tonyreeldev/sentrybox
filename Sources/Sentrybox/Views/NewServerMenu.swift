import SwiftUI

/// Qué tipo de servidor se va a crear: el formulario llega con el sistema y el acceso ya elegidos.
enum NewServerKind: String, Identifiable, CaseIterable {
    case linuxSSH, windowsVNC, windowsRDP, fromFile

    var id: String { rawValue }

    var title: String {
        switch self {
        case .linuxSSH: "Linux por SSH"
        case .windowsVNC: "Windows por VNC"
        case .windowsRDP: "Windows por RDP"
        case .fromFile: "Desde archivo SSH…"
        }
    }

    var symbol: String {
        switch self {
        case .linuxSSH: "terminal"
        case .windowsVNC: "display"
        case .windowsRDP: "macwindow.on.rectangle"
        case .fromFile: "doc.badge.plus"
        }
    }
}

/// Opciones del botón + (barra de herramientas, lista vacía y menú Archivo).
struct NewServerMenuItems: View {
    @Environment(AppModel.self) private var model
    var withShortcuts = false

    var body: some View {
        ForEach([NewServerKind.linuxSSH, .windowsVNC, .windowsRDP]) { kind in
            Button { model.creatingServer = kind } label: { Label(kind.title, systemImage: kind.symbol) }
                .keyboardShortcut(withShortcuts && kind == .linuxSSH ? KeyboardShortcut("n") : nil)
        }
        Divider()
        Button { model.creatingServer = .fromFile } label: { Label(NewServerKind.fromFile.title, systemImage: NewServerKind.fromFile.symbol) }
        Button { model.showImport = true } label: { Label("Importar config SSH…", systemImage: "square.and.arrow.down") }
        Divider()
        Button { model.newLocalTab() } label: { Label("Terminal local", systemImage: "apple.terminal") }
            .keyboardShortcut(withShortcuts ? KeyboardShortcut("t") : nil)
    }
}
