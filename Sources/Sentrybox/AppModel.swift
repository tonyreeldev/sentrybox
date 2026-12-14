import AppKit
import Observation
import SentryboxCore
import SwiftUI

enum TabKind: Equatable {
    case local
    case ssh(serverID: UUID)
    case vnc(serverID: UUID)
    case files(serverID: UUID)
}

struct TerminalTabItem: Identifiable, Equatable {
    let id: UUID
    let kind: TabKind
    var title: String
    /// Comando inicial opcional para pestañas locales (p. ej. instalar con brew).
    var command: String?
}

struct SidebarGroup: Identifiable {
    static let offlineName = "Sin conexión"
    let name: String
    let servers: [Server]
    let priority: Bool
    var id: String { (priority ? "!" : "") + name }
}

struct HostKeyPrompt: Identifiable {
    /// Qué se hace al aceptar la huella: abrir la terminal o encender el monitor de la fila.
    enum Then: Equatable { case terminal, monitor }
    let id = UUID()
    let server: Server
    let status: HostKeyStatus
    var then: Then = .terminal
}

struct InstallPrompt: Identifiable {
    let id = UUID()
    let appName: String
    let brewCask: String?
    let fallbackURL: URL?
    /// Servidor cuyo escritorio remoto se abre en cuanto termine la instalación.
    var thenOpenRDP: UUID? = nil
}

enum StatusFilter: String, CaseIterable {
    case all = "Todos", online = "En línea", offline = "Sin señal"
}

@MainActor @Observable
final class AppModel {
    var servers: [Server] = [] {
        didSet {
            alerts.prune(watched: Set(servers.filter(\.watch).map(\.id)))
            updateKeepAwake()
        }
    }
    var tabs: [TerminalTabItem] = []
    var selectedTabID: UUID?
    var selectedServerID: UUID?
    var health: [UUID: ServerHealth] = [:]
    var isRefreshingHealth = false
    /// Servidores cuya huella pregunta ssh en la terminal (alias de ~/.ssh/config).
    var askHostKeyServerIDs: Set<UUID> = []
    var lastHealthCheck: Date?
    var endedTabIDs: Set<UUID> = []
    var search = ""
    var statusFilter: StatusFilter = .all
    var protocolFilter: ProtocolFilter = .all

    // Hojas y avisos
    var editingServer: Server?
    var creatingServer: NewServerKind?
    var showImport = false
    var showSwitcher = false
    var hostKeyPrompt: HostKeyPrompt?
    var installPrompt: InstallPrompt?
    var alertMessage: String?
    /// Archivos no puede abrirse sin la huella confirmada: se ofrece abrir una terminal.
    var filesNeedsTerminal: UUID?
    /// Pestaña con un archivo sin guardar que se pidió cerrar: Guardar / Descartar / Cancelar.
    var pendingCloseTabID: UUID?

    let store: ServerStore
    let sessions = TerminalSessions()
    let vncSessions = VNCSessions()
    let filesSessions = FilesSessions()

    /// Todas las contraseñas en una entrada del Llavero (un solo permiso de macOS).
    let secrets: SecretVault

