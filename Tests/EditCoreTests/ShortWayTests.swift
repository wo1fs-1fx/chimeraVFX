@testable import EditCore
import Foundation
import Testing

/// Things that are done thousands of times for a single command are done a shorter way. It has to come out as it does the long way.
@Suite struct ShortWayTests {
    @Test func dates() {
        let f = ISO8601DateFormatter()
        for _ in 0..<3000 {
            let s = f.string(from: Date(timeIntervalSince1970: Double(Int.random(in: -11_000_000_000...253_402_300_799))))
            #expect(ISO.date(s) == f.date(from: s) && ISO.date(s) != nil, "\(s)")
        }
        for s in ["2024-02-29T00:00:00Z", "2000-02-29T23:59:59Z", "1970-01-01T00:00:00Z", "2026-12-31T23:59:59Z", "2026-02-29T10:00:00Z", "1900-02-29T10:00:00Z", "2026-04-31T10:00:00Z", "2026-13-01T10:00:00Z",
                  "2026-00-10T10:00:00Z", "2026-01-00T10:00:00Z", "2026-01-32T10:00:00Z", "2026-01-01T24:00:00Z", "2026-01-01T10:60:00Z", "2026-01-01T10:00:60Z", "2026-01-01T10:00:00z", "2026-01-01 10:00:00Z",
                  "2026-01-01T10:00:00+02:00", "2026-01-01T10:00:00.5Z", "2026-1-1T10:00:00Z", "+026-01-01T10:00:00Z", "２０２６-01-01T10:00:00Z", "2026-01-01", "", "today"] {
            #expect(ISO.date(s) == f.date(from: s), "\(s)")
        }
    }

    @Test func names() {
        let letters: [Character] = Array("abcXYZ019 -_./&'\"\\\t\n") + ["\r\n", "é", "e\u{301}", "ß", "İ", "ﬁ", "你", "😀", "٣", "²", "\u{0}", "\u{7f}"]
        for i in 0..<4000 {
            let s = String((0..<Int.random(in: 0...14)).map { _ in i % 2 == 0 ? letters[Int.random(in: 0..<21)] : letters.randomElement()! })
            #expect(Easing.key(s) == s.lowercased().filter { $0.isLetter || $0.isNumber }, "\(s.debugDescription)")
            #expect(SearchWords.plain(s) == s.precomposedStringWithCanonicalMapping.lowercased().split { !$0.isLetter && !$0.isNumber }.joined(separator: " "), "\(s.debugDescription)")
        }
    }

    @Test func namesInAFolder() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("names-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(Places.names(in: folder).isEmpty)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("Ordner", isDirectory: true), withIntermediateDirectories: true)
        for n in ["a.json", ".hidden", "Zoë’s Film 🎬.json", String(repeating: "x", count: 255)] { try Data().write(to: folder.appendingPathComponent(n)) }
        #expect(try Places.names(in: folder).sorted() == FileManager.default.contentsOfDirectory(atPath: folder.path).sorted())
        #expect(Places.names(in: folder).count == 5)
    }

    @Test func whichEffectsListen() {
        func hears(_ shader: String) -> Bool { EffectDef("t", "T", .blur, about: "", params: [], shader: shader).hears }
        #expect(hears("half4 a = half4(fx.loud);") && hears("fx.loud") && !hears("half4 a = half4(fx.lou);") && !hears("Fx.Loud fx .loud") && !hears(""))
    }
}
