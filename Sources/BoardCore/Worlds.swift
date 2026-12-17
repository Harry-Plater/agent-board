/// Which world each session's explorer is in. A session keeps its world for as long as it's open.
public enum Worlds {
    public static let all = ["climb", "jungle", "sea", "snow", "space"]   // the names in Resources/scenes.js

    /// Gives each new session the world fewest others have, so neighbours look different.
    public static func assign(_ ids: [String], keeping old: [String: String] = [:]) -> [String: String] {
        var out = old.filter { ids.contains($0.key) }
        for id in ids where out[id] == nil {
            out[id] = all.min { a, b in out.values.filter { $0 == a }.count < out.values.filter { $0 == b }.count }
        }
        return out
    }
}
