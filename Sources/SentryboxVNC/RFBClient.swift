import Foundation
import Network

public enum VNCDisconnectReason: Equatable, Sendable {
    case authFailed(String)
    /// El servidor rechazó la conexión antes de autenticar (lista de seguridad vacía).
    case rejected(String)
    case unsupportedSecurity([UInt8])
    case invalidData
    case closedByServer
    case network(String)
    /// El servidor tenía huella RA2 guardada y ahora no ofrece cifrado: posible ataque, no se envía nada.
    case downgrade

    /// Textos de la sección 6.8 del diseño.
    public var message: String {
        switch self {
        case .authFailed(let reason):
            if reason.lowercased().contains("too many") {
                return "Demasiados intentos: el servidor bloqueó temporalmente las conexiones"
            }
            return "Contraseña VNC incorrecta"
        case .rejected(let reason):
            if reason.lowercased().contains("too many") {
                return "Demasiados intentos: el servidor bloqueó temporalmente las conexiones"
            }
            return reason.isEmpty ? "El servidor rechazó la conexión" : "El servidor rechazó la conexión: \(reason)"
        case .unsupportedSecurity(let types):
            return "El servidor solo acepta un cifrado que SentryBox todavía no soporta (tipos \(types.map(String.init).joined(separator: ", ")))"
        case .invalidData: return "Se perdió la conexión: datos inválidos del servidor"
        case .closedByServer: return "El servidor cerró la conexión"
        case .network: return "Se perdió la conexión"
        case .downgrade:
            return "Este servidor usaba cifrado RealVNC y ahora ofrece una conexión sin cifrar. Se detuvo por seguridad: si cambiaste la configuración del servidor, borra su huella en vnc_known_hosts."
        }
    }
}

public enum VNCEvent: Equatable, Sendable {
    case connected(ServerInit, security: UInt8)
    case updated(RFBRect)
    case resized(width: Int, height: Int)
    case cursor(PseudoUpdate)
    case clipboard(String)
    case bell
    case needsCredentials(userRequired: Bool)
    case hostKey(fingerprint: String, display: String, changed: Bool)
    case disconnected(VNCDisconnectReason)
}

