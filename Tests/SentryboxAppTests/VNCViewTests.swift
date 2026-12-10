import AppKit
import Foundation
import SentryboxCore
import SentryboxVNC
import Testing
@testable import Sentrybox

@MainActor @Suite(.serialized) struct VNCViewTests {
    /// I-1: ⌥ con una tecla que no produce carácter (F4) viaja como Alt.
    @Test func optionWithSpecialKeySendsAlt() {
        let view = VNCView(), rec = Recorder()
        view.session = rec
        view.flagsChanged(with: keyEvent(.flagsChanged, keyCode: 58, flags: .option))
        view.keyDown(with: keyEvent(.keyDown, keyCode: 118, flags: .option, chars: "\u{F707}"))
        view.keyUp(with: keyEvent(.keyUp, keyCode: 118, flags: .option, chars: "\u{F707}"))
        view.flagsChanged(with: keyEvent(.flagsChanged, keyCode: 58, flags: []))
        #expect(rec.keys == ["ffe9:d", "ffc1:d", "ffc1:u", "ffe9:u"])
    }

    /// I-1: ⌥ solo (pulsar y soltar) es un toque de Alt; ⌥ que escribe un carácter (@) no manda Alt.
    @Test func optionAloneTapsAltButComposedCharacterDoesNot() {
        let view = VNCView(), rec = Recorder()
        view.session = rec
        view.flagsChanged(with: keyEvent(.flagsChanged, keyCode: 58, flags: .option))
        view.flagsChanged(with: keyEvent(.flagsChanged, keyCode: 58, flags: []))
        #expect(rec.keys == ["ffe9:d", "ffe9:u"])
        rec.keys = []
        view.flagsChanged(with: keyEvent(.flagsChanged, keyCode: 58, flags: .option))
        view.keyDown(with: keyEvent(.keyDown, keyCode: 19, flags: .option, chars: "@", ignoring: "2"))
        view.keyUp(with: keyEvent(.keyUp, keyCode: 19, flags: .option, chars: "@", ignoring: "2"))
        view.flagsChanged(with: keyEvent(.flagsChanged, keyCode: 58, flags: []))
        #expect(rec.keys == ["40:d", "40:u"])
    }

    /// I-2: al sacar la vista de la ventana (cambio de pestaña) se sueltan las teclas pulsadas.
    @Test func leavingWindowReleasesKeys() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 200), styleMask: [.titled],
                              backing: .buffered, defer: true)
        let view = VNCView(frame: NSRect(x: 0, y: 0, width: 200, height: 200)), rec = Recorder()
        view.session = rec
        window.contentView?.addSubview(view)
        view.flagsChanged(with: keyEvent(.flagsChanged, keyCode: 59, flags: .control))
        view.removeFromSuperview()
        #expect(rec.keys == ["ffe3:d", "ffe3:u"])
    }

    /// I-5: en 1:1, un cambio de resolución del servidor ajusta el tamaño de la vista.
    @Test func actualScaleFollowsResize() {
        let container = VNCContainer(frame: NSRect(x: 0, y: 0, width: 300, height: 300))
        let view = VNCView()
        let fb = Framebuffer(width: 100, height: 100)
        view.framebuffer = fb
        view.fit = false
        container.show(view)
        container.layoutSubtreeIfNeeded()
        #expect(view.frame.size == NSSize(width: 100, height: 100))
        fb.resize(width: 200, height: 150)
        view.framebufferResized()
        container.layoutSubtreeIfNeeded()
        #expect(view.frame.size == NSSize(width: 200, height: 150))
    }

    /// I-3: al volver a conectar en la misma pestaña, deja de estar marcada como terminada.
    @Test func reconnectClearsEndedMark() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("sentrybox-test-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let server = Server(name: "prueba", group: "", host: "127.0.0.1", os: .windows,
                            vnc: VNCAccess(port: 1, hasPassword: false))
        try ServerStore(fileURL: url).save([server])
        let model = AppModel(store: ServerStore(fileURL: url))
        model.openVNCTab(server)
        let tabID = try #require(model.selectedTabID)
        let session = VNCSession(tabID: tabID, serverID: server.id, model: model)
        model.tabEnded(tabID)
        session.connect(password: "x", user: nil)
        #expect(!model.endedTabIDs.contains(tabID))
        session.stop()
    }
}

@MainActor @Suite(.serialized) struct VNCDetachTests {
    func window(with container: VNCContainer) -> NSWindow {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled, .resizable],
                         backing: .buffered, defer: false)
        container.frame = NSRect(x: 0, y: 0, width: 400, height: 300)
        w.contentView = container
        return w
    }

    /// Desacoplar: la misma vista pasa a otra ventana y debe seguir mostrando la pantalla.
    @Test func movingToAnotherWindowKeepsPicture() {
        let fb = Framebuffer(width: 64, height: 48)
        try? fb.fill(RFBRect(x: 0, y: 0, w: 64, h: 48), color: 0x336699)
        let view = VNCView()
        view.framebuffer = fb
        let first = VNCContainer(), second = VNCContainer()
        let w1 = window(with: first)
        first.show(view); first.layoutSubtreeIfNeeded()
        view.framebufferResized()
        #expect(view.layer?.contents != nil)
        let w2 = window(with: second)
        second.show(view); second.layoutSubtreeIfNeeded()
        #expect(view.window === w2)
        #expect(view.frame.width > 0 && view.frame.height > 0)
        #expect(view.layer?.contents != nil)
        _ = w1
    }

    /// Al entrar en una ventana, la vista dibuja el framebuffer que ya tiene (sin esperar a una actualización del servidor).
    @Test func enteringWindowDrawsCurrentPicture() {
        let fb = Framebuffer(width: 64, height: 48)
        let view = VNCView()
        view.framebuffer = fb
        let container = VNCContainer()
        let w = window(with: container)
        container.show(view)
        #expect(view.layer?.contents != nil)
        _ = w
    }

    /// Solo un sitio tiene la vista: la pestaña cuando está acoplada, la ventana propia cuando no.
    @Test func onlyOneHostHoldsTheView() {
        #expect(VNCHost.holdsView(inOwnWindow: false, detached: false))
        #expect(!VNCHost.holdsView(inOwnWindow: false, detached: true))
        #expect(VNCHost.holdsView(inOwnWindow: true, detached: true))
        #expect(!VNCHost.holdsView(inOwnWindow: true, detached: false))
    }
}
