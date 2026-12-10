import AppKit
import SentryboxVNC

/// Destino de lo que la vista envía (la sesión; en pruebas, un grabador).
@MainActor protocol VNCOutput: AnyObject {
    func send(key: UInt32, down: Bool)
    func send(pointer buttons: UInt8, x: Int, y: Int)
    func tap(_ keysym: UInt32, ctrl: Bool)
    func pasteThenCtrlV()
    func sendLocalClipboardIfNeeded()
}

/// Pantalla remota: dibuja el framebuffer y envía ratón y teclado.
final class VNCView: NSView {
    weak var session: VNCOutput?
    var framebuffer: Framebuffer?
    var fit = true { didSet { if fit != oldValue { needsLayout = true; superview?.needsLayout = true } } }

    private var renderPending = false
    private var buttons: UInt8 = 0
    private var keyCodeSyms: [UInt16: UInt32] = [:]
    private let pressed = PressedKeys()
    private var remoteCursor: NSCursor?
    private var scrollAccumulator: CGFloat = 0
    private var observers: [NSObjectProtocol] = []
    /// ⌥: viaja como Alt solo cuando no produce un carácter (spec 6.4).
    private var optionHeld = false
    private var altSent = false
    private var optionUsed = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        layer?.contentsGravity = .resizeAspect
        layer?.magnificationFilter = .linear
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) no se usa") }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    var remoteSize: NSSize {
        guard let fb = framebuffer else { return .zero }
        return NSSize(width: fb.width, height: fb.height)
    }

    // MARK: Dibujo

    func setNeedsRender() {
        guard !renderPending else { return }
        renderPending = true
        DispatchQueue.main.async { [weak self] in
            self?.renderPending = false
            self?.render()
        }
    }

    func framebufferResized() {
        if !fit { setFrameSize(remoteSize) }
        enclosingScrollView?.superview?.needsLayout = true
        render()
    }

    private func render() {
        guard let fb = framebuffer, fb.width > 0, fb.height > 0 else { return }
        let image: CGImage? = fb.withPixels { buf, bytesPerRow in
            guard let provider = CGDataProvider(data: Data(buf) as CFData) else { return nil }
            return CGImage(width: fb.width, height: fb.height, bitsPerComponent: 8, bitsPerPixel: 32,
                           bytesPerRow: bytesPerRow, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                           bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue
                                                    | CGBitmapInfo.byteOrder32Little.rawValue),
                           provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.contents = image
        layer?.contentsGravity = fit ? .resizeAspect : .resize
        CATransaction.commit()
    }

    // MARK: Cursor

    func setRemoteCursor(_ update: PseudoUpdate) {
        guard case .cursor(let w, let h, let hotX, let hotY, let bgra, let mask) = update else { return }
        remoteCursor = Self.makeCursor(width: w, height: h, hotX: hotX, hotY: hotY, bgra: [UInt8](bgra), mask: [UInt8](mask))
        window?.invalidateCursorRects(for: self)
    }

    /// nil si el cursor está vacío o es invisible: así siempre se ve una flecha.
    static func makeCursor(width w: Int, height h: Int, hotX: Int, hotY: Int, bgra: [UInt8], mask: [UInt8]) -> NSCursor? {
        guard w > 0, h > 0, bgra.count >= w * h * 4 else { return nil }
        let rowBytes = (w + 7) / 8
        guard mask.count >= rowBytes * h, mask.contains(where: { $0 != 0 }) else { return nil }
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: w * 4, bitsPerPixel: 32), let out = rep.bitmapData else { return nil }
        for y in 0..<h {
            for x in 0..<w {
                let i = (y * w + x) * 4
                let visible = (mask[y * rowBytes + x / 8] >> UInt8(7 - x % 8)) & 1 == 1
                out[i] = visible ? bgra[i + 2] : 0
                out[i + 1] = visible ? bgra[i + 1] : 0
                out[i + 2] = visible ? bgra[i] : 0
                out[i + 3] = visible ? 255 : 0
            }
        }
        let image = NSImage(size: NSSize(width: w, height: h))
        image.addRepresentation(rep)
        return NSCursor(image: image, hotSpot: NSPoint(x: hotX, y: hotY))
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: remoteCursor ?? .arrow)
    }

    // MARK: Foco

    /// Cambiar de pestaña saca la vista de la ventana sin llamar a resignFirstResponder: soltar aquí también.
    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow !== window { releaseAll() }
        super.viewWillMove(toWindow: newWindow)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()
        guard let window else { return }
        render()   // al desacoplar o volver, la nueva ventana muestra la imagen sin esperar al servidor
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: NSWindow.didResignKeyNotification, object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.releaseAll() }
        })
        observers.append(center.addObserver(forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.window?.firstResponder === self else { return }
                self.session?.sendLocalClipboardIfNeeded()
            }
        })
    }

    override func becomeFirstResponder() -> Bool {
        session?.sendLocalClipboardIfNeeded()
        return true
    }

    override func resignFirstResponder() -> Bool {
        releaseAll()
        return true
    }

    /// Suelta todas las teclas y botones enviados como «abajo» (evita teclas pegadas en el servidor).
    func releaseAll() {
        for k in pressed.releaseAll() { session?.send(key: k, down: false) }
        keyCodeSyms.removeAll()
        altSent = false
        optionUsed = true   // soltar ⌥ después no debe convertirse en un toque de Alt
        if buttons != 0, let p = lastPoint {
            buttons = 0
            session?.send(pointer: 0, x: p.x, y: p.y)
        }
    }

    // MARK: Ratón

    private var lastPoint: (x: Int, y: Int)?

    /// Punto de la vista → píxel remoto (sirve para «Ajustar» y para 1:1).
    private func remotePoint(_ event: NSEvent) -> (x: Int, y: Int)? {
        guard let fb = framebuffer, fb.width > 0, fb.height > 0, bounds.width > 0, bounds.height > 0 else { return nil }
        let p = convert(event.locationInWindow, from: nil)
        let fw = CGFloat(fb.width), fh = CGFloat(fb.height)
        let s = min(bounds.width / fw, bounds.height / fh)
        let ox = (bounds.width - fw * s) / 2, oy = (bounds.height - fh * s) / 2
        let x = Int(((p.x - ox) / s).rounded(.down)), y = Int(((p.y - oy) / s).rounded(.down))
        let point = (x: min(max(x, 0), fb.width - 1), y: min(max(y, 0), fb.height - 1))
        lastPoint = point
        return point
    }

    private func sendPointer(_ event: NSEvent) {
        guard let p = remotePoint(event) else { return }
        session?.send(pointer: buttons, x: p.x, y: p.y)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        buttons |= 1
        sendPointer(event)
    }

    override func mouseUp(with event: NSEvent) { buttons &= ~1; sendPointer(event) }
    override func rightMouseDown(with event: NSEvent) { buttons |= 4; sendPointer(event) }
    override func rightMouseUp(with event: NSEvent) { buttons &= ~4; sendPointer(event) }
    override func otherMouseDown(with event: NSEvent) { buttons |= 2; sendPointer(event) }
    override func otherMouseUp(with event: NSEvent) { buttons &= ~2; sendPointer(event) }
    override func mouseMoved(with event: NSEvent) { sendPointer(event) }
    override func mouseDragged(with event: NSEvent) { sendPointer(event) }
    override func rightMouseDragged(with event: NSEvent) { sendPointer(event) }
    override func otherMouseDragged(with event: NSEvent) { sendPointer(event) }

    /// Rueda: botón 4 (máscara 8) arriba y botón 5 (máscara 16) abajo, una pulsación por paso.
    override func scrollWheel(with event: NSEvent) {
        guard let p = remotePoint(event) else { return }
        scrollAccumulator += event.hasPreciseScrollingDeltas ? event.scrollingDeltaY / 12 : event.scrollingDeltaY
        var steps = 0
        while abs(scrollAccumulator) >= 1, steps < 20 {
            let mask: UInt8 = scrollAccumulator > 0 ? 8 : 16
            session?.send(pointer: buttons | mask, x: p.x, y: p.y)
            session?.send(pointer: buttons, x: p.x, y: p.y)
            scrollAccumulator += scrollAccumulator > 0 ? -1 : 1
            steps += 1
        }
    }

    // MARK: Teclado

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard window?.firstResponder === self, event.type == .keyDown, event.modifierFlags.contains(.command),
              let ch = event.charactersIgnoringModifiers?.lowercased().first else {
            return super.performKeyEquivalent(with: event)
        }
        switch CommandMapping.action(forCommandKey: ch) {
        case .keepLocal: return false
        case .drop: return true
        case .ctrl(let c): session?.tap(Keysym.forCharacter(c), ctrl: true); return true
        case .pasteThenCtrlV: session?.pasteThenCtrlV(); return true
        }
    }

    override func keyDown(with event: NSEvent) {
        if event.modifierFlags.contains(.command) { return }
        let sym: UInt32
        if let special = Keysym.forSpecial(keyCode: event.keyCode) {
            sym = special
        } else if event.modifierFlags.contains(.control), let c = event.charactersIgnoringModifiers?.lowercased().first {
            sym = Keysym.forCharacter(c)
        } else if let c = event.characters?.first {
            sym = Keysym.forCharacter(c)
        } else {
            return   // tecla muerta (´, ¨): el carácter llega con la siguiente
        }
        if optionHeld {
            optionUsed = true
            let producesNoCharacter = Keysym.forSpecial(keyCode: event.keyCode) != nil
                || event.characters == event.charactersIgnoringModifiers
            if producesNoCharacter && !altSent {
                altSent = true
                pressed.down(Keysym.alt)
                session?.send(key: Keysym.alt, down: true)
            }
        }
        keyCodeSyms[event.keyCode] = sym
        pressed.down(sym)
        session?.send(key: sym, down: true)
    }

    override func keyUp(with event: NSEvent) {
        guard let sym = keyCodeSyms.removeValue(forKey: event.keyCode) else { return }
        pressed.up(sym)
        session?.send(key: sym, down: false)
    }

    /// Shift y Control viajan como modificadores. ⌥ solo como Alt cuando no escribe un carácter
    /// (⌥F4, ⌥Tab, ⌥ solo); si escribe @ o #, se envía el carácter ya hecho.
    override func flagsChanged(with event: NSEvent) {
        if event.keyCode == 58 || event.keyCode == 61 {
            if event.modifierFlags.contains(.option) {
                optionHeld = true
                altSent = false
                optionUsed = false
            } else {
                optionHeld = false
                if altSent {
                    pressed.up(Keysym.alt)
                    session?.send(key: Keysym.alt, down: false)
                } else if !optionUsed {
                    session?.send(key: Keysym.alt, down: true)
                    session?.send(key: Keysym.alt, down: false)
                }
                altSent = false
            }
            return
        }
        let flag: NSEvent.ModifierFlags
        switch event.keyCode {
        case 56, 60: flag = .shift
        case 59, 62: flag = .control
        default: return
        }
        guard let sym = Keysym.forSpecial(keyCode: event.keyCode) else { return }
        let down = event.modifierFlags.contains(flag)
        if down { pressed.down(sym) } else { pressed.up(sym) }
        session?.send(key: sym, down: down)
    }
}

/// Contenedor con desplazamiento: «Ajustar» ocupa todo; «1:1» usa el tamaño real y barras de desplazamiento.
final class VNCContainer: NSView {
    let scroll = NSScrollView()

    override init(frame: NSRect) {
        super.init(frame: frame)
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = true
        scroll.backgroundColor = .black
        addSubview(scroll)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) no se usa") }

    func show(_ view: VNCView) {
        guard scroll.documentView !== view else { return }
        view.removeFromSuperview()
        scroll.documentView = view
        needsLayout = true
    }

    override func layout() {
        super.layout()
        scroll.frame = bounds
        guard let view = scroll.documentView as? VNCView else { return }
        let size = scroll.contentSize
        view.frame = NSRect(origin: .zero, size: view.fit || view.remoteSize == .zero ? size : view.remoteSize)
    }
}
