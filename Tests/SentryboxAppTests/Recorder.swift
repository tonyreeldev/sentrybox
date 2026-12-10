import AppKit
@testable import Sentrybox

@MainActor final class Recorder: VNCOutput {
    var keys: [String] = []
    func send(key: UInt32, down: Bool) { keys.append("\(String(key, radix: 16)):\(down ? "d" : "u")") }
    func send(pointer buttons: UInt8, x: Int, y: Int) {}
    func tap(_ keysym: UInt32, ctrl: Bool) {}
    func pasteThenCtrlV() {}
    func sendLocalClipboardIfNeeded() {}
}

func keyEvent(_ type: NSEvent.EventType, keyCode: UInt16, flags: NSEvent.ModifierFlags = [],
              chars: String = "", ignoring: String? = nil) -> NSEvent {
    NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
                     characters: chars, charactersIgnoringModifiers: ignoring ?? chars, isARepeat: false, keyCode: keyCode)!
}
