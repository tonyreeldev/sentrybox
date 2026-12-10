import Foundation

public enum QualityMode: String, Sendable, CaseIterable {
    case automatic, best, fast
}

public enum QualityPolicy {
    /// Mejor calidad, o automático con latencia baja (LAN) o desconocida: sin pérdida (ZRLE primero y sin
    /// seudo-codificación JPEG, así Tight tampoco comprime como foto). Automático con 10 ms o más: Tight con
    /// JPEG 7. Rápido: Tight con JPEG 5.
    public static func encodings(mode: QualityMode, latencyMs: Int?) -> [Int32] {
        let pseudo = [Encoding.cursor, Encoding.desktopSize, Encoding.lastRect, Encoding.extendedClipboard]
        let jpeg: Int?
        switch mode {
        case .best: jpeg = nil
        case .fast: jpeg = 5
        case .automatic: jpeg = (latencyMs ?? 0) >= 10 ? 7 : nil
        }
        if let jpeg {
            return [Encoding.tight, Encoding.zrle, Encoding.copyRect, Encoding.raw] + pseudo
                + [Encoding.compressLevel(6), Encoding.jpegQuality(jpeg)]
        }
        return [Encoding.zrle, Encoding.tight, Encoding.copyRect, Encoding.raw] + pseudo + [Encoding.compressLevel(1)]
    }
}
