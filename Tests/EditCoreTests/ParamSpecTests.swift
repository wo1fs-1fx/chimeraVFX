@testable import EditCore
import Testing

/// When a setting is shown.
@Suite struct ConditionTests {
    @Test func choicesAndSwitches() {
        let c = ParamSpec.percent("soft", "Softness", 20).when("mode", "fade", "true").condition
        #expect(c?.holds(.text("fade")) == true && c?.holds(.bool(true)) == true)
        #expect(c?.holds(.text("cut")) == false && c?.holds(.bool(false)) == false)
        #expect(c?.words == "mode fade or true")
    }

    @Test func numbersAwayFromZero() {
        let c = ParamSpec.angle("angle", "Direction", 0).when("drift", over: 0).condition
        #expect(c?.holds(.number(0)) == false && c?.holds(.number(-3)) == true && c?.holds(.number(0.5)) == true)
        #expect(c?.holds(.point(Vec2(0, 0))) == false && c?.holds(.point(Vec2(0, -2))) == true)
        #expect(c?.words == "drift other than 0")
        #expect(ParamSpec.angle("angle", "Direction", 0).when("drift", over: 5).condition?.holds(.number(5)) == false)
    }
}
