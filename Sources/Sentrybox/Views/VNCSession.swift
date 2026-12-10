import AppKit
import Observation
import SentryboxCore
import SentryboxVNC
import SwiftUI

enum VNCState: Equatable {
    case connecting
    case connected
    case needsCredentials(userRequired: Bool)
    /// RealVNC: la clave del servidor es nueva o cambió; el usuario decide.
    case confirmHostKey(fingerprint: String, display: String, changed: Bool)
    case ended(String)
}

enum VNCScale: String {
    case fit, actual
}

/// Una conexión VNC viva, asociada a una pestaña. Sobrevive a los cambios de pestaña y de ventana.
@MainActor @Observable
final class VNCSession: VNCOutput {
    let tabID: UUID
    let serverID: UUID
    var state: VNCState = .connecting
    var scale: VNCScale {
        didSet { UserDefaults.standard.set(scale.rawValue, forKey: "vncScale.\(serverID)") }
    }
    var quality: QualityMode = .automatic {
        didSet { if quality != oldValue { enqueue(.quality(quality)) } }
    }
    /// Solo RA2 con todo cifrado (tipos 5 y 129); sin seguridad, contraseña clásica, Tight y RA2ne van en claro.
    var encrypted = false
    var desktopName = ""
    var unsupportedSecurity = false
    var wrongPassword = false
    var detached = false

    @ObservationIgnored let view = VNCView()
    @ObservationIgnored let clipboard = ClipboardSync()
    @ObservationIgnored weak var model: AppModel?
    @ObservationIgnored private var client: RFBClient?
    @ObservationIgnored private var outgoing: AsyncStream<Outgoing>.Continuation?
    @ObservationIgnored private var tasks: [Task<Void, Never>] = []
    @ObservationIgnored let knownHosts: VNCKnownHosts
    /// Credenciales del último intento (para reintentar tras confirmar la huella sin volver a pedirlas).
    @ObservationIgnored private var lastCredentials: (password: String?, user: String?) = (nil, nil)

    enum Outgoing {
        case key(UInt32, Bool)
        case pointer(UInt8, Int, Int)
        case clipboard(String)
        case quality(QualityMode)
    }

    init(tabID: UUID, serverID: UUID, model: AppModel, knownHostsURL: URL = VNCKnownHosts.defaultURL) {
        knownHosts = VNCKnownHosts(fileURL: knownHostsURL)
        self.tabID = tabID
        self.serverID = serverID
        self.model = model
        scale = VNCScale(rawValue: UserDefaults.standard.string(forKey: "vncScale.\(serverID)") ?? "") ?? .fit
        view.session = self
    }

    /// Conecta con la contraseña del Llavero (si hay).
    func start() {
        guard let model, let vnc = model.server(serverID)?.vnc else {
            state = .ended("El servidor ya no existe o no tiene VNC configurado.")
            return
        }
        let saved = vnc.hasPassword ? (try? model.secrets.get(Keychain.account(serverID, .vnc))) ?? nil : nil
        connect(password: saved, user: vnc.user)
    }

    func connect(password: String?, user: String?) {
        stopClient()
        guard let server = model?.server(serverID), let vnc = server.vnc else {
            state = .ended("El servidor ya no existe o no tiene VNC configurado.")
            return
        }
        state = .connecting
        lastCredentials = (password, user)
        model?.tabResumed(tabID)
        unsupportedSecurity = false
        wrongPassword = false
        let client = RFBClient(host: server.host, port: vnc.port,
                               credentials: VNCCredentials(user: user ?? vnc.user, password: password), quality: quality,
                               verifier: knownHosts)
        self.client = client
        view.framebuffer = client.framebuffer
        let (stream, continuation) = AsyncStream<Outgoing>.makeStream()
        outgoing = continuation
        // Un único bucle de envío: el orden de las teclas se conserva.
        tasks.append(Task {
            for await op in stream {
                switch op {
                case .key(let k, let down): await client.send(key: k, down: down)
                case .pointer(let b, let x, let y): await client.send(pointer: b, x: x, y: y)
                case .clipboard(let text): await client.sendClipboard(text)
                case .quality(let q): await client.setQuality(q)
                }
            }
        })
        tasks.append(Task { [weak self] in
            await client.start()
            for await event in client.events { self?.handle(event) }
        })
    }

    func stop() {
        stopClient()
    }

