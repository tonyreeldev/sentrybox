import Testing
@testable import SentryboxVNC

@Suite struct KeyMapperTests {
    @Test func keysyms() {
        #expect(Keysym.forCharacter("ñ") == 0xF1)
        #expect(Keysym.forCharacter("a") == 0x61)
        #expect(Keysym.forCharacter("€") == 0x0100_20AC)
        #expect(Keysym.forSpecial(keyCode: 36) == 0xFF0D)
        #expect(Keysym.forSpecial(keyCode: 51) == 0xFF08)
        #expect(Keysym.forSpecial(keyCode: 117) == 0xFFFF)
        #expect(Keysym.forSpecial(keyCode: 123) == 0xFF51)
        #expect(Keysym.forSpecial(keyCode: 126) == 0xFF52)
        #expect(Keysym.forSpecial(keyCode: 122) == 0xFFBE)   // F1
        #expect(Keysym.forSpecial(keyCode: 0) == nil)        // «a» no es especial
    }

    @Test func commandMapping() {
        #expect(CommandMapping.action(forCommandKey: "c") == .ctrl("c"))
        #expect(CommandMapping.action(forCommandKey: "v") == .pasteThenCtrlV)
        #expect(CommandMapping.action(forCommandKey: "w") == .keepLocal)
        #expect(CommandMapping.action(forCommandKey: ",") == .keepLocal)
        #expect(CommandMapping.action(forCommandKey: "h") == .drop)
    }

    @Test func releaseAllAfterFocusLoss() {
        let keys = PressedKeys()
        keys.down(0xFFE3)
        keys.down(0x61)
        #expect(keys.releaseAll() == [0x61, 0xFFE3])
        #expect(keys.releaseAll().isEmpty)
        keys.down(0x61); keys.up(0x61)
        #expect(keys.releaseAll().isEmpty)
    }

    @Test func ctrlAltDelSequence() {
        #expect(KeySequences.ctrlAltDel.map { "\(String($0.keysym, radix: 16)):\($0.down)" }
                == ["ffe3:true", "ffe9:true", "ffff:true", "ffff:false", "ffe9:false", "ffe3:false"])
    }
}
