import Foundation

/// Tipo de archivo para el ícono y el color del explorador (spec 6.4).
public enum FileKind: Equatable, Sendable {
    case folder, config, code, data, document, archive, image, backup, other

    static let configExt: Set = ["env", "yml", "yaml", "toml", "ini", "conf", "cfg", "properties"]
    static let codeExt: Set = ["sh", "bash", "zsh", "py", "js", "ts", "mjs", "cjs", "jsx", "tsx", "php", "rb", "go",
                               "ps1", "psm1", "cs", "java", "kt", "swift", "rs", "c", "h", "cpp", "lua", "pl"]
    static let dataExt: Set = ["json", "xml", "csv", "sql", "db", "sqlite", "sqlite3", "tsv", "parquet"]
    static let documentExt: Set = ["md", "markdown", "txt", "log", "rst", "pdf", "doc", "docx"]
    static let archiveExt: Set = ["zip", "tar", "gz", "tgz", "7z", "rar", "bz2", "xz", "zst"]
    static let imageExt: Set = ["png", "jpg", "jpeg", "gif", "svg", "webp", "ico", "bmp", "tiff"]

    public static func isBackup(_ name: String) -> Bool {
        name.range(of: #"\.bak(\.\d+)?$"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    public static func of(name: String, isDirectory: Bool) -> FileKind {
        if isDirectory { return .folder }
        if isBackup(name) { return .backup }
        let lower = name.lowercased()
        if lower.hasPrefix(".env") || lower.hasPrefix("docker-compose") || lower.hasPrefix("dockerfile")
            || lower == "nginx.conf" { return .config }
        if lower.hasPrefix("readme") || lower.hasPrefix("license") || lower.hasPrefix("changelog") { return .document }
        let ext = (lower as NSString).pathExtension
        if configExt.contains(ext) { return .config }
        if codeExt.contains(ext) { return .code }
        if dataExt.contains(ext) { return .data }
        if documentExt.contains(ext) { return .document }
        if archiveExt.contains(ext) { return .archive }
        if imageExt.contains(ext) { return .image }
        return .other
    }

    /// SF Symbol.
    public var symbol: String {
        switch self {
        case .folder: "folder.fill"
        case .config: "gearshape"
        case .code: "chevron.left.forwardslash.chevron.right"
        case .data: "tablecells"
        case .document: "doc.text"
        case .archive: "archivebox"
        case .image: "photo"
        case .backup: "clock.arrow.circlepath"
        case .other: "doc"
        }
    }
}
