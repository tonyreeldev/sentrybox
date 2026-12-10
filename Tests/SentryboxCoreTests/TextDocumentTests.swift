import Foundation
import Testing
@testable import SentryboxCore

@Suite struct TextDocumentTests {
    func doc(_ d: Data, _ name: String = "a.txt") -> TextDocument? {
        if case .text(let t) = TextDocument.decode(d, fileName: name) { return t }
        return nil
    }

    @Test func roundTripIsByteIdentical() throws {
        let cases: [Data] = [
            Data("a\nb\n".utf8), Data("a\r\nb\r\n".utf8), Data("a\nb".utf8),
            Data([0xEF, 0xBB, 0xBF]) + Data("x\n".utf8),
            Data([0x63, 0x61, 0xF1, 0x0A]),
            Data("a\r\nb\nc".utf8), Data(), Data("ñandú 🦤\n".utf8),
        ]
        for c in cases {
            let d = try #require(doc(c), "\(Array(c))")
            #expect(try d.encoded() == c, "\(Array(c))")
        }
    }

    @Test func detectsFormat() throws {
        #expect(doc(Data("a\r\nb\r\n".utf8))?.lineEnding == .crlf)
        #expect(doc(Data("a\nb".utf8))?.lineEnding == .lf)
        #expect(doc(Data("a\r\nb\n".utf8))?.lineEnding == .mixed)
        #expect(doc(Data([0xEF, 0xBB, 0xBF, 0x78]))?.encoding == .utf8BOM)
        #expect(doc(Data([0x63, 0x61, 0xF1]))?.encoding == .latin1)
        #expect(doc(Data("a\n".utf8))?.endsWithNewline == true)
        #expect(doc(Data("a".utf8))?.endsWithNewline == false)
        #expect(doc(Data("a\r\nb\r\n".utf8))?.text == "a\nb\n")
    }

    @Test func editKeepsLineEnding() throws {
        var d = try #require(doc(Data("a\r\nb\r\n".utf8)))
        d.text = "a\nb\nc\n"
        #expect(try d.encoded() == Data("a\r\nb\r\nc\r\n".utf8))
        var l = try #require(doc(Data([0x63, 0x61, 0xF1, 0x0A])))
        l.text = "cañón\n"
        #expect(try l.encoded() == Data([0x63, 0x61, 0xF1, 0xF3, 0x6E, 0x0A]))
    }

    @Test func latin1CannotHoldEmoji() throws {
        var l = try #require(doc(Data([0x63, 0x61, 0xF1, 0x0A])))
        l.text = "🦤"
        #expect(throws: TextDocument.EncodeError.self) { try l.encoded() }
    }

    @Test func detectsBinary() {
        #expect(TextDocument.decode(Data([0x50, 0x4B, 0x03, 0x04, 0x00, 0x01]), fileName: "a.zip") == .binary)
        #expect(TextDocument.decode(Data([0x01, 0x02, 0x03, 0x41]), fileName: "x") == .binary)
    }

    @Test func rejectsTooLarge() {
        #expect(TextDocument.decode(Data(repeating: 0x61, count: TextDocument.maxBytes + 1), fileName: "a") == .tooLarge)
        #expect(doc(Data(repeating: 0x61, count: TextDocument.maxBytes)) != nil)
    }

    @Test func detectsIndent() {
        #expect(doc(Data("a:\n\tb\n\tc\n".utf8))?.indent == .tab)
        #expect(doc(Data("a\n    b\n        c\n".utf8))?.indent == .spaces(4))
        #expect(doc(Data("a:\n  b: 1\n".utf8), "x.yml")?.indent == .spaces(2))
        #expect(doc(Data("services:\n".utf8), "docker-compose.yml")?.indent == .spaces(2))
        #expect(doc(Data("A=1\n".utf8), ".env")?.indent == .spaces(4))
    }

    @Test func label() {
        #expect(doc(Data("a\n".utf8))?.label == "LF · UTF-8")
        #expect(doc(Data("a\r\n".utf8))?.label == "CRLF · UTF-8")
        #expect(doc(Data([0xF1]))?.label == "LF · Latin-1")
    }
}
