import Foundation
import Darwin

struct Problem: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

enum Mode: String {
    case preview = "--preview", apply = "--apply", restore = "--restore-disabled", undo = "--undo"
    var restoring: Bool { self == .restore || self == .undo }
}

// Keep the original JSON representation [rule, [inode, birthTime]].
struct Record: Codable, Equatable {
    var rule: String
    let inode: UInt64
    let birth: Double

    init(_ rule: String, _ info: stat) {
        self.rule = rule
        inode = info.st_ino
        birth = Double(info.st_birthtimespec.tv_sec) + Double(info.st_birthtimespec.tv_nsec) / 1e9
    }
    init(from decoder: Decoder) throws {
        var row = try decoder.unkeyedContainer()
        rule = try row.decode(String.self)
        var id = try row.nestedUnkeyedContainer()
        inode = try id.decode(UInt64.self)
        birth = try id.decode(Double.self)
    }
    func encode(to encoder: Encoder) throws {
        var row = encoder.unkeyedContainer()
        try row.encode(rule)
        var id = row.nestedUnkeyedContainer()
        try id.encode(inode)
        try id.encode(birth)
    }
    func matches(_ other: Record?) -> Bool {
        guard let other else { return false }
        return rule == other.rule && inode == other.inode && abs(birth - other.birth) < 0.000001
    }
}
typealias Inventory = [String: Record]

struct ResultSet {
    var checked = 0
    var candidates = Inventory()
    var managed = Inventory()
    var changes = 0
    var returned = 0
    var pendingReturns = Inventory()
    var warnings = 0
    var message: String {
        "checked=\(checked) pending=\(candidates.count) changed=\(changes) returned=\(returned) pendingReturn=\(pendingReturns.count) managed=\(managed.count) warnings=\(warnings)"
    }
}

func command(_ executable: String, _ arguments: [String], timeout: Double = 90, emptyOnExit: Int32? = nil) throws -> Data {
    let job = Process(), pipe = Pipe()
    job.executableURL = URL(fileURLWithPath: executable)
    job.arguments = arguments
    job.standardOutput = pipe
    job.standardError = FileHandle.nullDevice
    job.standardInput = FileHandle.nullDevice
    try job.run()
    let timer = DispatchWorkItem { if job.isRunning { job.terminate() } }
    DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: timer)
    defer { timer.cancel() }
    let data = try pipe.fileHandleForReading.readToEnd() ?? Data()
    job.waitUntilExit()
    if job.terminationReason == .exit, job.terminationStatus == emptyOnExit { return Data() }
    guard job.terminationStatus == 0 else { throw Problem("Ошибка \(executable) (\(job.terminationStatus))") }
    return data
}

final class Engine {
    static let rules = [
        "**/node_modules/", "**/.next/", "**/.turbo/", "**/.nuxt/", "**/.angular/cache/",
        "**/.parcel-cache/", "**/obj/", "**/target/", "**/Library/", "**/build/intermediates/",
        "**/.gradle/caches/", DotNet.rule, UnityOutput.rule, "**/.pnpm-store/", "**/.svelte-kit/",
        "**/__pycache__/", "**/.pytest_cache/", "**/.mypy_cache/", "**/.ruff_cache/",
        "~/.gradle/wrapper/dists/", "~/.m2/wrapper/dists/", "~/.local/share/NuGet/http-cache/",
        "~/.cache/codex-runtimes/", "~/Library/Developer/Xcode/iOS DeviceSupport/",
        "~/Library/Android/sdk/", "~/.cache/uv/", "~/.cache/node/", "~/.cache/prisma/",
        "~/.npm/_cacache/", "~/.npm/_npx/", "~/.nuget/packages/", "~/.gradle/caches/",
        "~/.codex/cache/", "~/Library/pnpm/store/", "~/Library/Developer/Xcode/DerivedData/",
        "~/Library/Application Support/Steam/steamapps/downloading/"
    ]
    let home: String
    let fm = FileManager.default
    let device: dev_t
    var config: String { home + "/.tmignore" }
    var stateDir: String { home + "/.local/state/tmignore" }
    var state: String { stateDir + "/managed.json" }
    var log: String { home + "/Library/Logs/tmignore.log" }
    var roots: [String] { [home + "/projects", home + "/.codex/worktrees"] }
    private var warnings = 0

