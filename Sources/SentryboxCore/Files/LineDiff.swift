import Foundation

/// Diferencias por líneas (LCS), con el prefijo y el sufijo comunes recortados antes.
public enum LineDiff {
    public enum Line: Equatable, Sendable {
        case same(String), added(String), removed(String)
    }

    /// Por encima de esto (celdas de la tabla LCS) se muestra el bloque como quitado + añadido.
    static let maxCells = 25_000_000

    static func lines(_ s: String) -> [Substring] {
        s.isEmpty ? [] : s.split(separator: "\n", omittingEmptySubsequences: false)
    }

    public static func diff(_ old: String, _ new: String) -> [Line] {
        let a = lines(old), b = lines(new)
        var prefix = 0
        while prefix < a.count, prefix < b.count, a[prefix] == b[prefix] { prefix += 1 }
        var suffix = 0
        while suffix < a.count - prefix, suffix < b.count - prefix,
              a[a.count - 1 - suffix] == b[b.count - 1 - suffix] { suffix += 1 }
        let midA = Array(a[prefix..<(a.count - suffix)]), midB = Array(b[prefix..<(b.count - suffix)])
        var out = a[..<prefix].map { Line.same(String($0)) }
        out += middle(midA, midB)
        out += a[(a.count - suffix)...].map { Line.same(String($0)) }
        return out
    }

    static func middle(_ a: [Substring], _ b: [Substring]) -> [Line] {
        let n = a.count, m = b.count
        if n == 0 { return b.map { .added(String($0)) } }
        if m == 0 { return a.map { .removed(String($0)) } }
        guard n * m <= maxCells else { return a.map { .removed(String($0)) } + b.map { .added(String($0)) } }
        // lcs[i][j] = LCS de a[i...] y b[j...]
        var lcs = [Int32](repeating: 0, count: (n + 1) * (m + 1))
        for i in stride(from: n - 1, through: 0, by: -1) {
            for j in stride(from: m - 1, through: 0, by: -1) {
                lcs[i * (m + 1) + j] = a[i] == b[j] ? lcs[(i + 1) * (m + 1) + j + 1] + 1
                    : max(lcs[(i + 1) * (m + 1) + j], lcs[i * (m + 1) + j + 1])
            }
        }
        var out: [Line] = []
        var i = 0, j = 0
        while i < n, j < m {
            if a[i] == b[j] { out.append(.same(String(a[i]))); i += 1; j += 1 }
            else if lcs[(i + 1) * (m + 1) + j] >= lcs[i * (m + 1) + j + 1] { out.append(.removed(String(a[i]))); i += 1 }
            else { out.append(.added(String(b[j]))); j += 1 }
        }
        out += a[i...].map { .removed(String($0)) }
        out += b[j...].map { .added(String($0)) }
        return out
    }

    /// Líneas modificadas, para la barra del editor.
    /// Se llama en cada pulsación: cuenta por multiconjunto de líneas (lineal), sin LCS.
    public static func changedLines(_ old: String, _ new: String) -> Int {
        var counts: [Substring: Int] = [:]
        for l in lines(old) { counts[l, default: 0] += 1 }
        var added = 0
        for l in lines(new) {
            if let c = counts[l], c > 0 { counts[l] = c - 1 } else { added += 1 }
        }
        let removed = counts.values.reduce(0, +)
        return max(added, removed)
    }
}
