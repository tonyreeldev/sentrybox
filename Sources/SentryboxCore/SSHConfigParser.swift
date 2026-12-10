import Foundation

public struct ImportedHost: Equatable, Sendable {
    public var alias: String
    public var hostName: String
    public var user: String?
    public var port: Int
    public var identityFile: String?
    public var proxyJump: String?

    public init(alias: String, hostName: String, user: String?, port: Int, identityFile: String?, proxyJump: String?) {
        self.alias = alias
        self.hostName = hostName
        self.user = user
        self.port = port
        self.identityFile = identityFile
        self.proxyJump = proxyJump
    }
}

extension ImportedHost {
    /// Acceso SSH equivalente: con IdentityFile usa esa clave, sin ella el agente;
    /// sin User, el usuario local (como hace ssh).
    public func sshAccess(defaultUser: String) -> SSHAccess {
        SSHAccess(port: port, user: user ?? defaultUser,
                  auth: identityFile.map { .key(path: $0) } ?? .agent, proxyJump: proxyJump)
    }
}

/// Lector sencillo de ~/.ssh/config: bloques `Host` concretos (sin comodines);
/// ignora `Match` y opciones no usadas. `Include` lo sigue `SSHConfigLoader`.
public enum SSHConfigParser {
    private struct Block {
        var aliases: [String]
        var options: [String: String] = [:]
    }

    public static func parse(_ text: String) -> [ImportedHost] {
        var blocks: [Block] = []
        var current: Block?
        var inMatch = false

        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            guard let (key, value) = split(line) else { continue }
            switch key {
            case "host":
                if let current { blocks.append(current) }
                inMatch = false
                let aliases = value.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
                    .filter { !$0.contains("*") && !$0.contains("?") && !$0.hasPrefix("!") }
                current = Block(aliases: aliases)
            case "match":
                if let current { blocks.append(current) }
                current = nil
                inMatch = true
            default:
                guard !inMatch, current != nil else { continue }
                // Como ssh: el primer valor gana.
                if current!.options[key] == nil { current!.options[key] = value }
            }
        }
        if let current { blocks.append(current) }

        return blocks.flatMap { block in
            block.aliases.map { alias in
                ImportedHost(alias: alias,
                             hostName: block.options["hostname"] ?? alias,
                             user: block.options["user"],
                             port: block.options["port"].flatMap(Int.init) ?? 22,
                             identityFile: block.options["identityfile"],
                             proxyJump: block.options["proxyjump"])
            }
        }
    }

    /// Patrones de las líneas `Include` (varios por línea, en orden).
    public static func includes(_ text: String) -> [String] {
        text.components(separatedBy: .newlines).flatMap { raw -> [String] in
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.hasPrefix("#"), let (key, value) = split(line), key == "include" else { return [] }
            return value.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
        }
    }

    /// "Clave valor", "Clave=valor" o "Clave = valor". Clave en minúsculas.
    private static func split(_ line: String) -> (String, String)? {
        guard let sep = line.firstIndex(where: { $0 == " " || $0 == "\t" || $0 == "=" }) else { return nil }
        let key = line[..<sep].lowercased()
        var rest = line[sep...].drop(while: { $0 == " " || $0 == "\t" })
        if rest.first == "=" { rest = rest.dropFirst().drop(while: { $0 == " " || $0 == "\t" }) }
        var value = String(rest).trimmingCharacters(in: .whitespaces)
        if value.count >= 2, value.hasPrefix("\""), value.hasSuffix("\"") { value = String(value.dropFirst().dropLast()) }
        return value.isEmpty ? nil : (key, value)
    }
}
