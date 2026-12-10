import AppKit
import Foundation
import Observation
import SentryboxCore

enum ReplaceChoice: Sendable { case replace, skip, replaceAll, skipAll }

struct EditorTarget: Equatable {
    let path: String
}

struct Transfer: Identifiable, Equatable {
    let id = UUID()
    let name: String
    let upload: Bool
}

/// Estado del explorador de una pestaña Archivos.
@MainActor @Observable final class FilesSession {
    let files: RemoteFiles
    let serverName: String
    let address: String
    let downloads: URL

    private(set) var path = ""
    private(set) var entries: [RemoteEntry] = []
    private(set) var sortKey: EntrySort.Key = .name
    private(set) var ascending = true
    private(set) var isLoading = false
    private(set) var transfers: [Transfer] = []
    var error: String?
    /// La última falla fue de conexión: la barra ofrece Reintentar.
    private(set) var canRetry = false
    var lastDownload: URL?
    var editing: EditorTarget?
    /// El editor abierto (lo crea la vista al mostrar `editing`).
    var editor: EditorSession?

    private var history: [String] = []
    private var future: [String] = []
    private var started = false

    var canGoBack: Bool { !history.isEmpty }
    var canGoForward: Bool { !future.isEmpty }

    init(files: RemoteFiles, serverName: String, address: String = "",
         downloads: URL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]) {
        self.files = files
        self.serverName = serverName
        self.address = address
        self.downloads = downloads
    }

    // MARK: Navegación

    func start() async {
        guard !started else { return }
        started = true
        do {
            await go(to: try await files.home(), record: false)
        } catch {
            report(error, action: "abrir", name: "~")
        }
    }

    func go(to newPath: String) async { await go(to: newPath, record: true) }

    /// Un fallo deja la carpeta y la lista como estaban.
    private func go(to newPath: String, record: Bool) async {
        let target = newPath.isEmpty ? "/" : newPath
        isLoading = true
        defer { isLoading = false }
        do {
            let list = try await files.list(target)
            if record, !path.isEmpty, path != target { history.append(path); future.removeAll() }
            path = target
            entries = EntrySort.sorted(list, by: sortKey, ascending: ascending)
            error = nil
            canRetry = false
        } catch {
            report(error, action: "abrir", name: RemotePath.name(target).isEmpty ? target : RemotePath.name(target))
        }
    }

    func back() async {
        guard let previous = history.popLast() else { return }
        let current = path
        await go(to: previous, record: false)
        if path == previous { future.append(current) } else { history.append(previous) }
    }

    func forward() async {
        guard let next = future.popLast() else { return }
        let current = path
        await go(to: next, record: false)
        if path == next { history.append(current) } else { future.append(next) }
    }

    func goHome() async {
        if let home = try? await files.home() { await go(to: home) }
    }

    func reload() async { await go(to: path, record: false) }

    func sort(by key: EntrySort.Key) {
        if key == sortKey { ascending.toggle() } else { sortKey = key; ascending = true }
        entries = EntrySort.sorted(entries, by: sortKey, ascending: ascending)
    }

    func setSort(_ key: EntrySort.Key, ascending: Bool) {
        sortKey = key
        self.ascending = ascending
        entries = EntrySort.sorted(entries, by: sortKey, ascending: ascending)
    }

    func fullPath(_ e: RemoteEntry) -> String { RemotePath.join(path, e.name) }

    // MARK: Abrir

    /// Imágenes, comprimidos y documentos binarios conocidos se descargan; lo demás va al editor
    /// (que, si resulta binario o > 5 MB, ofrece descargarlo).
    static func opensInEditor(_ name: String) -> Bool {
        switch FileKind.of(name: name, isDirectory: false) {
        case .image, .archive: return false
        default:
            let ext = (name.lowercased() as NSString).pathExtension
            return !["db", "sqlite", "sqlite3", "pdf", "doc", "docx", "xls", "xlsx", "parquet"].contains(ext)
        }
    }

    func open(_ e: RemoteEntry) async {
        let target = fullPath(e)
        if e.isDirectory { await go(to: target); return }
        if e.isSymlink {
            do {
                if try await files.isDirectory(target) { await go(to: target); return }
                _ = try await files.download(target)   // ¿el enlace apunta a algo?
            } catch {
                self.error = "«\(e.name)» apunta a algo que no existe o no se puede abrir"
                return
            }
        }
        if Self.opensInEditor(e.name) {
            editing = EditorTarget(path: target)
        } else {
            _ = try? await download(e)
        }
    }

    // MARK: Transferencias

    static func uniqueDownloadURL(for name: String, in dir: URL) -> URL {
        var url = dir.appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: url.path) else { return url }
        let ext = (name as NSString).pathExtension
        let stem = ext.isEmpty || name.hasPrefix(".") && !name.dropFirst().contains(".") ? name : (name as NSString).deletingPathExtension
        let suffix = stem == name ? "" : "." + ext
        var n = 2
        repeat {
            url = dir.appendingPathComponent("\(stem) (\(n))\(suffix)")
            n += 1
        } while FileManager.default.fileExists(atPath: url.path)
        return url
    }

    @discardableResult
    func download(_ e: RemoteEntry) async throws -> URL {
        let local = Self.uniqueDownloadURL(for: e.name, in: downloads)
        let t = Transfer(name: e.name, upload: false)
        transfers.append(t)
        defer { transfers.removeAll { $0.id == t.id } }
        do {
            try await files.download(fullPath(e), to: local)
            lastDownload = local
            return local
        } catch {
            report(error, action: "descargar", name: e.name)
            throw error
        }
    }

    func upload(urls: [URL], replace: (String) async -> ReplaceChoice) async {
        var always: ReplaceChoice?
        // La carpeta de destino es la de al empezar, aunque se navegue mientras sube.
        let dir = path
        let existing = Set(entries.map(\.name))
        for url in urls {
            let name = url.lastPathComponent
            if existing.contains(name) {
                let choice: ReplaceChoice
                if let always { choice = always } else { choice = await replace(name) }
                if choice == .replaceAll { always = .replace }
                if choice == .skipAll { always = .skip }
                if choice == .skip || choice == .skipAll { continue }
            }
            let t = Transfer(name: name, upload: true)
            transfers.append(t)
            do {
                try await files.upload(file: url, to: RemotePath.join(dir, name))
            } catch {
                report(error, action: "subir", name: name)
            }
            transfers.removeAll { $0.id == t.id }
        }
        await reload()
    }

    // MARK: Cambios

    func rename(_ e: RemoteEntry, to newName: String) async {
        let name = newName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, !name.contains("/"), name != e.name else { return }
        do { try await files.rename(fullPath(e), to: RemotePath.join(path, name)) } catch { report(error, action: "renombrar", name: e.name) }
        await reload()
    }

    func delete(_ e: RemoteEntry) async {
        do {
            if e.isDirectory { try await files.removeRecursively(fullPath(e)) } else { try await files.remove(fullPath(e)) }
        } catch {
            report(error, action: "borrar", name: e.name)
        }
        await reload()
    }

    func newFolder(named raw: String) async {
        let name = raw.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, !name.contains("/") else { return }
        do { try await files.makeDirectory(RemotePath.join(path, name)) } catch { report(error, action: "crear", name: name) }
        await reload()
    }

    /// Crea un archivo vacío (0600 si guarda secretos) y lo abre en el editor.
    func newFile(named raw: String) async {
        let name = raw.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, !name.contains("/") else { return }
        let target = RemotePath.join(path, name)
        do {
            switch try await RemoteSave.save(Data(), to: target, original: nil, files: files) {
            case .saved: editing = EditorTarget(path: target)
            default: error = "Ya existe «\(name)» en esta carpeta"
            }
        } catch {
            report(error, action: "crear", name: name)
        }
        await reload()
    }

    func copyPath(_ e: RemoteEntry) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(fullPath(e), forType: .string)
    }

    private func report(_ error: Error, action: String, name: String) {
        if let e = error as? RemoteFilesError {
            self.error = e.message(action: action, name: name, server: serverName)
            canRetry = e == .connectionLost
        } else {
            self.error = "No se pudo \(action) «\(name)»: \(error.localizedDescription)"
            canRetry = false
        }
    }
}

/// Una sesión de explorador por pestaña.
@MainActor final class FilesSessions {
    private var sessions: [UUID: FilesSession] = [:]

    func session(for tab: TerminalTabItem, server: Server, model: AppModel) -> FilesSession {
        if let existing = sessions[tab.id] { return existing }
        let s = FilesSession(files: model.filesConnector.files(for: server), serverName: server.name,
                             address: "\(server.ssh?.user ?? "")@\(server.host)")
        sessions[tab.id] = s
        return s
    }

    func existing(_ id: UUID) -> FilesSession? { sessions[id] }

    func close(_ id: UUID) { sessions[id] = nil }
}
