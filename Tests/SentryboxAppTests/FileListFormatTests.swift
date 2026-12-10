import Foundation
import Testing
@testable import Sentrybox

@Suite struct FileListFormatTests {
    var cal: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "America/Guayaquil")!; return c }
    func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ min: Int) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    @Test func modifiedLabel() {
        let now = date(2026, 12, 10, 15, 0)
        #expect(FileListFormat.modified(date(2026, 12, 10, 7, 15), now: now, calendar: cal) == "Hoy 07:15")
        #expect(FileListFormat.modified(date(2026, 12, 9, 22, 5), now: now, calendar: cal) == "Ayer 22:05")
        #expect(FileListFormat.modified(date(2026, 12, 5, 19, 12), now: now, calendar: cal) == "5 dic 19:12")
        #expect(FileListFormat.modified(date(2025, 3, 1, 8, 0), now: now, calendar: cal) == "1 mar 2025")
        #expect(FileListFormat.modified(nil, now: now, calendar: cal) == "—")
    }

    @Test func sizeLabel() {
        #expect(FileListFormat.size(RemoteEntryStub.folder) == "—")
        #expect(FileListFormat.size(RemoteEntryStub.file(0)) == "0 B")
    }
}

import SentryboxCore
enum RemoteEntryStub {
    static let folder = RemoteEntry(name: "d", isDirectory: true, isSymlink: false, size: 4096, permissions: "drwxr-xr-x", modified: nil)
    static func file(_ n: Int64) -> RemoteEntry {
        RemoteEntry(name: "f", isDirectory: false, isSymlink: false, size: n, permissions: "-rw-r--r--", modified: nil)
    }
}
