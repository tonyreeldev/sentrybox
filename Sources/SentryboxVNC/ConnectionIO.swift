import Foundation
import Network

/// Canal RFB sobre una NWConnection: lecturas exactas de n bytes.
public final class ConnectionIO: RFBStreamIO, @unchecked Sendable {
    let connection: NWConnection

    public init(_ connection: NWConnection) { self.connection = connection }

    /// Espera a que la conexión esté lista (o falle).
    public func waitReady() async throws {
        let once = OnceFlag()
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready: if once.claim() { c.resume() }
                case .failed(let e), .waiting(let e): if once.claim() { c.resume(throwing: e) }
                case .cancelled: if once.claim() { c.resume(throwing: RFBError.closed) }
                default: break
                }
            }
            if connection.state == .setup { connection.start(queue: .global()) }
            else if connection.state == .ready, once.claim() { c.resume() }
        }
    }

    public func read(_ n: Int) async throws -> Data {
        var out = Data()
        while out.count < n {
            let want = n - out.count
            let chunk: Data = try await withCheckedThrowingContinuation { c in
                connection.receive(minimumIncompleteLength: 1, maximumLength: want) { data, _, complete, error in
                    if let data, !data.isEmpty { c.resume(returning: data) }
                    else if let error { c.resume(throwing: error) }
                    else if complete { c.resume(throwing: RFBError.closed) }
                    else { c.resume(returning: Data()) }
                }
            }
            out.append(chunk)
        }
        return out
    }

    public func write(_ d: Data) async throws {
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            connection.send(content: d, completion: .contentProcessed { error in
                if let error { c.resume(throwing: error) } else { c.resume() }
            })
        }
    }

    public func close() { connection.cancel() }
}

final class OnceFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false
    func claim() -> Bool {
        lock.lock(); defer { lock.unlock() }
        if done { return false }
        done = true
        return true
    }
}
