import CoreGraphics
import EditRender

/// The card of an effect that only holds values for expressions. It changes no picture, so its card shows what it is: a slider, a dial, a switch,
/// a color and a point.
enum ControlsPicture {
    static func draw(width: Int, height: Int) -> CGImage? {
        guard let g = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: RenderEngine.colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let u = CGFloat(height) / 90, middle = CGFloat(width) / 2
        func color(_ hex: Int, _ a: CGFloat = 1) -> CGColor { CGColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: a) }
        let lilac = color(0xB48EF7), quiet = color(0x4A4360), light = color(0xF4EFFF)
        func line(_ points: [CGPoint], _ c: CGColor, _ w: CGFloat) {
            g.setStrokeColor(c); g.setLineWidth(w * u); g.setLineCap(.round); g.setLineJoin(.round)
            g.addLines(between: points)
            g.strokePath()
        }
        func disc(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ c: CGColor) { g.setFillColor(c); g.fillEllipse(in: CGRect(x: x - r * u, y: y - r * u, width: r * u * 2, height: r * u * 2)) }
        func ring(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ c: CGColor, _ w: CGFloat) { g.setStrokeColor(c); g.setLineWidth(w * u); g.strokeEllipse(in: CGRect(x: x - r * u, y: y - r * u, width: r * u * 2, height: r * u * 2)) }
        g.setFillColor(color(0x1B1824))
        g.fill([CGRect(x: 0, y: 0, width: width, height: height)])
        // The slider above, the others in a row below it.
        let top = 60 * u, row = 28 * u, from = middle - 50 * u, to = middle + 50 * u, knob = middle + 14 * u
        line([CGPoint(x: from, y: top), CGPoint(x: to, y: top)], quiet, 5)
        line([CGPoint(x: from, y: top), CGPoint(x: knob, y: top)], lilac, 5)
        disc(knob, top, 8, light)
        let dial = middle - 41 * u, box = middle - 14 * u, paint = middle + 13 * u, point = middle + 40 * u
        ring(dial, row, 10, quiet, 3)
        line([CGPoint(x: dial, y: row), CGPoint(x: dial + 6 * u, y: row + 7 * u)], lilac, 3.5)
        g.setFillColor(lilac)
        g.addPath(CGPath(roundedRect: CGRect(x: box - 10 * u, y: row - 10 * u, width: 20 * u, height: 20 * u), cornerWidth: 5 * u, cornerHeight: 5 * u, transform: nil))
        g.fillPath()
        line([CGPoint(x: box - 5 * u, y: row), CGPoint(x: box - 1.5 * u, y: row - 4 * u), CGPoint(x: box + 5 * u, y: row + 4.5 * u)], color(0x1A1228), 3)
        disc(paint, row, 11, color(0xFF7AB8))
        ring(point, row, 6, light, 2)
        for (x, y) in [(1.0, 0.0), (-1, 0), (0, 1), (0, -1)] as [(CGFloat, CGFloat)] { line([CGPoint(x: point + x * 6 * u, y: row + y * 6 * u), CGPoint(x: point + x * 11 * u, y: row + y * 11 * u)], light, 2) }
        return g.makeImage()
    }
}
