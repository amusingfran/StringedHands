import Foundation

/// Pasos de zoom discretos con límites. Lógica pura para poder probarla.
public struct ZoomModel: Equatable {
    public static let steps: [Double] = [0.25, 0.33, 0.5, 0.67, 0.75, 1.0, 1.25, 1.5, 2.0, 3.0, 4.0, 6.0]
    public private(set) var scale: Double

    public init(scale: Double = 1.0) {
        self.scale = ZoomModel.clamp(scale)
    }

    public static func clamp(_ s: Double) -> Double {
        min(max(s, steps.first!), steps.last!)
    }

    public mutating func zoomIn() {
        if let next = Self.steps.first(where: { $0 > scale + 0.001 }) { scale = next }
    }

    public mutating func zoomOut() {
        if let prev = Self.steps.last(where: { $0 < scale - 0.001 }) { scale = prev }
    }

    public mutating func set(_ s: Double) { scale = Self.clamp(s) }
}