    let filesConnector: FilesConnector
    let monitor: MonitorCenter
    let alerts: AlertCenter
    let windowsAppURL: () -> URL?
    /// Abre el .rdp con Windows App (reemplazable en las pruebas).
    var openRDPFile: (URL, URL) -> Void = { file, app in
        NSWorkspace.shared.open([file], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
    }
    private var installWatch: Task<Void, Never>?
    private var quitting = false

    /// Al cerrar la app: no deja maestras de «Vigilar» vivas e instala la actualización descargada, si la hay.
    func prepareForQuit() {
        quitting = true
        monitor.stop()
        updater.installOnQuit(relaunch: relaunchAfterUpdate)
    }

    /// Actualizaciones automáticas (desde las releases de GitHub).
    let updater: Updater
    /// «Reiniciar y actualizar»: tras instalar, abrir la nueva.
    @ObservationIgnored var relaunchAfterUpdate = false

    /// «Buscar actualizaciones…» del menú: busca ya y cuenta el resultado.
    func checkForUpdatesManually() async {
        guard updater.isAvailable else {
            if case .unavailable(let why) = updater.state { alertMessage = why }
            return
        }
        await updater.check(manual: true)
        switch updater.state {
        case .upToDate:
            alertMessage = "Tienes la última versión de SentryBox (\(updater.currentVersion?.description ?? "?"))."
        case .ready(let r, _):
            alertMessage = "SentryBox \(r.version) ya está descargada y verificada: se instalará al cerrar la app (o usa «Reiniciar y actualizar» en Ajustes)."
        case .failed(let why):
            alertMessage = "No se pudo buscar la actualización: \(why)."
        default: break
        }
    }
    /// Bienvenida de la primera vez.
    var showWelcome = false

    static let welcomeKey = "welcomeShown"
    static func shouldShowWelcome(_ d: UserDefaults = .standard) -> Bool { !d.bool(forKey: welcomeKey) }
    static func markWelcomeShown(_ d: UserDefaults = .standard) { d.set(true, forKey: welcomeKey) }
    let hostKeyCheck: @Sendable (String, Int) async -> HostKeyStatus

    init(store: ServerStore = ServerStore(fileURL: ServerStore.defaultURL), secrets: SecretVault? = nil,
         filesConnector: FilesConnector? = nil, monitorReader: MonitorReading = MonitorReader(), notifier: Notifier? = nil,
         windowsAppURL: @escaping () -> URL? = { AppModel.appURL(RemoteLaunch.windowsAppBundleID) },
         hostKeyCheck: @escaping @Sendable (String, Int) async -> HostKeyStatus = { await HostKeys.check(host: $0, port: $1) },
         updater: Updater? = nil) {
        self.updater = updater ?? Updater()
        self.store = store
        self.filesConnector = filesConnector ?? SystemFilesConnector()
        self.monitor = MonitorCenter(reader: monitorReader)
        let systemNotifier = notifier == nil ? SystemNotifier() : nil
        self.alerts = AlertCenter(notifier: notifier ?? systemNotifier!)
        self.windowsAppURL = windowsAppURL
        self.hostKeyCheck = hostKeyCheck
        self.secrets = secrets ?? SecretVault(store: Keychain(trustedAppPaths: [Bundle.main.bundlePath, AppModel.askpassPath]))
        do {
            servers = try store.load()
        } catch {
            alertMessage = "No se pudo leer la lista de servidores: \(error.localizedDescription)"
        }
        // «Vigilar» abre su propia maestra solo si la huella ya está confirmada (nunca pregunta).
        monitor.ensureMaster = { [weak self] server in
            guard let self, let ssh = server.ssh else { return }
            // Maestra viva: nada que hacer (sin ssh-keyscan cada minuto, que podría disparar fail2ban).
            if await self.filesConnector.hasMaster(for: server) { return }
            switch await self.hostKeyCheck(server.host, ssh.port) {
            case .known: break
            case .unreachable: throw MonitorError.noConnection
            default: throw MonitorWatchError.hostKeyUnconfirmed
            }
            try await self.filesConnector.ensureMaster(for: server)
        }
        // Servidor guardado con otro sistema (p. ej. Windows importado como Linux): se corrige por el saludo SSH.
        monitor.detectOS = { server in
            guard let ssh = server.ssh, HostKeys.canPrecheck(server) else { return nil }
            return await SSHBanner.detect(host: server.host, port: ssh.port)
        }
        monitor.fixOS = { [weak self] server, os in
            guard let self, let i = self.servers.firstIndex(where: { $0.id == server.id }) else { return }
            var updated = self.servers
            updated[i].os = os
            if (try? self.store.save(updated)) != nil { self.servers = updated }
        }
        // Con el servidor actual, no el de cuando empezó la lectura (pudo dejar de vigilarse o borrarse entretanto).
        monitor.onResult = { [weak self] server, observation, now in
            guard let self, let current = self.servers.first(where: { $0.id == server.id }), current.watch, current.ssh != nil
            else { return }
            self.alerts.handle(current, observation, now: now)
        }
        systemNotifier?.onOpen = { [weak self] id in self?.reveal(serverID: id) }
        monitor.closeMaster = { [weak self] server in
            guard let self else { return }
            // Al salir se cierra siempre; en marcha, no si la terminal o Archivos aún la usan.
            if !self.quitting, self.liveServerIDs.contains(server.id) { return }
            self.filesConnector.closeMaster(for: server)
        }
        updateKeepAwake()
    }

    // MARK: Rutas

    static var askpassPath: String {
        Bundle.main.executableURL!.deletingLastPathComponent().appendingPathComponent("sentrybox-askpass").path
    }

    var askpassPath: String { Self.askpassPath }

    /// Al abrir la app: lee la entrada única (aquí sale, si hace falta, el único aviso de macOS).
    func unlockSecrets() {
        guard !secretsUnlocked else { return }
        secretsUnlocked = true
        let secrets = self.secrets
        Task.detached(priority: .userInitiated) { try? secrets.load() }
    }

    @ObservationIgnored private var secretsUnlocked = false

    // MARK: Consultas

    var openSSHServerIDs: Set<UUID> {
        Set(tabs.compactMap { tab in
            if case .ssh(let id) = tab.kind, !endedTabIDs.contains(tab.id) { return id }
            return nil
        })
    }

    /// Servidores con conexión abierta (terminal SSH viva o pestaña de Archivos): el monitor los lee cada 5 s.
    var liveServerIDs: Set<UUID> {
        openSSHServerIDs.union(tabs.compactMap { tab in
            if case .files(let id) = tab.kind { return id }
            return nil
        }).union(demoLive)
    }

    /// Modo demostración: sin comprobaciones de red y con conexiones «abiertas» simuladas.
    @ObservationIgnored var isDemo = false
    @ObservationIgnored var demoLive: Set<UUID> = []

    func status(_ server: Server) -> ServerStatus {
        ServerStatus(health: health[server.id], sessionOpen: openSSHServerIDs.contains(server.id))
    }

    func onlineCount(_ list: [Server]) -> Int { list.filter { status($0).isOnline }.count }

    var filteredGroups: [(group: String, servers: [Server])] {
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        let list = (q.isEmpty ? servers : servers.filter {
            $0.name.lowercased().contains(q) || $0.host.lowercased().contains(q) || $0.group.lowercased().contains(q)
        }).filter { server in
            guard protocolFilter.matches(server) else { return false }
            return switch statusFilter {
            case .all: true
            case .online: status(server).isOnline
            case .offline: status(server) == .offline
            }
        }
        return ServerStore.grouped(list)
    }

    /// Grupos de la lista lateral: primero «SIN CONEXIÓN» (los que no responden, sacados de su grupo) y luego el resto.
    var sidebarGroups: [SidebarGroup] {
        let groups = filteredGroups
        let offline = groups.flatMap(\.servers).filter { status($0) == .offline }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        let offlineIDs = Set(offline.map(\.id))
        var out: [SidebarGroup] = []
        if !offline.isEmpty { out.append(SidebarGroup(name: SidebarGroup.offlineName, servers: offline, priority: true)) }
        for g in groups {
            let rest = g.servers.filter { !offlineIDs.contains($0.id) }
            if !rest.isEmpty { out.append(SidebarGroup(name: g.group, servers: rest, priority: false)) }
        }
        return out
    }

    /// Servidores con ese tipo de conexión (para las fichas del filtro).
    func count(_ filter: ProtocolFilter) -> Int { servers.filter(filter.matches).count }

    var existingGroups: [String] { ServerGroups.names(servers) }

    func server(_ id: UUID?) -> Server? {
        guard let id else { return nil }
        return servers.first { $0.id == id }
    }

    // MARK: Pestañas

    func newLocalTab(command: String? = nil, title: String = "zsh — local") {
        let tab = TerminalTabItem(id: UUID(), kind: .local, title: title, command: command)
        tabs.append(tab)
        selectedTabID = tab.id
    }

    func closeTab(_ id: UUID) {
        sessions.close(id)
        vncSessions.close(id)
        filesSessions.close(id)
        endedTabIDs.remove(id)
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        let closed = tabs.remove(at: index)
        if case .files(let serverID) = closed.kind, let server = server(serverID), !server.watch,
           !monitor.peeking.contains(serverID),
           !tabs.contains(where: { $0.kind == .files(serverID: serverID) || $0.kind == .ssh(serverID: serverID) }) {
            filesConnector.closeMaster(for: server)
        }
        if selectedTabID == id {
            selectedTabID = tabs.isEmpty ? nil : tabs[min(index, tabs.count - 1)].id
        }
    }

    func closeSelectedTab() {
        if let id = selectedTabID { requestCloseTab(id) }
    }

    /// Editor de la pestaña Archivos con cambios sin guardar.
    func unsavedEditor(_ id: UUID) -> EditorSession? {
        guard let editor = filesSessions.existing(id)?.editor, editor.isDirty else { return nil }
        return editor
    }

    func isTabDirty(_ id: UUID) -> Bool { unsavedEditor(id) != nil }

    /// Salir con archivos sin guardar: se muestra el primero (Guardar / Descartar / Cancelar) y no se sale.
    func shouldTerminate() -> Bool {
        guard let dirty = tabs.first(where: { isTabDirty($0.id) }) else { return true }
        requestCloseTab(dirty.id)
        return false
    }

    /// Cierra, o pregunta antes si hay un archivo sin guardar.
    func requestCloseTab(_ id: UUID) {
        if isTabDirty(id) { selectedTabID = id; pendingCloseTabID = id } else { closeTab(id) }
    }

    func saveAndCloseTab(_ id: UUID) async {
        guard let editor = unsavedEditor(id) else { closeTab(id); return }
        await editor.save()
        if !editor.isDirty { closeTab(id) }
    }

    func tabEnded(_ id: UUID) {
        endedTabIDs.insert(id)
    }

    /// Una pestaña VNC que vuelve a conectar en la misma sesión (p. ej. tras escribir la contraseña).
    func tabResumed(_ id: UUID) {
        endedTabIDs.remove(id)
    }

    func reconnect(_ id: UUID) {
        guard let tab = tabs.first(where: { $0.id == id }) else { return }
        sessions.close(id)
        vncSessions.close(id)
        endedTabIDs.remove(id)
        let fresh = TerminalTabItem(id: UUID(), kind: tab.kind, title: tab.title, command: tab.command)
        if let index = tabs.firstIndex(where: { $0.id == id }) { tabs[index] = fresh }
        selectedTabID = fresh.id
    }

    // MARK: SSH

    func openSSH(_ server: Server) async {
        guard let ssh = server.ssh else { return }
        // Con bastión no se puede escanear desde aquí: ssh pregunta la huella en la terminal.
        guard HostKeys.canPrecheck(server) else { addSSHTab(server); return }
        let status = await HostKeys.check(host: server.host, port: ssh.port)
        switch status {
        case .known:
            addSSHTab(server)
        case .unreachable where await HostKeys.isSSHConfigAlias(server.host):
            // Alias de ~/.ssh/config: ssh-keyscan no lo resuelve, pero ssh sí.
            askHostKeyServerIDs.insert(server.id)
            addSSHTab(server)
        case .unreachable:
            alertMessage = "No se pudo contactar al servidor \(server.name) (\(server.host):\(ssh.port))."
        case .unknown, .changed:
            hostKeyPrompt = HostKeyPrompt(server: server, status: status)
        }
    }

    func acceptHostKey(_ prompt: HostKeyPrompt) async {
        hostKeyPrompt = nil
        guard let ssh = prompt.server.ssh else { return }
        let (line, replacing): (String, Bool) = switch prompt.status {
        case .unknown(_, _, let keyLine): (keyLine, false)
        case .changed(_, _, _, let keyLine): (keyLine, true)
        default: ("", false)
        }
        guard !line.isEmpty else { return }
        do {
            try await HostKeys.trust(keyLine: line, host: prompt.server.host, port: ssh.port, replacing: replacing)
            forgetHostKeyCheck(prompt.server.id)
            switch prompt.then {
            case .terminal: addSSHTab(prompt.server)
            case .monitor: monitor.setPeek(prompt.server.id, true)
            }
        } catch {
            alertMessage = "No se pudo guardar la clave del servidor: \(error.localizedDescription)"
        }
    }

    /// Doble clic en un servidor (lista o Inicio): SSH, si no VNC, si no RDP.
    func openDefault(_ server: Server) async {
        if server.ssh != nil { await openSSH(server) }
        else if server.vnc != nil { openVNC(server) }
        else if server.rdp != nil { openRDP(server) }
    }

    // MARK: Monitor de la fila

    /// Botón de la fila: enciende o apaga el monitor sin abrir la terminal (conexión de fondo, lectura cada 5 s).
    func toggleQuickMonitor(_ server: Server) async {
        guard let ssh = server.ssh else { return }
        if monitor.peeking.contains(server.id) {
            monitor.setPeek(server.id, false)
            homePeeks.remove(server.id)
            return
        }
        guard !isDemo else { monitor.setPeek(server.id, true); return }
        // Con bastión no se puede comprobar la huella desde aquí.
        guard HostKeys.canPrecheck(server) else {
            alertMessage = "\(server.name) se conecta por un bastión: abre la terminal para ver su monitor."
            return
        }
        switch await hostKeyCheck(server.host, ssh.port) {
        case .known:
            monitor.setPeek(server.id, true)
        case .unreachable:
            alertMessage = "No se pudo contactar al servidor \(server.name) (\(server.host):\(ssh.port))."
        case let status:
            hostKeyPrompt = HostKeyPrompt(server: server, status: status, then: .monitor)
        }
    }

    // MARK: Archivos

    func openFiles(_ server: Server) async {
        guard let ssh = server.ssh else { return }
        // sftp corre en modo lote: la huella tiene que estar confirmada (eso se hace en la terminal).
        if HostKeys.canPrecheck(server) {
            switch await hostKeyCheck(server.host, ssh.port) {
            case .known: break
            case .unreachable where !askHostKeyServerIDs.contains(server.id):
                alertMessage = "No se pudo contactar al servidor \(server.name) (\(server.host):\(ssh.port))."
                return
            default:
                if !openSSHServerIDs.contains(server.id) { filesNeedsTerminal = server.id; return }
            }
        } else if !openSSHServerIDs.contains(server.id) {
            filesNeedsTerminal = server.id
            return
        }
        do {
            try await filesConnector.ensureMaster(for: server)
        } catch let error as RemoteFilesError {
            alertMessage = "No se pudo conectar con \(server.name): " + error.message(action: "conectar", name: server.name, server: server.name)
            return
        } catch {
            alertMessage = "No se pudo conectar con \(server.name): \(error.localizedDescription)"
            return
        }
        let tab = TerminalTabItem(id: UUID(), kind: .files(serverID: server.id), title: "Archivos — \(server.name)")
        tabs.append(tab)
        selectedTabID = tab.id
    }

    private func addSSHTab(_ server: Server) {
        try? SSHCommand.prepareControlDir()
        let tab = TerminalTabItem(id: UUID(), kind: .ssh(serverID: server.id), title: server.name)
        tabs.append(tab)
        selectedTabID = tab.id
    }

    // MARK: VNC y RDP

    var vncViewer: VNCViewer {
        // Sin elección guardada, el visor integrado; si el usuario eligió otro, se respeta.
        VNCViewer(rawValue: UserDefaults.standard.string(forKey: "vncViewer") ?? "") ?? .sentrybox
    }

    nonisolated static func appURL(_ bundleID: String) -> URL? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
    }