    init(home: String = FileManager.default.homeDirectoryForCurrentUser.path) {
        self.home = home
        var info = stat()
        lstat(home, &info)
        device = info.st_dev
    }

    func note(_ text: String) throws {
        let url = URL(fileURLWithPath: log)
        if !fm.fileExists(atPath: log) { try Data().write(to: url, options: .withoutOverwriting) }
        let stream = try FileHandle(forWritingTo: url)
        defer { try? stream.close() }
        try stream.seekToEnd()
        let date = ISO8601DateFormatter.string(from: Date(), timeZone: .current, formatOptions: [.withInternetDateTime])
        try stream.write(contentsOf: Data("\(date) \(text)\n".utf8))
    }
    private func warn(_ text: String) {
        warnings += 1
        try? note("WARN " + text)
    }

    func records() throws -> Inventory {
        guard fm.fileExists(atPath: state) else { return [:] }
        return try JSONDecoder().decode(Inventory.self, from: Data(contentsOf: URL(fileURLWithPath: state)))
    }
    func save(_ items: Inventory) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes]
        try encoder.encode(items).write(to: URL(fileURLWithPath: state), options: .atomic)
    }

    func identity(_ path: String, _ rule: String) -> Record? {
        var info = stat()
        let explicit = ExactFolder.parse(rule)?.path == path
        let kind = rule == UnityOutput.rule && UnityOutput.archive(path) ? S_IFREG : S_IFDIR
        guard lstat(path, &info) == 0, info.st_mode & S_IFMT == kind,
              explicit || (info.st_dev == device && info.st_uid == getuid()),
              let actual = realpath(path, nil) else { return nil }
        defer { free(actual) }
        guard String(cString: actual) == path else { return nil }
        if explicit {
            let url = URL(fileURLWithPath: path, isDirectory: true)
            guard (try? url.resourceValues(forKeys: [.isVolumeKey]).isVolume) == false else { return nil }
        }
        return Record(rule, info)
    }

    private func discover(_ rules: Set<String>) throws -> Inventory {
        let exact = rules.compactMap(ExactFolder.parse)
        let active = rules.filter { !$0.hasPrefix(ExactFolder.prefix) }
        let custom = try active.subtracting(Self.rules).sorted().map { try FolderMask($0) }
        let customOnly = !custom.isEmpty && custom.count == active.count
        var found = Inventory(), repos = [String: Inventory]()
        var masks = [String: String]()
        for rule in Self.rules where rule != DotNet.rule && rule != UnityOutput.rule && rule.hasPrefix("**/") {
            masks[String(rule.split(separator: "/")[1])] = rule
        }
        let skip: Set<String> = [".git",".venv",".local","Pods",".idea",".vscode",".yarn","vendor",
            "dist","coverage","artifacts",".cache","out","DerivedData","bin",
            "TestResults",".build",".swiftpm","venv",".terraform"]
        func consider(_ path: String, _ rule: String, _ repo: String?) {
            guard let item = identity(path, rule) else { return }
            if [".git",".env",".env.local"].contains(where: { fm.fileExists(atPath: path+"/"+$0) }) {
                warn("protected files, skip " + path)
                return
            }
            if let repo { repos[repo, default: [:]][path] = item }
            else { found[path] = item }
        }
        func walk(_ base: String, _ parent: String?, _ root: String) throws {
            try Task.checkCancellation()
            if customOnly {
                let relative = String(base.dropFirst(root.count + 1))
                if !custom.contains(where: { $0.mayContainMatch(relative, root: scope(root)) }) { return }
            }
            let names: Set<String>
            do { names = Set(try fm.contentsOfDirectory(atPath: base)) }
            catch where !fm.fileExists(atPath: base) { return }
            let repo = names.contains(".git") ? base : parent
            for name in names where !FolderMask.protected(name) {
                if name == "bin", active.contains(DotNet.rule), let repo,
                   names.contains(where: DotNet.project) {
                    for config in DotNet.configurations {
                        let path = base + "/bin/" + config
                        if identity(path, DotNet.rule) != nil && DotNet.safe(path) {
                            consider(path, DotNet.rule, repo)
                        }
                    }
                }
                if skip.contains(name) && custom.isEmpty { continue }
                let p = base + "/" + name
                var info = stat()
                guard lstat(p, &info) == 0, info.st_mode & S_IFMT == S_IFDIR, info.st_dev == device else { continue }
                let relative = String(p.dropFirst(root.count + 1))
                if name == "Builds", active.contains(UnityOutput.rule), let repo,
                   !fm.fileExists(atPath: p + "/.git") {
                    for output in UnityOutput.candidates(p) {
                        if identity(output, UnityOutput.rule) != nil && ProjectRule.safe(output, rule: UnityOutput.rule) {
                            consider(output, UnityOutput.rule, repo)
                        }
                    }
                }
                if let rule = masks[name], active.contains(rule), let repo {
                    let output = base + rule.dropFirst(2).dropLast()
                    if identity(output, rule) != nil && ProjectRule.safe(output, rule: rule) {
                        consider(output, rule, repo)
                        if output == p { continue }
                    }
                }
                if !custom.isEmpty, let mask = custom.first(where: {
                    $0.matches(relative, root: scope(root))
                }) {
                    if !containsProtectedContent(p) {
                        consider(p, mask.name, repo)
                    } else { warn("protected tree, skip " + p) }
                    continue
                }
                if (masks[name] == nil && !skip.contains(name)) || custom.contains(where: { $0.enters(name) }) {
                    try walk(p, repo, root)
                }

            }
        }
        if active.contains(where: { !$0.hasPrefix("~/") || !Self.rules.contains($0) }) {
            for base in roots where identity(base, "") != nil { try walk(base, nil, base) }
        }
        for rule in active where Self.rules.contains(rule) && rule.hasPrefix("~/") { consider(home + rule.dropFirst().dropLast(), rule, nil) }
        for (repo, items) in repos {
            let args = ["--no-optional-locks", "-c", "core.fsmonitor=false", "-C", repo, "ls-files", "--cached", "-z"]
            guard let data = try? command("/usr/bin/git", args, timeout: 45),
                  let files = String(data: data, encoding: .utf8) else {
                warn("Git index unavailable, skip " + repo)
                continue
            }
            let paths = files.split(separator: "\0").map { $0.lowercased() }
            let ignored = try ProjectRule.ignored(repo, items.compactMap { ProjectRule.titles[$0.value.rule] != nil ? $0.key : nil })
            for (p, item) in items {
                if ProjectRule.titles[item.rule] != nil && !ignored.contains(p) { continue }
                let rel = String(p.dropFirst(repo.count + 1)).lowercased()
                let prefix = rel + "/"
                if paths.contains(where: { $0 == rel || $0.hasPrefix(prefix) }) {
                    warn("tracked files, skip " + p)
                } else { found[p] = item }
            }
        }
        // Exact selections do not participate in automatic project scanning.
        for folder in exact {
            if let item = identity(folder.path, folder.rule) {
                found[folder.path] = item
            } else { warn("unavailable folder, skip " + folder.path) }
        }
        if !custom.isEmpty || !exact.isEmpty {
            let paths = Set(found.keys)
            found = found.filter { path, _ in
                var ancestor = (path as NSString).deletingLastPathComponent
                while !ancestor.isEmpty && ancestor != "/" {
                    if paths.contains(ancestor) { return false }
                    ancestor = (ancestor as NSString).deletingLastPathComponent
                }
                return true
            }
        }
        try Task.checkCancellation()
        return found
    }

    private func scope(_ root: String) -> String {
        "~" + root.dropFirst(home.count) + "/"
    }

    private func containsProtectedContent(_ path: String) -> Bool {
        var failed = false
        guard let entries = fm.enumerator(at: URL(fileURLWithPath:path), includingPropertiesForKeys: [],
            options: [], errorHandler: { _, _ in failed = true; return false }) else { return true }
        for case let file as URL in entries {
            if Task.isCancelled || FolderMask.protected(file.lastPathComponent) { return true }
        }
        return failed
    }

    private func allowed(_ path: String, _ rule: String) -> Bool {
        if let folder = ExactFolder.parse(rule) { return folder.path == path }
        guard Self.rules.contains(rule) else {
            guard let mask = try? FolderMask(rule) else { return false }
            return roots.contains { root in
                path.hasPrefix(root + "/") && mask.matches(String(path.dropFirst(root.count + 1)), root: scope(root))
            }
        }
        if rule == UnityOutput.rule {
            return roots.contains { path.hasPrefix($0 + "/") } && UnityOutput.matches(path)
        }
        if rule == DotNet.rule {
            return roots.contains { path.hasPrefix($0 + "/") } &&
                DotNet.configurations.contains { path.hasSuffix("/bin/" + $0) }
        }
        if rule.hasPrefix("~/") { return path == home + rule.dropFirst().dropLast() }
        return roots.contains { path.hasPrefix($0 + "/") } && path.hasSuffix(rule.dropFirst(2).dropLast())
    }
    func excluded(_ paths: [String]) throws -> Set<String> {
        struct Row: Decodable { let Path: String; let IsExcluded: Int }
        var result = Set<String>()
        for i in stride(from: 0, to: paths.count, by: 80) {
            let batch = Array(paths[i..<min(i + 80,paths.count)])
            let data = try command("/usr/bin/tmutil", ["isexcluded","-X"] + batch)
            let rows = try PropertyListDecoder().decode([Row].self, from: data)
            guard Set(rows.map(\.Path)) == Set(batch) else { throw Problem("Неполный ответ Time Machine") }
            result.formUnion(rows.filter { $0.IsExcluded != 0 }.map(\.Path))
        }
        return result
    }

    // Only directories with a matching creation time and inode belong to this installation.
    func matching(_ items: Inventory) -> Inventory {
        items.filter { path, item in
            allowed(path, item.rule) && item.matches(identity(path,item.rule))
        }
    }

    func locked<T>(_ action: () throws -> T) throws -> T {
        for dir in [stateDir, home + "/Library/Logs"] {
            try fm.createDirectory(atPath: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
        let lock = open(stateDir + "/lock", O_RDWR | O_CREAT | O_NOFOLLOW, 0o600)
        guard lock >= 0 else { throw Problem("Не удалось открыть файл блокировки") }
        defer { close(lock) }
        guard flock(lock, LOCK_EX | LOCK_NB) == 0 else { throw Problem("Проверка уже запущена") }
        return try action()
    }

    func previewMask(_ name: String) throws -> ResultSet {
        let mask = try FolderMask(name)
        guard !Self.rules.contains(mask.name) else { throw Problem("Правило уже есть в списке.") }
        warnings = 0
        let paths = try discover([mask.name])
        try Task.checkCancellation()
        let existing = try excluded(Array(paths.keys))
        return ResultSet(checked: paths.count, candidates: paths.filter { !existing.contains($0.key) },
                         managed: paths, warnings: warnings)
    }

    func previewProject(_ rule: String) throws -> ResultSet {
        guard ProjectRule.titles[rule] != nil else { throw Problem("Неизвестное правило проекта.") }
        return try locked {
            warnings = 0
            let paths = try discover([rule])
            let existing = try excluded(Array(paths.keys))
            return ResultSet(checked: paths.count, candidates: paths.filter { !existing.contains($0.key) },
                             managed: paths, warnings: warnings)
        }
    }

    func run(_ mode: Mode, approved: Inventory? = nil) throws -> ResultSet {
        try locked { try execute(mode, approved: approved) }
    }

    private func execute(_ mode: Mode, approved: Inventory?) throws -> ResultSet {
        if let size = try? fm.attributesOfItem(atPath: log)[.size] as? Int, size > 2097152 {
            for i in (1...3).reversed() {
                let src = i == 1 ? log : log + ".\(i-1)"
                if fm.fileExists(atPath: src) { _ = rename(src, log + ".\(i)") }
            }
        }
        warnings = 0
        do {
            let result = try perform(mode, approved: approved)
            try note("mode=\(mode.rawValue.dropFirst(2)) " + result.message)
            return result
        } catch {
            try? note("ERROR " + error.localizedDescription)
            throw error
        }
    }

    func perform(_ mode: Mode, approved: Inventory?, only: String? = nil) throws -> ResultSet {
        let enabled = try ruleFile().active
        let active = mode == .apply && only != nil ? enabled.filter { $0 == only } : enabled
        var managed = try records()
        var found: Inventory
        if mode.restoring {
            found = matching(managed).filter { path, item in
                (only == nil || only == item.rule) &&
                (mode == .undo || !active.contains(item.rule))
            }
            if mode == .restore {
                let remaining = active.sorted()
                // Reassign only after checking both the project and its Git index.
                let overlapping = active.filter { rule in
                    ProjectRule.titles[rule] != nil && found.keys.contains { allowed($0, rule) }
                }
                let validated = overlapping.isEmpty ? [:] : try discover(overlapping)
                for (path, item) in found {
                    if let other = remaining.first(where: { ProjectRule.titles[$0] != nil ? validated[path]?.rule == $0 : allowed(path, $0) }) {
                        var reassigned = item
                        reassigned.rule = other
                        managed[path] = reassigned
                        found.removeValue(forKey: path)
                    }
                }
            }
        } else {
            found = try discover(active)
        }
        // Backup exclusions are sticky. Return our own marked folders to backup
        // when they no longer pass the safety checks. Never touch external marks.
        let pendingReturns = mode.restoring ? [:] : matching(managed.filter { path, record in
            ProjectRule.titles[record.rule] != nil && active.contains(record.rule) && found[path] == nil
        })
        var returned = 0
        if mode == .apply {
            for (path, record) in pendingReturns {
                guard allowed(path, record.rule), record.matches(identity(path, record.rule)) else { continue }
                do {
                    try ExactFolder(path).setExcluded(false)
                    managed.removeValue(forKey: path)
                    returned += 1
                    try? note("restore project " + path)
                } catch { warn("could not restore project " + path) }
            }
            if returned > 0 { try save(managed) }
        }
        if let approved { found = found.filter { $0.value.matches(approved[$0.key]) } }
        var initial = try excluded(Array(found.keys))
        if mode.restoring {
            // tmutil can lag behind a recent local mark. Do not lose ownership
            // of a matching folder while its mark still needs to be removed.
            for path in found.keys where !initial.contains(path) {
                if try ExactFolder(path).hasLocalMark { initial.insert(path) }
            }
            for path in found.keys where !initial.contains(path) { managed.removeValue(forKey: path) }
            try save(managed)
        }
        let todo = found.filter { initial.contains($0.key) == mode.restoring }
        var report = ResultSet(checked: found.count, managed: managed, returned: returned, warnings: warnings)
        if mode == .preview {
            report.pendingReturns = pendingReturns
            report.candidates = todo
            return report
        }
        let ordered = todo.keys.sorted()
        for start in stride(from: 0, to: ordered.count, by: 64) {
            let paths = ordered[start..<min(start + 64, ordered.count)]
            var written = [String]()
            if !mode.restoring {
                // Journal intent before setting flags. An interrupted batch can be retried.
                for path in paths { managed[path] = todo[path] }
                try save(managed)
            }
            for path in paths {
                guard let item = todo[path] else { continue }
                guard item.matches(identity(path, item.rule)),
                      mode.restoring || ProjectRule.titles[item.rule] == nil || ProjectRule.safe(path, rule: item.rule) else {
                    warn("changed while scanning, skip " + path)
                    if !mode.restoring { managed[path] = report.managed[path] }
                    continue
                }
                do {
                    if let folder = ExactFolder.parse(item.rule) {
                        try folder.setExcluded(!mode.restoring)
                    } else {
                        var url = URL(fileURLWithPath: path, isDirectory: !(item.rule == UnityOutput.rule && UnityOutput.archive(path)))
                        var values = URLResourceValues()
                        values.isExcludedFromBackup = !mode.restoring
                        try url.setResourceValues(values)
                    }
                    written.append(path)
                } catch {
                    warn("could not update " + path + " " + error.localizedDescription)
                    if !mode.restoring { managed[path] = report.managed[path] }
                }
            }
            let verified = try excluded(written)
            for path in written {
                // Foundation can report success while a local mark remains.
                // Retry only for the same managed directory, never a replacement.
                var localRemoved = false
                if mode.restoring, let item = todo[path], item.matches(identity(path, item.rule)),
                   let folder = try? ExactFolder(path) {
                    if folder.hasLocalMark {
                        do { try folder.setExcluded(false) }
                        catch { warn("could not clear local mark " + path); continue }
                    }
                    // A parent exclusion can still apply after removing our mark.
                    localRemoved = !folder.hasLocalMark
                }
                if verified.contains(path) == mode.restoring && !localRemoved {
                    warn("verification failed " + path)
                    if !mode.restoring { managed[path] = report.managed[path] }
                    continue
                }
                if mode.restoring { managed.removeValue(forKey: path) }
                try note((mode.restoring ? "restore " : "exclude ") + path)
                report.changes += 1
            }
            try save(managed)
        }
        if report.changes != todo.count {
            throw Problem("Обновлено папок: \(report.changes) из \(todo.count). Проверьте журнал и повторите проверку.")
        }
        // Keep unavailable entries for rollback. Never drop records on transient access errors.
        report.managed = managed
        report.warnings = warnings
        return report
    }
}
