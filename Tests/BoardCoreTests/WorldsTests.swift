import Testing
@testable import BoardCore

@Test func newSessionsGetTheLeastUsedWorldAndKeepIt() {
    let first = Worlds.assign(["a", "b", "c", "d", "e"])
    #expect(Set(first.values) == Set(Worlds.all))
    // "b" closes and "f" opens: everyone else stays put and "f" takes the free world.
    let next = Worlds.assign(["a", "c", "d", "e", "f"], keeping: first)
    #expect(next["a"] == first["a"] && next["e"] == first["e"])
    #expect(next["f"] == first["b"])
    #expect(next["b"] == nil)
}