    static func appURL(_ viewer: VNCViewer) -> URL? {
        viewer.bundleIDs.lazy.compactMap { appURL($0) }.first
    }

    /// Tipo de servidor VNC detectado (se recuerda mientras la app está abierta).
    private var detectedVNC: [UUID: VNCFlavor] = [:]

    func openVNC(_ server: Server) {
        Task { await openVNCNow(server) }
    }

    private func openVNCNow(_ server: Server) async {
        guard let vnc = server.vnc else { return }
        // Solo con un visor externo predeterminado se sondea el tipo de servidor (RealVNC → TigerVNC/Screens).
        var flavor = VNCFlavor.unknown
        if VNCLaunch.needsDetection(explicit: vnc.viewer, settingsDefault: vncViewer) {
            if let known = detectedVNC[server.id] {
                flavor = known
            } else {
                flavor = await VNCDetect.detect(host: server.host, port: vnc.port)
                if flavor != .unknown { detectedVNC[server.id] = flavor }
            }
        }
        let installed = Set(VNCViewer.allCases.filter { Self.appURL($0) != nil })
        switch VNCLaunch.decide(explicit: vnc.viewer, settingsDefault: vncViewer, flavor: flavor, installed: installed) {
        case .builtIn: openVNCTab(server)
        case .external(let viewer): openExternalVNC(server, vnc: vnc, viewer: viewer)
        }
    }

