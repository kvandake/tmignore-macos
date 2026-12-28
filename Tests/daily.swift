import Foundation

@main struct DailyCheckTests {
    static func main() throws {
        let fm = FileManager.default
        let home = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
        let old = UserAgent(home: home)
        defer { try? fm.removeItem(atPath: home) }
        try fm.createDirectory(at: old.url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let missing = try old.read() == nil
        precondition(missing)
        let template = try String(contentsOfFile: "dev.puskai.tmignore.plist.in", encoding: .utf8)
        let text = template.replacingOccurrences(of: "@HOME@", with: home)
        try Data(text.utf8).write(to: old.url)
        let original = try old.read()!
        precondition(original.time == .noon)
        try Engine(home: home).locked {
            let backup = try old.retire(original, loaded: false)
            let restored = try Data(contentsOf: backup)
            precondition(!fm.fileExists(atPath: old.url.path) && restored == Data(text.utf8))
        }

        func expectConflict() throws {
            do { _ = try old.read(); fatalError("accepted nonstandard legacy job") }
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
        let name = "test.tmignore." + UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        precondition(DailyTime.preferred(in: defaults) == .noon)
        for (h,m) in [(-1,5), (24,0), (12,60), (0,-1)] {
            precondition(DailyTime(hour: h, minute: m) == nil)
        }
        let program = Bundle.main.executableURL!.path
        for (h,m,display) in [(0,0,"00:00"), (9,5,"09:05"), (23,59,"23:59")] {
            let time = DailyTime(hour: h, minute: m)!
            time.remember(in: defaults)
            precondition(time.text == display && DailyTime.preferred(in: defaults) == time)
            let fields = old.definition(time: time, program: program)
            let payload = try PropertyListSerialization.data(fromPropertyList: fields, format: .xml, options: 0)
            try payload.write(to: old.url)
            let parsed = try old.read()!
            precondition(parsed.time == time && parsed.program == program)
            let saved = try old.retire(parsed, loaded: false)
            try old.restore(saved, loaded: false)
            let restored = try old.read()!
            precondition(restored.data == payload)
            for (field, value) in [("StartCalendarInterval", ["Hour": 23, "Minute": 60] as Any),
                                  ("StartCalendarInterval", ["Hour": 17, "Minute": 0, "Day": 2]),
                                  ("Program", "/usr/bin/true"), ("RunAtLoad", true)] {
                var altered = fields
                altered[field] = value
                try PropertyListSerialization.data(fromPropertyList: altered, format: .xml, options: 0).write(to: old.url)
                try expectConflict()
            }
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
