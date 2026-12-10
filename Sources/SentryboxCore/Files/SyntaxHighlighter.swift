import Foundation

public enum SyntaxLanguage: String, CaseIterable, Sendable {
    case yaml, dotenv, json, shell, dockerfile, ini, markdown, javascript, python, sql, xml, powershell, plain

    public static func detect(fileName: String) -> SyntaxLanguage {
        let lower = fileName.lowercased()
        if FileKind.isBackup(lower) { return .plain }
        if lower.hasPrefix(".env") { return .dotenv }
        if lower.hasPrefix("dockerfile") || lower.hasSuffix(".dockerfile") { return .dockerfile }
        switch (lower as NSString).pathExtension {
        case "yml", "yaml": return .yaml
        case "json": return .json
        case "sh", "bash", "zsh", "profile", "bashrc": return .shell
        case "conf", "ini", "toml", "cfg", "properties": return .ini
        case "md", "markdown": return .markdown
        case "js", "ts", "mjs", "cjs", "jsx", "tsx": return .javascript
        case "py": return .python
        case "sql": return .sql
        case "xml", "html", "htm", "svg", "plist": return .xml
        case "ps1", "psm1": return .powershell
        case "env": return .dotenv
        default: return lower == ".bashrc" || lower == ".profile" ? .shell : .plain
        }
    }

    public var displayName: String {
        switch self {
        case .yaml: "YAML"
        case .dotenv: "dotenv"
        case .json: "JSON"
        case .shell: "Shell"
        case .dockerfile: "Dockerfile"
        case .ini: "Configuración"
        case .markdown: "Markdown"
        case .javascript: "JavaScript"
        case .python: "Python"
        case .sql: "SQL"
        case .xml: "XML/HTML"
        case .powershell: "PowerShell"
        case .plain: "Texto"
        }
    }
}

public enum TokenKind: Sendable { case key, string, number, comment, keyword, variable }

public struct Token: Equatable, Sendable {
    /// UTF-16, relativo a la línea.
    public let range: NSRange
    public let kind: TokenKind

    public init(range: NSRange, kind: TokenKind) {
        self.range = range
        self.kind = kind
    }
}

/// Lo que una línea deja abierto para la siguiente.
public enum LineState: Equatable, Sendable {
    case normal, inBlockComment, inMultilineString(String)
}

/// Coloreador por reglas: una expresión regular por lenguaje con una alternativa por regla;
/// en cada posición gana la regla que empieza antes (y, a igualdad, la primera de la lista).
/// Solo devuelve rangos: nunca toca el texto.
public enum SyntaxHighlighter {
    struct Rule {
        let pattern: String
        let kind: TokenKind
        /// Si la regla deja algo abierto al final de la línea.
        let opens: LineState?
        init(_ pattern: String, _ kind: TokenKind, opens: LineState? = nil) {
            self.pattern = pattern
            self.kind = kind
            self.opens = opens
        }
    }

    struct Grammar {
        let regex: NSRegularExpression
        let rules: [Rule]
        let blockEnd: String?
    }

    static let dq = #""(?:[^"\\]|\\.)*""#
    static let sq = #"'(?:[^'\\]|\\.)*'"#
    static let number = #"(?<![\w.])-?\d+(?:\.\d+)?(?![\w.])"#
    static func words(_ w: String, caseInsensitive: Bool = false) -> String {
        caseInsensitive ? #"(?i:\b(?:"# + w + #")\b)"# : #"\b(?:"# + w + #")\b"#
    }

