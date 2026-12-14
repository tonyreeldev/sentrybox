import Foundation

/// Versión «1.0.4» (acepta «v1.0.4»). Se comparan los números, no el texto (1.0.10 > 1.0.9).
public struct AppVersion: Comparable, Hashable, Sendable, CustomStringConvertible {
    public let parts: [Int]

    public init?(_ text: String) {
        var t = text.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("v") || t.hasPrefix("V") { t.removeFirst() }
        let parts = t.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        guard !parts.isEmpty, parts.count <= 4, parts.allSatisfy({ ($0 ?? -1) >= 0 }) else { return nil }
        self.parts = parts.map { $0! }
    }

    public static func < (a: AppVersion, b: AppVersion) -> Bool {
        let n = max(a.parts.count, b.parts.count)
        for i in 0..<n {
            let x = i < a.parts.count ? a.parts[i] : 0, y = i < b.parts.count ? b.parts[i] : 0
            if x != y { return x < y }
        }
        return false
    }

    public static func == (a: AppVersion, b: AppVersion) -> Bool { !(a < b) && !(b < a) }
    public func hash(into h: inout Hasher) {
        var p = parts
        while p.last == 0 { p.removeLast() }
        h.combine(p)
    }

    public var description: String { parts.map(String.init).joined(separator: ".") }
}

/// La última versión publicada, según la API de releases de GitHub.
public struct ReleaseInfo: Equatable, Sendable {
    public let version: AppVersion
    public let assetURL: URL
    public let notes: String
    public let pageURL: URL?

    public init(version: AppVersion, assetURL: URL, notes: String, pageURL: URL?) {
        self.version = version
        self.assetURL = assetURL
        self.notes = notes
        self.pageURL = pageURL
    }
}

public enum UpdateFeed {
    /// Canal: las releases del repositorio público.
    public static let defaultURL = URL(string: "https://api.github.com/repos/tonyreeldev/sentrybox/releases/latest")!
    /// Nombre del archivo que se descarga de cada release.
    public static let assetName = "SentryBox.zip"

    /// Lee `releases/latest`. nil si es borrador o preliminar, si el tag no es una versión o si falta el zip.
    public static func parse(_ data: Data) -> ReleaseInfo? {
        struct Asset: Decodable { let name: String; let browser_download_url: String }
        struct Release: Decodable {
            let tag_name: String
            let draft: Bool?
            let prerelease: Bool?
            let body: String?
            let html_url: String?
            let assets: [Asset]
        }
        guard let r = try? JSONDecoder().decode(Release.self, from: data),
              r.draft != true, r.prerelease != true,
              let version = AppVersion(r.tag_name),
              let asset = r.assets.first(where: { $0.name == assetName }),
              let url = URL(string: asset.browser_download_url),
              ["https", "file"].contains(url.scheme ?? "")
        else { return nil }
        return ReleaseInfo(version: version, assetURL: url, notes: r.body ?? "", pageURL: r.html_url.flatMap(URL.init(string:)))
    }

    /// ¿Hay que actualizar? Solo si la publicada es mayor que la que corre.
    public static func isNewer(_ release: ReleaseInfo, than current: AppVersion) -> Bool {
        release.version > current
    }
}

/// Script que, al cerrar la app, cambia la versión instalada por la descargada.
public enum UpdateInstallScript {
    /// Espera a que termine el proceso `pid` (hasta 2 min), copia la nueva junto a la instalada, intercambia
    /// las dos con renombres (si algo falla, deja la anterior), quita la cuarentena y borra la vieja.
    /// Con `relaunch`, abre la nueva al terminar.
    public static func make(pid: Int32, staged: String, target: String, relaunch: Bool) -> String {
        let q = { (s: String) in "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
        return """
        #!/bin/bash
        # Instalador de actualizaciones de SentryBox (se borra solo).
        PID=\(pid)
        STAGED=\(q(staged))
        TARGET=\(q(target))
        NEW="$TARGET.nueva"
        OLD="$TARGET.anterior"
        for _ in $(seq 1 240); do kill -0 "$PID" 2>/dev/null || break; sleep 0.5; done
        kill -0 "$PID" 2>/dev/null && exit 1
        rm -rf "$NEW" "$OLD"
        /usr/bin/ditto "$STAGED" "$NEW" || { rm -rf "$NEW"; exit 1; }
        /usr/bin/xattr -dr com.apple.quarantine "$NEW" 2>/dev/null
        mv "$TARGET" "$OLD" || { rm -rf "$NEW"; exit 1; }
        if ! mv "$NEW" "$TARGET"; then mv "$OLD" "$TARGET"; rm -rf "$NEW"; exit 1; fi
        rm -rf "$OLD" "$STAGED"
        \(relaunch ? "/usr/bin/open \"$TARGET\"" : ":")
        rm -f "$0"
        """
    }
}