    /// El usuario confía en la huella mostrada: se guarda en vnc_known_hosts y se vuelve a conectar.
    func trustHostKey() {
        guard case .confirmHostKey(let fingerprint, _, _) = state,
              let server = model?.server(serverID), let vnc = server.vnc else { return }
        do {
            try knownHosts.trust(host: server.host, port: vnc.port, fingerprint: fingerprint)
        } catch {
            state = .ended("No se pudo guardar la huella: \(error.localizedDescription)")
            return
        }
        connect(password: lastCredentials.password, user: lastCredentials.user)
    }

    func rejectHostKey() {
        state = .ended("Conexión cancelada: huella del servidor sin confirmar")
        model?.tabEnded(tabID)
    }

    private func stopClient() {
        tasks.forEach { $0.cancel() }
        tasks.removeAll()
        outgoing?.finish()
        outgoing = nil
        if let client { Task { await client.stop() } }
        client = nil
    }

    func handle(_ event: VNCEvent) {
        switch event {
        case .connected(let initMsg, let security):
            state = .connected
            encrypted = security == 5 || security == 129
            desktopName = initMsg.name
            view.framebufferResized()
            sendLocalClipboardIfNeeded()
        case .updated:
            view.setNeedsRender()
        case .resized:
            view.framebufferResized()
        case .cursor(let update):
            view.setRemoteCursor(update)
        case .clipboard(let text):
            clipboard.received(remote: text)
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        case .bell:
            NSSound.beep()
        case .needsCredentials(let userRequired):
            state = .needsCredentials(userRequired: userRequired)
        case .hostKey(let fingerprint, let display, let changed):
            state = .confirmHostKey(fingerprint: fingerprint, display: display, changed: changed)
        case .disconnected(let reason):
            view.releaseAll()
            state = .ended(reason.message)
            if case .unsupportedSecurity = reason { unsupportedSecurity = true }
            if case .authFailed = reason, !reason.message.hasPrefix("Demasiados") { wrongPassword = true }   // .rejected no
            model?.tabEnded(tabID)
        }
    }

    // MARK: Envío

    private func enqueue(_ op: Outgoing) {
        guard state == .connected else { return }
        outgoing?.yield(op)
    }

    func send(key: UInt32, down: Bool) { enqueue(.key(key, down)) }

    func send(pointer buttons: UInt8, x: Int, y: Int) { enqueue(.pointer(buttons, x, y)) }

    func tap(_ keysym: UInt32, ctrl: Bool = false) {
        if ctrl { send(key: Keysym.ctrl, down: true) }
        send(key: keysym, down: true)
        send(key: keysym, down: false)
        if ctrl { send(key: Keysym.ctrl, down: false) }
    }

    func sendCtrlAltDel() {
        for step in KeySequences.ctrlAltDel { send(key: step.keysym, down: step.down) }
    }

    /// Spec 6.5: el portapapeles de la Mac viaja al servidor al entrar en la pestaña, sin repetir ni rebotar.
    func sendLocalClipboardIfNeeded() {
        guard state == .connected, let text = NSPasteboard.general.string(forType: .string),
              clipboard.shouldSend(local: text) else { return }
        enqueue(.clipboard(text))
    }

    /// ⌘V: primero el portapapeles, luego Ctrl+V en el servidor.
    func pasteThenCtrlV() {
        sendLocalClipboardIfNeeded()
        tap(Keysym.forCharacter("v"), ctrl: true)
    }

    /// Para pantallas de inicio de sesión y servidores sin portapapeles: teclea el texto.
    func typeClipboard() {
        guard let text = NSPasteboard.general.string(forType: .string) else { return }
        for ch in text where ch != "\r" {
            tap(ch == "\n" || ch == "\r\n" ? 0xFF0D : Keysym.forCharacter(ch))
        }
    }
}

/// Mantiene vivas las sesiones VNC aunque se cambie de pestaña.
@MainActor
final class VNCSessions {
    private var sessions: [UUID: VNCSession] = [:]

    func session(for tab: TerminalTabItem, serverID: UUID, model: AppModel) -> VNCSession {
        if let existing = sessions[tab.id] { return existing }
        let session = VNCSession(tabID: tab.id, serverID: serverID, model: model)
        sessions[tab.id] = session
        DispatchQueue.main.async { session.start() }
        return session
    }

    func existing(_ id: UUID) -> VNCSession? { sessions[id] }

    func close(_ id: UUID) {
        sessions[id]?.stop()
        sessions[id] = nil
    }
}
