import Foundation
@testable import SentryboxVNC

/// Canal en memoria: lo escrito se puede volver a leer (prueba de ida y vuelta).
final class MemoryIO: RFBStreamIO, @unchecked Sendable {
    private let lock = NSLock()
    private var buffer: Data
    private(set) var writes: [Data] = []

    init(_ initial: Data = Data()) { buffer = initial }

    func read(_ n: Int) async throws -> Data { try take(n) }

    func write(_ d: Data) async throws { put(d) }

    private func take(_ n: Int) throws -> Data {
        let out: Data? = lock.withLock {
            guard buffer.count >= n else { return nil }
            let out = Data(buffer.prefix(n))
            buffer = Data(buffer.dropFirst(n))
            return out
        }
        guard let out else { throw RFBError.closed }
        return out
    }

    private func put(_ d: Data) {
        lock.withLock {
            writes.append(d)
            buffer.append(d)
        }
    }
}
