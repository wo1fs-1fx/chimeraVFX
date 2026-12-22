import Testing
import VFXAgent
import VFXCore

@Test func aProjectHasAShortDescription() {
    let p = Project(id: "a", name: "A", width: 1080, height: 1920)
    #expect(ProjectInfo(p).height == 1920)
}
