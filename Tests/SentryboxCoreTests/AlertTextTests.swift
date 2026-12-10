import Foundation
import Testing
@testable import SentryboxCore

@Suite struct AlertTextTests {
    let now = Date(timeIntervalSince1970: 5_000_000)
    func a(_ k: AlertKind, _ d: String, since: Date? = nil) -> ActiveAlert { ActiveAlert(kind: k, since: since ?? now, detail: d) }
    func hhmm(_ d: Date) -> String { let f = DateFormatter(); f.dateFormat = "HH:mm"; return f.string(from: d) }

    @Test func bodies() {
        #expect(AlertText.title(server: "web") == "web")
        #expect(AlertText.body(.started(.disk, a(.disk, "/data al 94 % (12 GB libres)")), now: now) == "Disco /data al 94 % (12 GB libres)")
        #expect(AlertText.body(.started(.cpu, a(.cpu, "95 %", since: now.addingTimeInterval(-300))), now: now)
                == "CPU por encima del 90 % desde hace 5 min")
        #expect(AlertText.body(.started(.ram, a(.ram, "93 %")), now: now) == "RAM al 93 %")
        let since = now.addingTimeInterval(-180)
        #expect(AlertText.body(.started(.unreachable, a(.unreachable, "", since: since)), now: now) == "No responde desde las \(hhmm(since))")
        #expect(AlertText.body(.resolved(.disk, detail: "/data al 82 %"), now: now) == "Disco /data de nuevo al 82 %")
        #expect(AlertText.body(.resolved(.cpu, detail: "40 %"), now: now) == "CPU de nuevo al 40 %")
        #expect(AlertText.body(.resolved(.unreachable, detail: ""), now: now) == "Vuelve a responder")
    }

    @Test func menuLines() {
        #expect(AlertText.menuLine(a(.disk, "/data al 94 % (12 GB libres)"), now: now) == "disco /data al 94 % (12 GB libres)")
        #expect(AlertText.menuLine(a(.ram, "93 %"), now: now) == "RAM al 93 %")
    }
}
