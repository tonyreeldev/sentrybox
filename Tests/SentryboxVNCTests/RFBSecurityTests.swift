import Foundation
import Testing
@testable import SentryboxVNC

@Suite struct RFBSecurityTests {
    @Test func versionReplies() throws {
        #expect(try RFBVersion.clientReply(toServer: "RFB 003.008\n") == "RFB 003.008\n")
        #expect(try RFBVersion.clientReply(toServer: "RFB 005.000\n") == "RFB 003.008\n")
        #expect(try RFBVersion.clientReply(toServer: "RFB 003.007\n") == "RFB 003.007\n")
        #expect(try RFBVersion.clientReply(toServer: "RFB 003.003\n") == "RFB 003.003\n")
        #expect(throws: RFBError.self) { try RFBVersion.clientReply(toServer: "HTTP/1.1 400") }
    }

    @Test func chooseSecurityPrefersStrongest() {
        let phase1: [UInt8] = [16, 2, 1]
        #expect(SecurityType.choose(offered: [2, 16], supported: phase1) == 16)
        #expect(SecurityType.choose(offered: [13, 133, 5, 129, 192], supported: phase1) == nil)
        #expect(SecurityType.choose(offered: [1, 2], supported: phase1) == 2)
        #expect(SecurityType.choose(offered: [1], supported: phase1) == 1)
    }

    // Vector calculado con `openssl enc -des-ecb` y la clave «password» con los bits invertidos (0E86CECEEEF64E26).
    @Test func vncAuthKnownVector() {
        let challenge = Data((0..<16).map { UInt8($0) })
        let expected = Data([0xb8, 0x66, 0x92, 0x41, 0x25, 0xc8, 0xee, 0xbb, 0x9d, 0xeb, 0xc1, 0xdb, 0x61, 0xc5, 0x38, 0xe2])
        #expect(VNCAuth.response(challenge: challenge, password: "password") == expected)
        #expect(VNCAuth.response(challenge: challenge, password: "password123") == expected)   // solo 8 caracteres
        #expect(VNCAuth.response(challenge: challenge, password: "otra") != expected)
    }

    @Test func tightAuthPicksVNCAuth() {
        #expect(TightSecurity.pickAuth(caps: [TightCap(code: 1, vendor: "STDV", name: "NOAUTH__"),
                                              TightCap(code: 2, vendor: "STDV", name: "VNCAUTH_")]) == 2)
        #expect(TightSecurity.pickAuth(caps: [TightCap(code: 1, vendor: "STDV", name: "NOAUTH__")]) == 1)
        #expect(TightSecurity.pickAuth(caps: [TightCap(code: 130, vendor: "TGHT", name: "ULGNAUTH")]) == nil)
    }

    @Test func tightTunnelIsAlwaysNone() {
        #expect(TightSecurity.pickTunnel(caps: [TightCap(code: 0, vendor: "TGHT", name: "NOTUNNEL")]) == 0)
        #expect(TightSecurity.pickTunnel(caps: []) == nil)   // sin lista no se responde nada
    }
}
