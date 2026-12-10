import Foundation

public enum PseudoUpdate: Equatable, Sendable {
    case cursor(width: Int, height: Int, hotX: Int, hotY: Int, bgra: Data, mask: Data)
    case desktopSize(width: Int, height: Int)
    case lastRect
}

public enum PseudoDecoder {
    public static func isPseudo(_ encoding: Int32) -> Bool {
        [Encoding.cursor, Encoding.desktopSize, Encoding.lastRect].contains(encoding)
    }

    public static func decode(encoding: Int32, rect: RFBRect, _ r: inout RFBReader) throws -> PseudoUpdate {
        switch encoding {
        case Encoding.cursor:
            guard rect.w <= 256, rect.h <= 256 else { throw RFBError.invalid("cursor demasiado grande") }
            let bgra = try r.bytes(rect.w * rect.h * 4)
            let mask = try r.bytes(((rect.w + 7) / 8) * rect.h)
            // En la seudo-codificación Cursor, x e y son el punto activo.
            return .cursor(width: rect.w, height: rect.h, hotX: rect.x, hotY: rect.y, bgra: bgra, mask: mask)
        case Encoding.desktopSize:
            return .desktopSize(width: rect.w, height: rect.h)
        case Encoding.lastRect:
            return .lastRect
        default:
            throw RFBError.invalid("seudo-codificación desconocida")
        }
    }
}
