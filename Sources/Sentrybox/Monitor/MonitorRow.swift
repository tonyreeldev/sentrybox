import SwiftUI
import SentryboxCore

/// Fila resumida de un servidor con SSH: estado, encendido, CPU (mini gráfico), RAM (barra) y disco más lleno (anillo).
struct MonitorRowContent: View {
    let server: Server
    @Environment(AppModel.self) private var model
    @State private var width: CGFloat = 360

    /// Por debajo de este ancho se oculta el mini gráfico de CPU.
    static let sparklineMinWidth: CGFloat = 330

    var body: some View {
        let state = model.monitor.state[server.id] ?? .idle
        let history = model.monitor.history[server.id]
        let latest = history?.latest
        let stale = state != .live
        row(state: state, latest: latest, history: history, stale: stale, sparkline: width >= Self.sparklineMinWidth)
        .frame(maxWidth: .infinity, minHeight: 44, maxHeight: 44)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .help(MonitorStyle.tooltip(state: state, latest: latest, updated: model.monitor.lastUpdate[server.id]))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(server.name): \(MonitorStyle.tooltip(state: state, latest: latest, updated: model.monitor.lastUpdate[server.id]))")
    }

    private func row(state: MonitorState, latest: MonitorSample?, history: MonitorHistory?, stale: Bool, sparkline: Bool) -> some View {
        HStack(spacing: 8) {
            HStack(spacing: 7) {
                PulseDot(state: MonitorStyle.dot(state: state, status: model.status(server)))
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 5) {
                        Text(server.name).font(Theme.monitorFont(11, weight: .bold)).foregroundStyle(Theme.onSurface)
                            .lineLimit(1).truncationMode(.tail)
                        ConnectionIcons(server: server, size: 8)
                    }
                    Text(latest.map { MonitorFormat.uptime($0.uptime) } ?? "—")
                        .font(Theme.monitorFont(9, weight: .medium, mono: true))
                        .foregroundStyle(stale ? Theme.onSurfaceVariant : Theme.terminalSuccess)
                }
            }
            .frame(minWidth: 70, maxWidth: .infinity, alignment: .leading)
            divider
            HStack(spacing: 6) {
                if sparkline {
                    Sparkline(values: history?.recent(24).map(\.cpuPercent) ?? [],
                              color: MonitorStyle.color(.cpu, percent: latest?.cpuPercent, stale: stale))
                }
                metric("CPU", latest?.cpuPercent, .cpu, stale)
            }
            divider
            HStack(spacing: 6) {
                VerticalBar(fraction: (latest?.memPercent ?? 0) / 100,
                            color: MonitorStyle.color(.ram, percent: latest?.memPercent, stale: stale))
                metric("RAM", latest?.memPercent, .ram, stale)
            }
            divider
            HStack(spacing: 6) {
                let disk = latest?.fullestDisk
                Ring(fraction: (disk?.percent ?? 0) / 100, color: MonitorStyle.color(.disk, percent: disk?.percent, stale: stale))
                metric("DISCO", disk?.percent, .disk, stale)
            }
        }
        .padding(.horizontal, 10)
    }

    private var divider: some View {
        Rectangle().fill(Color.white.opacity(0.09)).frame(width: 1, height: 22)
    }

    private func metric(_ label: String, _ value: Double?, _ kind: MetricKind, _ stale: Bool) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label).font(Theme.monitorFont(8.5, weight: .semibold)).tracking(0.4).foregroundStyle(Theme.terminalMuted)
            Text(value.map { "\(Int($0.rounded()))%" } ?? "—")
                .font(Theme.monitorFont(11.5, weight: .semibold, mono: true)).monospacedDigit()
                .foregroundStyle(MonitorStyle.color(kind, percent: value, stale: stale))
        }
        .frame(minWidth: 30, alignment: .leading)
    }
}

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
            .frame(width: 30, height: 20)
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
            .frame(width: 8, height: 20)
    }
}

struct Ring: View {
    let fraction: Double
    let color: Color

    var body: some View {
        ZStack {
            Circle().stroke(color.opacity(0.18), lineWidth: 3)
            Circle().trim(from: 0, to: CGFloat(min(1, max(0, fraction))))
                .stroke(color, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .padding(1.5)
        .frame(width: 20, height: 20)
    }
}
