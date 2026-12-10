import Foundation

public enum ServerStoreError: Error, LocalizedError {
    case loadFailed
    public var errorDescription: String? {
        "La lista de servidores no se pudo leer; no se guarda nada para no sobrescribirla. Revisa servers.json y reinicia SentryBox."
    }
}

public final class ServerStore: @unchecked Sendable {
    public static let ungroupedLabel = "Sin grupo"

    public let fileURL: URL
    /// Si la última lectura falló, guardar está bloqueado (se perdería el archivo original).
    private var loadFailed = false

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    public static var defaultURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Sentrybox/servers.json")
    }

    /// Lee los servidores. Archivo inexistente → []. Archivo ilegible → se aparta como
    /// `servers.json.corrupt-<timestamp>` (nunca se sobrescribe) y se devuelve [].
    public func load() throws -> [Server] {
        loadFailed = false
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return [] }
        let data: Data
        do { data = try Data(contentsOf: fileURL) } catch { loadFailed = true; throw error }
        do {
            return try JSONDecoder().decode([Server].self, from: data)
        } catch {
            loadFailed = true
            let stamp = ISO8601DateFormatter().string(from: Date())
                .replacingOccurrences(of: ":", with: "-")
            let aside = fileURL.deletingLastPathComponent()
                .appendingPathComponent("\(fileURL.lastPathComponent).corrupt-\(stamp)")
            try FileManager.default.moveItem(at: fileURL, to: aside)
            loadFailed = false   // el original quedó a salvo
            return []
        }
    }

    public func save(_ servers: [Server]) throws {
        guard !loadFailed else { throw ServerStoreError.loadFailed }
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(servers).write(to: fileURL, options: .atomic)
    }

    /// Grupos en orden alfabético con "Sin grupo" al final; servidores por nombre natural.
    public static func grouped(_ servers: [Server]) -> [(group: String, servers: [Server])] {
        let byGroup = Dictionary(grouping: servers) { $0.group.trimmingCharacters(in: .whitespaces) }
        let names = byGroup.keys.filter { !$0.isEmpty }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        var result = names.map { (group: $0, servers: sortByName(byGroup[$0]!)) }
        if let ungrouped = byGroup[""] {
            result.append((group: ungroupedLabel, servers: sortByName(ungrouped)))
        }
        return result
    }

    private static func sortByName(_ servers: [Server]) -> [Server] {
        servers.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}