/// Cliente RFB: conecta, autentica, recibe la pantalla y envía teclado, ratón y portapapeles.
public actor RFBClient {
    public static let defaultHandlers: [UInt8: SecurityHandler] = [
        SecurityType.none.rawValue: NoneSecurity(),
        SecurityType.vncAuth.rawValue: VncAuthSecurity(),
        SecurityType.tight.rawValue: TightSecurityHandler(),
    ]

    /// RA2 de RealVNC: 129 y 5 cifran toda la sesión; 130 y 6 solo la autenticación.
    var ra2Handlers: [UInt8: SecurityHandler] {
        [(129, 256, true), (5, 128, true), (130, 256, false), (6, 128, false)].reduce(into: [:]) { dict, t in
            dict[t.0] = RA2SecurityHandler(keyBits: t.1, allEncrypted: t.2, verifier: verifier, host: host, port: port)
        }
    }

    public nonisolated let framebuffer = Framebuffer(width: 0, height: 0)
    public nonisolated let events: AsyncStream<VNCEvent>
    private let continuation: AsyncStream<VNCEvent>.Continuation

    let host: String
    let port: Int
    let credentials: VNCCredentials
    let handlers: [UInt8: SecurityHandler]
    let verifier: VNCHostKeyVerifier?
    private var quality: QualityMode
    private var latencyMs: Int?
    private var io: ConnectionIO?
    /// Canal de la sesión: el socket, o el canal cifrado de RA2 tras autenticar.
    private var stream: RFBStreamIO?
    private var stopped = false
    private var started = false
    private var reader: Task<Void, Never>?
    private let zrle = ZRLEDecoder()
    private let tight = TightDecoder()
    private let clipboardInflater = ZlibStream()
    /// Acciones de portapapeles ampliado que anunció el servidor (0 = solo el clásico).
    private var serverClipboardFlags: UInt32 = 0
    private var localClipboard = ""

    /// Límite del texto del portapapeles recibido (10 MB).
    static let maxCutText = 10 << 20

    public init(host: String, port: Int, credentials: VNCCredentials, quality: QualityMode,
                handlers: [UInt8: SecurityHandler] = RFBClient.defaultHandlers, verifier: VNCHostKeyVerifier? = nil) {
        self.verifier = verifier
        self.host = host
        self.port = port
        self.credentials = credentials
        self.quality = quality
        self.handlers = handlers
        (events, continuation) = AsyncStream.makeStream(bufferingPolicy: .unbounded)
    }

    public func start() {
        guard !started else { return }
        started = true
        reader = Task { await self.run() }
    }

    public func stop() {
        stopped = true
        reader?.cancel()
        io?.close()
        continuation.finish()
    }

    // MARK: Envío

    public func send(key: UInt32, down: Bool) async { await write(ClientMessage.key(down: down, keysym: key)) }

    public func send(pointer buttons: UInt8, x: Int, y: Int) async {
        await write(ClientMessage.pointer(buttons: buttons, x: x, y: y))
    }

    /// Envía el texto en el formato negociado: ampliado (UTF-8) si el servidor lo anunció, si no Latin-1.
    public func sendClipboard(_ text: String) async {
        localClipboard = text
        if serverClipboardFlags & ClipboardCodec.provideFlag != 0, let payload = try? ClipboardCodec.extendedProvide(text) {
            await write(ClientMessage.extendedCutText(payload))
        } else {
            await write(ClientMessage.cutText(latin1: ClipboardCodec.latin1(text)))
        }
    }

    public func setQuality(_ q: QualityMode) async {
        quality = q
        await write(ClientMessage.setEncodings(QualityPolicy.encodings(mode: q, latencyMs: latencyMs)))
    }

    func write(_ d: Data) async {
        guard let stream, !stopped else { return }
        try? await stream.write(d)
    }

    // MARK: Conexión

    private func emit(_ e: VNCEvent) {
        guard !stopped else { return }
        continuation.yield(e)
    }

    private func finish(_ reason: VNCDisconnectReason?) {
        if let reason { emit(.disconnected(reason)) }
        io?.close()
        continuation.finish()
    }

    private func run() async {
        do {
            let tcp = NWProtocolTCP.Options()
            tcp.connectionTimeout = 10
            tcp.noDelay = true
            let conn = NWConnection(host: NWEndpoint.Host(host), port: NWEndpoint.Port(integerLiteral: UInt16(clamping: port)),
                                    using: NWParameters(tls: nil, tcp: tcp))
            let socket = ConnectionIO(conn)
            self.io = socket
            let t0 = ContinuousClock.now
            try await socket.waitReady()
            let elapsed = ContinuousClock.now - t0
            latencyMs = Int(elapsed.components.seconds * 1000 + elapsed.components.attoseconds / 1_000_000_000_000_000)
            self.stream = socket
            let (security, io) = try await handshake(socket)
            self.stream = io
            try await io.write(Data([1]))   // ClientInit: compartir la sesión
            var r = RFBReader(try await readServerInit(io))
            let initMsg = try ServerInit.parse(&r)
            if security == SecurityType.tight.rawValue { try await skipTightInteractionCaps(io) }
            framebuffer.resize(width: initMsg.width, height: initMsg.height)
            try await io.write(ClientMessage.setPixelFormat(.bgra32))
            try await io.write(ClientMessage.setEncodings(QualityPolicy.encodings(mode: quality, latencyMs: latencyMs)))
            try await io.write(ClientMessage.updateRequest(incremental: false, x: 0, y: 0,
                                                           w: framebuffer.width, h: framebuffer.height))
            emit(.connected(initMsg, security: security))
            while !stopped {
                try await readMessage(io)
            }
        } catch RFBError.needsCredentials(let userRequired) {
            emit(.needsCredentials(userRequired: userRequired))
            finish(nil)
        } catch RFBError.hostKey(let fingerprint, let display, let changed) {
            emit(.hostKey(fingerprint: fingerprint, display: display, changed: changed))
            finish(nil)
        } catch let e as RFBError {
            finish(stopped ? nil : Self.reason(for: e))
        } catch {
            finish(stopped ? nil : .network(error.localizedDescription))
        }
    }

    static func reason(for e: RFBError) -> VNCDisconnectReason {
        switch e {
        case .truncated, .invalid: .invalidData
        case .closed: .closedByServer
        case .unsupportedSecurity(let t): .unsupportedSecurity(t)
        case .authFailed(let r): .authFailed(r)
        case .rejected(let r): .rejected(r)
        case .needsCredentials: .network("credenciales")
        case .hostKey: .network("huella")
        case .downgrade: .downgrade
        }
    }

    /// Un servidor con huella RA2 confirmada que ahora elige otro tipo podría ser un ataque: no se le envía nada.
    private func refuseDowngrade(_ chosen: UInt8) throws {
        guard let verifier, ra2Handlers[chosen] == nil, verifier.knows(host: host, port: port) else { return }
        throw RFBError.downgrade
    }

    private func readServerInit(_ io: RFBStreamIO) async throws -> Data {
        let head = try await io.read(24)
        var r = RFBReader(head.suffix(4))
        let length = Int(try r.u32())
        guard length <= ServerInit.maxNameLength else { throw RFBError.invalid("nombre del escritorio demasiado largo") }
        return head + (try await io.read(length))
    }

    /// Con seguridad Tight, ServerInit sigue con las capacidades de interacción:
    /// 3 contadores (mensajes del servidor, del cliente, codificaciones) + relleno, y 16 bytes por capacidad.
    private func skipTightInteractionCaps(_ io: RFBStreamIO) async throws {
        var r = RFBReader(try await io.read(8))
        let total = Int(try r.u16()) + Int(try r.u16()) + Int(try r.u16())
        guard total <= 768 else { throw RFBError.invalid("demasiadas capacidades Tight") }
        _ = try await io.read(total * 16)
    }

    private func readReason(_ io: RFBStreamIO) async throws -> String {
        var r = RFBReader(try await io.read(4))
        let n = Int(try r.u32())
        guard n <= 4096 else { throw RFBError.invalid("motivo demasiado largo") }
        return String(decoding: try await io.read(n), as: UTF8.self)
    }

    /// Versión, elección de seguridad, autenticación y resultado. Devuelve el tipo usado.
    private func handshake(_ raw: RFBStreamIO) async throws -> (UInt8, RFBStreamIO) {
        var io = raw
        let reply = try RFBVersion.clientReply(toServer: String(decoding: try await io.read(12), as: UTF8.self))
        try await io.write(Data(reply.utf8))
        let handlers = self.handlers.merging(ra2Handlers) { mine, _ in mine }
        let supported = Array(handlers.keys)
        let chosen: UInt8
        if reply == "RFB 003.003\n" {
            var r = RFBReader(try await io.read(4))
            let type = try r.u32()
            if type == 0 { throw RFBError.rejected(try await readReason(io)) }
            guard type <= 255, supported.contains(UInt8(type)) else { throw RFBError.unsupportedSecurity([UInt8(clamping: type)]) }
            chosen = UInt8(type)
            try refuseDowngrade(chosen)
        } else {
            let count = Int(try await io.read(1)[0])
            if count == 0 { throw RFBError.rejected(try await readReason(io)) }
            let offered = [UInt8](try await io.read(count))
            guard let pick = SecurityType.choose(offered: offered, supported: supported) else {
                throw RFBError.unsupportedSecurity(offered)
            }
            chosen = pick
            try refuseDowngrade(chosen)
            // Pedir la contraseña antes de elegir el tipo: así no se gasta un intento.
            if pick == SecurityType.vncAuth.rawValue, (credentials.password ?? "").isEmpty {
                throw RFBError.needsCredentials(userRequired: false)
            }
            try await io.write(Data([pick]))
        }
        if let secured = try await handlers[chosen]!.authenticate(over: io, credentials: credentials) { io = secured }
        // En 3.3 y 3.7 no hay SecurityResult con «sin seguridad».
        if chosen == SecurityType.none.rawValue && reply != "RFB 003.008\n" { return (chosen, io) }
        var r = RFBReader(try await io.read(4))
        if try r.u32() != 0 {
            let reason = reply == "RFB 003.008\n" ? try await readReason(io) : "Authentication failed"
            throw RFBError.authFailed(reason)
        }
        return (chosen, io)
    }

    // MARK: Mensajes del servidor

    private func readMessage(_ io: RFBStreamIO) async throws {
        let type = try await io.read(1)[0]
        switch type {
        case 0: try await readUpdate(io)
        case 1:
            var r = RFBReader(try await io.read(5))
            try r.skip(3)
            _ = try await io.read(Int(try r.u16()) * 6)
        case 2: emit(.bell)
        case 3: try await readCutText(io)
        default: throw RFBError.invalid("tipo de mensaje desconocido \(type)")
        }
    }

    private func readCutText(_ io: RFBStreamIO) async throws {
        var r = RFBReader(try await io.read(7))
        try r.skip(3)
        let length = try r.i32()
        let size = Int(length.magnitude)
        guard size <= Self.maxCutText else { throw RFBError.invalid("portapapeles demasiado grande") }
        let payload = try await io.read(size)
        if length >= 0 {
            emit(.clipboard(ClipboardCodec.fromLatin1(payload)))
        } else if let text = try await handleExtendedClipboard(payload) {
            emit(.clipboard(text))
        }
    }

    /// Portapapeles ampliado: responde a caps, notify, request y peek; devuelve el texto de un provide.
    func handleExtendedClipboard(_ payload: Data) async throws -> String? {
        switch try ClipboardCodec.parseExtended(payload, inflater: clipboardInflater) {
        case .caps:
            var r = RFBReader(payload)
            serverClipboardFlags = try r.u32()
            await write(ClientMessage.extendedCutText(ClipboardCodec.extendedCaps()))
            // Lo enviado antes en Latin-1 perdió caracteres («?»): se reenvía completo.
            if serverClipboardFlags & ClipboardCodec.provideFlag != 0,
               localClipboard.unicodeScalars.contains(where: { $0.value > 0xFF }),
               let p = try? ClipboardCodec.extendedProvide(localClipboard) {
                await write(ClientMessage.extendedCutText(p))
            }
        case .notify:
            await write(ClientMessage.extendedCutText(ClipboardCodec.flagsOnly(ClipboardCodec.requestFlag | ClipboardCodec.textFormat)))
        case .request:
            if let p = try? ClipboardCodec.extendedProvide(localClipboard) { await write(ClientMessage.extendedCutText(p)) }
        case .peek:
            await write(ClientMessage.extendedCutText(ClipboardCodec.flagsOnly(ClipboardCodec.notifyFlag | ClipboardCodec.textFormat)))
        case .provide(let text):
            return text
        }
        return nil
    }

    private func readUpdate(_ io: RFBStreamIO) async throws {
        var h = RFBReader(try await io.read(3))
        try h.skip(1)
        let count = Int(try h.u16())
        var resized = false
        for _ in 0..<count {
            var rh = RFBReader(try await io.read(12))
            let rect = RFBRect(x: Int(try rh.u16()), y: Int(try rh.u16()), w: Int(try rh.u16()), h: Int(try rh.u16()))
            let encoding = try rh.i32()
            if PseudoDecoder.isPseudo(encoding) {
                var r = RFBReader(try await fetchPseudo(io, encoding: encoding, rect: rect))
                let update = try PseudoDecoder.decode(encoding: encoding, rect: rect, &r)
                switch update {
                case .lastRect: return try await requestUpdate(io, full: resized)
                case .desktopSize(let w, let hgt):
                    framebuffer.resize(width: w, height: hgt)
                    resized = true
                    emit(.resized(width: framebuffer.width, height: framebuffer.height))
                case .cursor: emit(.cursor(update))
                }
                continue
            }
            try framebuffer.check(rect)
            var r = RFBReader(try await fetch(io, encoding: encoding, rect: rect))
            switch encoding {
            case Encoding.raw: try RawDecoder.decode(&r, rect: rect, into: framebuffer)
            case Encoding.copyRect: try CopyRectDecoder.decode(&r, rect: rect, into: framebuffer)
            case Encoding.zrle: try zrle.decode(&r, rect: rect, into: framebuffer)
            case Encoding.tight: try tight.decode(&r, rect: rect, into: framebuffer)
            default: throw RFBError.invalid("codificación desconocida \(encoding)")
            }
            emit(.updated(rect))
        }
        try await requestUpdate(io, full: resized)
    }

    private func requestUpdate(_ io: RFBStreamIO, full: Bool) async throws {
        try await io.write(ClientMessage.updateRequest(incremental: !full, x: 0, y: 0,
                                                       w: framebuffer.width, h: framebuffer.height))
    }

    private func fetchPseudo(_ io: RFBStreamIO, encoding: Int32, rect: RFBRect) async throws -> Data {
        guard encoding == Encoding.cursor else { return Data() }
        guard rect.w <= 256, rect.h <= 256 else { throw RFBError.invalid("cursor demasiado grande") }
        return try await io.read(rect.w * rect.h * 4 + ((rect.w + 7) / 8) * rect.h)
    }

    /// Lee del socket exactamente los bytes del rectángulo, para decodificarlo después sin esperas.
    private func fetch(_ io: RFBStreamIO, encoding: Int32, rect: RFBRect) async throws -> Data {
        switch encoding {
        case Encoding.raw: return try await io.read(rect.w * rect.h * 4)
        case Encoding.copyRect: return try await io.read(4)
        case Encoding.zrle:
            let head = try await io.read(4)
            var r = RFBReader(head)
            let length = Int(try r.u32())
            guard length <= ZRLEDecoder.maxCompressed else { throw RFBError.invalid("rectángulo ZRLE demasiado grande") }
            return head + (try await io.read(length))
        case Encoding.tight: return try await fetchTight(io, rect: rect)
        default: throw RFBError.invalid("codificación desconocida \(encoding)")
        }
    }

    private func fetchTight(_ io: RFBStreamIO, rect: RFBRect) async throws -> Data {
        var out = try await io.read(1)
        let control = out[0]
        func compact() async throws -> Int {
            var n = 0
            for i in 0..<3 {
                let b = try await io.read(1)
                out.append(b)
                n |= Int(i < 2 ? b[0] & 0x7F : b[0]) << (7 * i)
                if i == 2 || b[0] & 0x80 == 0 { break }
            }
            guard n <= TightDecoder.maxCompressed else { throw RFBError.invalid("rectángulo Tight demasiado grande") }
            return n
        }
        switch control >> 4 {
        case 0x8: out.append(try await io.read(3))
        case 0x9: out.append(try await io.read(try await compact()))
        case let kind where kind & 0x8 == 0:
            var filter: UInt8 = 0
            if control & 0x40 != 0 {
                filter = try await io.read(1)[0]
                out.append(filter)
            }
            let count = rect.w * rect.h
            var size = count * 3
            if filter == 1 {
                let n = try await io.read(1)
                out.append(n)
                let colors = Int(n[0]) + 1
                out.append(try await io.read(colors * 3))
                size = colors == 2 ? ((rect.w + 7) / 8) * rect.h : count
            } else if filter != 0 && filter != 2 {
                throw RFBError.invalid("filtro Tight desconocido")
            }
            if size < 12 { out.append(try await io.read(size)) }
            else { out.append(try await io.read(try await compact())) }
        default:
            throw RFBError.invalid("compresión Tight no soportada")
        }
        return out
    }
}
