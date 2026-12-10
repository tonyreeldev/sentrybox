import AppKit
import SentryboxCore
import SwiftUI

enum CodeFont {
    static let size: CGFloat = 13
    static var ns: NSFont {
        NSFont(name: "FiraCode-Regular", size: size) ?? .monospacedSystemFont(ofSize: size, weight: .regular)
    }
    static var swiftUI: Font { Font(ns) }
}

extension TokenKind {
    var color: NSColor {
        switch self {
        case .key: NSColor(Theme.secondary)
        case .string: NSColor(Theme.syntaxString)
        case .number: NSColor(Theme.primary)
        case .comment: NSColor(Theme.syntaxComment)
        case .keyword: NSColor(Theme.fileCode)
        case .variable: NSColor(Theme.fileData)
        }
    }
}

/// Editor de texto plano: sin ajuste de línea, números de línea, buscar (⌘F) y coloreado por líneas.
struct CodeTextView: NSViewRepresentable {
    @Binding var text: String
    let language: SyntaxLanguage
    let indent: TextDocument.Indent
    var onCursor: (Int, Int) -> Void = { _, _ in }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        let tv = scroll.documentView as! NSTextView
        tv.isRichText = false
        tv.allowsUndo = true
        tv.usesFindBar = true
        tv.isIncrementalSearchingEnabled = true
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticTextReplacementEnabled = false
        tv.isAutomaticSpellingCorrectionEnabled = false
        tv.isContinuousSpellCheckingEnabled = false
        tv.isGrammarCheckingEnabled = false
        tv.smartInsertDeleteEnabled = false
        tv.font = CodeFont.ns
        tv.textColor = NSColor(Theme.onTerminalSurface)
        tv.backgroundColor = NSColor(Theme.terminalSurface)
        tv.insertionPointColor = NSColor(Theme.primary)
        tv.selectedTextAttributes = [.backgroundColor: NSColor(Theme.secondaryContainer)]
        tv.textContainerInset = NSSize(width: 4, height: 6)
        // Sin ajuste de línea.
        tv.isHorizontallyResizable = true
        tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tv.textContainer?.widthTracksTextView = false
        tv.textContainer?.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        scroll.hasHorizontalScroller = true
        scroll.backgroundColor = NSColor(Theme.terminalSurface)

        let ruler = LineNumberRuler(textView: tv, coordinator: context.coordinator)
        scroll.verticalRulerView = ruler
        scroll.hasVerticalRuler = true
        scroll.rulersVisible = true

