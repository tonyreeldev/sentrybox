import SwiftUI
import SentryboxCore

struct PulseDot: View {
    let state: DotState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulse = false

    var body: some View {
        let color = state == .off ? Theme.outline : Theme.success
        Circle().fill(color).frame(width: 7, height: 7)
            .shadow(color: state == .off ? .clear : Theme.success.opacity(0.75), radius: 4)
            .overlay {
                if state == .pulsing {
                    Circle().stroke(Theme.success.opacity(0.45), lineWidth: 1)
                        .scaleEffect(reduceMotion ? 1.4 : (pulse ? 2.2 : 1.1))
                        .opacity(reduceMotion ? 0.8 : (pulse ? 0 : 0.9))
                }
            }
            .onAppear { startPulse() }
            .onChange(of: state) { startPulse() }
    }

    private func startPulse() {
        guard state == .pulsing, !reduceMotion else { pulse = false; return }
        pulse = false
        withAnimation(.easeOut(duration: 2.2).repeatForever(autoreverses: false)) { pulse = true }
    }
}


/// Área de CPU de los últimos ~2 minutos (0–100 %).
struct Sparkline: View {
    let values: [Double]
    let color: Color
    var width: CGFloat? = 30
    var height: CGFloat = 20

    var body: some View {
        RoundedRectangle(cornerRadius: 4).fill(color.opacity(0.1))
            .overlay(RoundedRectangle(cornerRadius: 4).stroke(color.opacity(0.28), lineWidth: 1))
            .overlay {
                GeometryReader { geo in
                    if values.count >= 2 {
                        let pts = points(in: geo.size)
                        Path { p in
                            p.move(to: CGPoint(x: pts[0].x, y: geo.size.height))
                            pts.forEach { p.addLine(to: $0) }
                            p.addLine(to: CGPoint(x: pts.last!.x, y: geo.size.height))
                            p.closeSubpath()
                        }
                        .fill(LinearGradient(colors: [color.opacity(0.55), color.opacity(0.05)], startPoint: .top, endPoint: .bottom))
                        Path { p in p.addLines(pts) }
                            .stroke(color, style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round))
                    }
                }
                .padding(.vertical, 1)
            }
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .frame(width: width, height: height)
            .frame(maxWidth: width == nil ? .infinity : nil)
    }

    private func points(in size: CGSize) -> [CGPoint] {
        let step = size.width / CGFloat(max(1, values.count - 1))
        return values.enumerated().map { i, v in
            CGPoint(x: CGFloat(i) * step, y: size.height * (1 - CGFloat(min(100, max(0, v))) / 100))
        }
    }
}

struct VerticalBar: View {
    let fraction: Double
    let color: Color
    var width: CGFloat = 8
    var height: CGFloat = 20

    var body: some View {
        RoundedRectangle(cornerRadius: 3).fill(color.opacity(0.14))
            .overlay(RoundedRectangle(cornerRadius: 3).stroke(color.opacity(0.3), lineWidth: 1))
            .overlay(alignment: .bottom) {
                GeometryReader { geo in
                    VStack(spacing: 0) {
                        Spacer(minLength: 0)
                        RoundedRectangle(cornerRadius: 1.5)
                            .fill(LinearGradient(colors: [color.opacity(0.85), color], startPoint: .top, endPoint: .bottom))
                            .frame(height: geo.size.height * CGFloat(min(1, max(0, fraction))))
                    }
                }
                .padding(1.5)
            }
            .frame(width: width, height: height)
    }
}

struct Ring: View {
    let fraction: Double
    let color: Color
    var size: CGFloat = 20
    var lineWidth: CGFloat = 3

    var body: some View {
        ZStack {
            Circle().stroke(color.opacity(0.18), lineWidth: lineWidth)
            Circle().trim(from: 0, to: CGFloat(min(1, max(0, fraction))))
                .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .padding(1.5)
        .frame(width: size, height: size)
    }
}

/// Botón junto al nombre: enciende o apaga el monitor sin abrir la terminal.
/// Aparece al pasar el ratón por la fila, o siempre mientras está encendido; no aparece si ya hay una terminal o
/// pestaña de Archivos abierta (el monitor ya está en vivo).
struct QuickMonitorButton: View {
    let server: Server
    let rowHovered: Bool
    /// false: solo al pasar el ratón, aunque esté encendido (tarjetas de Inicio, donde Inicio enciende todos).
    var showWhenOn = true
    @Environment(AppModel.self) private var model
    @State private var hovering = false

    static func isVisible(peeking: Bool, live: Bool, rowHovered: Bool) -> Bool {
        !live && (peeking || rowHovered)
    }

    var body: some View {
        let peeking = model.monitor.peeking.contains(server.id)
        let live = model.liveServerIDs.contains(server.id)
        if Self.isVisible(peeking: peeking && showWhenOn, live: live, rowHovered: rowHovered) {
            Button { Task { await model.toggleQuickMonitor(server) } } label: {
                Image(systemName: peeking ? "stop.circle.fill" : "waveform.path.ecg")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(peeking ? Theme.terminalSuccess : (hovering ? Theme.primary : Theme.onSurfaceVariant))
                    .frame(width: 16, height: 16)
                    .background(Circle().fill(hovering ? Color.white.opacity(0.10) : .clear))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
            .help(peeking ? "Dejar de ver el monitor" : "Ver el monitor sin abrir la terminal")
            .accessibilityLabel(peeking ? "Dejar de ver el monitor de \(server.name)" : "Ver el monitor de \(server.name)")
        }
    }
}
