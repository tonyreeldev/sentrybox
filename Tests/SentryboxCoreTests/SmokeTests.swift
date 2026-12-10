import Testing
@testable import SentryboxCore

@Test func bundleID() {
    #expect(Sentrybox.bundleID == "dev.tonyreel.sentrybox")
}
