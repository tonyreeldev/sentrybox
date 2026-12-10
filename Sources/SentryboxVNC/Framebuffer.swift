import Foundation

public struct RFBRect: Equatable, Sendable {
    public var x: Int, y: Int, w: Int, h: Int
    public init(x: Int, y: Int, w: Int, h: Int) { self.x = x; self.y = y; self.w = w; self.h = h }
}

/// Pantalla remota en memoria: un UInt32 por píxel (0x00RRGGBB; en memoria B, G, R, X).
public final class Framebuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var pixels: [UInt32]
    public private(set) var width: Int
    public private(set) var height: Int

    /// Tamaño máximo aceptado (8K): evita reservar memoria absurda si el servidor manda basura.
    static let maxSide = 8192

    public init(width: Int, height: Int) {
        let w = max(0, min(width, Self.maxSide)), h = max(0, min(height, Self.maxSide))
        self.width = w
        self.height = h
        pixels = [UInt32](repeating: 0, count: w * h)
    }

    public func resize(width: Int, height: Int) {
        lock.lock(); defer { lock.unlock() }
        self.width = max(0, min(width, Self.maxSide))
        self.height = max(0, min(height, Self.maxSide))
        pixels = [UInt32](repeating: 0, count: self.width * self.height)
    }

    public func pixel(x: Int, y: Int) -> UInt32 {
        lock.lock(); defer { lock.unlock() }
        guard x >= 0, y >= 0, x < width, y < height else { return 0 }
        return pixels[y * width + x]
    }

    func check(_ r: RFBRect) throws {
        guard r.x >= 0, r.y >= 0, r.w >= 0, r.h >= 0, r.x + r.w <= width, r.y + r.h <= height else {
            throw RFBError.invalid("rectángulo fuera de la pantalla")
        }
    }

    public func fill(_ r: RFBRect, color: UInt32) throws {
        lock.lock(); defer { lock.unlock() }
        try check(r)
        for row in r.y..<(r.y + r.h) {
            let start = row * width + r.x
            pixels.replaceSubrange(start..<(start + r.w), with: repeatElement(color, count: r.w))
        }
    }

    /// Copia `r.w × r.h` píxeles, fila a fila, desde `px` (que debe tener exactamente ese tamaño).
    public func set(_ r: RFBRect, pixels px: [UInt32]) throws {
        lock.lock(); defer { lock.unlock() }
        try check(r)
        guard px.count == r.w * r.h else { throw RFBError.invalid("tamaño de rectángulo incoherente") }
        for row in 0..<r.h {
            let dst = (r.y + row) * width + r.x
            pixels.replaceSubrange(dst..<(dst + r.w), with: px[(row * r.w)..<((row + 1) * r.w)])
        }
    }

    public func copy(from src: (x: Int, y: Int), to r: RFBRect) throws {
        lock.lock(); defer { lock.unlock() }
        try check(r)
        try check(RFBRect(x: src.x, y: src.y, w: r.w, h: r.h))
        // Copia por filas en el orden correcto aunque origen y destino se solapen.
        let rows = src.y < r.y ? Array((0..<r.h).reversed()) : Array(0..<r.h)
        for row in rows {
            let from = (src.y + row) * width + src.x, to = (r.y + row) * width + r.x
            let line = Array(pixels[from..<(from + r.w)])
            pixels.replaceSubrange(to..<(to + r.w), with: line)
        }
    }

    public func withPixels<T>(_ body: (UnsafeRawBufferPointer, Int) -> T) -> T {
        lock.lock(); defer { lock.unlock() }
        return pixels.withUnsafeBytes { body($0, width * 4) }
    }
}
