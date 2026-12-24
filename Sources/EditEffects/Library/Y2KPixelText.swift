import EditCore

/// Letters made of square pixels, as on early cameras and phones. On a `.glyphs` sheet each letter becomes twelve quarter block
/// characters that hold two by two of its pixels, so shaders read them exactly at every size of the picture and draw them anywhere.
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

    /// The sheet for up to twenty letters. `ink` below reads it.
    static func pixelText(_ text: String) -> (letters: String, font: String) {
        // In the order of four bits: top left, top right, bottom left, bottom right.
        let quarters = Array(" ▗▖▄▝▐▞▟▘▚▌▙▀▜▛█")
        var out = ""
        for letter in text.uppercased().prefix(20) {
            let rows = (pixelLetters[letter] ?? [0, 0, 0, 0, 0, 0, 0]).map { Int($0) << 1 } + [0]
            for y in 0..<4 { for x in [4, 2, 0] { out.append(quarters[(rows[y * 2] >> x & 3) * 4 + (rows[y * 2 + 1] >> x & 3)]) } }
        }
        return (out, "Menlo")
    }

    /// ink: is there ink at pixel q of the text in asset i? Letters are 5 wide and 7 high and stand 6 apart. letters: how many there are.
    static let ink = """
    static float letters(FX fx, int i) { return float(fx.auxT[i].get_width() / 768); }
    static float ink(FX fx, int i, float2 q) {
      int2 b = int2(floor(q)); int n = b.x / 6; b.x -= n * 6; if (any(q < 0.0) || b.y > 6 || float(n) >= letters(fx, i)) return 0.0;
      // Characters stand in squares of 64 pixels; their quarters meet in the middle.
      return step(0.5, fx.auxT[i].read(uint2((n * 12 + b.y / 2 * 3 + b.x / 2) * 64 + (b.x % 2 == 0 ? 23 : 41), b.y % 2 == 0 ? 22 : 50)).a);
    }

    """
}
