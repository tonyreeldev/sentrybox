import SentryboxCore
import SwiftUI

struct SettingsView: View {
    @AppStorage("vncViewer") private var vncViewer = VNCViewer.sentrybox.rawValue
    @Environment(AppModel.self) private var model
    @State private var refresh = 0
    @State private var loginItem = LoginItem.isEnabled
    @State private var loginError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Ajustes").font(Theme.font(.headlineMd))
            VStack(alignment: .leading, spacing: 8) {
                FieldLabel(text: "Visor VNC")
                Picker("", selection: $vncViewer) {
                    ForEach(VNCViewer.allCases, id: \.rawValue) { Text($0.displayName).tag($0.rawValue) }
                }
                .labelsHidden().frame(width: 260)
                Text("SentryBox abre todos los servidores VNC en una pestaña, con la contraseña guardada y copiar y pegar, también RealVNC (cifrado RA2). Los visores externos siguen disponibles aquí y en cada servidor si prefieres otro.")
                    .font(Theme.font(.bodySm)).foregroundStyle(Theme.onSurfaceVariant)
            }
            VStack(alignment: .leading, spacing: 10) {
                FieldLabel(text: "Apps de acceso remoto")
                appRow(name: "Windows App (RDP)", installed: AppModel.appURL(RemoteLaunch.windowsAppBundleID) != nil) {
                    model.install(InstallPrompt(appName: "Windows App", brewCask: RemoteLaunch.windowsAppCask,
                                                fallbackURL: RemoteLaunch.windowsAppStoreURL))
                }
                // Visores VNC externos: opcionales; ya no hacen falta, así que no se ofrece instalarlos.
                ForEach(VNCViewer.allCases.filter { $0 != .screenSharing && $0 != .sentrybox && AppModel.appURL($0) != nil },
                        id: \.rawValue) { viewer in
                    appRow(name: "\(viewer.displayName) (VNC, opcional)", installed: true) {}
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                FieldLabel(text: "Alertas")
                Toggle("Abrir al iniciar sesión", isOn: Binding(get: { loginItem }, set: { on in
                    do { try LoginItem.set(on); loginError = nil } catch { loginError = error.localizedDescription }
                    loginItem = LoginItem.isEnabled
                }))
                .toggleStyle(.switch).tint(Theme.primary)
                Text("Con servidores marcados con «Vigilar», SentryBox arranca en la barra de menús y avisa si un disco se llena, la CPU o la RAM siguen altas o un servidor deja de responder. Al cerrar la ventana sigue vigilando; ⌘Q deja de vigilar.")
                    .font(Theme.font(.bodySm)).foregroundStyle(Theme.onSurfaceVariant)
                if let loginError { Text(loginError).font(Theme.font(.bodySm)).foregroundStyle(Theme.error) }
            }
            UpdateSettings()
            Spacer()
        }
        .padding(24)
        .frame(width: 520, height: 500)
        .background(Theme.surface)
        .id(refresh)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in refresh += 1 }
    }

    private func appRow(name: String, installed: Bool, install: @escaping () -> Void) -> some View {
        HStack {
            Text(name).font(Theme.font(.bodyMd))
            Spacer()
            if installed {
                Badge(text: "Instalada", color: Theme.onSuccessContainer, fill: Theme.successContainer)
            } else {
                Button("Instalar", action: install).buttonStyle(SecondaryButtonStyle())
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: Theme.radius.md).fill(Theme.surfaceContainerLowest))
        .overlay(RoundedRectangle(cornerRadius: Theme.radius.md).stroke(Theme.outlineVariant))
    }
}
