import Foundation

public enum Keysym {
    public static let ctrl: UInt32 = 0xFFE3
    public static let shift: UInt32 = 0xFFE1
    public static let alt: UInt32 = 0xFFE9
    public static let delete: UInt32 = 0xFFFF

    /// Latin-1 → su código; controles (retorno, tab…) → 0xFF00 | código; el resto → keysym Unicode.
    public static func forCharacter(_ c: Character) -> UInt32 {
        guard let v = c.unicodeScalars.first?.value else { return 0 }
        if v < 0x20 || v == 0x7F { return v == 0x7F ? 0xFFFF : 0xFF00 | v }
        if v <= 0xFF { return v }
        return 0x0100_0000 | v
    }

    /// Teclas de la Mac (kVK_*) que no producen un carácter útil.
    static let specials: [UInt16: UInt32] = [
        36: 0xFF0D, 76: 0xFF0D, 48: 0xFF09, 53: 0xFF1B, 117: 0xFFFF, 51: 0xFF08,
        123: 0xFF51, 126: 0xFF52, 124: 0xFF53, 125: 0xFF54,
        115: 0xFF50, 119: 0xFF57, 116: 0xFF55, 121: 0xFF56,
        122: 0xFFBE, 120: 0xFFBF, 99: 0xFFC0, 118: 0xFFC1, 96: 0xFFC2, 97: 0xFFC3,
        98: 0xFFC4, 100: 0xFFC5, 101: 0xFFC6, 109: 0xFFC7, 103: 0xFFC8, 111: 0xFFC9,
        56: 0xFFE1, 60: 0xFFE2, 59: 0xFFE3, 62: 0xFFE4, 58: 0xFFE9, 61: 0xFFEA,
    ]

    public static func forSpecial(keyCode: UInt16) -> UInt32? { specials[keyCode] }
}

public enum CommandAction: Equatable, Sendable {
    case ctrl(Character)
    case pasteThenCtrlV
    case keepLocal
    case drop
}

/// ⌘ en la Mac: los atajos de edición se traducen a Ctrl en Windows; los de la app se quedan en la Mac.
public enum CommandMapping {
    public static func action(forCommandKey key: Character) -> CommandAction {
        switch key.lowercased().first ?? key {
        case "c", "x", "a", "z", "s": .ctrl(Character(key.lowercased()))
        case "v": .pasteThenCtrlV
        case "w", "t", "k", "n", "q", ",": .keepLocal
        default: .drop
        }
    }
}

/// Teclas enviadas como «abajo»: al perder el foco se sueltan todas (evita teclas pegadas).
public final class PressedKeys: @unchecked Sendable {
    private let lock = NSLock()
    private var keys: [UInt32] = []

    public init() {}

    public func down(_ k: UInt32) {
        lock.lock(); defer { lock.unlock() }
        if !keys.contains(k) { keys.append(k) }
    }

    public func up(_ k: UInt32) {
        lock.lock(); defer { lock.unlock() }
        keys.removeAll { $0 == k }
    }

    /// Las teclas pulsadas, de la última a la primera; queda vacío.
    public func releaseAll() -> [UInt32] {
        lock.lock(); defer { lock.unlock() }
        defer { keys.removeAll() }
        return keys.reversed()
    }
}

public enum KeySequences {
    public static let ctrlAltDel: [(keysym: UInt32, down: Bool)] = [
        (Keysym.ctrl, true), (Keysym.alt, true), (Keysym.delete, true),
        (Keysym.delete, false), (Keysym.alt, false), (Keysym.ctrl, false),
    ]
}
