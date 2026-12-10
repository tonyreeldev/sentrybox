import Foundation
import Network

public enum VNCFlavor: Equatable, Sendable {
    case realVNC, standard, unknown
}

/// Identifica el servidor VNC con el saludo del protocolo RFB (sin autenticarse).
public enum VNCDetect {
    /// Tipos de seguridad exclusivos de RealVNC: RA2 (5), RA2ne (6), RA2 256 (13) y variantes.
    static let realVNCTypes: Set<UInt8> = [5, 6, 13, 129, 133, 192]

    public static func flavor(versionLine: String, securityTypes: [UInt8]) -> VNCFlavor {
        guard versionLine.hasPrefix("RFB ") else { return .unknown }
        if versionLine.hasPrefix("RFB 005") { return .realVNC }
        if !realVNCTypes.isDisjoint(with: securityTypes) { return .realVNC }
        return .standard
    }

    /// Para RealVNC Server, visores que hablan su cifrado (RA2) en orden de preferencia:
    /// TigerVNC (libre, sin cuenta), Screens 5, y RealVNC Viewer (exige iniciar sesión).
    static let realVNCCapable: [VNCViewer] = [.tigerVNC, .screens, .realVNC]

    /// Visor que conviene si el servidor no tiene uno elegido; nil = el predeterminado sirve.
    /// Si no hay ninguno capaz instalado, sugiere TigerVNC (para ofrecer instalarlo).
    public static func suggestedViewer(for flavor: VNCFlavor, installed: Set<VNCViewer>) -> VNCViewer? {
        guard flavor == .realVNC else { return nil }
        return realVNCCapable.first { installed.contains($0) } ?? .tigerVNC
    }

    public static func detect(host: String, port: Int, timeout: Duration = .seconds(3)) async -> VNCFlavor {
        guard let nwPort = NWEndpoint.Port(rawValue: UInt16(clamping: port)) else { return .unknown }
        let connection = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: .tcp)
        let queue = DispatchQueue(label: "sentrybox.vncdetect")
        connection.start(queue: queue)
        defer { connection.cancel() }
        return await withTaskGroup(of: VNCFlavor.self) { group in
            group.addTask {
                guard let version = await receive(connection, exactly: 12) else { return .unknown }
                let line = String(decoding: version, as: UTF8.self)
                guard line.hasPrefix("RFB ") else { return .unknown }
                if line.hasPrefix("RFB 005") { return .realVNC }
                if line.hasPrefix("RFB 003.003") { return .standard }   // 3.3 no negocia tipos
                guard await send(connection, Data("RFB 003.008\n".utf8)),
                      let count = await receive(connection, exactly: 1), let n = count.first, n > 0,
                      let types = await receive(connection, exactly: Int(n)) else { return .unknown }
                return flavor(versionLine: line, securityTypes: Array(types))
            }
            group.addTask {
                try? await Task.sleep(for: timeout)
                return .unknown
            }
            let first = await group.next() ?? .unknown
            group.cancelAll()
            connection.cancel()
            return first
        }
    }

    private static func receive(_ c: NWConnection, exactly n: Int) async -> Data? {
        await withCheckedContinuation { cont in
            c.receive(minimumIncompleteLength: n, maximumLength: n) { data, _, _, error in
                cont.resume(returning: (error == nil && data?.count == n) ? data : nil)
            }
        }
    }

    private static func send(_ c: NWConnection, _ data: Data) async -> Bool {
        await withCheckedContinuation { cont in
            c.send(content: data, completion: .contentProcessed { cont.resume(returning: $0 == nil) })
        }
    }
}
