import AppKit
import Foundation
import Security
import SentryboxCore

/// Actualizaciones automáticas desde las releases de GitHub: al abrir y cada 24 h busca una versión mayor,
/// la descarga sola, comprueba que esté firmada con el mismo certificado que la app que corre y la deja
/// lista; se instala al cerrar SentryBox (o al pulsar «Reiniciar y actualizar»).
@MainActor @Observable
final class Updater {
    enum State: Equatable {
        /// No se puede actualizar sola (p. ej. compilación sin empaquetar); el texto dice por qué.
        case unavailable(String)
        case idle
        case checking
        case upToDate(Date)
        case downloading(AppVersion)
        /// Descargada y verificada: se instala al cerrar.
        case ready(ReleaseInfo, staged: URL)
        case failed(String)
    }

    private(set) var state: State = .idle
    private(set) var lastCheck: Date?

    static let enabledKey = "autoUpdate"
    var enabled: Bool {
        get { access(keyPath: \.enabled); return defaults.object(forKey: Self.enabledKey) as? Bool ?? true }
        set {
            withMutation(keyPath: \.enabled) { defaults.set(newValue, forKey: Self.enabledKey) }
            if newValue { Task { await check() } }
        }
    }

    // Piezas reemplazables en las pruebas.
    @ObservationIgnored let currentVersion: AppVersion?
    @ObservationIgnored let bundleURL: URL
    @ObservationIgnored let feedURL: URL
    @ObservationIgnored let stagingRoot: URL
    @ObservationIgnored var fetch: @Sendable (URL) async throws -> Data = { url in
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("SentryBox-Updater", forHTTPHeaderField: "User-Agent")
        if url.isFileURL { return try Data(contentsOf: url) }
        let (data, response) = try await URLSession.shared.data(for: req)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 { throw UpdateError.http(http.statusCode) }
        return data
    }
    @ObservationIgnored var download: @Sendable (URL, URL) async throws -> Void = { url, dest in
        if url.isFileURL { try FileManager.default.copyItem(at: url, to: dest); return }
        let (tmp, response) = try await URLSession.shared.download(from: url)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 { throw UpdateError.http(http.statusCode) }
        try FileManager.default.moveItem(at: tmp, to: dest)
    }
    /// ¿La app descargada cumple el requisito de firma de la que corre (mismo certificado)?
    @ObservationIgnored var verifySignature: (URL) -> Bool = Updater.matchesRunningSignature
    /// Lanza el script de instalación (desacoplado: sigue vivo cuando la app termina).
    @ObservationIgnored var launchInstaller: (URL) -> Void = { script in
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        p.arguments = [script.path]
        try? p.run()
    }
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var loop: Task<Void, Never>?

    enum UpdateError: Error, LocalizedError {
        case http(Int), badArchive, wrongApp, signature
        var errorDescription: String? {
            switch self {
            case .http(let code): "GitHub respondió \(code)"
            case .badArchive: "el archivo descargado no trae SentryBox.app"
            case .wrongApp: "la app descargada no es SentryBox o no es la versión anunciada"
            case .signature: "la app descargada no está firmada con el certificado de SentryBox"
            }
        }
    }

    init(bundle: Bundle = .main, defaults: UserDefaults = .standard,
         feedURL: URL? = nil, stagingRoot: URL? = nil, requireAppBundle: Bool = true) {
        self.defaults = defaults
        self.bundleURL = bundle.bundleURL
        self.currentVersion = (bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String).flatMap(AppVersion.init)
        let env = ProcessInfo.processInfo.environment["SENTRYBOX_UPDATE_FEED"].flatMap(URL.init(string:))
        self.feedURL = feedURL ?? env ?? UpdateFeed.defaultURL
        self.stagingRoot = stagingRoot ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("dev.tonyreel.sentrybox/Actualizaciones", isDirectory: true)
        if requireAppBundle {
            if bundle.bundleURL.pathExtension != "app" || currentVersion == nil {
                state = .unavailable("Solo se actualiza sola la app empaquetada (SentryBox.app).")
            } else if !Self.isSignedWithCertificate() {
                state = .unavailable("Esta compilación no tiene firma con certificado: no puede comprobar las descargas.")
            }
        }
    }

    var isAvailable: Bool { if case .unavailable = state { false } else { true } }

    /// Revisa al abrir (tras unos segundos) y luego cada 24 h, si está activado.
    func start() {
        guard isAvailable, loop == nil else { return }
        cleanStaleDownloads()
        loop = Task { [weak self] in
            try? await Task.sleep(for: .seconds(8))
            while !Task.isCancelled {
                guard let self else { return }
                if self.enabled { await self.check() }
                try? await Task.sleep(for: .seconds(24 * 3600))
            }
        }
    }

