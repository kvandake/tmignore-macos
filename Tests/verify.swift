import Foundation
@main struct Verify {
    static func main() throws {
        let engine = Engine()
        let old = try engine.records()
        let matches = engine.matching(old)
        print("Tracked \(old.count) verified identities \(matches.count)")
        let preview = try engine.run(.preview)
        print(preview.message)
        for path in preview.candidates.keys.sorted().prefix(5) { print(path) }
    }
}
