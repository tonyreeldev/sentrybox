import AppKit
import Foundation
import UserNotifications

/// Envía notificaciones de macOS (reemplazable en las pruebas).
@MainActor protocol Notifier: AnyObject {
    /// nil = aún no se ha preguntado; false = el usuario las negó.
    var permitted: Bool? { get }
    func requestPermission() async -> Bool
    /// Vuelve a leer el permiso (puede cambiar en Ajustes del Sistema con la app abierta).
    func refresh() async
    func post(id: String, title: String, body: String, serverID: UUID)
}

/// Notificaciones del sistema. Fuera de un .app (pruebas, `swift run`) no hace nada: UNUserNotificationCenter falla sin bundle.
@MainActor @Observable final class SystemNotifier: NSObject, Notifier, UNUserNotificationCenterDelegate {
    private(set) var permitted: Bool?
    /// Clic en una notificación: el servidor al que se refiere.
    @ObservationIgnored var onOpen: @MainActor (UUID) -> Void = { _ in }
    @ObservationIgnored private let enabled = Bundle.main.bundleURL.pathExtension == "app"

    override init() {
        super.init()
        guard enabled else { return }
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        Task { await refresh() }
    }

    func refresh() async {
        guard enabled else { return }
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        switch settings.authorizationStatus {
        case .notDetermined: permitted = nil
        case .denied: permitted = false
        default: permitted = true
        }
    }

    func requestPermission() async -> Bool {
        guard enabled else { return false }
        let ok = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
        permitted = ok
        return ok
    }

    func post(id: String, title: String, body: String, serverID: UUID) {
        guard enabled else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.userInfo = ["serverID": serverID.uuidString]
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id + "-" + UUID().uuidString,
                                                                     content: content, trigger: nil))
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification)
        async -> UNNotificationPresentationOptions { [.banner, .sound] }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        guard let s = response.notification.request.content.userInfo["serverID"] as? String, let id = UUID(uuidString: s) else { return }
        await MainActor.run { onOpen(id) }
    }
}