    /// Busca y, si hay una versión mayor, la descarga y la verifica. `manual`: se pidió desde el menú.
    func check(manual: Bool = false) async {
        guard isAvailable, let current = currentVersion else { return }
        if case .checking = state { return }
        if case .downloading = state { return }
        let previous = state
        state = .checking
        do {
            let release = UpdateFeed.parse(try await fetch(feedURL))
            lastCheck = Date()
            guard let release, UpdateFeed.isNewer(release, than: current) else {
                state = .upToDate(Date())
                return
            }
            if case .ready(let r, let staged) = previous, r.version == release.version,
               FileManager.default.fileExists(atPath: staged.path) {
                state = previous
                return
            }
            state = .downloading(release.version)
            do {
                let staged = try await fetchAndVerify(release)
                state = .ready(release, staged: staged)
            } catch {
                // Descarga rechazada o incompleta: no se deja nada en la caché.
                try? FileManager.default.removeItem(at: stagingRoot.appendingPathComponent(release.version.description))
                throw error
            }
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    private func fetchAndVerify(_ release: ReleaseInfo) async throws -> URL {
        let dir = stagingRoot.appendingPathComponent(release.version.description, isDirectory: true)
        let fm = FileManager.default
        try? fm.removeItem(at: dir)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let zip = dir.appendingPathComponent(UpdateFeed.assetName)
        try await download(release.assetURL, zip)
        let unpacked = dir.appendingPathComponent("app", isDirectory: true)
        let r = try await ProcessRunner.run("/usr/bin/ditto", ["-x", "-k", zip.path, unpacked.path], timeout: .seconds(120))
        try? fm.removeItem(at: zip)
        guard r.status == 0 else { throw UpdateError.badArchive }
        let app = unpacked.appendingPathComponent(bundleURL.lastPathComponent)
        guard let info = Bundle(url: app), info.bundleIdentifier == Bundle(url: bundleURL)?.bundleIdentifier,
              (info.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String).flatMap(AppVersion.init) == release.version
        else { throw UpdateError.wrongApp }
        guard verifySignature(app) else { throw UpdateError.signature }
        return app
    }

    /// Al cerrar la app: si hay una versión lista, lanza el instalador (espera a que la app termine).
    @discardableResult
    func installOnQuit(relaunch: Bool = false) -> Bool {
        guard case .ready(_, let staged) = state, FileManager.default.fileExists(atPath: staged.path) else { return false }
        let parent = bundleURL.deletingLastPathComponent()
        guard FileManager.default.isWritableFile(atPath: parent.path),
              FileManager.default.isWritableFile(atPath: bundleURL.path) else {
            state = .failed("No hay permiso para reemplazar \(bundleURL.path).")
            return false
        }
        let script = stagingRoot.appendingPathComponent("instalar-\(UUID().uuidString).sh")
        let text = UpdateInstallScript.make(pid: ProcessInfo.processInfo.processIdentifier, staged: staged.path,
                                            target: bundleURL.path, relaunch: relaunch)
        guard (try? text.write(to: script, atomically: true, encoding: .utf8)) != nil else { return false }
        launchInstaller(script)
        return true
    }

    /// «Reiniciar y actualizar»: cierra la app y abre la nueva.
    func restartAndInstall(model: AppModel) {
        guard case .ready = state else { return }
        model.relaunchAfterUpdate = true
        NSApp.terminate(nil)
    }

    /// Descargas de versiones que ya no sirven (iguales o menores a la que corre).
    private func cleanStaleDownloads() {
        guard let current = currentVersion,
              let items = try? FileManager.default.contentsOfDirectory(at: stagingRoot, includingPropertiesForKeys: nil)
        else { return }
        for item in items {
            if let v = AppVersion(item.lastPathComponent), v <= current { try? FileManager.default.removeItem(at: item) }
            if item.pathExtension == "sh" { try? FileManager.default.removeItem(at: item) }
        }
    }

    // MARK: Firma

    /// ¿La app que corre está firmada con un certificado (no ad-hoc)? Sin certificado no hay con qué comparar.
    static func isSignedWithCertificate() -> Bool {
        guard let code = selfStaticCode() else { return false }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let dict = info as? [String: Any], let certs = dict[kSecCodeInfoCertificates as String] as? [Any]
        else { return false }
        return !certs.isEmpty
    }

    static func matchesRunningSignature(_ app: URL) -> Bool {
        guard let me = selfStaticCode() else { return false }
        var requirement: SecRequirement?
        guard SecCodeCopyDesignatedRequirement(me, [], &requirement) == errSecSuccess, let requirement else { return false }
        var staged: SecStaticCode?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &staged) == errSecSuccess, let staged else { return false }
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode)
        return SecStaticCodeCheckValidity(staged, flags, requirement) == errSecSuccess
    }

    private static func selfStaticCode() -> SecStaticCode? {
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { return nil }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess else { return nil }
        return staticCode
    }
}
