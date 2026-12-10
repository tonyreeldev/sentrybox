import AppKit
import SentryboxCore
import SwiftUI

struct EditorView: View {
    @Bindable var editor: EditorSession
    let files: FilesSession
    let server: Server

    @State private var showBackups = false
    @State private var diff: (title: String, lines: [LineDiff.Line])?
    @State private var confirmBack = false
    @State private var confirmReload = false
    @State private var cursor = (line: 1, col: 1)

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(Theme.outlineVariant).frame(height: 1)
            HStack(spacing: 0) {
                content
                if showBackups, editor.state == .editing {
                    Rectangle().fill(Theme.outlineVariant).frame(width: 1)
                    BackupsPanel(editor: editor, isWindows: server.os == .windows) { b in
                        Task { diff = ("\(b.name) → editor", await editor.diff(with: b)) }
                    }
                }
            }
            Rectangle().fill(Theme.outlineVariant).frame(height: 1)
            footer
        }
        .sheet(isPresented: Binding(get: { diff != nil }, set: { if !$0 { diff = nil } })) {
            if let diff { DiffView(title: diff.title, lines: diff.lines) { self.diff = nil } }
        }
        // Conflicto: el archivo cambió en el servidor.
        .alert("«\(editor.name)» cambió en el servidor desde que lo abriste", isPresented: Binding(
            get: { editor.conflict != nil && diff == nil && !confirmReload },
            set: { if !$0 && diff == nil && !confirmReload { editor.conflict = nil } })) {
            Button("Ver diferencias") { diff = ("Servidor → lo que escribiste", editor.diffWithServer()) }
            Button("Sobrescribir de todas formas") { Task { await editor.save(force: true) } }
            Button("Recargar y descartar mis cambios") { confirmReload = true }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("Tu texto sigue en el editor. Si sobrescribes, la versión del servidor queda en el respaldo.")
        }
        .confirmationDialog("¿Descartar lo que escribiste y cargar la versión del servidor?", isPresented: $confirmReload,
                            titleVisibility: .visible) {
            Button("Recargar y descartar", role: .destructive) { Task { await editor.reloadDiscardingChanges() } }
            Button("Cancelar", role: .cancel) {}
        }
        .alert("«\(editor.name)» ya no existe en el servidor", isPresented: $editor.deletedOnServer) {
            Button("Crear de nuevo") { Task { await editor.save(force: true) } }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("Alguien lo borró o lo movió mientras lo editabas.")
        }
        .alert("No se pudo crear el respaldo", isPresented: $editor.cannotBackup) {
            Button("Guardar sin respaldo") { Task { await editor.save(skipBackup: true) } }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("No hay permiso para escribir en la carpeta de «\(editor.name)». Puedes guardar igual, pero sin copia anterior.")
        }
        .confirmationDialog("¿Guardar los cambios de «\(editor.name)»?", isPresented: $confirmBack, titleVisibility: .visible) {
            Button("Guardar") { Task { await editor.save(); if !editor.isDirty { close() } } }
            Button("Descartar", role: .destructive) { close() }
            Button("Cancelar", role: .cancel) {}
        }
    }

    // MARK: Partes

    private var header: some View {
        let kind = FileKind.of(name: editor.name, isDirectory: false)
        return HStack(spacing: 10) {
            Button { editor.isDirty ? (confirmBack = true) : close() } label: { Label("Volver", systemImage: "chevron.left") }
                .buttonStyle(.borderless)
            Image(systemName: kind.symbol).foregroundStyle(kind.color)
            Text(editor.name).font(Theme.font(.labelLg))
            if editor.isDirty { Circle().fill(Theme.primary).frame(width: 7, height: 7) }
            Text(RemotePath.parent(editor.path)).font(Theme.font(.monoSm)).foregroundStyle(Theme.onSurfaceVariant)
                .lineLimit(1).truncationMode(.head)
            Spacer()
            if editor.isSaving { ProgressView().controlSize(.small) }
            Toggle(isOn: $showBackups) { Label("Respaldos", systemImage: "clock.arrow.circlepath") }
                .toggleStyle(.button)
                .disabled(editor.state != .editing)
            Button { Task { await editor.save() } } label: { Text("Guardar") }
                .keyboardShortcut("s")
                .buttonStyle(PrimaryButtonStyle())
                .disabled(!editor.isDirty || editor.isSaving)
                .help("Guardar (⌘S)")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Theme.surfaceContainerLow)
    }

    @ViewBuilder
    private var content: some View {
        switch editor.state {
        case .loading:
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        case .editing:
            CodeTextView(text: $editor.text, language: editor.language,
                         indent: editor.document?.indent ?? .spaces(4)) { cursor = ($0, $1) }
        case .notEditable(let message):
            VStack(spacing: 12) {
                Image(systemName: "doc.questionmark").font(.system(size: 30)).foregroundStyle(Theme.outline)
                Text(message).font(Theme.font(.bodyMd))
                HStack {
                    Button("Descargar") {
                        Task {
                            if let e = try? await files.files.stat(editor.path) {
                                _ = try? await files.download(e)
                                close()
                            }
                        }
                    }.buttonStyle(PrimaryButtonStyle())
                    Button("Volver") { close() }.buttonStyle(SecondaryButtonStyle())
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed(let message):
            VStack(spacing: 12) {
                Image(systemName: "exclamationmark.triangle").font(.system(size: 30)).foregroundStyle(Theme.error)
                Text(message).font(Theme.font(.bodyMd))
                HStack {
                    Button("Reintentar") { Task { await editor.load() } }.buttonStyle(PrimaryButtonStyle())
                    Button("Volver") { close() }.buttonStyle(SecondaryButtonStyle())
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var footer: some View {
        HStack(spacing: 12) {
            Text(editor.statusLine).font(Theme.font(.bodySm)).foregroundStyle(Theme.onSurfaceVariant)
            if let changes = editor.changesLine {
                Text(changes).font(Theme.font(.bodySm)).foregroundStyle(Theme.primary)
            }
            if let msg = editor.lastMessage {
                Text(msg).font(Theme.font(.bodySm))
                    .foregroundStyle(msg.hasPrefix("Guardado") || msg.hasPrefix("Restaurado") ? Theme.success : Theme.error)
                    .lineLimit(1)
            }
            Spacer()
            Picker("", selection: $editor.language) {
                ForEach(SyntaxLanguage.allCases, id: \.self) { Text($0.displayName).tag($0) }
            }
            .labelsHidden()
            .fixedSize()
            .controlSize(.small)
            Text("Línea \(cursor.line), Col \(cursor.col)").font(Theme.font(.bodySm).monospacedDigit())
                .foregroundStyle(Theme.onSurfaceVariant)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .background(Theme.surfaceContainerLow)
    }

    private func close() {
        files.editing = nil
        files.editor = nil
        Task { await files.reload() }
    }
}
