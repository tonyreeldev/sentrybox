import Testing
@testable import SentryboxCore

@Suite struct LineDiffTests {
    @Test func changedLine() {
        #expect(LineDiff.diff("a\nb\nc", "a\nx\nc") == [.same("a"), .removed("b"), .added("x"), .same("c")])
    }
    @Test func equalTexts() {
        #expect(LineDiff.diff("a\nb", "a\nb") == [.same("a"), .same("b")])
    }
    @Test func fromEmpty() {
        #expect(LineDiff.diff("", "a") == [.added("a")])
        #expect(LineDiff.diff("a", "") == [.removed("a")])
    }
    @Test func changedCount() {
        #expect(LineDiff.changedLines("a\nb\nc", "a\nx\nc\nd") == 2)
    }
    @Test func largeFilesStayFast() {
        let old = (0..<30_000).map { "l\($0)" }.joined(separator: "\n")
        let new = old.replacingOccurrences(of: "l15000\n", with: "cambio\n")
        let t0 = ContinuousClock.now
        let d = LineDiff.diff(old, new)
        #expect(d.filter { if case .same = $0 { false } else { true } }.count == 2)
        #expect(ContinuousClock.now - t0 < .seconds(2))
    }
}
