import AppKit
import SentryboxCore
import SwiftUI
import Testing
@testable import Sentrybox

@MainActor @Suite struct CodeTextViewTests {
    func make(_ text: String) -> (NSTextView, CodeTextView.Coordinator) {
        let view = CodeTextView(text: .constant(text), language: .python, indent: .spaces(4))
        let c = view.makeCoordinator()
        let tv = NSTextView()
        tv.string = text
        tv.textStorage?.delegate = c
        c.textView = tv
        c.highlightAll()
        return (tv, c)
    }

    func color(_ tv: NSTextView, at i: Int) -> NSColor? {
        tv.textStorage?.attribute(.foregroundColor, at: i, effectiveRange: nil) as? NSColor
    }

    @Test func incrementalLinesMatchFullRecount() {
        let (tv, c) = make("a = 1\nb = \"x\"\n\nc = 2")
        var rng = SystemRandomNumberGenerator()
        let pieces = ["\n", "x", "\n\n", "", "y\nz", "\"\"\"", "#"]
        for _ in 0..<300 {
            let s = tv.string as NSString
            let loc = Int.random(in: 0...s.length, using: &rng)
            let len = Int.random(in: 0...min(3, s.length - loc), using: &rng)
            tv.textStorage?.replaceCharacters(in: NSRange(location: loc, length: len), with: pieces.randomElement(using: &rng)!)
            let full = [0] + CodeTextView.Coordinator.starts(in: tv.string as NSString, from: 0, to: (tv.string as NSString).length)
            #expect(c.lineStarts == full)
        }
    }

    @Test func multilineStringColorsFollowingLines() {
        let (tv, _) = make("x = 1\ny = 2")
        let comment = color(tv, at: 6)
        // Abrir una cadena triple en la primera línea colorea también la segunda.
        tv.textStorage?.replaceCharacters(in: NSRange(location: 0, length: 0), with: "\"\"\"")
        #expect(color(tv, at: 9) == TokenKind.string.color)
        #expect(color(tv, at: 9) != comment)
        // Cerrarla devuelve la segunda línea a su color.
        tv.textStorage?.replaceCharacters(in: NSRange(location: 0, length: 3), with: "")
        #expect(color(tv, at: 6) != TokenKind.string.color)
    }
}
