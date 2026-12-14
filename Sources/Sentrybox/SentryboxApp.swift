import AppKit
import SentryboxCore
import SwiftUI

/// Al salir (⌘Q) con archivos sin guardar, pregunta antes en vez de perderlos. Con servidores vigilados,
/// cerrar la ventana deja la app en la barra de menús (sin Dock).
final class SentryboxAppDelegate: NSObject, NSApplicationDelegate {
    weak var model: AppModel?
    private(set) var launchedAtLogin = false
    var hiddenOnce = false

    func applicationWillFinishLaunching(_ notification: Notification) {
        launchedAtLogin = AppLifecycle.launchedAtLogin()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main) { [weak self] note in
            let closing = note.object as? NSWindow
            MainActor.assumeIsolated { self?.windowWillClose(closing) }
        }
    }

    /// Abrir la app de nuevo (Finder, Spotlight, Dock) con la ventana cerrada: vuelve la ventana con Dock y menú.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        NSApp.setActivationPolicy(AppLifecycle.policyWhenWindowShown)
        return true
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        MainActor.assumeIsolated {
            guard let model else { return }
            Task { await model.alerts.refreshPermission() }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        AppLifecycle.shouldTerminateAfterLastWindowClosed
    }

    @MainActor private func windowWillClose(_ closing: NSWindow?) {
        let others = NSApp.windows.filter { $0 !== closing && $0.isVisible && $0.canBecomeMain && $0.level == .normal }
        guard others.isEmpty, let model else { return }
        NSApp.setActivationPolicy(AppLifecycle.policyAfterLastWindowClosed(hasWatched: model.hasWatched))
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        MainActor.assumeIsolated { model?.shouldTerminate() ?? true } ? .terminateNow : .terminateCancel
    }

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated { model?.prepareForQuit() }
    }
}

@main
struct SentryboxApp: App {
    @State private var model = AppModel.demoRequested ? AppModel.demo() : AppModel()
    @NSApplicationDelegateAdaptor(SentryboxAppDelegate.self) private var appDelegate

    var body: some Scene {
        Window("SentryBox", id: "main") {
            ContentView()
                .environment(model)
                .onAppear {
                    appDelegate.model = model
                    // En demostración no se actualiza, salvo con un canal de prueba (SENTRYBOX_UPDATE_FEED).
                    if !model.isDemo || ProcessInfo.processInfo.environment["SENTRYBOX_UPDATE_FEED"] != nil {
                        model.updater.start()
                    }
                    if !AppLifecycle.showsWindowOnLaunch(launchedAtLogin: appDelegate.launchedAtLogin, hasWatched: model.hasWatched),
                       !appDelegate.hiddenOnce {
                        appDelegate.hiddenOnce = true
                        DispatchQueue.main.async {
                            NSApp.windows.filter { $0.canBecomeMain }.forEach { $0.close() }
                            NSApp.setActivationPolicy(.accessory)
                        }
                    } else {
                        NSApp.setActivationPolicy(AppLifecycle.policyWhenWindowShown)
                    }
                }
                .preferredColorScheme(.dark)
                .frame(minWidth: 1100, minHeight: 700)
        }
        .windowToolbarStyle(.unified)
        .commands {
            CommandGroup(replacing: .newItem) {
                NewServerMenuItems(withShortcuts: true).environment(model)
                Divider()
                Button("Ir a servidor…") { model.showSwitcher = true }.keyboardShortcut("k")
                Divider()
                Button("Cerrar pestaña") { model.closeSelectedTab() }.keyboardShortcut("w")
            }
            CommandGroup(after: .appInfo) {
                Button("Buscar actualizaciones…") { Task { await model.checkForUpdatesManually() } }
                    .disabled(!model.updater.isAvailable)
            }
            CommandGroup(replacing: .help) {
                Button("Bienvenida y permisos de SentryBox") { model.showWelcome = true }
            }
        }
        WindowGroup("Pantalla remota", id: "vnc", for: UUID.self) { $tabID in
            VNCWindowView(tabID: tabID).environment(model).preferredColorScheme(.dark)
        }
        Settings {
            SettingsView().environment(model).preferredColorScheme(.dark)
        }
        MenuBarExtra(isInserted: Binding(get: { model.hasWatched }, set: { _ in })) {
            MenuBarContent().environment(model).preferredColorScheme(.dark)
        } label: {
            MenuBarLabel(model: model)
        }
        .menuBarExtraStyle(.window)
    }
}

