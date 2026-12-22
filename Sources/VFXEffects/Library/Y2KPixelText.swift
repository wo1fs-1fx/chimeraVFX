import VFXCore

/// Letters made of square pixels, as on early cameras and phones. `.lines` draws them once into the corner of a clear picture
/// (one block character for every two pixels), and shaders read single pixels from there: sharp at any size, anywhere.
extension Y2KEffects {
    /// Letters are 5 wide and 7 high: a letter, then seven rows of five bits as two hex digits each.
    private static let pixelLetters: [Character: [UInt8]] = {
        let table = """
        A0E11111F111111 B1E11111E11111E C0E11101010110E D1E11111111111E E1F10101E10101F F1F10101E101010 G0E11101711110F H1111111F111111 I0E04040404040E \
        J0702020202120C K11121418141211 L1010101010101F M111B1515111111 N11191513111111 O0E11111111110E P1E11111E101010 Q0E11111115120D R1E11111E141211 \
        S0F10100E01011E T1F040404040404 U1111111111110E V11111111110A04 W11111115151B11 X11110A040A1111 Y11110A04040404 Z1F01020408101F \
        00E11111111110E 1040C040404040E 20E11010204081F 30E11010601110E 402060A121F0202 51F101E0101110E 60608101E11110E 71F010204080808 80E11110E11110E 90E11110F01020C \
        .00000000000C0C ,000000000C0408 :000C0C000C0C00 /00010204081000 -0000000E000000 '0C040800000000 !04040404000004 ?0E110102040004 %18190204081303 +0004041F040400 \
        (02040808080402 )08040202020408 _0000000000001F =00001F001F0000 >08040201020408 <02040810080402 &0C12140815120D #0A0A1F0A1F0A0A *0004150E150400 ♥000A1F1F0E0400
        """
        var all: [Character: [UInt8]] = [:]
        for word in table.split(separator: " ") {
            let bits = Array(word.dropFirst())
            all[word.first!] = stride(from: 0, to: bits.count - 1, by: 2).map { UInt8(String(bits[$0...($0 + 1)]), radix: 16) ?? 0 }
        }
        return all
    }()

    /// Rows of pixel text, each `columns` letters long; those in `right` end at the right. `ink` below reads them.
    static func pixelText(_ rows: [String], columns: Int, right: Set<Int> = []) -> EffectAsset.Line {
        var out: [String] = []
        for (n, row) in rows.enumerated() {
            let cut = String(row.uppercased().prefix(columns)), space = String(repeating: " ", count: columns - cut.count)
            let letters = (right.contains(n) ? space + cut : cut + space).map { pixelLetters[$0] ?? [] }
            for pair in 0..<4 {
                var line = ""
                for l in letters {
                    let above = pair * 2 < l.count ? l[pair * 2] : 0, below = pair * 2 + 1 < l.count ? l[pair * 2 + 1] : 0
                    for bit in (0..<5).reversed() {
                        let a = above >> UInt8(bit) & 1, b = below >> UInt8(bit) & 1
                        line += a == 1 ? (b == 1 ? "\u{2588}" : "\u{2580}") : (b == 1 ? "\u{2584}" : " ")
                    }
                    line += " "
                }
                out.append(line)
            }
        }
        return .init(out.joined(separator: "\n"), at: Vec2(0, 0), size: 8.6 / 0.60205, font: "Menlo", weight: 400)
    }

    /// ink: is there ink at a pixel of the text in asset i? Letters stand 6 apart, rows 8 apart.
    static let ink = """
    static float ink(FX fx, int i, float2 q) { return step(0.5, fx.aux(i, (floor(q) + 0.5) * float2(8.6, 8.571) * fx.px / fx.size).a); }

    """
}
