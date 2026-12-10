import AppKit
import SentryboxCore
import SwiftUI

struct ImportSSHConfig: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var items: [ImportPlanItem] = []
    @State private var selected: Set<String> = []
    @State private var group = ""
    @State private var missing = false
    @State private var error: String?
    @State private var source = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".ssh/config")

    private var sourceName: String { SSHKeyFile.abbreviate(source) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Hosts detectados en \(sourceName)").font(Theme.font(.headlineSm))
                    Text("Marca los servidores que quieres importar a tu lista.")
                        .font(Theme.font(.bodySm)).foregroundStyle(Theme.onSurfaceVariant)
                }
                Spacer()
                Button("Elegir archivo…", action: chooseFile).buttonStyle(SecondaryButtonStyle())
                Badge(text: "\(items.count) encontrados")
            }
            if missing {
                VStack(spacing: 10) {
                    Text("No hay ~/.ssh/config en esta Mac.").font(Theme.font(.bodyMd)).foregroundStyle(Theme.onSurfaceVariant)
                    Button("Elegir archivo de configuración SSH…", action: chooseFile).buttonStyle(PrimaryButtonStyle())
                }
                .frame(maxWidth: .infinity, minHeight: 120)
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        row(header: true, check: allSelected, alias: "Alias", hostPort: "Host y puerto", user: "Usuario", identity: "Identidad") {
                            selected = allSelected ? [] : Set(items.map(\.host.alias))
                        }
                        ForEach(items, id: \.host.alias) { item in
                            let h = item.host
                            row(header: false, check: selected.contains(h.alias), alias: label(item),
                                hostPort: "\(h.hostName):\(h.port)", user: h.user ?? "—",
                                identity: (item.action == .new ? "\(item.os == .windows ? "Windows" : "Linux") · " : "")
                                    + (h.identityFile ?? "Agente SSH")) {
                                if selected.contains(h.alias) { selected.remove(h.alias) } else { selected.insert(h.alias) }
                            }
                        }
                    }
                    .overlay(RoundedRectangle(cornerRadius: Theme.radius.md).stroke(Theme.outlineVariant))
                }
                .frame(maxHeight: 320)
            }
            HStack(spacing: 10) {
                FieldLabel(text: "Grupo")
                TextField("Opcional", text: $group).sentryField().frame(width: 200)
                Spacer()
            }
            if let error { Text(error).font(Theme.font(.bodySm)).foregroundStyle(Theme.error) }
            HStack {
                Text("\(selected.count) hosts seleccionados para importar")
                    .font(Theme.font(.bodySm)).foregroundStyle(Theme.onSurfaceVariant)
                Spacer()
                Button("Cancelar") { dismiss() }.buttonStyle(SecondaryButtonStyle()).keyboardShortcut(.cancelAction)
                Button("Importar seleccionados") {
                    do {
                        try model.importHosts(items.filter { selected.contains($0.host.alias) },
                                              group: group.trimmingCharacters(in: .whitespaces))
                        dismiss()
                    } catch { self.error = error.localizedDescription }
                }
                .buttonStyle(PrimaryButtonStyle()).disabled(selected.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 720)
        .background(Theme.surfaceContainerLowest)
        .onAppear(perform: load)
    }

    private var allSelected: Bool { !items.isEmpty && selected.count == items.count }

    /// Los nuevos entran como Windows o Linux según el saludo de su servidor SSH (sin iniciar sesión).
    private func detectSystems() {
        let pending = items.filter { $0.action == .new && ($0.host.proxyJump ?? "").isEmpty }
        for item in pending {
            Task {
                guard let os = await SSHBanner.detect(host: item.host.hostName, port: item.host.port),
                      let i = items.firstIndex(where: { $0.host.alias == item.host.alias }) else { return }
                items[i].os = os
            }
        }
    }

    private func label(_ item: ImportPlanItem) -> String {
        guard case .addSSH(let id) = item.action, let s = model.server(id) else { return item.host.alias }
        return "Añadir SSH a \(s.name)"
    }

    private func row(header: Bool, check: Bool, alias: String, hostPort: String, user: String, identity: String,
                     toggle: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            Image(systemName: check ? "checkmark.square.fill" : "square")
                .foregroundStyle(check ? Theme.primary : Theme.outline)
                .onTapGesture(perform: toggle)
            Text(alias).font(header ? Theme.font(.labelMd) : Theme.font(.labelLg)).lineLimit(1).frame(width: 170, alignment: .leading)
            Text(hostPort).font(header ? Theme.font(.labelMd) : Theme.font(.monoSm)).frame(width: 170, alignment: .leading)
            Text(user).font(header ? Theme.font(.labelMd) : Theme.font(.monoSm)).frame(width: 90, alignment: .leading)
            Text(identity).font(header ? Theme.font(.labelMd) : Theme.font(.monoSm)).lineLimit(1)
            Spacer()
        }
        .foregroundStyle(header ? Theme.onSurfaceVariant : Theme.onSurface)
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(header ? Theme.surfaceContainerLow : Color.clear)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.outlineVariant).frame(height: 1) }
        .contentShape(Rectangle())
        .onTapGesture(perform: toggle)
    }

    private func chooseFile() {
        let panel = NSOpenPanel()
        panel.title = "Elegir archivo de configuración SSH"
        panel.prompt = "Importar"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.showsHiddenFiles = true
        panel.directoryURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".ssh")
        if panel.runModal() == .OK, let url = panel.url {
            source = url
            load()
        }
    }

    private func load() {
        missing = false
        error = nil
        guard FileManager.default.fileExists(atPath: source.path) else { missing = true; items = []; return }
        // Sigue los Include (p. ej. «Include trabajo_config») y completa los servidores que ya existen sin SSH.
        items = ImportPlan.make(SSHConfigLoader.load(source), existing: model.servers)
        if items.isEmpty { error = "No hay hosts nuevos ni servidores a los que añadir SSH en \(sourceName)." }
        selected = Set(items.map(\.host.alias))
        detectSystems()
    }
}
