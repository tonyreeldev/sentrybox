import AppKit
import SentryboxCore
import SwiftTerm
import SwiftUI

/// Mantiene vivas las terminales aunque se cambie de pestaña.
@MainActor
final class TerminalSessions {
    private var views: [UUID: LocalProcessTerminalView] = [:]
    private var delegates: [UUID: SessionDelegate] = [:]

    func view(for tab: TerminalTabItem, model: AppModel) -> LocalProcessTerminalView {
        if let existing = views[tab.id] { return existing }
        let view = LocalProcessTerminalView(frame: NSRect(x: 0, y: 0, width: 800, height: 500))
        style(view)
        let delegate = SessionDelegate(tabID: tab.id, model: model)
        view.processDelegate = delegate
        delegates[tab.id] = delegate
        views[tab.id] = view
        start(tab, in: view, model: model)
        return view
    }

    func close(_ id: UUID) {
        if let view = views[id] {
            view.processDelegate = nil
            view.terminate()
        }
        views[id] = nil
        delegates[id] = nil
    }

    private func style(_ view: LocalProcessTerminalView) {
        view.font = Theme.terminalFont()
        view.nativeBackgroundColor = NSColor(hex: 0x101218)
        view.nativeForegroundColor = NSColor(hex: 0xF3F4F6)
        view.caretColor = NSColor(hex: 0xFB923C)
        view.optionAsMetaKey = false   // teclados en español: ⌥ escribe @, #, etc.
    }

    private func baseEnvironment(extra: [String: String]) -> [String] {
        var env = ProcessInfo.processInfo.environment
        env["TERM"] = "xterm-256color"
        env["COLORTERM"] = "truecolor"
        env["LANG"] = env["LANG"] ?? "es_ES.UTF-8"
        for (k, v) in extra { env[k] = v }
        return env.map { "\($0.key)=\($0.value)" }
    }

    private func start(_ tab: TerminalTabItem, in view: LocalProcessTerminalView, model: AppModel) {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        switch tab.kind {
        case .local:
            let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
            let name = "-" + (shell as NSString).lastPathComponent
            if let command = tab.command {
                // Ejecuta el comando y deja un shell abierto en la misma pestaña.
                view.startProcess(executable: shell, args: ["-l", "-c", "\(command); echo; exec \(shell) -l"],
                                  environment: baseEnvironment(extra: [:]), execName: name, currentDirectory: home)
            } else {
                view.startProcess(executable: shell, args: [], environment: baseEnvironment(extra: [:]),
                                  execName: name, currentDirectory: home)
            }
        case .ssh(let serverID):
            guard let server = model.server(serverID),
                  let launch = SSHCommand.launch(for: server, askpassPath: model.askpassPath,
                                                 askHostKey: model.askHostKeyServerIDs.contains(server.id)) else {
                view.feed(text: "El servidor ya no existe o no tiene SSH configurado.\r\n")
                return
            }
            view.startProcess(executable: launch.executable, args: launch.arguments,
                              environment: baseEnvironment(extra: launch.environment),
                              execName: "ssh", currentDirectory: home)
        case .vnc, .files:
            break   // las pestañas VNC y Archivos no usan terminal
        }
    }
}

final class SessionDelegate: NSObject, LocalProcessTerminalViewDelegate {
    let tabID: UUID
    weak var model: AppModel?

    init(tabID: UUID, model: AppModel) {
        self.tabID = tabID
        self.model = model
    }

    func sizeChanged(source: LocalProcessTerminalView, newCols: Int, newRows: Int) {}
    func setTerminalTitle(source: LocalProcessTerminalView, title: String) {}
    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}

    func processTerminated(source: TerminalView, exitCode: Int32?) {
        let id = tabID
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated { self?.model?.tabEnded(id) }
        }
    }
}

struct TerminalHost: NSViewRepresentable {
    let tab: TerminalTabItem
    let model: AppModel

    func makeNSView(context: Context) -> NSView {
        let container = NSView()
        attach(to: container)
        return container
    }

    func updateNSView(_ container: NSView, context: Context) {
        attach(to: container)
    }

    private func attach(to container: NSView) {
        let terminal = model.sessions.view(for: tab, model: model)
        guard terminal.superview !== container else { return }
        container.subviews.forEach { $0.removeFromSuperview() }
        terminal.removeFromSuperview()
        terminal.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(terminal)
        NSLayoutConstraint.activate([
            terminal.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            terminal.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            terminal.topAnchor.constraint(equalTo: container.topAnchor),
            terminal.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
        DispatchQueue.main.async { terminal.window?.makeFirstResponder(terminal) }
    }
}

struct TerminalTabView: View {
    let tab: TerminalTabItem
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 0) {
            TerminalHost(tab: tab, model: model)
                .id(tab.id)
                .padding(12)
                .background(Theme.terminalSurface)
                .clipShape(RoundedRectangle(cornerRadius: Theme.radius.md))
                .overlay(RoundedRectangle(cornerRadius: Theme.radius.md).stroke(Theme.outlineVariant))
            if model.endedTabIDs.contains(tab.id) {
                HStack(spacing: 12) {
                    Image(systemName: "bolt.horizontal.circle").foregroundStyle(Theme.onSurfaceVariant)
                    Text("Sesión terminada").font(Theme.font(.bodyMd)).foregroundStyle(Theme.onSurfaceVariant)
                    Spacer()
                    Button("Cerrar pestaña") { model.closeTab(tab.id) }.buttonStyle(SecondaryButtonStyle())
                    Button(tab.kind == .local ? "Abrir de nuevo" : "Reconectar") { model.reconnect(tab.id) }
                        .buttonStyle(PrimaryButtonStyle())
                }
                .padding(.top, 10)
            }
        }
        .padding(16)
    }
}