    /// Abre (o vuelve a) la pestaña del visor integrado.
    func openVNCTab(_ server: Server) {
        if let tab = tabs.first(where: { $0.kind == .vnc(serverID: server.id) && !endedTabIDs.contains($0.id) }) {
            selectedTabID = tab.id
            return
        }
        let tab = TerminalTabItem(id: UUID(), kind: .vnc(serverID: server.id), title: server.name)
        tabs.append(tab)
        selectedTabID = tab.id
    }

    /// «Abrir con <visor>» desde una pestaña cuyo servidor pide un cifrado no soportado.
    func openVNCExternally(_ server: Server, viewer: VNCViewer) {
        guard let vnc = server.vnc else { return }
        openExternalVNC(server, vnc: vnc, viewer: viewer)
    }

    /// Guarda la contraseña VNC escrita en la hoja de credenciales (Llavero) y marca el servidor.
    func saveVNCPassword(_ id: UUID, _ password: String, user: String? = nil) {
        guard var server = server(id), var vnc = server.vnc else { return }
        vnc.hasPassword = true
        if let user, !user.isEmpty { vnc.user = user }
        server.vnc = vnc
        do {
            try saveServer(server, sshPassword: nil, vncPassword: password)
        } catch {
            alertMessage = "No se pudo guardar la contraseña: \(error.localizedDescription)"
        }
    }

