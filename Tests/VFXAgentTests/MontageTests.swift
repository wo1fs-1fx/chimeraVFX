import Testing
@testable import VFXAgent
import VFXCore

/// A montage from files that aren't in the project yet: they have no ids to tell them apart by.
struct MontageTests {
    @Test func filesStraightFromTheDisk() throws {
        let b = try Bench.trip()
        b.ok(["op": "cut_to_beat", "music": .string(Material.song.path), "media": [.string(Material.beach.path), .string(Material.sunset.path)], "duration": 6])
        let p = try b.project, shots = p.mainComp.clips.filter { $0.lane == 0 }
        #expect(p.media.count == 3 && Set(p.media.map(\.id)).count == 3)
        #expect(Set(shots.compactMap { p.item($0.media)?.path }) == [Material.beach.path, Material.sunset.path])
        #expect(p.mainComp.clips.contains { $0.kind == .audio && p.item($0.media)?.path == Material.song.path })
    }
}
