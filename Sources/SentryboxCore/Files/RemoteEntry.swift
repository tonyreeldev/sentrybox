import Foundation

/// Un elemento de una carpeta remota.
public struct RemoteEntry: Equatable, Sendable, Identifiable {
    public let name: String
    public let isDirectory: Bool
    public let isSymlink: Bool
    public let size: Int64
    /// Texto tipo `ls -l`: "-rw-------".
    public let permissions: String
    public let modified: Date?
    public var id: String { name }

    public init(name: String, isDirectory: Bool, isSymlink: Bool, size: Int64, permissions: String, modified: Date?) {
        self.name = name
        self.isDirectory = isDirectory
        self.isSymlink = isSymlink
        self.size = size
        self.permissions = permissions
        self.modified = modified
    }
}

/// Salida de `cd "<dir>"` + `ls -la` en `sftp` (Linux, OpenSSH de Windows y sftp-server local).
public enum SFTPListing {
    static let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]

    public static func parse(_ output: String, now: Date = Date()) -> [RemoteEntry] {
        let calendar = Calendar.current
        let currentYear = calendar.component(.year, from: now)
        var out: [RemoteEntry] = []
        // Por escalares: un nombre que acaba en \r no debe fundirse con la línea siguiente.
        let lines = output.unicodeScalars.split(separator: "\n", omittingEmptySubsequences: true).map { Substring(String($0)) }
        for raw in lines {
            let line = raw.hasSuffix("\r") ? raw.dropLast() : raw
            guard !line.hasPrefix("sftp>"), let first = line.first, "-dlcbps".contains(first) else { continue }
            // 8 campos separados por espacios; el resto (tras un espacio) es el nombre, con sus espacios.
            var fields: [Substring] = []
            var i = line.startIndex
            while fields.count < 8 {
                while i < line.endIndex, line[i] == " " { i = line.index(after: i) }
                guard i < line.endIndex else { break }
                let start = i
                while i < line.endIndex, line[i] != " " { i = line.index(after: i) }
                fields.append(line[start..<i])
            }
            guard fields.count == 8, i < line.endIndex else { continue }
            var name = String(line[line.index(after: i)...])
            let perms = String(fields[0])
            let isLink = perms.first == "l"
            if isLink, let arrow = name.range(of: " -> ") { name = String(name[..<arrow.lowerBound]) }
            guard name != ".", name != "..", !name.isEmpty else { continue }
            out.append(RemoteEntry(name: name, isDirectory: perms.first == "d", isSymlink: isLink,
                                   size: Int64(fields[4]) ?? 0, permissions: perms,
                                   modified: date(month: fields[5], day: fields[6], timeOrYear: fields[7],
                                                  currentYear: currentYear, now: now, calendar: calendar)))
        }
        return out
    }

    static func date(month: Substring, day: Substring, timeOrYear: Substring, currentYear: Int,
                     now: Date, calendar: Calendar) -> Date? {
        guard let m = months.firstIndex(of: String(month)), let d = Int(day) else { return nil }
        var c = DateComponents()
        c.month = m + 1
        c.day = d
        if timeOrYear.contains(":") {
            let hm = timeOrYear.split(separator: ":")
            guard hm.count == 2, let h = Int(hm[0]), let mi = Int(hm[1]) else { return nil }
            c.hour = h; c.minute = mi; c.year = currentYear
            // Sin año: es de los últimos 6 meses; si quedaría en el futuro, es del año anterior.
            if let date = calendar.date(from: c), date > now.addingTimeInterval(86_400) { c.year = currentYear - 1 }
        } else {
            guard let y = Int(timeOrYear) else { return nil }
            c.year = y
        }
        return calendar.date(from: c)
    }
}

public enum Permissions {
    /// "-rw-------" → 0o600 (ignora setuid/sticky).
    public static func octal(_ s: String) -> Int {
        let chars = Array(s.dropFirst().prefix(9))
        guard chars.count == 9 else { return 0 }
        var mode = 0
        for (i, c) in chars.enumerated() where c != "-" && c != "S" && c != "T" {
            mode |= 1 << (8 - i)
        }
        return mode
    }

    public static func string(mode: Int, kind: Character) -> String {
        let letters: [Character] = ["r", "w", "x"]
        return String(kind) + String((0..<9).map { mode & (1 << (8 - $0)) != 0 ? letters[$0 % 3] : "-" })
    }
}

public enum EntrySort {
    public enum Key: Sendable { case name, size, modified }

    /// Carpetas primero siempre; dentro, por la clave elegida (nombre como el Finder).
    public static func sorted(_ entries: [RemoteEntry], by key: Key = .name, ascending: Bool = true) -> [RemoteEntry] {
        entries.sorted { a, b in
            if a.isDirectory != b.isDirectory { return a.isDirectory }
            let byName = a.name.localizedStandardCompare(b.name)
            let order: ComparisonResult
            switch key {
            case .name: order = byName
            case .size: order = a.size == b.size ? byName : (a.size < b.size ? .orderedAscending : .orderedDescending)
            case .modified:
                let x = a.modified ?? .distantPast, y = b.modified ?? .distantPast
                order = x == y ? byName : (x < y ? .orderedAscending : .orderedDescending)
            }
            return ascending ? order == .orderedAscending : order == .orderedDescending
        }
    }
}