    static func rules(_ lang: SyntaxLanguage) -> (rules: [Rule], blockEnd: String?) {
        switch lang {
        case .yaml:
            return ([Rule(#"(?<!\S)#.*$"#, .comment), Rule(dq, .string), Rule(sq, .string),
                     Rule(#"\$\{[^}]*\}"#, .variable),
                     Rule(#"[A-Za-z0-9_.\-/]+(?=\s*:(?:\s|$))"#, .key),
                     Rule(words("true|false|null|yes|no|on|off"), .number), Rule(number, .number)], nil)
        case .dotenv:
            return ([Rule(#"^\s*#.*$"#, .comment), Rule(#"^\s*export\b"#, .keyword),
                     Rule(#"[A-Za-z_][A-Za-z0-9_.]*(?==)"#, .key), Rule(dq, .string), Rule(sq, .string),
                     Rule(#"\$\{[^}]*\}|\$[A-Za-z_]\w*"#, .variable), Rule(number, .number)], nil)
        case .json:
            return ([Rule(dq + #"(?=\s*:)"#, .key), Rule(dq, .string),
                     Rule(words("true|false|null"), .number), Rule(number, .number)], nil)
        case .shell:
            return ([Rule(#"(?<![\w$])#.*$"#, .comment), Rule(dq, .string), Rule(sq, .string),
                     Rule(#"\$\{[^}]*\}|\$\w+|\$[@#?$!*\-]"#, .variable),
                     Rule(words("if|then|else|elif|fi|for|while|until|do|done|case|esac|in|function|return|export|local|echo|exit|set|source"), .keyword),
                     Rule(number, .number)], nil)
        case .dockerfile:
            return ([Rule(#"^\s*#.*$"#, .comment),
                     Rule(words("FROM|RUN|CMD|LABEL|EXPOSE|ENV|ADD|COPY|ENTRYPOINT|VOLUME|USER|WORKDIR|ARG|ONBUILD|STOPSIGNAL|HEALTHCHECK|SHELL|AS"), .keyword),
                     Rule(dq, .string), Rule(sq, .string), Rule(#"\$\{[^}]*\}|\$\w+"#, .variable), Rule(number, .number)], nil)
        case .ini:
            return ([Rule(#"^\s*[#;].*$|(?<=\s)#.*$"#, .comment), Rule(#"^\s*\[[^\]]*\]"#, .keyword),
                     Rule(dq, .string), Rule(sq, .string), Rule(#"\$\{[^}]*\}|\$\w+"#, .variable),
                     Rule(#"^\s*[\w.\-]+"#, .key), Rule(number, .number)], nil)
        case .markdown:
            return ([Rule(#"^#{1,6}\s.*$"#, .keyword), Rule(#"`[^`]*`"#, .string),
                     Rule(#"\*\*[^*]+\*\*"#, .key), Rule(#"\[[^\]]*\]\([^)]*\)"#, .variable)], nil)
        case .javascript:
            return ([Rule(#"/\*.*?\*/"#, .comment), Rule(#"/\*.*$"#, .comment, opens: .inBlockComment),
                     Rule(#"//.*$"#, .comment),
                     Rule(#"`(?:[^`\\]|\\.)*`"#, .string), Rule(#"`(?:[^`\\]|\\.)*$"#, .string, opens: .inMultilineString("`")),
                     Rule(dq, .string), Rule(sq, .string),
                     Rule(words("const|let|var|function|return|if|else|for|while|class|import|from|export|new|await|async|try|catch|throw|true|false|null|undefined|this|switch|case|break|default|of|in|typeof|interface|type"), .keyword),
                     Rule(number, .number)], "*/")
        case .python:
            return ([Rule(#"#.*$"#, .comment),
                     Rule(#""""(?:(?!""").)*""""#, .string), Rule(#""""(?:(?!""").)*$"#, .string, opens: .inMultilineString("\"\"\"")),
                     Rule(#"'''(?:(?!''').)*'''"#, .string), Rule(#"'''(?:(?!''').)*$"#, .string, opens: .inMultilineString("'''")),
                     Rule(dq, .string), Rule(sq, .string),
                     Rule(words("def|class|return|if|elif|else|for|while|in|import|from|as|with|try|except|finally|raise|None|True|False|and|or|not|lambda|pass|break|continue|yield|async|await|is|global"), .keyword),
                     Rule(number, .number)], nil)
        case .sql:
            return ([Rule(#"--.*$"#, .comment), Rule(#"/\*.*?\*/"#, .comment), Rule(#"/\*.*$"#, .comment, opens: .inBlockComment),
                     Rule(sq, .string), Rule(dq, .key),
                     Rule(words("select|from|where|insert|into|values|update|set|delete|create|table|alter|drop|join|left|right|inner|outer|on|and|or|not|null|as|order|by|group|having|limit|primary|key|index|distinct|union|all|exists|in|is|like|between|case|when|then|else|end|begin|commit|rollback", caseInsensitive: true), .keyword),
                     Rule(number, .number)], "*/")
        case .xml:
            return ([Rule(#"<!--.*?-->"#, .comment), Rule(#"<!--.*$"#, .comment, opens: .inBlockComment),
                     Rule(#"(?<=</|<)[\w:.\-]+"#, .key), Rule(#"[\w:.\-]+(?==)"#, .variable),
                     Rule(dq, .string), Rule(sq, .string)], "-->")
        case .powershell:
            return ([Rule(#"<#.*?#>"#, .comment), Rule(#"<#.*$"#, .comment, opens: .inBlockComment), Rule(#"#.*$"#, .comment),
                     Rule(dq, .string), Rule(sq, .string), Rule(#"\$[\w:]+"#, .variable),
                     Rule(words("function|param|if|else|elseif|foreach|for|while|return|try|catch|finally|switch|begin|process|end", caseInsensitive: true), .keyword),
                     Rule(#"\b[A-Z][a-z]+-[A-Z]\w+\b"#, .key), Rule(number, .number)], "#>")
        case .plain:
            return ([], nil)
        }
    }

    static let grammars: [SyntaxLanguage: Grammar] = {
        var out: [SyntaxLanguage: Grammar] = [:]
        for lang in SyntaxLanguage.allCases where lang != .plain {
            let (rules, end) = rules(lang)
            let pattern = rules.map { "(" + $0.pattern + ")" }.joined(separator: "|")
            // Las reglas no usan grupos que capturen: el grupo i+1 es la regla i.
            out[lang] = Grammar(regex: try! NSRegularExpression(pattern: pattern), rules: rules, blockEnd: end)
        }
        return out
    }()

    public static func tokens(line: String, language: SyntaxLanguage, state: LineState) -> (tokens: [Token], next: LineState) {
        guard let g = grammars[language] else { return ([], .normal) }
        let ns = line as NSString
        let length = ns.length
        var tokens: [Token] = []
        var start = 0
        // Lo que venía abierto de la línea anterior.
        switch state {
        case .normal: break
        case .inBlockComment, .inMultilineString:
            let (closer, kind): (String, TokenKind) = {
                if case .inMultilineString(let d) = state { return (d, .string) }
                return (g.blockEnd ?? "", .comment)
            }()
            let r = closer.isEmpty ? NSRange(location: NSNotFound, length: 0) : ns.range(of: closer)
            if r.location == NSNotFound {
                return (length > 0 ? [Token(range: NSRange(location: 0, length: length), kind: kind)] : [], state)
            }
            start = NSMaxRange(r)
            tokens.append(Token(range: NSRange(location: 0, length: start), kind: kind))
        }
        var next = LineState.normal
        for m in g.regex.matches(in: line, range: NSRange(location: start, length: length - start)) where m.range.length > 0 {
            guard let i = (0..<g.rules.count).first(where: { m.range(at: $0 + 1).location != NSNotFound }) else { continue }
            tokens.append(Token(range: m.range, kind: g.rules[i].kind))
            if let opens = g.rules[i].opens { next = opens }
        }
        return (tokens, next)
    }
}
