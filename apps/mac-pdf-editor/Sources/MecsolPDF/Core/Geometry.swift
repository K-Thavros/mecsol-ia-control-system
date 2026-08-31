import CoreGraphics

enum Geometry {
    /// Reescala trazos a mano alzada cuando se redimensiona su capa.
    static func rescale(_ strokes: [[CGPoint]], from source: CGRect, to target: CGRect) -> [[CGPoint]] {
        guard source.width > 0.001, source.height > 0.001 else { return strokes }
        let sx = target.width / source.width
        let sy = target.height / source.height
        return strokes.map { stroke in
            stroke.map { point in
                CGPoint(x: target.minX + (point.x - source.minX) * sx,
                        y: target.minY + (point.y - source.minY) * sy)
            }
        }
    }

    static func clamp<T: Comparable>(_ value: T, _ lower: T, _ upper: T) -> T {
        min(max(value, lower), upper)
    }
}
