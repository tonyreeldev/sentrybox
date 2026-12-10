import Testing
@testable import SentryboxCore

/// Fase 3: Sentrybox es el visor de todos; los externos solo si el usuario los elige.
@Suite struct VNCLaunchTests {
    @Test func defaultIsBuiltInForEveryServer() {
        for flavor in [VNCFlavor.standard, .realVNC, .unknown] {
            #expect(VNCLaunch.decide(explicit: nil, settingsDefault: .sentrybox, flavor: flavor, installed: [.tigerVNC, .screens]) == .builtIn)
        }
    }

    @Test func explicitChoiceIsRespected() {
        #expect(VNCLaunch.decide(explicit: .screens, settingsDefault: .sentrybox, flavor: .standard, installed: []) == .external(.screens))
        #expect(VNCLaunch.decide(explicit: .sentrybox, settingsDefault: .screenSharing, flavor: .realVNC, installed: [.tigerVNC]) == .builtIn)
    }

    @Test func externalDefaultKeepsStageOneBehaviour() {
        #expect(VNCLaunch.decide(explicit: nil, settingsDefault: .screenSharing, flavor: .standard, installed: []) == .external(.screenSharing))
        #expect(VNCLaunch.decide(explicit: nil, settingsDefault: .screenSharing, flavor: .realVNC, installed: [.screens]) == .external(.screens))
    }

    /// Sin visor externo en juego no se abre la conexión de sondeo al servidor.
    @Test func detectionOnlyForExternalDefault() {
        #expect(!VNCLaunch.needsDetection(explicit: nil, settingsDefault: .sentrybox))
        #expect(!VNCLaunch.needsDetection(explicit: .screens, settingsDefault: .screenSharing))
        #expect(VNCLaunch.needsDetection(explicit: nil, settingsDefault: .screenSharing))
    }
}