struct ContentView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    private func installMessage(_ prompt: InstallPrompt) -> String {
        guard prompt.brewCask != nil else { return "Se abrirá la página de descarga." }
        var text = RemoteLaunch.brewPath() != nil
            ? "Se instalará con Homebrew en una pestaña de terminal."
            : "Falta Homebrew: se instalará primero y después \(prompt.appName), en una pestaña de terminal. Te pedirá la contraseña de administrador de esta Mac."
        if prompt.thenOpenRDP != nil { text += " Al terminar se abrirá el escritorio remoto." }
        return text
    }

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            Sidebar()
                .navigationSplitViewColumnWidth(min: 260, ideal: 360, max: 420)
        } detail: {
            VStack(spacing: 0) {
                TabBar()
                detail
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(Theme.surface)
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button { model.showSwitcher = true } label: { Label("Ir a servidor", systemImage: "magnifyingglass") }
                    .help("Ir a servidor (⌘K)")
                Button { model.newLocalTab() } label: { Label("Nueva terminal", systemImage: "apple.terminal") }
                    .help("Nueva terminal local (⌘T)")
                Menu { NewServerMenuItems() } label: { Label("Nuevo", systemImage: "plus") }
                    .help("Nuevo servidor: Linux por SSH (⌘N), Windows por VNC o RDP, desde archivo…")
            }
        }
        .tint(Theme.primary)
        .sheet(item: $model.creatingServer) { kind in ServerForm(original: nil, kind: kind).environment(model) }
        .sheet(item: $model.editingServer) { server in ServerForm(original: server).environment(model) }
        .sheet(isPresented: $model.showImport) { ImportSSHConfig().environment(model) }
        .sheet(isPresented: $model.showSwitcher) { QuickSwitcherView().environment(model) }
        .sheet(item: $model.hostKeyPrompt) { prompt in HostKeySheet(prompt: prompt).environment(model) }
        .alert(item: $model.installPrompt) { prompt in
            Alert(title: Text("\(prompt.appName) no está instalada"),
                  message: Text(installMessage(prompt)),
                  primaryButton: .default(Text("Instalar \(prompt.appName)")) { model.install(prompt) },
                  secondaryButton: .cancel(Text("Cancelar")))
        }
        .alert("¿Guardar los cambios de «\(model.pendingCloseTabID.flatMap { model.unsavedEditor($0)?.name } ?? "")»?",
               isPresented: Binding(get: { model.pendingCloseTabID != nil }, set: { if !$0 { model.pendingCloseTabID = nil } })) {
            Button("Guardar") { if let id = model.pendingCloseTabID { Task { await model.saveAndCloseTab(id) } } }
            Button("Descartar", role: .destructive) { if let id = model.pendingCloseTabID { model.closeTab(id) } }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("Si no los guardas, se pierden.")
        }
        .alert("Confirma primero la huella abriendo una terminal",
               isPresented: Binding(get: { model.filesNeedsTerminal != nil }, set: { if !$0 { model.filesNeedsTerminal = nil } })) {
            Button("Abrir terminal") {
                if let server = model.server(model.filesNeedsTerminal) { Task { await model.openSSH(server) } }
            }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("Archivos usa la conexión de la terminal. Al conectar por primera vez se confirma la huella del servidor; después Archivos se abre sin preguntar.")
        }
        .alert("SentryBox", isPresented: Binding(get: { model.alertMessage != nil },
                                                  set: { if !$0 { model.alertMessage = nil } })) {
            Button("Aceptar", role: .cancel) {}
        } message: {
            Text(model.alertMessage ?? "")
        }
        .sheet(isPresented: $model.showWelcome) { WelcomeView().environment(model) }
        .onAppear { model.installReveal(openWindow) }
        .task {
            // La primera vez, la bienvenida explica los permisos antes de que macOS pida el del Llavero.
            if !model.isDemo, AppModel.shouldShowWelcome() {
                model.showWelcome = true
                while model.showWelcome, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(300)) }
            }
            model.unlockSecrets()
            model.monitor.start(model: model)
            while !Task.isCancelled {
                await model.refreshHealth()
                try? await Task.sleep(for: .seconds(30))
            }
        }
    }

    @ViewBuilder private var detail: some View {
        if let id = model.selectedTabID, let tab = model.tabs.first(where: { $0.id == id }) {
            if case .vnc = tab.kind {
                VNCTab(tab: tab).id(tab.id)
            } else if case .files = tab.kind {
                FilesTab(tab: tab).id(tab.id)
            } else {
                TerminalTabView(tab: tab)
            }
        } else if let server = model.server(model.selectedServerID) {
            ServerDetail(server: server)
        } else {
            HomeView()
        }
    }
}
