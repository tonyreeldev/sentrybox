import Foundation
import SentryboxCore
import SwiftUI

extension FileKind {
    var color: Color {
        switch self {
        case .folder: Theme.primary
        case .config: Theme.fileConfig
        case .code: Theme.fileCode
        case .data: Theme.fileData
        case .archive: Theme.fileArchive
        case .image: Theme.fileImage
        case .document, .backup, .other: Theme.onSurfaceVariant
        }
    }
}

/// Textos de las columnas del explorador.
enum FileListFormat {
    static func modified(_ date: Date?, now: Date = Date(), calendar: Calendar = .current) -> String {
        guard let date else { return "—" }
        var cal = calendar
        cal.locale = Locale(identifier: "es_ES")
        let f = DateFormatter()
        f.calendar = cal
        f.timeZone = cal.timeZone
        f.locale = cal.locale
        if cal.isDate(date, inSameDayAs: now) { f.dateFormat = "HH:mm"; return "Hoy " + f.string(from: date) }
        if let y = cal.date(byAdding: .day, value: -1, to: now), cal.isDate(date, inSameDayAs: y) {
            f.dateFormat = "HH:mm"; return "Ayer " + f.string(from: date)
        }
        f.dateFormat = cal.component(.year, from: date) == cal.component(.year, from: now) ? "d MMM HH:mm" : "d MMM yyyy"
        return f.string(from: date).replacingOccurrences(of: ".", with: "")
    }

    static func size(_ e: RemoteEntry) -> String {
        if e.isDirectory { return "—" }
        if e.size == 0 { return "0 B" }
        return ByteCountFormatter.string(fromByteCount: e.size, countStyle: .file)
    }
}
