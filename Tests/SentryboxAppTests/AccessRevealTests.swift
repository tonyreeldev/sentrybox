import Testing
@testable import Sentrybox

@MainActor @Suite struct AccessRevealTests {
    @Test func revealShowsTheSavedPasswordOrAClearMessage() {
        #expect(AccessList.revealText("clave") == "clave")
        #expect(AccessList.revealText(.some(nil)) == "(no hay contraseña guardada)")
        #expect(AccessList.revealText(.some("")) == "(no hay contraseña guardada)")
        #expect(AccessList.revealText(nil) == "(no hay contraseña guardada)")
    }
}
