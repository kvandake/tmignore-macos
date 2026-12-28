import Foundation

@main struct UnityTests {
    static func main() throws {
        let fm = FileManager.default
        let home = fm.currentDirectoryPath + "/tmignore-tests-" + UUID().uuidString
        defer { try? fm.removeItem(atPath: home) }
        let repo = home + "/projects/Test Game"
        let builds = repo + "/Builds"
        try fm.createDirectory(atPath: home, withIntermediateDirectories: false)
        let engine = Engine(home: home)
        let rule = "**/Builds/{Unity}/"
        func put(_ path: String, _ text: String = "") throws {
            try fm.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            try Data(text.utf8).write(to: URL(fileURLWithPath:path))
        }
        let apk = builds + "/QA/Test.apk", app = builds + "/0.1.1/Game.app"
        let zip = builds + "/0.1.1/Game.zip"
        let web = builds + "/WebGL", dd = builds + "/iOS-sim-dd"
        try put(repo + "/Game/Assets/scene.unity")
        try put(repo + "/Game/ProjectSettings/ProjectVersion.txt")
        try put(repo + "/.gitignore","/Builds/\n")
        try put(builds + "/QA/notes.md")
        try put(builds + "/QA/other.apk", "not an APK")
        try put(builds + "/iOS-sim/Classes/main.mm")
        try put(app + "/Contents/Resources/Data/boot.config")
        try put(app + "/Contents/Resources/Data/data.unity3d")
        try put(app + "/Contents/Frameworks/UnityPlayer.dylib")
        try put(app + "/Contents/Info.plist")
        try put(dd + "/info.plist")
        try put(dd + "/Build/Intermediates.noindex/XCBuildData/build.db")
        try put(dd + "/Build/Products/Release-iphonesimulator/UnityFramework.framework/UnityFramework")
        for ext in ["wasm","loader.js","framework.js","data"] { try put(web + "/Build/WebGL." + ext) }
        try put(web + "/index.html")
        let apkFiles = ["lib/arm64-v8a/libunity.so","assets/bin/Data/boot.config","AndroidManifest.xml","assets/bin/Data/data.unity3d"]
        for file in apkFiles { try put(home + "/" + file) }
        fm.changeCurrentDirectoryPath(home)
        _ = try command("/usr/bin/zip",["-q",apk] + apkFiles)
        fm.changeCurrentDirectoryPath(builds + "/0.1.1")
        _ = try command("/usr/bin/zip",["-qr",zip,"Game.app"])
        fm.changeCurrentDirectoryPath((home as NSString).deletingLastPathComponent)
        _ = try command("/usr/bin/git",["init","-q",repo])
        try put(repo + "/node_modules/.package-lock.json","{}")
        try put(repo + "/package.json","{}")
        try put(repo + "/.gitignore","/Builds/\n/node_modules/\n")
        try put(engine.config,rule + "\n**/node_modules/")
        func require(_ value: Bool, _ why: String) throws { if !value { throw Problem(why) } }
        let expected: Set<String> = [app,zip,apk,web,dd]
        let preview = try engine.previewProject(rule)
        try require(Set(preview.candidates.keys) == expected, "Unity output selection")
        let applied = try engine.locked { try engine.perform(.apply, approved: preview.candidates, only: rule) }
        try require(applied.changes == 5, "Unity file and folder flags")
        try require(try engine.excluded([repo + "/node_modules", builds + "/QA/notes.md",
                                         builds + "/iOS-sim/Classes/main.mm"]).isEmpty, "scope and Xcode guards")
        try put(app + "/.env")
        try put(dd + "/Build/player.db")
        try put(web + "/notes.md")
        _ = try command("/usr/bin/git",["-C",repo,"add","-f","Builds/QA/Test.apk"])
        try put(zip,"not a Unity archive")
        let second = try engine.run(.preview)
        try require(Set(second.pendingReturns.keys) == expected, "changed outputs must return")
        try require(try engine.run(.undo).changes == 5, "undo files and folders")
        try require(try engine.excluded(Array(expected)).isEmpty, "no leftover flags")
        print("PASS — Unity files, mixed folders, Xcode export, protected data, Git and undo")
    }
}
