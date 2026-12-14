import AppKit
import SentryboxCore
import SwiftUI

struct ServerForm: View {
    let original: Server?
    var kind: NewServerKind = .linuxSSH
    @FocusState private var hostFocused: Bool
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var group = ""
    @State private var host = ""
    @State private var os: ServerOS = .linux

    @State private var useSSH = true
    @State private var sshPort = "22"
    @State private var sshUser = ""
    @State private var authKind = 0          // 0 contraseña, 1 clave, 2 agente
    @State private var sshPassword = ""
    @State private var keyPath = "~/.ssh/id_ed25519"
    @State private var proxyJump = ""
    @State private var watch = false
    /// Sistema detectado por el saludo SSH, y si el usuario lo eligió a mano (entonces se respeta).
    @State private var detectedOS: ServerOS?
    @State private var userChoseOS = false

    @State private var useVNC = false
    @State private var vncPort = "5900"
    @State private var vncPassword = ""
    @State private var vncHasPassword = false
    @State private var vncViewerChoice = ""   // "" = predeterminado
    @State private var vncUser = ""

    @State private var useRDP = false
    @State private var rdpPort = "3389"
    @State private var rdpUser = ""
    @State private var rdpSize = 0           // 0 pantalla completa, 1 1920×1080, 2 1600×900, 3 1280×800
    @State private var rdpShareDrives = false

    @State private var testLines: [DiagnosisLine] = []
    @State private var testing = false
    @State private var keyCheckToken = 0
    @State private var configHosts: [ImportedHost] = []
    @State private var configName = ""
    @State private var loadedFrom: String?
    @State private var error: String?

