import SwiftUI

/// Bienvenida de la primera vez: qué es Sentrybox y qué permisos va a pedir macOS.
struct WelcomeView: View {
    @Environment(AppModel.self) private var model

    /// Para quien quiera apoyar el proyecto (opcional, discreto al pie).
    nonisolated static let coffeeURL = URL(string: "https://ko-fi.com/tonyreel")!
    /// Color del enlace de apoyo (rojo coral de Ko-fi): se distingue del texto gris.
    nonisolated static let supportColor = Color(hex: 0xFF5E5B)

    private struct Item: Identifiable {
        let id = UUID()
        let symbol: String
        let title: String
        let detail: String
    }

    private let items = [
        Item(symbol: "key.fill", title: "Llavero de macOS",
             detail: "Las contraseñas de tus servidores se guardan en el Llavero. Al abrir SentryBox (y tras cada actualización) macOS pregunta si puede leerlas: escribe la contraseña de tu Mac y pulsa «Permitir siempre»."),
        Item(symbol: "network", title: "Red local",
             detail: "Para llegar a los servidores de tu red, macOS puede pedir permiso de «Red local». Pulsa «Permitir»; si lo niegas, se cambia en Ajustes del Sistema › Privacidad y seguridad › Red local."),
        Item(symbol: "checkmark.shield.fill", title: "Huella de cada servidor",
             detail: "La primera vez que te conectas a un servidor, SentryBox te muestra su huella para que confirmes que es el correcto. Después no vuelve a preguntar salvo que cambie."),
        Item(symbol: "shippingbox.fill", title: "Componentes que se instalan",
             detail: "Los escritorios RDP se abren con Windows App de Microsoft. Si falta, SentryBox la instala con Homebrew (y Homebrew antes, si no lo tienes) en una pestaña de terminal; te pedirá la contraseña de administrador de la Mac. Nada se instala sin que lo confirmes."),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 64, height: 64)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Bienvenido a SentryBox").font(Theme.font(.headlineMd))
                    Text("Tus servidores en un solo lugar: terminal SSH, archivos, pantalla remota VNC y escritorio RDP.")
                        .font(Theme.font(.bodyMd)).foregroundStyle(Theme.onSurfaceVariant)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Text("Algunos componentes necesitan tu aprobación:")
                .font(Theme.font(.labelLg))
            VStack(alignment: .leading, spacing: 14) {
                ForEach(items) { item in
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: item.symbol).font(.system(size: 16)).foregroundStyle(Theme.primary)
                            .frame(width: 22)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.title).font(Theme.font(.labelLg))
                            Text(item.detail).font(Theme.font(.bodySm)).foregroundStyle(Theme.onSurfaceVariant)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            Text("SentryBox no envía tus contraseñas a ningún sitio: se quedan en tu Mac.")
                .font(Theme.font(.bodySm)).foregroundStyle(Theme.onSurfaceVariant)
            HStack(alignment: .center) {
                SupportLink(url: Self.coffeeURL, color: Self.supportColor)
                Spacer()
                Button("Empezar") {
                    AppModel.markWelcomeShown()
                    model.showWelcome = false
                }
                .buttonStyle(PrimaryButtonStyle())
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(28)
        .frame(width: 560)
        .background(Theme.surfaceContainerLow)
        .interactiveDismissDisabled()
    }
}


/// «¿Te sirve SentryBox? Invítame un café en Ko-fi»: resaltado en coral; al pasar el ratón se rellena.
private struct SupportLink: View {
    let url: URL
    let color: Color
    @State private var hovering = false

    var body: some View {
        Link(destination: url) {
            HStack(spacing: 6) {
                Image(systemName: "cup.and.saucer.fill")
                Text("¿Te sirve SentryBox? Invítame un café en Ko-fi")
                Image(systemName: "arrow.up.right").font(.system(size: 9, weight: .bold))
            }
            .font(Theme.font(.labelMd))
            .foregroundStyle(hovering ? Color.white : color)
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(Capsule().fill(color.opacity(hovering ? 0.9 : 0.12)))
            .overlay(Capsule().stroke(color.opacity(0.55)))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(Theme.stateChange, value: hovering)
        .help("Abre ko-fi.com/tonyreel en el navegador")
        .pointerStyle(.link)
    }
}
