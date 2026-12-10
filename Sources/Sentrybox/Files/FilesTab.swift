import AppKit
import SentryboxCore
import SwiftUI

/// Pestaña Archivos: explorador por SFTP (y el editor cuando se abre un archivo de texto).
struct FilesTab: View {
    let tab: TerminalTabItem
    @Environment(AppModel.self) private var model

    var body: some View {
        if case .files(let serverID) = tab.kind, let server = model.server(serverID) {
            FilesExplorer(session: model.filesSessions.session(for: tab, server: server, model: model), server: server)
        } else {
            Text("El servidor ya no existe.").font(Theme.font(.bodyMd)).foregroundStyle(Theme.onSurfaceVariant)
        }
    }
}

/// Pregunta pendiente al subir un archivo que ya existe.
private struct ReplaceQuestion: Identifiable {
    let id = UUID()
    let name: String
    let answer: (ReplaceChoice) -> Void
}

private enum NameRequest: Identifiable {
    case rename(RemoteEntry), newFolder, newFile
    var id: String {
        switch self {
        case .rename(let e): "rename-\(e.name)"
        case .newFolder: "folder"
        case .newFile: "file"
        }
    }
    var title: String {
        switch self {
        case .rename(let e): "Renombrar «\(e.name)»"
        case .newFolder: "Nueva carpeta"
        case .newFile: "Nuevo archivo"
        }
    }
}

struct FilesExplorer: View {
    @Bindable var session: FilesSession
    let server: Server

    @State private var selection: Set<RemoteEntry.ID> = []
    @State private var sortOrder = [KeyPathComparator(\RemoteEntry.name)]
    @State private var pathField = ""
    @State private var confirmDelete: RemoteEntry?
    @State private var nameRequest: NameRequest?
    @State private var nameField = ""
    @State private var replaceQuestion: ReplaceQuestion?
    @State private var showImporter = false
    @State private var dropTargeted = false

