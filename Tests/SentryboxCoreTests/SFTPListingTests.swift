import Foundation
import Testing
@testable import SentryboxCore

@Suite struct SFTPListingTests {
    /// 10 dic 2026 12:00 (hora local).
    let now: Date = {
        var c = DateComponents(); c.year = 2026; c.month = 12; c.day = 10; c.hour = 12
        return Calendar.current.date(from: c)!
    }()

    func year(_ d: Date?) -> Int? { d.map { Calendar.current.component(.year, from: $0) } }

    @Test func parsesLinuxListing() {
        let out = """
        sftp> cd "/home/deployer"
        sftp> ls -la
        drwxr-xr-x    2 deployer deployer     4096 Dec  8 07:42 data
        -rw-------    1 deployer deployer      812 Dec  5 19:12 .env
        """
        let e = SFTPListing.parse(out, now: now)
        #expect(e.count == 2)
        #expect(e[0].name == "data" && e[0].isDirectory && e[0].size == 4096)
        #expect(e[1].name == ".env" && !e[1].isDirectory && e[1].size == 812 && e[1].permissions == "-rw-------")
        #expect(year(e[1].modified) == 2026)
    }

    @Test func parsesLocalServerListing() {
        let out = """
        drwxr-xr-x    ? tonyreel wheel         128 Dec  8 18:52 .
        drwx------    ? tonyreel wheel         736 Dec  8 18:52 ..
        drwxr-xr-x    ? tonyreel wheel          96 Dec  8 18:52 con espacio ñ
        lrwxr-xr-x    ? tonyreel wheel          14 Dec  8 18:52 enlace
        """
        let e = SFTPListing.parse(out, now: now)
        #expect(e.map(\.name) == ["con espacio ñ", "enlace"])
        #expect(e[0].isDirectory && !e[0].isSymlink)
        #expect(e[1].isSymlink && !e[1].isDirectory)
    }

    @Test func parsesWindowsOpenSSHListing() {
        let out = """
        -rw-r--r--   1 ci  ci   4915 Dec  8 07:40 docker-compose.yml
        drwxr-xr-x   1 ci  ci      0 Dec  8  2025 builds
        """
        let e = SFTPListing.parse(out, now: now)
        #expect(e.map(\.name) == ["docker-compose.yml", "builds"])
        #expect(year(e[1].modified) == 2025)
    }

    @Test func futureDateMeansLastYear() {
        let e = SFTPListing.parse("-rw-r--r-- 1 u g 1 Dec 20 10:00 x", now: now)
        #expect(year(e[0].modified) == 2025)
    }

    @Test func stripsSymlinkTarget() {
        let e = SFTPListing.parse("lrwxrwxrwx 1 u g 7 Dec  8 07:42 actual -> v2.1", now: now)
        #expect(e.first?.name == "actual" && e.first?.isSymlink == true)
    }

    @Test func keepsInternalSpaces() {
        let e = SFTPListing.parse("-rw-r--r-- 1 u g 1 Dec  8 07:42 a  dos   espacios ", now: now)
        #expect(e.first?.name == "a  dos   espacios ")
    }

    @Test func skipsEchoAndDots() {
        let e = SFTPListing.parse("sftp> ls -la\ndrwxr-xr-x 2 u g 4096 Dec  8 07:42 .\ndrwxr-xr-x 2 u g 4096 Dec  8 07:42 ..", now: now)
        #expect(e.isEmpty)
    }

    @Test func permissionsOctal() {
        #expect(Permissions.octal("-rw-------") == 0o600)
        #expect(Permissions.octal("-rwxr-xr-x") == 0o755)
        #expect(Permissions.octal("drwxr-x---") == 0o750)
        #expect(Permissions.string(mode: 0o640, kind: "-") == "-rw-r-----")
    }

    @Test func foldersFirstCaseInsensitive() {
        func f(_ n: String, dir: Bool) -> RemoteEntry {
            RemoteEntry(name: n, isDirectory: dir, isSymlink: false, size: 0, permissions: "", modified: nil)
        }
        let sorted = EntrySort.sorted([f("b.txt", dir: false), f("A", dir: true), f("a.txt", dir: false), f("Z", dir: true)])
        #expect(sorted.map(\.name) == ["A", "Z", "a.txt", "b.txt"])
        let bySize = EntrySort.sorted([f("x", dir: false), f("D", dir: true)], by: .size, ascending: false)
        #expect(bySize.first?.name == "D")
    }

    @Test func parsesLargeListingQuickly() {
        let lines = (0..<5000).map { "-rw-r--r--    1 u g \($0) Dec  8 07:42 archivo \($0).txt" }.joined(separator: "\n")
        let t0 = ContinuousClock.now
        let e = SFTPListing.parse(lines, now: now)
        #expect(e.count == 5000)
        #expect(ContinuousClock.now - t0 < .seconds(1))
    }
}
