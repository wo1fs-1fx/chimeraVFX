@testable import EditCore
import Testing

@Suite struct ShapeStartTests {
    /// Every shape can be seen at once, at any size of the frame, and what it is made with are settings it has.
    @Test func newShapesShow() {
        for o in ClipProps.shapes {
            for unit in [0.5, 1, 2] {
                let p = ClipProps.newShape(o.id, unit: unit)
                #expect(p["shape"]?.value.text == o.id && p.keys.allSatisfy { k in ClipProps.shape.contains { $0.id == k } }, "\(o.id)")
                let s = p["shapeSize"]!.value.point
                #expect(s.x >= 400 * unit && (s.y >= 380 * unit || (p["strokeWidth"]?.value.number ?? 0) >= 14 * unit), "\(o.id) \(s)")
            }
        }
    }
}
