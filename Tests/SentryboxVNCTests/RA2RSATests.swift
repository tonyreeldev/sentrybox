import Foundation
import Testing
@testable import SentryboxVNC

@Suite struct RA2RSATests {
    @Test func roundTripThroughRebuiltKey() throws {
        let pair = try RA2KeyPair.generate(bits: 2048)
        let secret = Data("secreto16bytes!!".utf8)
        let sealed = try pair.publicKey.encrypt(secret)
        #expect(sealed.count == 256)
        #expect(try pair.decrypt(sealed) == secret)
    }

    @Test func publicKeySizes() throws {
        let key = try RA2KeyPair.generate(bits: 2048).publicKey
        #expect(key.bits == 2048 && key.n.count == 256 && key.e.count == 256)
        #expect(key.e.suffix(3) == Data([1, 0, 1]))
        #expect(key.encoded.count == 4 + 512)
        #expect(key.encoded.prefix(4) == Data([0, 0, 8, 0]))
    }

    func header(bits: UInt32) -> Data {
        var w = RFBWriter(); w.u32(bits); return w.data
    }

    @Test func readRejectsBadLengths() async {
        await #expect(throws: RFBError.self) { _ = try await RA2PublicKey.read(MemoryIO(header(bits: 512) + Data(count: 128))) }
        await #expect(throws: RFBError.self) { _ = try await RA2PublicKey.read(MemoryIO(header(bits: 16384))) }
    }

    @Test func readParsesWhatWasEncoded() async throws {
        let key = try RA2KeyPair.generate(bits: 2048).publicKey
        #expect(try await RA2PublicKey.read(MemoryIO(key.encoded)) == key)
    }

    @Test func fingerprintIsStable() throws {
        let key = try RA2KeyPair.generate(bits: 2048).publicKey
        #expect(key.fingerprint.count == 64 && key.fingerprint == key.fingerprint.lowercased())
        #expect(key.fingerprint.allSatisfy { $0.isHexDigit })
        #expect(key.displayFingerprint.split(separator: "-").count == 8)
        #expect(RA2PublicKey(bits: key.bits, n: key.n, e: key.e).fingerprint == key.fingerprint)
    }
}