    private let sizes: [(Int, Int)?] = [nil, (1920, 1080), (1600, 900), (1280, 800)]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(original == nil ? "Nuevo servidor · \(kind == .fromFile ? "desde archivo" : kind.title)" : "Editar servidor").font(Theme.font(.headlineMd))
                    Text("Las contraseñas se guardan en el Llavero de esta Mac.")
                        .font(Theme.font(.bodySm)).foregroundStyle(Theme.onSurfaceVariant)
                }
                Spacer()
                Button("Cargar desde archivo SSH…", action: chooseConfig).buttonStyle(SecondaryButtonStyle())
            }
            .padding(20)
            if !configHosts.isEmpty {
                HStack(spacing: 10) {
                    Text("\(configHosts.count) hosts en \(configName). ¿Cuál cargo?")
                        .font(Theme.font(.bodySm)).foregroundStyle(Theme.onSurfaceVariant)
                    Menu("Elegir host") {
                        ForEach(configHosts, id: \.alias) { h in
                            Button("\(h.alias) — \(h.user.map { "\($0)@" } ?? "")\(h.hostName):\(h.port)") { apply(h) }
                        }
                    }
                    .fixedSize()
                    Spacer()
                    Button { configHosts = [] } label: { Image(systemName: "xmark") }.buttonStyle(.borderless)
                }
                .padding(.horizontal, 20).padding(.bottom, 12)
            } else if let loadedFrom {
                Label(loadedFrom, systemImage: "checkmark.circle")
                    .font(Theme.font(.bodySm)).foregroundStyle(Theme.success)
                    .padding(.horizontal, 20).padding(.bottom, 12)
            }
            Rectangle().fill(Theme.outlineVariant).frame(height: 1)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    labeled("Nombre o alias") { TextField("p. ej. app-prod", text: $name).sentryField() }
                    HStack(spacing: 12) {
                        labeled("Grupo") {
                            HStack {
                                TextField(model.existingGroups.isEmpty ? "p. ej. Oficina" : "Elige uno o escribe uno nuevo", text: $group).sentryField()
                                if !model.existingGroups.isEmpty {
                                    Menu {
                                        ForEach(model.existingGroups, id: \.self) { g in Button(g) { group = g } }
                                    } label: { Image(systemName: "chevron.down") }
                                    .menuStyle(.borderlessButton).frame(width: 28)
                                }
                            }
                        }
                        labeled("Sistema") {
                            VStack(alignment: .leading, spacing: 4) {
                                Picker("", selection: Binding(get: { os }, set: { os = $0; userChoseOS = true })) {
                                    Text("Linux").tag(ServerOS.linux)
                                    Text("Windows").tag(ServerOS.windows)
                                }.pickerStyle(.segmented).labelsHidden()
                                if let detectedOS {
                                    Text("Detectado por SSH: \(detectedOS == .windows ? "Windows" : "Linux")")
                                        .font(Theme.font(.bodySm)).foregroundStyle(Theme.onSurfaceVariant)
                                }
                            }
                        }
                    }
                    labeled("Host o IP") { TextField("192.168.1.10", text: $host).sentryField(mono: true).focused($hostFocused) }

                    section("SSH", isOn: $useSSH) {
                        HStack(spacing: 12) {
                            labeled("Usuario") { TextField("root", text: $sshUser).sentryField(mono: true) }
                            labeled("Puerto") { TextField("22", text: $sshPort).sentryField(mono: true) }.frame(width: 110)
                        }
                        labeled("Autenticación (Llavero)") {
                            Picker("", selection: $authKind) {
                                Text("Contraseña").tag(0)
                                Text("Clave SSH").tag(1)
                                Text("Agente").tag(2)
                            }.pickerStyle(.segmented).labelsHidden()
                        }
                        if authKind == 0 {
                            labeled("Contraseña") {
                                RevealableSecureField(original?.ssh?.auth == .password ? "Sin cambios" : "", text: $sshPassword)
                            }
                        } else if authKind == 1 {
                            labeled("Clave privada") {
                                HStack(spacing: 8) {
                                    TextField("~/.ssh/id_ed25519", text: $keyPath).sentryField(mono: true)
                                    Button("Elegir…", action: chooseKey).buttonStyle(SecondaryButtonStyle())
                                }
                            }
                            keyStatusView
                        }
                        labeled("Bastión / ProxyJump (opcional)") {
                            TextField("Ninguno (conexión directa)", text: $proxyJump).sentryField(mono: true)
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Toggle("Vigilar", isOn: $watch).toggleStyle(.switch).tint(Theme.primary).font(Theme.font(.bodyMd))
                            Text("Mantiene la conexión y lee el monitor cada minuto aunque no tengas la terminal abierta.")
                                .font(Theme.font(.bodySm)).foregroundStyle(Theme.onSurfaceVariant)
                        }
                    }

                    section("Pantalla remota (VNC)", isOn: $useVNC) {
                        HStack(spacing: 12) {
                            labeled("Usuario (opcional)") { TextField("Solo si el servidor lo pide", text: $vncUser).sentryField(mono: true) }
                            labeled("Contraseña VNC") {
                                RevealableSecureField(vncHasPassword ? "Sin cambios" : "Opcional", text: $vncPassword)
                            }
                            labeled("Puerto") { TextField("5900", text: $vncPort).sentryField(mono: true) }.frame(width: 110)
                        }
                        labeled("Visor") {
                            Picker("", selection: $vncViewerChoice) {
                                Text("Predeterminado (Ajustes)").tag("")
                                ForEach(VNCViewer.allCases, id: \.rawValue) { Text($0.displayName).tag($0.rawValue) }
                            }.labelsHidden()
                        }
                        Text("Predeterminado: se abre en SentryBox, también RealVNC Server (cifrado RA2). El usuario solo hace falta si el servidor usa cuentas del sistema.")
                            .font(Theme.font(.bodySm)).foregroundStyle(Theme.onSurfaceVariant)
                    }

                    section("Escritorio remoto (RDP)", isOn: $useRDP) {
                        HStack(spacing: 12) {
                            labeled("Usuario") { TextField("Administrator", text: $rdpUser).sentryField(mono: true) }
                            labeled("Puerto") { TextField("3389", text: $rdpPort).sentryField(mono: true) }.frame(width: 110)
                        }
                        labeled("Tamaño") {
                            Picker("", selection: $rdpSize) {
                                Text("Pantalla completa").tag(0)
                                Text("1920×1080").tag(1)
                                Text("1600×900").tag(2)
                                Text("1280×800").tag(3)
                            }.labelsHidden()
                        }
                        Toggle("Compartir las carpetas de la Mac", isOn: $rdpShareDrives).font(Theme.font(.bodyMd))
                        Text("Windows App pedirá la contraseña la primera vez y puede recordarla.")
                            .font(Theme.font(.bodySm)).foregroundStyle(Theme.onSurfaceVariant)
                    }

                    if let error {
                        Text(error).font(Theme.font(.bodySm)).foregroundStyle(Theme.error)
                    }
                }
                .padding(20)
            }

            if testing || !testLines.isEmpty { diagnosisPanel }
            Rectangle().fill(Theme.outlineVariant).frame(height: 1)
            HStack(spacing: 10) {
                Button(testing ? "Probando…" : "Probar conexión") { Task { await test() } }
                    .buttonStyle(SecondaryButtonStyle()).disabled(testing)
                    .help("Comprueba nombre, puerto, tipo de servidor, clave e inicio de sesión (sin enviar contraseñas)")
                Spacer()
                Button("Cancelar") { dismiss() }.buttonStyle(SecondaryButtonStyle()).keyboardShortcut(.cancelAction)
                Button("Guardar") { save() }.buttonStyle(PrimaryButtonStyle()).keyboardShortcut(.defaultAction)
            }
            .padding(16)
        }
        .frame(width: 560, height: 680)
        .background(Theme.surfaceContainerLowest)
        .onAppear(perform: load)
        // Al escribir host y puerto SSH (con una pausa, para no consultar a cada tecla) se detecta el sistema.
        .task(id: "\(useSSH)|\(host)|\(sshPort)|\(proxyJump)") {
            guard useSSH else { detectedOS = nil; return }
            try? await Task.sleep(for: .milliseconds(900))
            guard !Task.isCancelled else { return }
            await detectOS()
        }
    }

    // MARK: Clave SSH

    private var keyStatus: KeyFileStatus {
        _ = keyCheckToken
        return SSHKeyFile.check(SSHKeyFile.expand(keyPath.trimmingCharacters(in: .whitespaces)))
    }

    @ViewBuilder private var keyStatusView: some View {
        switch keyStatus {
        case .ok:
            Label("Clave privada válida", systemImage: "checkmark.circle")
                .font(Theme.font(.bodySm)).foregroundStyle(Theme.success)
        case .missing:
            Label("No se encuentra el archivo.", systemImage: "questionmark.circle")
                .font(Theme.font(.bodySm)).foregroundStyle(Theme.warning)
        case .publicKey:
            Label("Es la clave pública (.pub); elige el archivo sin .pub.", systemImage: "exclamationmark.triangle")
                .font(Theme.font(.bodySm)).foregroundStyle(Theme.warning)
        case .notAKey:
            Label("Este archivo no es una clave privada SSH.", systemImage: "exclamationmark.triangle")
                .font(Theme.font(.bodySm)).foregroundStyle(Theme.warning)
        case .tooOpen(let perms):
            HStack(spacing: 8) {
                Label("Otros usuarios pueden leerla (\(String(perms, radix: 8))); ssh la rechazará.", systemImage: "lock.open")
                    .font(Theme.font(.bodySm)).foregroundStyle(Theme.warning)
                Button("Corregir permisos (600)") {
                    try? SSHKeyFile.fixPermissions(SSHKeyFile.expand(keyPath))
                    keyCheckToken += 1   // volver a revisar la clave
                }
                .buttonStyle(SecondaryButtonStyle())
            }
        }
    }

    private func chooseKey() {
        let panel = NSOpenPanel()
        panel.title = "Elegir clave privada SSH"
        panel.prompt = "Elegir"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true
        panel.directoryURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".ssh")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        keyPath = SSHKeyFile.abbreviate(url)
        keyCheckToken += 1
        // Completar lo que falte con lo que se sepa de esta clave (comentario usuario@host, perfiles que la usan).
        configName = SSHKeyFile.abbreviate(url)
        if let found = SSHFileImport.load(url: url).first { apply(found, onlyEmpty: true) }
    }

    // MARK: Archivo de configuración SSH

    private func chooseConfig() {
        let panel = NSOpenPanel()
        panel.title = "Cargar datos desde un archivo de configuración SSH"
        panel.prompt = "Cargar"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true
        panel.directoryURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".ssh")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        configName = SSHKeyFile.abbreviate(url)
        loadedFrom = nil
        let hosts = SSHFileImport.load(url: url)
        switch hosts.count {
        case 0: error = "No encontré datos de conexión (IP, host o usuario) en \(configName)."
        case 1: apply(hosts[0])
        default:
            error = nil
            // Si el nombre o el host ya escritos coinciden con un bloque, cargar ese directamente.
            let typed = [name, host].map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            if let match = hosts.first(where: { typed.contains($0.alias) || typed.contains($0.hostName) }) {
                apply(match)
            } else {
                configHosts = hosts
            }
        }
    }

    /// Llena el formulario con un host leído de un archivo. Con `onlyEmpty` solo completa campos vacíos
    /// (al elegir una clave no se pisa lo que ya escribiste).
    private func apply(_ h: ImportedHost, onlyEmpty: Bool = false) {
        func blank(_ s: String) -> Bool { s.trimmingCharacters(in: .whitespaces).isEmpty }
        var filled: [String] = []
        if blank(name) || (!onlyEmpty && original == nil) { name = h.alias }
        if !h.hostName.isEmpty, blank(host) || !onlyEmpty { host = h.hostName; filled.append("IP/host \(h.hostName)") }
        useSSH = true
        if let user = h.user, blank(sshUser) || !onlyEmpty { sshUser = user; filled.append("usuario \(user)") }
        else if !onlyEmpty { sshUser = NSUserName() }
        if !onlyEmpty || sshPort == "22" { sshPort = String(h.port) }
        if !onlyEmpty || blank(proxyJump) { proxyJump = h.proxyJump ?? "" }
        if let key = h.identityFile { authKind = 1; keyPath = key; filled.append("clave") }
        else if !onlyEmpty { authKind = 2 }
        keyCheckToken += 1
        configHosts = []
        error = nil
        if filled.isEmpty {
            loadedFrom = onlyEmpty ? nil : "«\(h.alias)» cargado desde \(configName). Revisa y guarda."
        } else {
            loadedFrom = "Desde \(configName): \(filled.joined(separator: ", ")). Revisa y guarda."
        }
    }

    // MARK: Piezas

    private func labeled<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            FieldLabel(text: title)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func section<Content: View>(_ title: String, isOn: Binding<Bool>, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle(isOn: isOn) { Text(title).font(Theme.font(.titleMd)) }
                .toggleStyle(.switch).tint(Theme.primary)
            if isOn.wrappedValue { content() }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: Theme.radius.md).fill(Theme.surfaceContainerLow))
        .overlay(RoundedRectangle(cornerRadius: Theme.radius.md).stroke(Theme.outlineVariant))
    }

    // MARK: Datos

    private func load() {
        guard let s = original else { preset(); return }
        name = s.name; group = s.group; host = s.host; os = s.os; watch = s.watch
        useSSH = s.ssh != nil
        if let ssh = s.ssh {
            sshPort = String(ssh.port); sshUser = ssh.user; proxyJump = ssh.proxyJump ?? ""
            switch ssh.auth {
            case .password: authKind = 0
            case .key(let path): authKind = 1; keyPath = path
            case .agent: authKind = 2
            }
        }
        useVNC = s.vnc != nil
        if let vnc = s.vnc {
            vncPort = String(vnc.port); vncHasPassword = vnc.hasPassword; vncViewerChoice = vnc.viewer?.rawValue ?? ""; vncUser = vnc.user ?? ""
        }
        useRDP = s.rdp != nil
        if let rdp = s.rdp {
            rdpPort = String(rdp.port); rdpUser = rdp.user ?? ""; rdpShareDrives = rdp.shareDrives
            rdpSize = sizes.firstIndex { $0?.0 == rdp.width && $0?.1 == rdp.height } ?? 0
        }
    }

    /// Servidor nuevo: sistema y acceso según lo elegido en el botón +.
    private func preset() {
        switch kind {
        case .linuxSSH, .fromFile: os = .linux; useSSH = true; useVNC = false; useRDP = false
        case .windowsVNC: os = .windows; useSSH = false; useVNC = true; useRDP = false
        case .windowsRDP: os = .windows; useSSH = false; useVNC = false; useRDP = true
        }
        if kind == .fromFile {
            DispatchQueue.main.async { chooseConfig() }   // abrir el selector apenas aparece la hoja
        } else {
            DispatchQueue.main.async { hostFocused = true }
        }
    }

    private func port(_ text: String, _ label: String) throws -> Int {
        guard let p = Int(text.trimmingCharacters(in: .whitespaces)), (1...65535).contains(p) else {
            throw FormError("El puerto de \(label) no es válido.")
        }
        return p
    }

    private func build() throws -> Server {
        let trimmedHost = Server.normalizeHost(host)
        let trimmedName = name.trimmingCharacters(in: .whitespaces)
        guard !trimmedName.isEmpty else { throw FormError("Falta el nombre.") }
        guard !trimmedHost.isEmpty else { throw FormError("Falta el host o la IP.") }
        guard Server.isValidHost(trimmedHost) else {
            throw FormError("«\(trimmedHost)» no es un host válido: usa un nombre (letras, números, . - _), una IPv4 o una IPv6.")
        }
        guard useSSH || useVNC || useRDP else { throw FormError("Activa al menos un acceso: SSH, VNC o RDP.") }

        var ssh: SSHAccess?
        if useSSH {
            let user = sshUser.trimmingCharacters(in: .whitespaces)
            guard !user.isEmpty else { throw FormError("Falta el usuario SSH.") }
            let auth: SSHAuth = switch authKind {
            case 0: .password
            case 1: .key(path: try validKeyPath())
            default: .agent
            }
            if auth == .password, sshPassword.isEmpty, original?.ssh?.auth != .password {
                throw FormError("Escribe la contraseña SSH.")
            }
            let jump = proxyJump.trimmingCharacters(in: .whitespaces)
            ssh = SSHAccess(port: try port(sshPort, "SSH"), user: user, auth: auth, proxyJump: jump.isEmpty ? nil : jump)
        }
        let vnc: VNCAccess? = useVNC
            ? VNCAccess(port: try port(vncPort, "VNC"), hasPassword: !vncPassword.isEmpty || vncHasPassword,
                        viewer: VNCViewer(rawValue: vncViewerChoice),
                        user: vncUser.trimmingCharacters(in: .whitespaces).isEmpty ? nil : vncUser.trimmingCharacters(in: .whitespaces))
            : nil
        var rdp: RDPAccess?
        if useRDP {
            let size = sizes[rdpSize]
            let user = rdpUser.trimmingCharacters(in: .whitespaces)
            rdp = RDPAccess(port: try port(rdpPort, "RDP"), user: user.isEmpty ? nil : user,
                            width: size?.0, height: size?.1, shareDrives: rdpShareDrives)
        }
        return Server(id: original?.id ?? UUID(), name: trimmedName,
                      group: group.trimmingCharacters(in: .whitespaces), host: trimmedHost, os: os,
                      ssh: ssh, vnc: vnc, rdp: rdp, watch: ssh != nil && watch)
    }

    private func validKeyPath() throws -> String {
        let path = keyPath.trimmingCharacters(in: .whitespaces)
        switch SSHKeyFile.check(SSHKeyFile.expand(path)) {
        case .ok: return path
        case .missing: throw FormError("No se encuentra la clave privada.")
        case .publicKey: throw FormError("Elegiste la clave pública; usa el archivo sin .pub.")
        case .notAKey: throw FormError("El archivo elegido no es una clave privada SSH.")
        case .tooOpen: throw FormError("Corrige los permisos de la clave (botón «Corregir permisos»).")
        }
    }

    private func save() {
        do {
            let server = try build()
            try model.saveServer(server, sshPassword: useSSH && authKind == 0 ? sshPassword : nil,
                                 vncPassword: useVNC ? vncPassword : nil)
            model.selectedServerID = server.id
            model.selectedTabID = nil
            dismiss()
        } catch {
            self.error = (error as? FormError)?.message ?? error.localizedDescription
        }
    }

    // MARK: Probar conexión

    private var diagnosisPanel: some View {
        VStack(alignment: .leading, spacing: 6) {
            if testing {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Probando la conexión…").font(Theme.font(.bodySm)).foregroundStyle(Theme.onSurfaceVariant)
                }
            }
            ForEach(Array(testLines.enumerated()), id: \.offset) { _, line in
                Label {
                    Text(line.text).font(Theme.font(.bodySm)).foregroundStyle(Theme.onSurface)
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: line.level == .ok ? "checkmark.circle.fill"
                          : line.level == .warning ? "exclamationmark.triangle.fill" : "xmark.octagon.fill")
                        .foregroundStyle(line.level == .ok ? Theme.success : line.level == .warning ? Theme.warning : Theme.error)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 20).padding(.vertical, 12)
        .background(Theme.surfaceContainerLow)
    }

    /// Si el usuario eligió Linux/Windows a mano, se respeta; si no, manda lo detectado.
    static func resolvedOS(detected: ServerOS?, current: ServerOS, userChose: Bool) -> ServerOS {
        guard let detected, !userChose else { return current }
        return detected
    }

    private func detectOS() async {
        guard let p = Int(sshPort.trimmingCharacters(in: .whitespaces)) else { return }
        let found = await model.detectSystem(host: host, port: p, proxyJump: proxyJump)
        guard !Task.isCancelled else { return }
        detectedOS = found
        os = Self.resolvedOS(detected: found, current: os, userChose: userChoseOS)
    }

    private func test() async {
        error = nil
        testLines = []
        var ssh: SSHAccess?
        if useSSH {
            guard let p = Int(sshPort.trimmingCharacters(in: .whitespaces)) else {
                testLines = [.init(.failure, "El puerto SSH no es válido.")]; return
            }
            let user = sshUser.trimmingCharacters(in: .whitespaces)
            let jump = proxyJump.trimmingCharacters(in: .whitespaces)
            let auth: SSHAuth = switch authKind {
            case 0: .password
            case 1: .key(path: keyPath.trimmingCharacters(in: .whitespaces))
            default: .agent
            }
            ssh = SSHAccess(port: p, user: user.isEmpty ? NSUserName() : user, auth: auth, proxyJump: jump.isEmpty ? nil : jump)
        }
        let vnc = useVNC ? Int(vncPort.trimmingCharacters(in: .whitespaces)) : nil
        let rdp = useRDP ? Int(rdpPort.trimmingCharacters(in: .whitespaces)) : nil
        testing = true
        if useSSH { await detectOS() }
        let lines = await ConnectionTest.run(host: host, ssh: ssh, vncPort: vnc, rdpPort: rdp)
        testing = false
        testLines = (useSSH && sshUser.trimmingCharacters(in: .whitespaces).isEmpty
                     ? [.init(.warning, "Sin usuario SSH: se probó con «\(NSUserName())».")] : []) + lines
    }
}

struct FormError: Error {
    let message: String
    init(_ message: String) { self.message = message }
}
