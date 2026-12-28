import Foundation

@main struct DailyCheckTests {
    static func main() throws {
        let fm = FileManager.default
        let home = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
        let old = LegacyAgent(home: home)
        defer { try? fm.removeItem(atPath: home) }
        try fm.createDirectory(at: old.url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let missing = try old.installed()
        precondition(!missing)
        let template = try String(contentsOfFile: "dev.puskai.tmignore.plist.in", encoding: .utf8)
        let text = template.replacingOccurrences(of: "@HOME@", with: home)
        try Data(text.utf8).write(to: old.url)
        let managed = try old.installed()
        precondition(managed)
        try Engine(home: home).locked {
            let backup = try old.archive()
            let restored = try Data(contentsOf: backup)
            precondition(!fm.fileExists(atPath: old.url.path) && restored == Data(text.utf8))
        }

        func expectConflict() throws {
            do { _ = try old.installed(); fatalError("accepted nonstandard legacy job") }
            catch is Problem {}
        }
        for change in [("--apply", "--undo"), ("<integer>12", "<integer>13"),
                       ("dev.puskai.tmignore", "another.agent"), ("</dict></plist>", "<key>RunAtLoad</key><true/></dict></plist>")] {
            let data = Data(text.replacingOccurrences(of: change.0, with: change.1).utf8)
            try data.write(to: old.url)
            try expectConflict()
            let after = try Data(contentsOf: old.url)
            precondition(after == data)
        }
        try fm.removeItem(at: old.url)
        try fm.createSymbolicLink(atPath: old.url.path, withDestinationPath: home + "/missing")
        try expectConflict()

        let data = try Data(contentsOf: URL(fileURLWithPath: "Resources/" + DailyCheck.plist))
        let job = try PropertyListSerialization.propertyList(from: data, format: nil) as! [String: Any]
        precondition(job["Label"] as? String == String(DailyCheck.plist.dropLast(6)))
        precondition(job["BundleProgram"] as? String == "Contents/MacOS/TMIgnore")
        precondition(job["ProgramArguments"] as? [String] == ["TMIgnore", "--apply"])
        precondition(job["StartCalendarInterval"] as? [String:Int] == ["Hour": 12, "Minute": 0])
        precondition(job["RunAtLoad"] == nil && job["KeepAlive"] == nil)
        print("PASS — daily schedule, legacy backups, custom jobs and symlinks")
    }
}
