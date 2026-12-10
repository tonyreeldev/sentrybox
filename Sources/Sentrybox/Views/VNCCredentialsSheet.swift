import SwiftUI

/// Pide la contraseña VNC (y el usuario si el servidor lo exige) sin gastar un intento del servidor.
struct VNCCredentialsSheet: View {
    let serverName: String
    let userRequired: Bool
    var initialUser: String = ""
    let onConnect: (_ password: String, _ user: String?, _ save: Bool) -> Void
    let onCancel: () -> Void

    @State private var password = ""
    @State private var user = ""
    @State private var save = true

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Contraseña VNC").font(Theme.font(.headlineSm))
            Text("«\(serverName)» pide contraseña para ver la pantalla.")
                .font(Theme.font(.bodyMd)).foregroundStyle(Theme.onSurfaceVariant)
            if userRequired {
                VStack(alignment: .leading, spacing: 6) {
                    FieldLabel(text: "Usuario")
                    TextField("Usuario", text: $user).sentryField(mono: true)
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                FieldLabel(text: "Contraseña")
                SecureField("Contraseña", text: $password).sentryField()
            }
            Toggle("Guardar en el Llavero", isOn: $save).toggleStyle(.checkbox)
            HStack {
                Spacer()
                Button("Cancelar", action: onCancel).buttonStyle(SecondaryButtonStyle()).keyboardShortcut(.cancelAction)
                Button("Conectar") { onConnect(password, userRequired ? user : nil, save) }
                    .buttonStyle(PrimaryButtonStyle()).keyboardShortcut(.defaultAction)
                    .disabled(password.isEmpty || (userRequired && user.isEmpty))
            }
        }
        .padding(24)
        .frame(width: 400)
        .background(Theme.surface)
        .onAppear { user = initialUser }
    }
}
