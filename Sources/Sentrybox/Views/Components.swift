import SentryboxCore
import SwiftUI

struct PrimaryButtonStyle: ButtonStyle {
    var destructive = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.font(.labelLg))
            .foregroundStyle(destructive ? Theme.onError : Theme.onPrimary)
            .padding(.horizontal, 14).padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: Theme.radius.default)
                .fill(destructive ? Theme.error : Theme.primary)
                .opacity(configuration.isPressed ? 0.8 : 1))
            .animation(Theme.stateChange, value: configuration.isPressed)
    }
}

struct SecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.font(.labelLg))
            .foregroundStyle(Theme.onSurface)
            .padding(.horizontal, 14).padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: Theme.radius.default)
                .fill(configuration.isPressed ? Theme.surfaceContainerHigh : Theme.surfaceContainerLowest))
            .overlay(RoundedRectangle(cornerRadius: Theme.radius.default).stroke(Theme.outlineVariant))
            .animation(Theme.stateChange, value: configuration.isPressed)
    }
}

struct StatusDot: View {
    let status: ServerStatus
    var body: some View {
        Circle().fill(status.color).frame(width: 8, height: 8)
            .overlay(Circle().stroke(status.color.opacity(0.35), lineWidth: 3).opacity(status.isOnline ? 1 : 0))
            .help(status.label)
    }
}

extension ServerStatus {
    var color: Color {
        switch self {
        case .checking: Theme.outline
        case .online: Theme.success
        case .offline: Theme.error
        }
    }
}

struct Badge: View {
    let text: String
    var color: Color = Theme.onSecondaryContainer
    var fill: Color = Theme.secondaryContainer
    var body: some View {
        Text(text)
            .font(Theme.font(.labelSm))
            .foregroundStyle(color)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: Theme.radius.sm).fill(fill))
    }
}

struct OSBadge: View {
    let os: ServerOS
    var body: some View {
        switch os {
        case .linux: Badge(text: "Linux")
        case .windows: Badge(text: "Windows", color: Theme.onSurfaceVariant, fill: Theme.surfaceContainerHigh)
        }
    }
}

extension Server {
    /// "usuario@host:puerto" del acceso principal.
    var addressLine: String {
        if let ssh { return "\(ssh.user)@\(host):\(ssh.port)" }
        if let vnc { return "\(host):\(vnc.port) · VNC" }
        if let rdp { return "\(rdp.user.map { "\($0)@" } ?? "")\(host):\(rdp.port) · RDP" }
        return host
    }
}

/// Campo de texto con el estilo de la plantilla.
struct FieldStyle: ViewModifier {
    var mono = false
    func body(content: Content) -> some View {
        content
            .textFieldStyle(.plain)
            .font(Theme.font(mono ? .monoMd : .bodyMd))
            .foregroundStyle(Theme.onSurface)
            .padding(.horizontal, 10).padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: Theme.radius.default).fill(Theme.surfaceContainerLow))
            .overlay(RoundedRectangle(cornerRadius: Theme.radius.default).stroke(Theme.outlineVariant))
    }
}

extension View {
    func sentryField(mono: Bool = false) -> some View { modifier(FieldStyle(mono: mono)) }
}

/// Contraseña oculta con un botón de ojo para verla (como en la versión de Windows).
struct RevealableSecureField: View {
    let placeholder: String
    @Binding var text: String
    @State private var revealed = false

    init(_ placeholder: String, text: Binding<String>) {
        self.placeholder = placeholder
        _text = text
    }

    var body: some View {
        HStack(spacing: 6) {
            Group {
                if revealed {
                    TextField(placeholder, text: $text).sentryField(mono: true)
                } else {
                    SecureField(placeholder, text: $text).sentryField()
                }
            }
            Button { revealed.toggle() } label: {
                Image(systemName: revealed ? "eye.slash" : "eye").frame(width: 18)
            }
            .buttonStyle(.borderless)
            .foregroundStyle(revealed ? Theme.primary : Theme.onSurfaceVariant)
            .help(revealed ? "Ocultar la contraseña" : "Mostrar la contraseña")
            .accessibilityLabel(revealed ? "Ocultar la contraseña" : "Mostrar la contraseña")
        }
    }
}

struct FieldLabel: View {
    let text: String
    var body: some View {
        Text(text).font(Theme.font(.labelLg)).foregroundStyle(Theme.onSurface)
    }
}
