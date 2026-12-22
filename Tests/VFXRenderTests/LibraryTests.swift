import Testing
import VFXCore
import VFXEffects
@testable import VFXRender

/// Finds mistakes in every effect that ships. One case for each category, side by side: compiling a few hundred shaders takes a while.
@Suite struct LibraryTests {
    init() { EffectLibrary.install() }

    @Test(arguments: EffectCategory.allCases) func inOrder(_ category: EffectCategory) {
        for d in EffectLibrary.all where d.category == category {
            let problems = Lab.problems(d)
            #expect(problems.isEmpty, "\(d.id): \(problems)")
        }
    }

    @Test func nothingTwice() {
        let all = EffectLibrary.all
        #expect(Set(all.map(\.id)).count == all.count)
        #expect(Set(all.map(\.name)).count == all.count)
    }
}
