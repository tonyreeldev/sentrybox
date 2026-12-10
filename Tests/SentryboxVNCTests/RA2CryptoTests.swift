import Foundation
import Testing
@testable import SentryboxVNC

extension Data {
    init(hex: String) {
        var d = Data()
        var i = hex.startIndex
        while i < hex.endIndex {
            let j = hex.index(i, offsetBy: 2)
            d.append(UInt8(hex[i..<j], radix: 16)!)
            i = j
        }
        self = d
    }
    var hex: String { map { String(format: "%02x", $0) }.joined() }
}

/// Vectores calculados con pycryptodome (implementación independiente).
@Suite struct RA2CryptoTests {
    let k128 = Data((0..<16).map { UInt8($0) })
    let k256 = Data((0..<32).map { UInt8($0) })
    let nonce0 = Data(count: 16)
    let nonce1 = Data([1] + [UInt8](repeating: 0, count: 15))

    @Test func eaxEmpty() {
        #expect(EAX.seal(key: k128, nonce: nonce0, ad: Data([0, 0]), plaintext: Data()).hex == "2980c8400e1d3951f786a786351b1c0d")
    }

    @Test func eaxHola() {
        #expect(EAX.seal(key: k128, nonce: nonce0, ad: Data([0, 4]), plaintext: Data("hola".utf8)).hex
                == "10f32a3ebec09caf41bff618f96bce93cc6173b3")
        #expect(EAX.seal(key: k128, nonce: nonce1, ad: Data([0, 4]), plaintext: Data("hola".utf8)).hex
                == "886bfc802c8aa4c8a008a65ef8363a971f2c6e16")
    }

    @Test func eax256() {
        #expect(EAX.seal(key: k256, nonce: nonce0, ad: Data([0, 0x28]), plaintext: Data((0..<40).map { UInt8($0) })).hex
                == "d55ce7a6a0acd13786b95d3248c1174f93dedf24b78d9a0caa4a67e255d1721e56aa6ee5ed2e0d1ebf86bd70f5fed355144a954fad6aa0f0")
    }

    @Test func eaxOpenRejectsTamper() throws {
        let sealed = Data(hex: "10f32a3ebec09caf41bff618f96bce93cc6173b3")
        #expect(try EAX.open(key: k128, nonce: nonce0, ad: Data([0, 4]), sealed: sealed) == Data("hola".utf8))
        var badMac = sealed; badMac[badMac.count - 1] ^= 1
        #expect(throws: RFBError.self) { try EAX.open(key: k128, nonce: nonce0, ad: Data([0, 4]), sealed: badMac) }
        var badText = sealed; badText[0] ^= 0x80
        #expect(throws: RFBError.self) { try EAX.open(key: k128, nonce: nonce0, ad: Data([0, 4]), sealed: badText) }
        #expect(throws: RFBError.self) { try EAX.open(key: k128, nonce: nonce0, ad: Data([0, 4]), sealed: Data([1, 2])) }
    }

    @Test func nonceCounter() {
        var c = NonceCounter()
        #expect(c.next() == Data(count: 16))
        #expect(c.next() == nonce1)
        var d = NonceCounter(bytes: Data([0xFF] + [UInt8](repeating: 0, count: 15)))
        _ = d.next()
        #expect(d.next() == Data([0, 1] + [UInt8](repeating: 0, count: 14)))
    }

    @Test func deriveKeys() {
        let k = RA2Keys.derive(clientRandom: Data((0..<16).map { 0xA0 + UInt8($0) }),
                               serverRandom: Data((0..<16).map { 0x10 + UInt8($0) }), keyBits: 128)
        #expect(k.read.hex == "48c42303972bdd35696ce95118021209" && k.write.hex == "d1254e23cde6d2f5866e08c7347f7a10")
        let k2 = RA2Keys.derive(clientRandom: Data((0..<32).map { 0xA0 + UInt8($0) }),
                                serverRandom: Data((0..<32).map { 0x10 + UInt8($0) }), keyBits: 256)
        #expect(k2.read.hex == "387e97abe24a593bc618ede60680d244e1302b81127e0c35ae3eee6a7f20816e")
        #expect(k2.write.hex == "deda912ee52c1fa228bfd962d704e8895695ddcf51fbf56ea5bc9f493af55ddb")
    }
}
