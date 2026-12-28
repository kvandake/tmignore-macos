import Foundation

func check(_ value: Bool, _ why: String) throws {
    if !value { throw Problem(why) }
}

@main struct Smoke {
    static func main() throws {
        if FileManager.default.fileExists(atPath: ".tmignore") {
            let template = try RuleFile(String(contentsOfFile: ".tmignore", encoding: .utf8))
            try check(template.custom.isEmpty && template.folders.isEmpty && !template.active.contains(DotNet.rule),
                      "no personal paths or smart exclusions by default")
            try check(Set(Engine.rules.filter { $0.hasPrefix("**/") }) == Set(ProjectRule.titles.keys), "smart rule coverage")
            for rule in Engine.rules {
                try check(template.source.components(separatedBy: "\n").filter { $0 == rule || $0 == "# " + rule }.count == 1,
                          "missing or duplicate built-in " + rule)
            }
        }
        let home = FileManager.default.currentDirectoryPath + "/tmignore-tests-" + UUID().uuidString
        let fm = FileManager.default
        defer { try? fm.removeItem(atPath: home) }
        let repo = home + "/projects/With spaces"
        let target = repo + "/node_modules"
        let manual = repo + "/.next"
        func folder(_ path: String) throws { try fm.createDirectory(atPath: path, withIntermediateDirectories: true) }
        func write(_ p: String, _ s: String = "") throws { try Data(s.utf8).write(to: URL(fileURLWithPath:p)) }
        func setFlag(_ p: String, _ flag: Bool) throws {
            var url = URL(fileURLWithPath:p)
            var v = URLResourceValues()
            v.isExcludedFromBackup = flag
            try url.setResourceValues(v)
        }
        try folder(target)
        try write(repo + "/.gitignore", "node_modules/\n.next/\n.turbo/\n.nuxt/\n")
        try write(target + "/.package-lock.json", "{}")
        try folder(manual + "/cache")
        let engine = Engine(home: home)
        let defaults = URL(fileURLWithPath: ".tmignore")
        try engine.prepareFirstLaunch(template: defaults)
        try check(try engine.ruleFile().source == String(contentsOf: defaults, encoding: .utf8), "seed default rules")
        try write(engine.config, "# custom")
        try engine.prepareFirstLaunch(template: defaults)
        try check(try engine.ruleFile().source == "# custom", "preserve user rules")
        try fm.removeItem(atPath: engine.config)
        let missing = home + "/missing"
        try fm.createSymbolicLink(atPath: engine.config, withDestinationPath: missing)
        try engine.prepareFirstLaunch(template: defaults)
        try check(!fm.fileExists(atPath: missing) && (try? fm.destinationOfSymbolicLink(atPath: engine.config)) == missing,
                  "preserve dangling symlink")
        try fm.removeItem(atPath: engine.config)
        try folder(repo+"/.turbo/cache")
        try folder(repo+"/.nuxt")
        try folder(repo+"/obj")
        try folder(repo+"/Library")
        try write(repo+"/package.json","{}")
        try write(repo+"/.turbo/tracked")
        try write(repo+"/.nuxt/.env")
        try fm.createSymbolicLink(atPath: repo+"/.parcel-cache", withDestinationPath: repo+"/obj")
        _ = try command("/usr/bin/git",["init","-q",repo])
        _ = try command("/usr/bin/git",["-C",repo,"add","-f",".turbo/tracked"])
        try write(engine.config,Engine.rules.joined(separator:"\n"))
        try setFlag(manual,true)
        defer { try? setFlag(manual,false) }
        let preview = try engine.run(.preview)
        try check(Array(preview.candidates.keys) == [target], "preview and guards")
        try check(try engine.run(.apply).changes == 1, "apply")
        try check(try engine.run(.apply).changes == 0, "idempotence")
        try fm.moveItem(atPath: target, toPath:repo+"/old")
        try setFlag(repo+"/old",false)
        try folder(target)
        try write(target + "/.package-lock.json", "{}")
        try check(try engine.run(.apply, approved: preview.candidates).changes == 0, "replaced preview")
        try check(try engine.run(.apply).changes == 1, "recreate")
        try write(engine.config,"# **/node_modules/")
        try check(try engine.run(.restore).changes == 1, "disabled")
        try write(engine.config,"**/node_modules/\n**/.next/")
        try check(try engine.run(.apply).changes == 1, "reapply")
        try check(try engine.run(.undo).managed.isEmpty, "undo")
        try check(try engine.run(.preview).candidates.keys.sorted() == [target], "manual exclusion")
        let a = repo+"/cache-a"
        let b = repo+"/cache-b"
        let nested = repo+"/build/tmp"
        try folder(a)
        try folder(b)
        try folder(nested)
        try folder(repo+"/cache-secret/sub")
        try write(repo+"/cache-secret/sub/.env.production")
        try folder(home+"/projects/cache-root")
        try folder(repo+"/cache-code")
        try write(repo+"/cache-code/file")
        _ = try command("/usr/bin/git",["-C",repo,"add","-f","cache-code/file"])
        let config = "# My custom header\n# **/.next/\n**/node_modules/\n"
        try write(engine.config,config)
        let mask = try FolderMask("cache-*").name
        try check(try engine.previewMask(mask).candidates.keys.sorted() == [a,b], "custom glob")
        try check(try engine.previewMask("**/build/tmp").candidates.keys.sorted() == [nested], "nested mask")
        try check(try engine.previewMask("~/projects/With spaces/**/cache-?").checked == 2, "scoped mask")
        try check(try engine.previewMask("**/unmatched").checked == 0, "no matches")
        _ = try engine.changeRule(mask,enabled:true,expected:config)
        do {
            _ = try engine.changeRule(mask,enabled:false,expected:config)
            throw Problem("stale edit accepted")
        } catch let e as Problem where e.message.contains("изменился") {}
        let after = try engine.ruleFile()
        try check(after.source.hasPrefix(config) && after.custom == [mask], "preserve comments")
        try check(try engine.run(.apply).changes == 3, "custom apply")
        _ = try engine.changeRule("**/cache-a/",enabled:true,expected:after.source)
        let restored = try engine.changeRule(mask,enabled:false,expected:engine.ruleFile().source,restore:true)
        try check(restored == 1, "overlap preserved")
        try check(try engine.records()[a]?.rule == "**/cache-a/", "reassigned")
        try check(try engine.ruleFile().custom.contains(mask), "disabled retained")
        _ = try engine.changeRule(mask,enabled:nil,expected:engine.ruleFile().source)
        try check(try !engine.ruleFile().custom.contains(mask), "delete custom")
        _ = try engine.changeRule("**/node_modules/", enabled:false, expected:engine.ruleFile().source)
        try check(try engine.run(.restore).changes == 1, "disable built-in")
        _ = try engine.changeRule("**/node_modules/", enabled:true, expected:engine.ruleFile().source)
        try check(try engine.ruleFile().active.contains("**/node_modules/"), "enable built-in")
        try check(try engine.run(.undo).changes == 1, "custom undo")
        for bad in ["**/", "**/*/", "~/.ssh/", "../cache", ".git", "/root", "foo\nbar", "~/projects/example/"] {
            try check((try? FolderMask(bad)) == nil, "invalid mask " + bad)
        }
        for i in 1...66 { try folder(repo + "/generated-\(i)") }
        try write(engine.config,"**/generated-*/")
        try check(try engine.run(.apply).changes == 66, "batch apply")
        try check(try engine.run(.undo).changes == 66, "batch restore")
        try write(engine.config,"**/*/")
        do { _ = try engine.run(.apply); throw Problem("invalid rule accepted") }
        catch let error as Problem where error.message.contains("Неизвестное") {}
        try setFlag(manual,false)
        try write(engine.config, "# original\n")
        let path = home + "/Other/Игра #1 [тест] *"
        try folder(path + "/Config")
        let other = home + "/Other/Игра #1 [тест] ABC"
        try folder(other)
        let plan = try engine.planFolder(path)
        try check(plan.action == .exclude, "fresh folder")
        try engine.confirmFolder(plan)
        try check(try engine.excluded([other,path]) == Set([path]), "literal path only")
        try check(try engine.ruleFile().folders == [plan.folder.rule], "config literal")
        try check(try engine.run(.apply).changes == 0, "daily idempotence")
        try check((try? engine.planFolder(path+"/Config")) == nil, "inherited exclusion")
        try check((try? engine.planFolder(path)) == nil, "duplicate")
        let exactRule = plan.folder.rule
        _ = try engine.changeRule(exactRule,enabled:false,expected:engine.ruleFile().source)
        try check(try engine.ruleFile().folders == [exactRule] && plan.folder.hasLocalMark, "keep on disable")
        let retained = try engine.planFolder(path)
        try check(retained.action == .keep, "already managed")
        try engine.confirmFolder(retained)
        _ = try engine.changeRule(exactRule, enabled:nil,expected:engine.ruleFile().source,restore:true)
        try check(try engine.excluded([path]).isEmpty && engine.records().isEmpty, "remove exact")
        try setFlag(path,true)
        let external = try engine.planFolder(path)
        try check(external.action == .adopt, "explicit adoption needed")
        try check(try engine.run(.undo).changes == 0 && external.folder.hasLocalMark, "external untouched")
        try engine.confirmFolder(external)
        try check(try engine.records()[path] == external.record && external.folder.hasLocalMark, "adopt")
        try check(try engine.run(.undo).changes == 1, "restore adopted")
        try fm.moveItem(atPath:path, toPath:path+"-old")
        try check(try engine.run(.apply).changes == 0, "missing")
        try folder(path)
        try check(try engine.run(.apply).changes == 1, "recreated exact")
        _ = try engine.changeRule(exactRule,enabled:false,expected:engine.ruleFile().source,restore:true)
        try check(!plan.folder.hasLocalMark, "disable and restore")
        let stale = try engine.planFolder(path)
        try fm.moveItem(atPath:path,toPath:path+"-replaced")
        try folder(path)
        do { try engine.confirmFolder(stale); throw Problem("stale plan accepted") }
        catch let e as Problem where e.message.contains("изменились") {}
        let link = home + "/link"
        try fm.createSymbolicLink(atPath:link,withDestinationPath:path)
        for bad in [link,engine.config,"/","relative",path+"/../Config",path+"\n**/masked/"] {
            try check((try? engine.planFolder(bad)) == nil, "invalid folder " + bad)
        }
        try check(try engine.ruleFile().source.hasPrefix("# original\n"), "preserve config")
        print("PASS — exact paths, adoption, inheritance, recreation, disabled, stale and invalid paths")
        let project = repo + "/Сервис тест"
        let debug = project + "/bin/Debug"
        let release = project + "/bin/Release"
        let configFile = home + "/.tmignore"
        try folder(project)
        try write(project + "/App.csproj")
        try write(configFile, DotNet.rule)
        for variant in ["Debug", "Release", "Publish"] {
            let bin = project + "/bin/" + variant + "/net9.0"
            let obj = project + "/obj/" + variant + "/net9.0"
            try folder(bin)
            try folder(obj)
            try write(bin + "/App.dll")
            try write(obj + "/App.csproj.FileListAbsolute.txt", bin + "/App.dll\n" + bin + "/data.db\n")
        }
        try check(try engine.previewProject(DotNet.rule).candidates.isEmpty, "requires Git ignore")
        try write(repo + "/.gitignore", "bin/\n")
        try check(try engine.previewProject(DotNet.rule).candidates.keys.sorted() == [debug,release], "Debug and Release only")
        try write(debug + "/net9.0/data.db")
        try write(release + "/net9.0/note.txt")
        try check(try engine.run(.preview).candidates.isEmpty, "listed database and unlisted file")
        try fm.removeItem(atPath: debug + "/net9.0/data.db")
        try fm.removeItem(atPath: release + "/net9.0/note.txt")
        try write(debug + "/net9.0/.env.test")
        try fm.createSymbolicLink(atPath: release + "/net9.0/link", withDestinationPath: target)
        try check(try engine.run(.preview).candidates.isEmpty, "nested secret and symlink")
        try fm.removeItem(atPath: debug + "/net9.0/.env.test")
        try fm.removeItem(atPath: release + "/net9.0/link")
        _ = try command("/usr/bin/git",["-C",repo,"add","-f","Сервис тест/bin/Release/net9.0/App.dll"])
        try check(try engine.run(.preview).candidates.keys.sorted() == [debug], "tracked output protected")
        try check(try engine.run(.apply).changes == 1, "apply smart rule")
        try check(try engine.run(.apply).changes == 0, "smart rule idempotence")
        try write(debug + "/important.txt")
        try check(try engine.run(.preview).returned == 0 && engine.excluded([debug]).contains(debug), "preview read only")
        try check(try engine.run(.apply).returned == 1 && engine.excluded([debug]).isEmpty, "automatic restore")
        try fm.removeItem(atPath: debug + "/important.txt")
        try check(try engine.run(.apply).changes == 1, "clean build eligible again")
        try write(configFile, "# " + DotNet.rule)
        try check(try engine.run(.restore).changes == 1, "disable .NET")
        try fm.removeItem(atPath: project + "/obj/Debug")
        try check(try engine.previewProject(DotNet.rule).candidates.isEmpty, "missing manifest")
        try write(repo + "/.gitignore", "__pycache__/\n.pnpm-store/\n.pytest_cache/\n")
        let py = repo + "/__pycache__"
        let store = repo + "/.pnpm-store"
        try folder(py)
        try folder(store + "/v10/files")
        try folder(repo + "/.pytest_cache")
        try write(py + "/main.pyc")
        try write(configFile, "**/__pycache__/\n**/.pnpm-store/\n**/.pytest_cache/")
        try check(try engine.run(.preview).candidates.keys.sorted() == [store,py], "cache markers")
        try write(py + "/source.py")
        try write(store + "/v10/files/.env")
        try write(repo + "/.pytest_cache/CACHEDIR.TAG", "Signature: 8a477f597d28d172789f06886806bc55")
        try check(try engine.run(.preview).candidates.keys.sorted() == [repo + "/.pytest_cache"], "cache guards")
        print("PASS — .NET manifests, Git, unknown data, automatic restore, opt-out and cache markers")
        let cargo = repo + "/target"
        let tag = "Signature: 8a477f597d28d172789f06886806bc55"
        try write(repo + "/.gitignore", "node_modules/\ntarget/\n")
        try write(configFile, "**/node_modules/\n**/target/")
        try folder(cargo + "/debug/.fingerprint")
        try folder(cargo + "/debug/deps")
        try write(cargo + "/CACHEDIR.TAG", tag)
        try check(try engine.previewProject("**/target/").checked == 0, "missing Cargo.toml")
        try write(repo + "/Cargo.toml")
        try write(cargo + "/CACHEDIR.TAG", "not a cache")
        try check(try engine.previewProject("**/target/").checked == 0, "invalid cache signature")
        try write(cargo + "/CACHEDIR.TAG", tag)
        try write(cargo + "/important.txt")
        try check(try engine.previewProject("**/target/").checked == 0, "unknown output")
        try fm.removeItem(atPath: cargo + "/important.txt")
        try fm.removeItem(atPath: target + "/.package-lock.json")
        try check(try engine.previewProject("**/node_modules/").checked == 0, "package.json alone insufficient")
        try write(target + "/.modules.yaml")
        try folder(target + "/@scope/pkg")
        try write(target + "/@scope/pkg/package.json", "{}")
        try fm.createSymbolicLink(atPath: target + "/workspace", withDestinationPath: repo)
        try check(try engine.run(.preview).candidates.keys.sorted() == [target,cargo], "pnpm and Cargo")
        try write(target + "/notes.txt")
        try check(try engine.previewProject("**/node_modules/").checked == 0, "loose user file in node_modules")
        try fm.removeItem(atPath: target + "/notes.txt")
        try check(try engine.run(.apply).changes == 2, "apply project rules")
        try write(target + "/@scope/pkg/.env.development")
        try write(cargo + "/debug/deps/local.sqlite")
        let unsafe = try engine.run(.preview)
        try check(Set(unsafe.pendingReturns.keys) == [target, cargo] && unsafe.returned == 0, "preview omits pending returns")
        try check(try engine.excluded([target,cargo]).count == 2, "preview changed exclusion flags")
        try check(try engine.run(.apply).returned == 2 && engine.excluded([target,cargo]).isEmpty, "auto restore unsafe projects")
        try fm.removeItem(atPath: target + "/@scope/pkg/.env.development")
        try fm.removeItem(atPath: cargo + "/debug/deps/local.sqlite")
        try write(repo + "/.gitignore", "target/\n")
        _ = try command("/usr/bin/git",["-C",repo,"add","-f","target/CACHEDIR.TAG"])
        try check(try engine.run(.preview).checked == 0, "tracked or not ignored")
        try check(try engine.excluded([manual]).isEmpty, "no unrelated changes")
        print("PASS — Node, Rust, Git guards, nested secrets, marker validation and automatic restore")
        try fm.removeItem(atPath:home)
        print("PASS — preview, Git, secrets, symlinks, repeated runs, replacement, restore, undo, invalid rules")
    }
}
