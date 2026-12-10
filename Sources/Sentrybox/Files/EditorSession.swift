import Foundation
import Observation
import SentryboxCore

/// Un archivo de texto remoto abierto en el editor.
@MainActor @Observable final class EditorSession {
    enum State: Equatable { case loading, editing, notEditable(String), failed(String) }

    static let notEditableMessage = "Este archivo no se puede editar aquí (binario o mayor de 5 MB). ¿Descargarlo?"

    let path: String
    let files: RemoteFiles
    var name: String { RemotePath.name(path) }

    private(set) var state: State = .loading
    private(set) var document: TextDocument?
    var text = ""
    private(set) var originalText = ""
    /// Bytes tal como se abrieron (o se guardaron por última vez): sirven para detectar cambios en el servidor.
    private var original: Data?
    var language: SyntaxLanguage
    private(set) var permissions = ""
    var conflict: Data?
    var deletedOnServer = false
    var cannotBackup = false
    var lastMessage: String?
    private(set) var backups: [RemoteEntry] = []
    private(set) var isSaving = false

    var isDirty: Bool { text != originalText }

    init(path: String, files: RemoteFiles) {
        self.path = path
        self.files = files
        language = SyntaxLanguage.detect(fileName: RemotePath.name(path))
    }

    func load() async {
        state = .loading
        do {
            let data = try await files.download(path)
            permissions = try await files.stat(path)?.permissions ?? ""
            guard case .text(let doc) = TextDocument.decode(data, fileName: name) else {
                state = .notEditable(Self.notEditableMessage)
                return
            }
            document = doc
            original = data
            text = doc.text
            originalText = doc.text
            state = .editing
            await reloadBackups()
        } catch let e as RemoteFilesError {
            state = .failed(e.message(action: "abrir", name: name, server: ""))
        } catch {
            state = .failed("No se pudo abrir «\(name)»: \(error.localizedDescription)")
        }
    }

    func save(force: Bool = false, skipBackup: Bool = false) async {
        guard var doc = document, !isSaving else { return }
        isSaving = true
        defer { isSaving = false }
        doc.text = text
        do {
            let data = try doc.encoded()
            let outcome = try await RemoteSave.save(data, to: path, original: original, files: files,
                                                     force: force, skipBackup: skipBackup)
            switch outcome {
            case .saved(let backup):
                document = doc
                original = data
                originalText = doc.text
                conflict = nil
                deletedOnServer = false
                cannotBackup = false
                lastMessage = backup.map { "Guardado · respaldo en \($0)" } ?? "Guardado"
                if permissions.isEmpty { permissions = try await files.stat(path)?.permissions ?? "" }
                await reloadBackups()
            case .conflict(let current):
                conflict = current
            case .deletedOnServer:
                deletedOnServer = true
            case .cannotBackup:
                cannotBackup = true
            }
        } catch TextDocument.EncodeError.unrepresentable {
            lastMessage = "No se pudo guardar: el archivo es Latin-1 y el texto tiene caracteres que Latin-1 no admite"
        } catch let e as RemoteFilesError {
            lastMessage = e.message(action: "guardar", name: name, server: "")
        } catch {
            lastMessage = "No se pudo guardar «\(name)»: \(error.localizedDescription)"
        }
    }

    func reloadDiscardingChanges() async {
        conflict = nil
        deletedOnServer = false
        await load()
    }

    /// Pone el contenido del respaldo en el editor, sin guardar.
    func restore(_ backup: RemoteEntry) async {
        guard let content = await backupText(backup) else { return }
        text = content
        lastMessage = "Restaurado desde \(backup.name) · sin guardar"
    }

    /// Diferencias del respaldo (antes) al texto del editor (después).
    func diff(with backup: RemoteEntry) async -> [LineDiff.Line] {
        guard let content = await backupText(backup) else { return [] }
        return LineDiff.diff(content, text)
    }

    /// Diferencias de lo que hay en el servidor (antes) a lo escrito (después).
    func diffWithServer() -> [LineDiff.Line] {
        guard let conflict, case .text(let server) = TextDocument.decode(conflict, fileName: name) else { return [] }
        return LineDiff.diff(server.text, text)
    }

    var statusLine: String {
        [language.displayName, document?.label, permissions.isEmpty ? nil : permissions]
            .compactMap { $0 }.joined(separator: " · ")
    }

    var changesLine: String? {
        guard isDirty else { return nil }
        let n = LineDiff.changedLines(originalText, text)
        return n == 1 ? "1 línea modificada" : "\(n) líneas modificadas"
    }

    private func backupText(_ backup: RemoteEntry) async -> String? {
        do {
            let data = try await files.download(RemotePath.join(RemotePath.parent(path), backup.name))
            guard case .text(let doc) = TextDocument.decode(data, fileName: name) else {
                lastMessage = "El respaldo \(backup.name) no es texto"
                return nil
            }
            return doc.text
        } catch {
            lastMessage = "No se pudo leer \(backup.name)"
            return nil
        }
    }

    private func reloadBackups() async {
        backups = (try? await RemoteSave.backups(of: path, files: files)) ?? backups
    }
}
