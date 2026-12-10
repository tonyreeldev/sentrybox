import Testing
@testable import SentryboxVNC

@Suite struct QualityPolicyTests {
    @Test func automaticFollowsLatency() {
        #expect(QualityPolicy.encodings(mode: .automatic, latencyMs: 3).first == Encoding.zrle)
        #expect(QualityPolicy.encodings(mode: .automatic, latencyMs: nil).first == Encoding.zrle)
        #expect(QualityPolicy.encodings(mode: .automatic, latencyMs: 40).first == Encoding.tight)
        #expect(QualityPolicy.encodings(mode: .fast, latencyMs: 1).contains(Encoding.jpegQuality(5)))
        #expect(QualityPolicy.encodings(mode: .best, latencyMs: 90).first == Encoding.zrle)
        #expect(QualityPolicy.encodings(mode: .best, latencyMs: 1).contains(Encoding.extendedClipboard))
        #expect(QualityPolicy.encodings(mode: .best, latencyMs: 1).contains(Encoding.cursor))
    }
}

/// Sin la seudo-codificación de calidad JPEG, los servidores Tight envían sin pérdida (nada pixelado).
@Suite struct NoJPEGTests {
    func hasJPEG(_ list: [Int32]) -> Bool { list.contains { (Encoding.jpegQuality(0)...Encoding.jpegQuality(9)).contains($0) } }

    @Test func bestNeverAsksForJPEG() {
        #expect(!hasJPEG(QualityPolicy.encodings(mode: .best, latencyMs: 1)))
        #expect(!hasJPEG(QualityPolicy.encodings(mode: .best, latencyMs: 90)))
    }

    @Test func automaticOnLANIsLossless() {
        #expect(!hasJPEG(QualityPolicy.encodings(mode: .automatic, latencyMs: 3)))
        #expect(!hasJPEG(QualityPolicy.encodings(mode: .automatic, latencyMs: nil)))
        #expect(hasJPEG(QualityPolicy.encodings(mode: .automatic, latencyMs: 40)))
        #expect(hasJPEG(QualityPolicy.encodings(mode: .fast, latencyMs: 1)))
    }
}
