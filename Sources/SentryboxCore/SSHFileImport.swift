import Foundation

public enum SSHFileKind: Equatable, Sendable {
    case sshConfig, privateKey, publicKey, puttyKey, tabby, text
}

/// Dónde buscar perfiles que ya usan una clave (para sacar de ahí la IP, el usuario y el puerto).
public struct ProfileSources: Sendable {
    public var sshConfig: URL
    public var tabby: URL

    public init(sshConfig: URL, tabby: URL) {
        self.sshConfig = sshConfig
        self.tabby = tabby
    }

    public static var `default`: ProfileSources {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return ProfileSources(sshConfig: home.appendingPathComponent(".ssh/config"),
                              tabby: home.appendingPathComponent("Library/Application Support/tabby/config.yaml"))
    }
}

/// Saca datos de conexión de cualquier archivo SSH que el usuario elija:
/// config de OpenSSH, config de Tabby, clave privada o pública, clave de PuTTY o una nota de texto.
public enum SSHFileImport {
    public static func load(url: URL, sources: ProfileSources = .default) -> [ImportedHost] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        let text = String(decoding: data, as: UTF8.self)
        switch kind(of: text) {
        case .sshConfig: return SSHConfigParser.parse(text)
        case .tabby: return tabbyProfiles(text)
        case .privateKey: return fromKey(url, comment: nil, sources: sources)
        case .publicKey:
            let comment = publicKeyComment(text)
            let privateURL = url.deletingPathExtension()
            if url.pathExtension == "pub", FileManager.default.fileExists(atPath: privateURL.path) {
                return fromKey(privateURL, comment: comment, sources: sources)
            }
            return fromComment(comment, identity: nil, fallbackName: url.deletingPathExtension().lastPathComponent, sources: sources)
        case .puttyKey:
            // OpenSSH no usa claves .ppk: solo se aprovecha el comentario.
            let comment = text.components(separatedBy: .newlines)
                .first { $0.hasPrefix("Comment:") }
                .map { String($0.dropFirst("Comment:".count)).trimmingCharacters(in: .whitespaces) }
            return fromComment(comment, identity: nil, fallbackName: url.deletingPathExtension().lastPathComponent, sources: sources)
        case .text: return labeledText(text)
        }
    }

    public static func kind(of text: String) -> SSHFileKind {
        let head = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if head.hasPrefix("-----BEGIN "), head.prefix(80).contains("PRIVATE KEY") { return .privateKey }
        if head.hasPrefix("PuTTY-User-Key-File") { return .puttyKey }
        if head.hasPrefix("ssh-") || head.hasPrefix("ecdsa-") || head.hasPrefix("sk-") { return .publicKey }
        if text.range(of: #"(?m)^profiles:\s*$"#, options: .regularExpression) != nil { return .tabby }
        if !SSHConfigParser.parse(text).isEmpty { return .sshConfig }
        return .text
    }

    /// "usuario@host" → (usuario, host). Cualquier otro comentario no dice nada útil.
    public static func parseComment(_ comment: String) -> (String?, String?) {
        let parts = comment.trimmingCharacters(in: .whitespaces).split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty, !parts[1].contains(" ") else { return (nil, nil) }
        return (String(parts[0]), String(parts[1]))
    }

    // MARK: Claves

    private static func publicKeyComment(_ line: String) -> String? {
        let fields = line.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: " ", maxSplits: 2)
        return fields.count == 3 ? String(fields[2]) : nil
    }

    private static func fromKey(_ key: URL, comment: String?, sources: ProfileSources) -> [ImportedHost] {
        let identity = SSHKeyFile.abbreviate(key)
        let profiles = profilesUsing(key, sources: sources)
        if !profiles.isEmpty {
            return profiles.map { var h = $0; h.identityFile = identity; return h }
        }
        var comment = comment
        if comment == nil, let pub = try? String(contentsOf: URL(fileURLWithPath: key.path + ".pub"), encoding: .utf8) {
            comment = publicKeyComment(pub)
        }
        if comment == nil {
            // Solo funciona con claves sin frase de paso; con frase, -P "" falla sin preguntar.
            if let out = try? ProcessRunner.runSync("/usr/bin/ssh-keygen", ["-y", "-P", "", "-f", key.path],
                                                    timeout: .seconds(5)), out.status == 0 {
                comment = publicKeyComment(out.stdout)
            }
        }
        return fromComment(comment, identity: identity, fallbackName: key.lastPathComponent, sources: sources)
    }

    private static func fromComment(_ comment: String?, identity: String?, fallbackName: String,
                                    sources: ProfileSources) -> [ImportedHost] {
        let (user, host) = comment.map(parseComment) ?? (nil, nil)
        if let user, let host {
            // "deployer@app-prod": un perfil del mismo usuario cuyo nombre o host coincide trae la IP real.
            func squash(_ s: String) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber } }
            let matches = allProfiles(sources).filter {
                $0.user == user && ($0.hostName == host || squash($0.alias).contains(squash(host)))
            }
            if !matches.isEmpty {
                return matches.map { var h = $0; if let identity { h.identityFile = identity }; return h }
            }
        }
        return [ImportedHost(alias: host ?? fallbackName, hostName: host ?? "", user: user, port: 22,
                             identityFile: identity, proxyJump: nil)]
    }

    private static func profilesUsing(_ key: URL, sources: ProfileSources) -> [ImportedHost] {
        func canonical(_ path: String) -> String { SSHKeyFile.expand(path).resolvingSymlinksInPath().path }
        let target = canonical(key.path)
        return allProfiles(sources).filter { $0.identityFile.map(canonical) == target }
    }

    private static func allProfiles(_ sources: ProfileSources) -> [ImportedHost] {
        var all: [ImportedHost] = []
        all += SSHConfigLoader.load(sources.sshConfig, mergeAliases: false)
        if let text = try? String(contentsOf: sources.tabby, encoding: .utf8) { all += tabbyProfiles(text) }
        return all
    }

    // MARK: Tabby

    /// Lector mínimo del config.yaml de Tabby: perfiles `type: ssh` con host, user, port y la primera clave.
    public static func tabbyProfiles(_ yaml: String) -> [ImportedHost] {
        let lines = yaml.components(separatedBy: .newlines)
        guard let start = lines.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "profiles:" && !$0.hasPrefix(" ") })
        else { return [] }

        var items: [[String]] = []
        var itemIndent: Int?
        for line in lines[(start + 1)...] {
            let indent = line.prefix { $0 == " " }.count
            let body = line.dropFirst(indent)
            if body.isEmpty || body.hasPrefix("#") { continue }
            if indent == 0 { break }   // fin de la lista de perfiles
            if body.hasPrefix("- "), itemIndent == nil || indent == itemIndent {
                itemIndent = indent
                items.append(["  " + body.dropFirst(2)])
            } else if !items.isEmpty {
                items[items.count - 1].append(String(line))
            }
        }
        return items.compactMap(tabbyProfile)
    }

    private static func tabbyProfile(_ lines: [String]) -> ImportedHost? {
        var fields: [String: String] = [:]
        var key: String?
        var keysIndent: Int?
        for line in lines {
            let indent = line.prefix { $0 == " " }.count
            var body = line.trimmingCharacters(in: .whitespaces)
            if let ki = keysIndent {
                if indent <= ki, !body.hasPrefix("- ") || indent < ki { keysIndent = nil } else {
                    if body.hasPrefix("- ") { body = String(body.dropFirst(2)).trimmingCharacters(in: .whitespaces) }
                    if key == nil, !body.isEmpty, ![">-", ">", "|", "|-"].contains(body) { key = unquote(body) }
                    continue
                }
            }
            guard let colon = body.firstIndex(of: ":") else { continue }
            let name = String(body[..<colon])
            let value = unquote(String(body[body.index(after: colon)...]).trimmingCharacters(in: .whitespaces))
            if name == "privateKeys" { keysIndent = indent; continue }
            if fields[name] == nil, !value.isEmpty { fields[name] = value }
        }
        guard fields["type"] == "ssh", let host = fields["host"] else { return nil }
        if let k = key, k.hasPrefix("file://") { key = URL(string: k)?.path ?? String(k.dropFirst(7)) }
        return ImportedHost(alias: fields["name"] ?? host, hostName: host, user: fields["user"],
                            port: fields["port"].flatMap(Int.init) ?? 22, identityFile: key, proxyJump: nil)
    }

    private static func unquote(_ s: String) -> String {
        if s.count >= 2, (s.hasPrefix("\"") && s.hasSuffix("\"")) || (s.hasPrefix("'") && s.hasSuffix("'")) {
            return String(s.dropFirst().dropLast())
        }
        return s
    }

    // MARK: Texto libre

    private static let labels: [(field: String, words: [String])] = [
        ("name", ["nombre", "name", "alias"]),
        ("host", ["host", "hostname", "ip", "servidor", "server", "dirección", "direccion"]),
        ("user", ["usuario", "user", "username"]),
        ("port", ["puerto", "port"]),
        ("key", ["llave privada", "clave privada", "private key", "identityfile", "llave", "clave"]),
    ]

    /// Notas como "Host: 192.0.2.5 / Usuario: deployer"; si no hay etiquetas, la primera IP (y `usuario@` o `-p`).
    public static func labeledText(_ text: String) -> [ImportedHost] {
        var found: [String: String] = [:]
        for raw in text.components(separatedBy: .newlines) {
            var line = raw.replacingOccurrences(of: "*", with: "").replacingOccurrences(of: "`", with: "")
            line = line.trimmingCharacters(in: CharacterSet(charactersIn: "-#> \t"))
            guard let colon = line.firstIndex(of: ":") else { continue }
            let label = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            guard !value.isEmpty, let field = labels.first(where: { $0.words.contains(label) })?.field,
                  found[field] == nil else { continue }
            let token = String(value.split(separator: " ").first ?? "")
            switch field {
            case "name": found[field] = value
            case "key": if value.hasPrefix("/") || value.hasPrefix("~") { found[field] = value }
            case "port": if Int(token) != nil { found[field] = token }
            case "host":
                if token.range(of: #"^[A-Za-z0-9._-]+$"#, options: .regularExpression) != nil { found[field] = token }
            default: found[field] = token
            }
        }
        if found["host"] == nil,
           let m = text.firstMatch(of: /(?:([A-Za-z0-9._-]+)@)?\b(\d{1,3}(?:\.\d{1,3}){3})\b/) {
            found["host"] = String(m.2)
            if let u = m.1, found["user"] == nil { found["user"] = String(u) }
            if found["port"] == nil, let p = text.firstMatch(of: /-p\s*(\d{1,5})\b/) { found["port"] = String(p.1) }
        }
        guard let host = found["host"] else { return [] }
        return [ImportedHost(alias: found["name"] ?? host, hostName: host, user: found["user"],
                             port: found["port"].flatMap(Int.init) ?? 22, identityFile: found["key"], proxyJump: nil)]
    }
}