        tv.string = text
        tv.delegate = context.coordinator
        tv.textStorage?.delegate = context.coordinator
        context.coordinator.textView = tv
        context.coordinator.ruler = ruler
        context.coordinator.highlightAll()
        DispatchQueue.main.async { tv.window?.makeFirstResponder(tv) }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        let c = context.coordinator
        let languageChanged = c.parent.language != language
        c.parent = self
        guard let tv = c.textView else { return }
        if tv.string != text {
            // Cambio desde fuera (restaurar, recargar).
            c.replacingFromModel = true
            tv.string = text
            c.replacingFromModel = false
            c.highlightAll()
        } else if languageChanged {
            c.highlightAll()
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate, NSTextStorageDelegate {
        var parent: CodeTextView
        weak var textView: NSTextView?
        weak var ruler: LineNumberRuler?
        var replacingFromModel = false
        /// Inicio (UTF-16) de cada línea, y el estado con que empieza.
        private(set) var lineStarts: [Int] = [0]
        private var states: [LineState] = [.normal]

        init(_ parent: CodeTextView) { self.parent = parent }

        // MARK: Líneas

        static func starts(in s: NSString, from: Int, to: Int) -> [Int] {
            var out: [Int] = []
            var i = from
            while i < to {
                let r = s.range(of: "\n", range: NSRange(location: i, length: to - i))
                if r.location == NSNotFound { break }
                out.append(r.location + 1)
                i = r.location + 1
            }
            return out
        }

        func lineIndex(of offset: Int) -> Int {
            var lo = 0, hi = lineStarts.count - 1
            while lo < hi {
                let mid = (lo + hi + 1) / 2
                if lineStarts[mid] <= offset { lo = mid } else { hi = mid - 1 }
            }
            return lo
        }

        private func lineRange(_ i: Int, length: Int) -> NSRange {
            let start = lineStarts[i]
            let end = i + 1 < lineStarts.count ? lineStarts[i + 1] - 1 : length
            return NSRange(location: start, length: max(0, end - start))
        }

        // MARK: Coloreado

        func highlightAll() {
            guard let storage = textView?.textStorage else { return }
            let s = storage.string as NSString
            lineStarts = [0] + Self.starts(in: s, from: 0, to: s.length)
            states = Array(repeating: .normal, count: lineStarts.count)
            storage.beginEditing()
            storage.addAttributes([.foregroundColor: NSColor(Theme.onTerminalSurface), .font: CodeFont.ns],
                                  range: NSRange(location: 0, length: s.length))
            recolor(from: 0, through: lineStarts.count - 1, storage: storage)
            storage.endEditing()
            ruler?.needsDisplay = true
        }

        /// Colorea desde `first` hasta `last` y sigue mientras el estado de la línea siguiente cambie.
        private func recolor(from first: Int, through last: Int, storage: NSTextStorage) {
            let s = storage.string as NSString
            let base = NSColor(Theme.onTerminalSurface)
            var i = first
            while i < lineStarts.count {
                let range = lineRange(i, length: s.length)
                let line = s.substring(with: range)
                let (tokens, next) = SyntaxHighlighter.tokens(line: line, language: parent.language, state: states[i])
                storage.addAttribute(.foregroundColor, value: base, range: range)
                for t in tokens {
                    storage.addAttribute(.foregroundColor, value: t.kind.color,
                                         range: NSRange(location: range.location + t.range.location, length: t.range.length))
                }
                guard i + 1 < lineStarts.count else { break }
                if i >= last && states[i + 1] == next { break }
                states[i + 1] = next
                i += 1
            }
        }

        func textStorage(_ storage: NSTextStorage, didProcessEditing mask: NSTextStorageEditActions,
                         range edited: NSRange, changeInLength delta: Int) {
            guard mask.contains(.editedCharacters), !replacingFromModel else { return }
            let s = storage.string as NSString
            let oldEnd = edited.location + edited.length - delta
            let first = lineIndex(of: edited.location)
            let lastOld = lineIndex(of: max(edited.location, oldEnd))
            let newStarts = Self.starts(in: s, from: lineStarts[first], to: min(s.length, edited.location + edited.length))
            let tail = lineStarts[(lastOld + 1)...].map { $0 + delta }
            lineStarts = Array(lineStarts[...first]) + newStarts + tail
            let tailStates = states[(lastOld + 1)...]
            states = Array(states[...first]) + Array(repeating: .normal, count: newStarts.count) + tailStates
            storage.addAttribute(.font, value: CodeFont.ns, range: edited)
            recolor(from: first, through: first + newStarts.count, storage: storage)
            ruler?.needsDisplay = true
        }

        // MARK: Delegado

        func textDidChange(_ notification: Notification) {
            guard let tv = textView else { return }
            parent.text = tv.string
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard let tv = textView else { return }
            let loc = tv.selectedRange().location
            let line = lineIndex(of: loc)
            parent.onCursor(line + 1, loc - lineStarts[line] + 1)
        }

        func textView(_ tv: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard selector == #selector(NSResponder.insertTab(_:)) else { return false }
            switch parent.indent {
            case .tab: tv.insertText("\t", replacementRange: tv.selectedRange())
            case .spaces(let n): tv.insertText(String(repeating: " ", count: n), replacementRange: tv.selectedRange())
            }
            return true
        }
    }
}

/// Números de línea a la izquierda.
final class LineNumberRuler: NSRulerView {
    weak var coordinator: CodeTextView.Coordinator?

    init(textView: NSTextView, coordinator: CodeTextView.Coordinator) {
        self.coordinator = coordinator
        super.init(scrollView: textView.enclosingScrollView, orientation: .verticalRuler)
        clientView = textView
        ruleThickness = 44
        NotificationCenter.default.addObserver(self, selector: #selector(redraw), name: NSView.boundsDidChangeNotification,
                                               object: textView.enclosingScrollView?.contentView)
    }

    required init(coder: NSCoder) { fatalError() }

    @objc private func redraw() { needsDisplay = true }

    override func drawHashMarksAndLabels(in rect: NSRect) {
        guard let tv = clientView as? NSTextView, let lm = tv.layoutManager, let tc = tv.textContainer,
              let coordinator else { return }
        NSColor(Theme.terminalSurface).setFill()
        bounds.fill()
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular),
            .foregroundColor: NSColor(Theme.outline),
        ]
        let visible = tv.visibleRect
        let glyphs = lm.glyphRange(forBoundingRect: visible, in: tc)
        let chars = lm.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        let length = (tv.string as NSString).length
        var line = coordinator.lineIndex(of: chars.location)
        let digits = max(3, String(coordinator.lineStarts.count).count)
        let thickness = CGFloat(digits) * 8 + 14
        if abs(ruleThickness - thickness) > 0.5 { ruleThickness = thickness }
        while line < coordinator.lineStarts.count {
            let start = coordinator.lineStarts[line]
            if start > NSMaxRange(chars) { break }
            var y: CGFloat
            if start >= length {
                y = lm.extraLineFragmentRect.minY
                if length > 0 && lm.extraLineFragmentRect == .zero { break }
            } else {
                let g = lm.glyphIndexForCharacter(at: start)
                y = lm.lineFragmentRect(forGlyphAt: g, effectiveRange: nil).minY
            }
            y += tv.textContainerInset.height - visible.minY
            let label = "\(line + 1)" as NSString
            let size = label.size(withAttributes: attrs)
            label.draw(at: NSPoint(x: ruleThickness - size.width - 8, y: y + 2), withAttributes: attrs)
            line += 1
        }
    }
}
