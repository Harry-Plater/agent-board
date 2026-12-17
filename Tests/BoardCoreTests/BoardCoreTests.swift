import Foundation
import Testing
@testable import BoardCore

private func json(_ name: String, cwd: String, status: String = "idle", host: String? = "local_1") -> Data {
    var d: [String: Any] = ["pid": 42, "sessionId": "s-\(name)", "cwd": cwd, "name": name, "status": status]
    if let host { d["hostSessionId"] = host }
    return try! JSONSerialization.data(withJSONObject: d)
}

@Test func worktreesGroupUnderTheirProject() {
    let s = SessionReader.parse(json("7d", cwd: "/Users/h/Desktop/Claude/A1 Sports/.claude/worktrees/jolly-abc"))!
    #expect(s.project == "A1 Sports")
    #expect(SessionReader.parse(json("x", cwd: "/Users/h/Stock Watch"))!.project == "Stock Watch")
}

@Test func busyStatusAndLinks() {
    let s = SessionReader.parse(json("a", cwd: "/p", status: "busy"))!
    #expect(s.busy)
    #expect(s.openURL.absoluteString == "claude://code/local_1")
    let t = SessionReader.parse(json("b", cwd: "/p", host: nil))!
    #expect(t.openURL.absoluteString == "claude://code/continue?session=s-b")
}

@Test func emptyNameFallsBackToFolder() {
    let s = SessionReader.parse(json("", cwd: "/Users/h/Stock Watch"))!
    #expect(s.name == "Stock Watch")
}

@Test func junkIsIgnored() {
    #expect(SessionReader.parse(Data("not json".utf8)) == nil)
    #expect(SessionReader.parse(Data("{\"pid\":1}".utf8)) == nil)
}

@Test func readSkipsDeadProcessesAndOtherFiles() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    try json("live", cwd: "/p").write(to: dir.appendingPathComponent("42.json"))
    try Data("secret".utf8).write(to: dir.appendingPathComponent("42.abc.key"))
    #expect(SessionReader.read(folder: dir, isAlive: { _ in true }).map(\.name) == ["live"])
    #expect(SessionReader.read(folder: dir, isAlive: { _ in false }).isEmpty)
}

@Test func projectsWithWorkComeFirst() {
    let s = [("b2", "/B", "idle"), ("a1", "/A", "idle"), ("b1", "/B", "busy")]
        .map { SessionReader.parse(json($0.0, cwd: $0.1, status: $0.2))! }
    let g = group(s)
    #expect(g.map(\.name) == ["B", "A"])
    #expect(g[0].working.map(\.name) == ["b1"])
    #expect(g[0].idle.map(\.name) == ["b2"])
}

@Test func springSettlesOnTarget() {
    var s = Spring(0)
    s.aim(100, give: true)
    for _ in 0..<240 { s.step(1.0 / 120) }
    #expect(abs(s.x - 100) < 0.5)
    var r = Spring(0)
    r.aim(50, give: false)
    r.step(1.0 / 120, reduceMotion: true)
    #expect(r.x == 50)
}

@Test func springWithoutGiveNeverOvershoots() {
    var s = Spring(0)
    s.aim(100, give: false)
    var most = 0.0
    for _ in 0..<480 { s.step(1.0 / 120); most = max(most, s.x) }
    #expect(most <= 100.001)
}

@Test func rubberBandResists() {
    #expect(soften(50, 0, 100, dimension: 500) == 50)
    let past = soften(200, 0, 100, dimension: 500)
    #expect(past > 100 && past < 200)
    #expect(project(velocity: 1000) > 0)
}