    var body: some View {
        VStack(spacing: 0) {
            if let target = session.editing {
                FileEditorHost(session: session, target: target, server: server)
            } else {
                toolbar
                Rectangle().fill(Theme.outlineVariant).frame(height: 1)
                table
                Rectangle().fill(Theme.outlineVariant).frame(height: 1)
                statusBar
            }
        }
        .background(Theme.surface)
        .task { await session.start(); pathField = session.path }
        .onChange(of: session.path) { _, new in pathField = new }
        .confirmationDialog(confirmDelete.map { deleteTitle($0) } ?? "", isPresented: Binding(
            get: { confirmDelete != nil }, set: { if !$0 { confirmDelete = nil } }), titleVisibility: .visible) {
            Button("Borrar", role: .destructive) {
                if let e = confirmDelete { Task { await session.delete(e) } }
            }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text(confirmDelete?.isDirectory == true ? "Se borrará la carpeta con todo lo que contiene. No se puede deshacer."
                                                    : "No se puede deshacer.")
        }
        .alert(nameRequest?.title ?? "", isPresented: Binding(
            get: { nameRequest != nil }, set: { if !$0 { nameRequest = nil } })) {
            TextField("Nombre", text: $nameField)
            Button("Aceptar") { submitName() }
            Button("Cancelar", role: .cancel) {}
        }
        .confirmationDialog("Ya existe «\(replaceQuestion?.name ?? "")» en esta carpeta", isPresented: Binding(
            get: { replaceQuestion != nil }, set: { if !$0 { replaceQuestion?.answer(.skip); replaceQuestion = nil } }),
            titleVisibility: .visible) {
            Button("Reemplazar") { answer(.replace) }
            Button("Reemplazar todos") { answer(.replaceAll) }
            Button("Omitir") { answer(.skip) }
            Button("Omitir todos") { answer(.skipAll) }
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.item, .folder], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { upload(urls) }
        }
    }

    // MARK: Barra

    private var toolbar: some View {
        HStack(spacing: 8) {
            Button { Task { await session.back() } } label: { Image(systemName: "chevron.left") }
                .disabled(!session.canGoBack).help("Atrás")
            Button { Task { await session.forward() } } label: { Image(systemName: "chevron.right") }
                .disabled(!session.canGoForward).help("Adelante")
            Button { Task { await session.goHome() } } label: { Image(systemName: "house") }.help("Carpeta de inicio")
            Button { Task { await session.go(to: RemotePath.parent(session.path)) } } label: { Image(systemName: "arrow.up") }
                .disabled(session.path == "/" || session.path.isEmpty).help("Carpeta superior")
            TextField("Ruta", text: $pathField)
                .textFieldStyle(.roundedBorder)
                .font(Theme.font(.monoSm))
                .onSubmit { Task { await session.go(to: pathField) } }
            if session.isLoading { ProgressView().controlSize(.small) }
            Button { showImporter = true } label: { Label("Subir", systemImage: "square.and.arrow.up") }
            Button { ask(.newFolder) } label: { Image(systemName: "folder.badge.plus") }.help("Nueva carpeta")
            Button { ask(.newFile) } label: { Image(systemName: "doc.badge.plus") }.help("Nuevo archivo")
            Button { Task { await session.reload() } } label: { Image(systemName: "arrow.clockwise") }.help("Recargar")
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Theme.surfaceContainerLow)
    }

    // MARK: Tabla

    private var table: some View {
        Table(session.entries, selection: $selection, sortOrder: $sortOrder) {
            TableColumn("Nombre", value: \.name) { e in
                let kind = FileKind.of(name: e.name, isDirectory: e.isDirectory)
                HStack(spacing: 6) {
                    Image(systemName: e.isSymlink && !e.isDirectory ? "arrow.up.right.square" : kind.symbol)
                        .foregroundStyle(kind.color).frame(width: 16)
                    Text(e.name).font(Theme.font(.bodyMd))
                        .foregroundStyle(kind == .backup ? Theme.onSurfaceVariant : Theme.onSurface)
                    if e.isSymlink { Text("enlace").font(Theme.font(.labelSm)).foregroundStyle(Theme.outline) }
                }
            }
            .width(min: 200, ideal: 340)
            TableColumn("Tamaño", value: \.size) { e in
                Text(FileListFormat.size(e)).font(Theme.font(.bodySm).monospacedDigit()).foregroundStyle(Theme.onSurfaceVariant)
            }
            .width(min: 60, ideal: 80)
            TableColumn("Permisos") { e in
                Text(e.permissions).font(Theme.font(.monoSm)).foregroundStyle(Theme.onSurfaceVariant)
            }
            .width(min: 90, ideal: 100)
            TableColumn("Modificado", value: \.modifiedForSort) { e in
                Text(FileListFormat.modified(e.modified)).font(Theme.font(.bodySm)).foregroundStyle(Theme.onSurfaceVariant)
            }
            .width(min: 90, ideal: 120)
        }
        .contextMenu(forSelectionType: RemoteEntry.ID.self) { ids in
            if let e = entry(ids) { menu(e) }
        } primaryAction: { ids in
            if let e = entry(ids) { Task { await session.open(e) } }
        }
        .onChange(of: sortOrder) { _, new in
            guard let first = new.first else { return }
            let key: EntrySort.Key = first.keyPath == \RemoteEntry.size ? .size
                : first.keyPath == \RemoteEntry.modifiedForSort ? .modified : .name
            session.setSort(key, ascending: first.order == .forward)
        }
        .dropDestination(for: URL.self) { urls, _ in
            upload(urls)
            return true
        } isTargeted: { dropTargeted = $0 }
        .overlay {
            if dropTargeted {
                RoundedRectangle(cornerRadius: 8).stroke(Theme.primary, lineWidth: 2).padding(4).allowsHitTesting(false)
            }
        }
    }

    @ViewBuilder
    private func menu(_ e: RemoteEntry) -> some View {
        Button(e.isDirectory ? "Abrir" : (FilesSession.opensInEditor(e.name) ? "Editar" : "Abrir")) {
            Task { await session.open(e) }
        }
        if !e.isDirectory { Button("Descargar") { Task { try? await session.download(e) } } }
        Divider()
        Button("Renombrar…") { ask(.rename(e)) }
        Button("Copiar ruta") { session.copyPath(e) }
        Divider()
        Button("Borrar…", role: .destructive) { confirmDelete = e }
    }

    // MARK: Barra inferior

    private var statusBar: some View {
        HStack(spacing: 12) {
            Text("\(session.address) · \(session.entries.count) elementos")
                .font(Theme.font(.bodySm)).foregroundStyle(Theme.onSurfaceVariant)
            ForEach(session.transfers) { t in
                HStack(spacing: 4) {
                    ProgressView().controlSize(.mini)
                    Text("\(t.upload ? "Subiendo" : "Descargando") \(t.name)").font(Theme.font(.bodySm))
                }
            }
            Spacer()
            if let error = session.error {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(Theme.font(.bodySm)).foregroundStyle(Theme.error).lineLimit(2)
                if session.canRetry { Button("Reintentar") { Task { await session.reload() } } }
                Button { session.error = nil } label: { Image(systemName: "xmark") }.buttonStyle(.borderless)
            } else if let url = session.lastDownload {
                Text("Descargado: \(url.lastPathComponent)").font(Theme.font(.bodySm)).foregroundStyle(Theme.success)
                Button("Mostrar en Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                Button { session.lastDownload = nil } label: { Image(systemName: "xmark") }.buttonStyle(.borderless)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Theme.surfaceContainerLow)
    }

    // MARK: Acciones

    private func entry(_ ids: Set<RemoteEntry.ID>) -> RemoteEntry? {
        guard let id = ids.first else { return nil }
        return session.entries.first { $0.id == id }
    }

    private func deleteTitle(_ e: RemoteEntry) -> String {
        e.isDirectory ? "¿Borrar la carpeta «\(e.name)» y todo su contenido?" : "¿Borrar «\(e.name)»?"
    }

    private func ask(_ r: NameRequest) {
        if case .rename(let e) = r { nameField = e.name } else { nameField = "" }
        nameRequest = r
    }

    private func submitName() {
        guard let r = nameRequest else { return }
        let name = nameField
        Task {
            switch r {
            case .rename(let e): await session.rename(e, to: name)
            case .newFolder: await session.newFolder(named: name)
            case .newFile: await session.newFile(named: name)
            }
        }
    }

    private func answer(_ c: ReplaceChoice) {
        let q = replaceQuestion
        replaceQuestion = nil
        q?.answer(c)
    }

    private func upload(_ urls: [URL]) {
        Task {
            await session.upload(urls: urls) { name in
                await withCheckedContinuation { (c: CheckedContinuation<ReplaceChoice, Never>) in
                    replaceQuestion = ReplaceQuestion(name: name) { c.resume(returning: $0) }
                }
            }
        }
    }
}

extension RemoteEntry {
    /// Para ordenar la columna (las fechas desconocidas van al principio).
    var modifiedForSort: Date { modified ?? .distantPast }
}

/// El editor dentro de la pestaña: crea la sesión del archivo y la carga.
struct FileEditorHost: View {
    let session: FilesSession
    let target: EditorTarget
    let server: Server

    var body: some View {
        Group {
            if let editor = session.editor, editor.path == target.path {
                EditorView(editor: editor, files: session, server: server)
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: target.path) {
            guard session.editor?.path != target.path else { return }
            let editor = EditorSession(path: target.path, files: session.files)
            session.editor = editor
            await editor.load()
        }
    }
}
