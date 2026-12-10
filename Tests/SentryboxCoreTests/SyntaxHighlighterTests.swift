import Foundation
import Testing
@testable import SentryboxCore

@Suite struct SyntaxHighlighterTests {
    func kinds(_ line: String, _ lang: SyntaxLanguage, state: LineState = .normal) -> [(String, TokenKind)] {
        SyntaxHighlighter.tokens(line: line, language: lang, state: state).tokens.map {
            ((line as NSString).substring(with: $0.range), $0.kind)
        }
    }
    func has(_ t: [(String, TokenKind)], _ s: String, _ k: TokenKind) -> Bool { t.contains { $0.0 == s && $0.1 == k } }

    @Test func yaml() {
        let t = kinds("  image: \"redis:7.4\" # cache", .yaml)
        #expect(has(t, "image", .key)); #expect(has(t, "\"redis:7.4\"", .string)); #expect(has(t, "# cache", .comment))
        #expect(has(kinds("  - 8080", .yaml), "8080", .number))
    }

    @Test func dotenv() {
        let t = kinds("N8N_PORT=5678", .dotenv)
        #expect(has(t, "N8N_PORT", .key)); #expect(has(t, "5678", .number))
        #expect(has(kinds("URL=${HOST}/x", .dotenv), "${HOST}", .variable))
        #expect(has(kinds("# nota", .dotenv), "# nota", .comment))
        #expect(has(kinds("export A='x y'", .dotenv), "'x y'", .string))
    }

    @Test func json() {
        let t = kinds("{\"a\": true, \"n\": 3, \"s\": \"v\"}", .json)
        #expect(has(t, "\"a\"", .key)); #expect(has(t, "true", .number)); #expect(has(t, "3", .number)); #expect(has(t, "\"v\"", .string))
    }

    @Test func shell() {
        let t = kinds("if [ -f \"$F\" ]; then echo 'x'; fi", .shell)
        #expect(has(t, "if", .keyword)); #expect(has(t, "then", .keyword)); #expect(has(t, "fi", .keyword))
        #expect(has(t, "'x'", .string)); #expect(t.contains { $0.0.contains("$F") })
    }

    @Test func dockerfile() {
        let t = kinds("FROM node:20 AS build", .dockerfile)
        #expect(has(t, "FROM", .keyword)); #expect(has(t, "AS", .keyword))
    }

    @Test func others() {
        #expect(has(kinds("SELECT id FROM t -- x", .sql), "SELECT", .keyword))
        #expect(has(kinds("SELECT id FROM t -- x", .sql), "-- x", .comment))
        #expect(has(kinds("<server name=\"a\">", .xml), "server", .key))
        #expect(has(kinds("listen 80;", .ini), "listen", .key))
        #expect(has(kinds("[seccion]", .ini), "[seccion]", .keyword))
        #expect(has(kinds("# Título", .markdown), "# Título", .keyword))
        #expect(has(kinds("const a = `x` // c", .javascript), "const", .keyword))
        #expect(has(kinds("def f(): return None", .python), "def", .keyword))
        #expect(has(kinds("$x = Get-Item", .powershell), "$x", .variable))
    }

    @Test func multilineStrings() {
        let first = SyntaxHighlighter.tokens(line: "x = \"\"\"a", language: .python, state: .normal)
        #expect(first.next == .inMultilineString("\"\"\""))
        let second = SyntaxHighlighter.tokens(line: "b\"\"\" + 1", language: .python, state: first.next)
        #expect(second.next == .normal)
        #expect(second.tokens.first == Token(range: NSRange(location: 0, length: 4), kind: .string))
        let c = SyntaxHighlighter.tokens(line: "a /* b", language: .javascript, state: .normal)
        #expect(c.next == .inBlockComment)
        #expect(SyntaxHighlighter.tokens(line: "c */ d", language: .javascript, state: c.next).next == .normal)
    }

    @Test func neverChangesText() {
        let line = "clave: \"ñandú 🦤\" # coment ${VAR} 42 /* x */ <a b=\"c\">"
        for lang in SyntaxLanguage.allCases {
            var state = LineState.normal
            for l in [line, line, "fin"] {
                let r = SyntaxHighlighter.tokens(line: l, language: lang, state: state)
                state = r.next
                let n = l.utf16.count
                var last = 0
                for tok in r.tokens.sorted(by: { $0.range.location < $1.range.location }) {
                    #expect(tok.range.location >= last && NSMaxRange(tok.range) <= n, "\(lang)")
                    last = NSMaxRange(tok.range)
                }
            }
        }
    }

    @Test func plainHasNoTokens() {
        #expect(SyntaxHighlighter.tokens(line: "if x: \"y\" # z", language: .plain, state: .normal).tokens.isEmpty)
    }
}
