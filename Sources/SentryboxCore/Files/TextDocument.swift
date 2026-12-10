import Foundation

public enum TextDecodeResult: Equatable, Sendable {
    case text(TextDocument)
    case binary
    case tooLarge
}

/// Texto de un archivo remoto que, al guardarse, vuelve con su misma codificación y finales de línea.
/// `text` usa "\n" salvo con finales mixtos, donde se deja tal cual (con sus "\r\n").
public struct TextDocument: Equatable, Sendable {
    public enum Encoding: Equatable, Sendable { case utf8, utf8BOM, latin1 }
    public enum LineEnding: Equatable, Sendable { case lf, crlf, mixed }
    public enum Indent: Equatable, Sendable { case tab, spaces(Int) }
    public enum EncodeError: Error, Equatable { case unrepresentable }

    public static let maxBytes = 5 * 1024 * 1024
    static let bom: [UInt8] = [0xEF, 0xBB, 0xBF]

    public var text: String
    public let encoding: Encoding
    public let lineEnding: LineEnding
    public let endsWithNewline: Bool
    public let indent: Indent

    public static func decode(_ data: Data, fileName: String) -> TextDecodeResult {
        guard data.count <= maxBytes else { return .tooLarge }
        if looksBinary(data.prefix(8192)) { return .binary }
        let encoding: Encoding
        let raw: String
        if data.starts(with: bom), let s = String(data: data.dropFirst(3), encoding: .utf8) {
            encoding = .utf8BOM; raw = s
        } else if let s = String(data: data, encoding: .utf8) {
            encoding = .utf8; raw = s
        } else if let s = String(data: data, encoding: .isoLatin1) {
            encoding = .latin1; raw = s
        } else {
            return .binary
        }
        let bytes = [UInt8](data)
        var crlf = 0, lf = 0, loneCR = 0
        for i in bytes.indices {
            if bytes[i] == 0x0A { if i > 0 && bytes[i - 1] == 0x0D { crlf += 1 } else { lf += 1 } }
            if bytes[i] == 0x0D && (i + 1 == bytes.count || bytes[i + 1] != 0x0A) { loneCR += 1 }
        }
        let ending: LineEnding = loneCR > 0 || (crlf > 0 && lf > 0) ? .mixed : (crlf > 0 ? .crlf : .lf)
        let text = ending == .crlf ? raw.replacingOccurrences(of: "\r\n", with: "\n") : raw
        return .text(TextDocument(text: text, encoding: encoding, lineEnding: ending,
                                  endsWithNewline: bytes.last == 0x0A || bytes.last == 0x0D,
                                  indent: detectIndent(text, fileName: fileName)))
    }

    /// Un NUL, o más del 1 % de caracteres de control (salvo tab, saltos, avance de página y escape).
    static func looksBinary(_ sample: Data) -> Bool {
        guard !sample.isEmpty else { return false }
        if sample.contains(0) { return true }
        let controls = sample.filter { $0 < 0x20 && ![0x09, 0x0A, 0x0D, 0x0C, 0x1B].contains($0) || $0 == 0x7F }.count
        return controls * 100 > sample.count
    }

    /// La sangría más usada: tabuladores, o el menor número de espacios al inicio (2–8).
    /// Sin sangría: 2 espacios en YAML, 4 en lo demás.
    static func detectIndent(_ text: String, fileName: String) -> Indent {
        var tabLines = 0, spaceLines = 0, minSpaces = Int.max
        for line in text.split(separator: "\n", omittingEmptySubsequences: true) {
            if line.first == "\t" { tabLines += 1; continue }
            let n = line.prefix { $0 == " " }.count
            if n > 0, n < line.count { spaceLines += 1; minSpaces = min(minSpaces, n) }
        }
        if tabLines > spaceLines { return .tab }
        if spaceLines > 0 { return .spaces(min(max(minSpaces, 2), 8)) }
        let lower = fileName.lowercased()
        return lower.hasSuffix(".yml") || lower.hasSuffix(".yaml") ? .spaces(2) : .spaces(4)
    }

    public func encoded() throws -> Data {
        let body = lineEnding == .crlf ? text.replacingOccurrences(of: "\n", with: "\r\n") : text
        switch encoding {
        case .utf8: return Data(body.utf8)
        case .utf8BOM: return Data(Self.bom) + Data(body.utf8)
        case .latin1:
            guard let d = body.data(using: .isoLatin1, allowLossyConversion: false) else { throw EncodeError.unrepresentable }
            return d
        }
    }

    public var label: String {
        let e = switch lineEnding { case .lf: "LF"; case .crlf: "CRLF"; case .mixed: "Mixto" }
        let c = switch encoding { case .utf8: "UTF-8"; case .utf8BOM: "UTF-8 con BOM"; case .latin1: "Latin-1" }
        return "\(e) · \(c)"
    }
}
