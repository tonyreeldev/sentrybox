import Darwin
import Foundation

/// Lee un archivo de configuración SSH siguiendo sus `Include` (rutas relativas a la carpeta del archivo
/// principal, como ~/.ssh en la config de usuario; `~` y comodines), sin ciclos y con profundidad limitada.
public enum SSHConfigLoader {
    public static func load(_ url: URL, maxDepth: Int = 8, mergeAliases: Bool = true) -> [ImportedHost] {
        var visited: Set<String> = []
        let hosts = collect(url, base: url.deletingLastPathComponent(), depth: maxDepth, visited: &visited)
        return mergeAliases ? merged(hosts) : hosts
    }

    private static func collect(_ url: URL, base: URL, depth: Int, visited: inout Set<String>) -> [ImportedHost] {
        let key = url.resolvingSymlinksInPath().standardizedFileURL.path
        guard depth >= 0, !visited.contains(key), let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        visited.insert(key)
        var hosts = SSHConfigParser.parse(text)
        for pattern in SSHConfigParser.includes(text) {
            for file in expand(pattern, base: base) {
                hosts += collect(file, base: base, depth: depth - 1, visited: &visited)
            }
        }
        return hosts
    }

    static func expand(_ pattern: String, base: URL) -> [URL] {
        var path = pattern
        if path.hasPrefix("~/") { path = FileManager.default.homeDirectoryForCurrentUser.path + path.dropFirst(1) }
        else if !path.hasPrefix("/") { path = base.appendingPathComponent(path).path }
        guard path.contains(where: { "*?[".contains($0) }) else { return [URL(fileURLWithPath: path)] }
        var g = glob_t()
        defer { globfree(&g) }
        guard glob(path, 0, nil, &g) == 0 else { return [] }
        return (0..<Int(g.gl_pathc)).compactMap { i in g.gl_pathv[i].map { URL(fileURLWithPath: String(cString: $0)) } }
            .sorted { $0.path < $1.path }
    }

    /// Une los alias de un mismo servidor (mismo host, puerto y usuario): queda el primero.
    static func merged(_ hosts: [ImportedHost]) -> [ImportedHost] {
        var seen: Set<String> = []
        return hosts.filter { h in
            seen.insert("\(Server.normalizeHost(h.hostName).lowercased()):\(h.port):\(h.user ?? "")").inserted
        }
    }
}

public enum ImportAction: Equatable, Sendable {
    case new
    /// Completa un servidor existente sin SSH (conserva VNC, RDP, sistema y grupo).
    case addSSH(to: UUID)
}

public struct ImportPlanItem: Equatable, Sendable {
    public var host: ImportedHost
    public var action: ImportAction
    /// Sistema de un servidor nuevo (se detecta por el saludo SSH antes de importar).
    public var os: ServerOS

    public init(host: ImportedHost, action: ImportAction, os: ServerOS = .linux) {
        self.host = host
        self.action = action
        self.os = os
    }
}

public enum ImportPlan {
    /// Por cada host: si ya hay un servidor con esa dirección (o ese nombre) sin SSH, se le añade;
    /// si ya tiene SSH, se omite; si no, es nuevo.
    public static func make(_ hosts: [ImportedHost], existing: [Server]) -> [ImportPlanItem] {
        func norm(_ h: String) -> String { Server.normalizeHost(h).lowercased() }
        var used: Set<UUID> = []
        return hosts.compactMap { h in
            let match = existing.first { norm($0.host) == norm(h.hostName) }
                ?? existing.first { $0.name.lowercased() == h.alias.lowercased() }
            guard let match else { return ImportPlanItem(host: h, action: .new) }
            guard match.ssh == nil, used.insert(match.id).inserted else { return nil }
            return ImportPlanItem(host: h, action: .addSSH(to: match.id))
        }
    }
}