    private func openExternalVNC(_ server: Server, vnc: VNCAccess, viewer: VNCViewer) {
        guard let app = Self.appURL(viewer) else {
            installPrompt = InstallPrompt(appName: viewer.displayName, brewCask: viewer.brewCask, fallbackURL: viewer.downloadURL)
            return
        }
        var password: String?
        if viewer == .screenSharing, vnc.hasPassword {
            password = try? secrets.get(Keychain.account(server.id, .vnc))
        }
        if viewer.opensURL {
            guard let url = RemoteLaunch.vncURL(host: server.host, port: vnc.port, password: password) else {
                alertMessage = "El host «\(server.host)» no es válido para VNC. Corrígelo en Editar."
                return
            }
            NSWorkspace.shared.open([url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration(), completionHandler: nil)
        } else {
            let config = NSWorkspace.OpenConfiguration()
            config.arguments = RemoteLaunch.viewerArguments(viewer, host: server.host, port: vnc.port)
            config.createsNewApplicationInstance = true
            NSWorkspace.shared.openApplication(at: app, configuration: config, completionHandler: nil)
        }
    }

    func openRDP(_ server: Server) {
        guard let rdp = server.rdp else { return }
        guard let app = windowsAppURL() else {
            installPrompt = InstallPrompt(appName: "Windows App", brewCask: RemoteLaunch.windowsAppCask,
                                          fallbackURL: RemoteLaunch.windowsAppStoreURL, thenOpenRDP: server.id)
            return
        }
        do {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("Sentrybox", isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let file = dir.appendingPathComponent(RemoteLaunch.rdpFileName(serverName: server.name))
            try RemoteLaunch.rdpFileContents(host: server.host, rdp: rdp).write(to: file, atomically: true, encoding: .utf8)
            openRDPFile(file, app)
        } catch {
            alertMessage = "No se pudo preparar el escritorio remoto: \(error.localizedDescription)"
        }
    }

    /// Instala en una pestaña de terminal con Homebrew (y Homebrew antes, si falta). Si venía de un RDP,
    /// lo abre en cuanto Windows App aparece (se mira cada `pollInterval`, hasta 30 minutos).
    func install(_ prompt: InstallPrompt, pollInterval: Duration = .seconds(3)) {
        installPrompt = nil
        guard let cask = prompt.brewCask else {
            if let url = prompt.fallbackURL { NSWorkspace.shared.open(url) }
            return
        }
        newLocalTab(command: RemoteLaunch.installCommand(cask: cask, brewPath: RemoteLaunch.brewPath()),
                    title: "Instalar \(prompt.appName)")
        guard let serverID = prompt.thenOpenRDP else { return }
        installWatch?.cancel()
        installWatch = Task { [weak self] in
            let deadline = ContinuousClock.now + .seconds(30 * 60)
            while !Task.isCancelled, ContinuousClock.now < deadline {
                try? await Task.sleep(for: pollInterval)
                guard let self, !Task.isCancelled else { return }
                if self.windowsAppURL() != nil {
                    if let server = self.server(serverID) { self.openRDP(server) }
                    return
                }
            }
        }
    }

    // MARK: Servidores

    func saveServer(_ server: Server, sshPassword: String?, vncPassword: String?) throws {
        if let sshPassword, !sshPassword.isEmpty {
            try secrets.set(sshPassword, for: Keychain.account(server.id, .ssh))
        }
        if let vncPassword, !vncPassword.isEmpty {
            try secrets.set(vncPassword, for: Keychain.account(server.id, .vnc))
        }
        if server.ssh?.auth != .password { try? secrets.delete(Keychain.account(server.id, .ssh)) }
        if server.vnc?.hasPassword != true { try? secrets.delete(Keychain.account(server.id, .vnc)) }
        var updated = servers
        if let index = updated.firstIndex(where: { $0.id == server.id }) {
            updated[index] = server
        } else {
            updated.append(server)
        }
        try store.save(updated)
        servers = updated
        Task { await refreshHealth(of: server) }
        if server.watch { Task { await requestNotificationPermissionIfNeeded() } }
    }

    /// La primera vez que hay un servidor vigilado se piden las notificaciones (no al abrir la app).
    func requestNotificationPermissionIfNeeded() async {
        guard servers.contains(where: \.watch), alerts.notifier.permitted == nil, !askingNotifications else { return }
        askingNotifications = true
        defer { askingNotifications = false }
        _ = await alerts.notifier.requestPermission()
    }

    @ObservationIgnored private var askingNotifications = false

    /// Sistema según el saludo SSH (ssh-keyscan; reemplazable en las pruebas y en la demostración).
    @ObservationIgnored var osDetector: @Sendable (String, Int) async -> ServerOS? = { await SSHBanner.detect(host: $0, port: $1) }

    /// Para el formulario: nil si no hay host o si va por bastión (la consulta no pasa por el salto).
    func detectSystem(host: String, port: Int, proxyJump: String?) async -> ServerOS? {
        let h = host.trimmingCharacters(in: .whitespaces)
        guard !h.isEmpty, (proxyJump ?? "").trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        return await osDetector(h, port)
    }

    /// Mientras haya vigilados, macOS no pone la app en App Nap (estiraría las lecturas y nunca avisaría).
    @ObservationIgnored private var keepAwakeActivity: NSObjectProtocol?
    var keepsAwake: Bool { keepAwakeActivity != nil }

    private func updateKeepAwake() {
        if hasWatched, keepAwakeActivity == nil {
            keepAwakeActivity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep,
                                                                      reason: "Vigilar servidores")
        } else if !hasWatched, let activity = keepAwakeActivity {
            ProcessInfo.processInfo.endActivity(activity)
            keepAwakeActivity = nil
        }
    }

    var watchedServers: [Server] { servers.filter { $0.watch && $0.ssh != nil } }
    var hasWatched: Bool { !watchedServers.isEmpty }

    /// Icono de la barra: rojo si hay avisos; ámbar si algún vigilado pasa del 75 % o tiene un error.
    var menuLevel: MetricLevel? {
        if alerts.worst == .critical { return .critical }
        for server in watchedServers {
            if case .error = monitor.state[server.id] { return .warning }
            guard let s = monitor.history[server.id]?.latest else { continue }
            let values = [s.cpuPercent, s.memPercent] + (s.fullestDisk.map { [$0.percent] } ?? [])
            if values.contains(where: { MetricLevel.of($0) != .normal }) { return .warning }
        }
        return nil
    }

    /// Inicio: ni servidor ni pestaña elegidos.
    var isHome: Bool { selectedTabID == nil && server(selectedServerID) == nil }

    /// Vuelve a Inicio (las pestañas siguen abiertas).
    func goHome() {
        selectedTabID = nil
        selectedServerID = nil
    }

    /// Clic en una notificación: muestra la ventana con el servidor elegido.
    func reveal(serverID: UUID) {
        guard servers.contains(where: { $0.id == serverID }) else { return }
        selectedServerID = serverID
        selectedTabID = nil
        onReveal()
    }

    /// Trae la ventana al frente (lo pone la app).
    @ObservationIgnored var onReveal: @MainActor () -> Void = {}

    func deleteServer(_ id: UUID) throws {
        let updated = servers.filter { $0.id != id }
        try store.save(updated)
        servers = updated
        try? secrets.delete(Keychain.account(id, .ssh))
        try? secrets.delete(Keychain.account(id, .vnc))
        health[id] = nil
        if selectedServerID == id { selectedServerID = nil }
    }

    func importHosts(_ items: [ImportPlanItem], group: String) throws {
        var updated = servers
        for item in items {
            let ssh = item.host.sshAccess(defaultUser: NSUserName())
            switch item.action {
            case .new:
                updated.append(Server(name: item.host.alias, group: group, host: item.host.hostName, os: item.os, ssh: ssh))
            case .addSSH(let id):
                if let i = updated.firstIndex(where: { $0.id == id }), updated[i].ssh == nil { updated[i].ssh = ssh }
            }
        }
        try store.save(updated)
        servers = updated
        Task { await refreshHealth() }
    }

    // MARK: Estado

    func refreshHealth() async {
        guard !isRefreshingHealth, !isDemo else { return }
        isRefreshingHealth = true
        defer { isRefreshingHealth = false; lastHealthCheck = Date() }
        await withTaskGroup(of: (UUID, ServerHealth).self) { group in
            for server in servers {
                group.addTask { (server.id, await HealthCheck.check(server)) }
            }
            for await (id, value) in group { record(id, value) }
        }
    }

    func refreshHealth(of server: Server) async {
        guard !isDemo else { return }
        record(server.id, await HealthCheck.check(server))
    }

    /// Última vez que cada servidor respondió (desde que se abrió la app).
    private(set) var lastSeen: [UUID: Date] = [:]

    private func record(_ id: UUID, _ value: ServerHealth) {
        health[id] = value
        if value.reachable { lastSeen[id] = Date() }
    }

    // MARK: Monitor de Inicio

    /// «Pausar monitoreo» de Inicio (dura lo que la sesión de la app).
    var homeMonitorPaused = false
    /// Servidores que Inicio encendió solo (al salir de Inicio se apagan; los encendidos a mano se quedan).
    private(set) var homePeeks: Set<UUID> = []
    /// Huellas ya comprobadas en esta sesión (para no lanzar ssh-keyscan cada vez que se vuelve a Inicio).
    @ObservationIgnored private var hostKeyKnown: [UUID: Bool] = [:]
    /// Servidores que Inicio no pudo vigilar por no tener la huella confirmada (o por bastión).
    private(set) var homeSkipped: Set<UUID> = []

    /// Inicio a la vista: enciende el monitor de los servidores SSH en línea con huella confirmada.
    func startHomeMonitor() async {
        guard !homeMonitorPaused else { return }
        let live = liveServerIDs
        let candidates = servers.filter {
            $0.ssh != nil && status($0).isOnline && !monitor.peeking.contains($0.id) && !live.contains($0.id)
        }
        guard !candidates.isEmpty else { return }
        var known: [Server] = []
        if isDemo {
            known = candidates
        } else {
            let check = hostKeyCheck
            let unchecked = candidates.filter { hostKeyKnown[$0.id] == nil && HostKeys.canPrecheck($0) }
            let results: [(UUID, Bool)] = await withTaskGroup(of: (UUID, Bool).self) { group in
                for server in unchecked {
                    let host = server.host, port = server.ssh!.port, id = server.id
                    group.addTask { (id, await check(host, port) == .known) }
                }
                var out: [(UUID, Bool)] = []
                for await r in group { out.append(r) }
                return out
            }
            for (id, ok) in results { hostKeyKnown[id] = ok }
            known = candidates.filter { hostKeyKnown[$0.id] == true }
        }
        // Pudo pausarse o salir de Inicio mientras se comprobaban las huellas.
        guard !homeMonitorPaused, homeVisible else { return }
        for server in known {
            monitor.setPeek(server.id, true)
            homePeeks.insert(server.id)
        }
        homeSkipped = Set(candidates.map(\.id)).subtracting(known.map(\.id))
    }

    /// Inicio dejó de verse (o se pausó): apaga lo que encendió Inicio.
    func stopHomeMonitor() {
        for id in homePeeks where monitor.peeking.contains(id) { monitor.setPeek(id, false) }
        homePeeks.removeAll()
    }

    @ObservationIgnored var homeVisible = false

    func homeAppeared() {
        homeVisible = true
        Task { await startHomeMonitor() }
    }

    func homeDisappeared() {
        homeVisible = false
        stopHomeMonitor()
    }

    func toggleHomeMonitorPause() {
        homeMonitorPaused.toggle()
        if homeMonitorPaused { stopHomeMonitor() } else { Task { await startHomeMonitor() } }
    }

    /// Huella aceptada desde la app: Inicio ya puede vigilar ese servidor.
    func forgetHostKeyCheck(_ id: UUID) { hostKeyKnown[id] = nil }
}
