import Foundation
import Darwin

// The rule key is stable across upgrades. The visible title is also searchable.
enum ProjectRule {
    static let titles = [
        DotNet.rule: DotNet.title, "**/obj/": ".NET · obj",
        "**/node_modules/": "Node.js · node_modules", "**/.pnpm-store/": "pnpm · .pnpm-store",
        "**/.next/": "Next.js · .next", "**/.nuxt/": "Nuxt · .nuxt",
        "**/.svelte-kit/": "SvelteKit · .svelte-kit", "**/.turbo/": "Turborepo · .turbo",
        "**/.angular/cache/": "Angular · .angular/cache", "**/.parcel-cache/": "Parcel · .parcel-cache",
        "**/target/": "Rust · Cargo target", "**/Library/": "Unity · Library",
        "**/build/intermediates/": "Android · build/intermediates", "**/.gradle/caches/": "Gradle · .gradle/caches",
        "**/__pycache__/": "Python · __pycache__", "**/.pytest_cache/": "pytest · .pytest_cache",
        "**/.ruff_cache/": "Ruff · .ruff_cache", "**/.mypy_cache/": "mypy · .mypy_cache"
    ]

    static func hint(_ rule: String) -> String {
        switch rule {
        case DotNet.rule: return "Сверяем каждый файл со списком MSBuild."
        case "**/obj/": return "Ищем проект .NET и файлы восстановления NuGet."
        case "**/node_modules/": return "Проверяем package.json, признаки установки зависимостей и структуру пакетов."
        case "**/target/": return "Проверяем Cargo.toml, подпись CACHEDIR.TAG и каталоги сборки Cargo."
        case "**/Library/": return "Проверяем Assets, ProjectSettings и кеш импорта Unity."
        case "**/build/intermediates/", "**/.gradle/caches/": return "Проверяем проект Gradle и структуру кеша."
        case "**/__pycache__/": return "Допускаются только файлы .pyc."
        case "**/.pytest_cache/", "**/.mypy_cache/", "**/.ruff_cache/": return "Проверяем подпись CACHEDIR.TAG."
        case "**/.pnpm-store/": return "Проверяем структуру хранилища пакетов pnpm."
        default: return "Ищем package.json и файлы, характерные для этого инструмента."
        }
    }

    // Only directories explicitly ignored by Git. Paths are arguments, never shell input.
    static func ignored(_ repo: String, _ paths: [String]) throws -> Set<String> {
        var result = Set<String>()
        for i in stride(from: 0, to: paths.count, by: 64) {
            try Task.checkCancellation()
            let batch = paths[i..<min(i + 64, paths.count)].map { String($0.dropFirst(repo.count + 1)) + "/" }
            let args = ["--no-optional-locks", "-c", "core.fsmonitor=false", "-c", "core.quotePath=false",
                        "-C", repo, "check-ignore", "--"] + batch
            // No matches (exit 1), unavailable Git or undecodable output all fail closed.
            guard let data = try? command("/usr/bin/git", args, timeout: 45),
                  let text = String(data: data, encoding: .utf8) else { continue }
            let hits = Set(text.split(separator: "\n").map(String.init))
            for path in batch where hits.contains(path) { result.insert(repo + "/" + path.dropLast()) }
        }
        return result
    }

    private static func regular(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0 && info.st_mode & S_IFMT == S_IFREG
    }

    private static func directory(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0 && info.st_mode & S_IFMT == S_IFDIR
    }

    private static func tagged(_ path: String) -> Bool {
        let marker = path + "/CACHEDIR.TAG"
        guard regular(marker), let file = FileHandle(forReadingAtPath: marker) else { return false }
        defer { try? file.close() }
        let signature = Data("Signature: 8a477f597d28d172789f06886806bc55".utf8)
        return (try? file.read(upToCount: signature.count)) == signature
    }

    private static func nodeModules(_ path: String, _ files: Set<String>) -> Bool {
        let metadata: Set<String> = [".package-lock.json", ".modules.yaml", ".yarn-integrity",
                                     ".yarn-state.yml", ".pnpm-workspace-state-v1.json"]
        let internals: Set<String> = [".bin", ".pnpm", ".cache", ".vite", ".vite-temp", ".prisma", ".astro"]
        guard metadata.contains(where: { regular(path + "/" + $0) }) else { return false }
        func package(_ p: String) -> Bool {
            var info = stat()
            guard lstat(p, &info) == 0 else { return false }
            // Workspace and pnpm links are leaves. Never inspect the destination.
            return info.st_mode & S_IFMT == S_IFLNK ||
                (info.st_mode & S_IFMT == S_IFDIR && regular(p + "/package.json"))
        }
        for name in files {
            let item = path + "/" + name
            if metadata.contains(name) && regular(item) { continue }
            if internals.contains(name) && directory(item) { continue }
            if name.hasPrefix("@"), directory(item) {
                guard let children = try? FileManager.default.contentsOfDirectory(atPath: item),
                      children.allSatisfy({ package(item + "/" + $0) }) else { return false }
            } else if !package(item) { return false }
        }
        return true
    }

    static func safe(_ path: String, rule: String) -> Bool {
        if rule == DotNet.rule { return DotNet.safe(path) }
        guard titles[rule] != nil else { return false }
        let suffix = rule.dropFirst(2).dropLast()
        guard path.hasSuffix(suffix) else { return false }
        let base = String(path.dropLast(suffix.count))
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: path), !names.isEmpty else { return false }
        let files = Set(names)
        func project(_ name: String) -> Bool { regular(base + "/" + name) }
        func has(_ markers: String...) -> Bool { !files.isDisjoint(with: markers) }
        switch rule {
        case "**/node_modules/":
            guard project("package.json"), nodeModules(path, files) else { return false }
        case "**/target/":
            let profiles = ["debug", "release"]
            let known: Set<String> = ["debug","release","CACHEDIR.TAG",".rustc_info.json",".rustdoc_fingerprint.json",
                                      "doc","package","tmp",".cargo-lock","flycheck0"]
            guard project("Cargo.toml"), tagged(path), files.isSubset(of: known),
                  profiles.contains(where: { directory(path + "/" + $0) &&
                    directory(path + "/" + $0 + "/.fingerprint") && directory(path + "/" + $0 + "/deps") })
            else { return false }
        case "**/obj/":
            guard regular(path + "/project.assets.json"), files.contains(where: {
                let suffix = ".nuget.g.props"
                let name = String($0.dropLast(suffix.count))
                return $0.hasSuffix(suffix) && DotNet.project(name) && project(name) && regular(path + "/" + $0)
            }) else { return false }
        case "**/Library/":
            guard directory(base + "/Assets"), project("ProjectSettings/ProjectVersion.txt"),
                  has("ArtifactDB","SourceAssetDB","ScriptAssemblies") else { return false }
        case "**/build/intermediates/":
            guard project("build.gradle") || project("build.gradle.kts"),
                  has("incremental","merged_manifest","javac","dex","merged_res","packaged_res") else { return false }
        case "**/.gradle/caches/":
            guard project("build.gradle") || project("build.gradle.kts") ||
                    project("settings.gradle") || project("settings.gradle.kts"),
                  files.contains(where: { $0.hasPrefix("modules-") || $0.hasPrefix("jars-") || $0.first?.isNumber == true })
            else { return false }
        case "**/.pnpm-store/":
            guard files.allSatisfy({ $0.first == "v" && Int($0.dropFirst()) != nil &&
                directory(path + "/" + $0) && directory(path + "/" + $0 + "/files") }) else { return false }
        case "**/__pycache__/":
            return files.allSatisfy { $0.hasSuffix(".pyc") && regular(path + "/" + $0) }
        case "**/.pytest_cache/", "**/.mypy_cache/", "**/.ruff_cache/":
            guard tagged(path) else { return false }
        default:
            guard project("package.json") else { return false }
            switch rule {
            case "**/.next/": guard has("BUILD_ID","build-manifest.json","cache","dev","trace") else { return false }
            case "**/.nuxt/": guard has("nuxt.json","nuxt.d.ts","tsconfig.json") else { return false }
            case "**/.turbo/": guard has("cache","daemon","runs","cookies","turbo-build.log") else { return false }
            case "**/.svelte-kit/": guard has("generated","output","ambient.d.ts","tsconfig.json") else { return false }
            case "**/.angular/cache/": guard project("angular.json") else { return false }
            case "**/.parcel-cache/": guard has("data.mdb","lock.mdb") else { return false }
            default: return false
            }
        }
        return cleanTree(path, rule: rule)
    }

    // Use dirent rather than constructing a URL and reading attributes for each
    // dependency. Open children relative to the parent and never follow links.
    private static func cleanTree(_ path: String, rule: String) -> Bool {
        let flags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
        func visit(_ fd: Int32) -> Bool {
            guard fd >= 0 else { return false }
            guard let stream = fdopendir(fd) else { close(fd); return false }
            defer { closedir(stream) }
            while !Task.isCancelled {
                errno = 0
                guard let entry = readdir(stream) else { return errno == 0 }
                let name = withUnsafePointer(to: &entry.pointee.d_name) {
                    String(validatingUTF8: UnsafeRawPointer($0).assumingMemoryBound(to: CChar.self))
                }
                guard let name else { return false }
                if name == "." || name == ".." { continue }
                if FolderMask.protected(name) { return false }
                switch Int32(entry.pointee.d_type) {
                case DT_DIR:
                    if ["uploads","backups","userdata","userfiles"].contains(name.lowercased()) { return false }
                    guard visit(openat(fd, name, flags)) else { return false }
                case DT_REG:
                    let lower = name.lowercased()
                    if lower == "secrets.json" || lower == ".npmrc" { return false }
                    if let split = lower.lastIndex(of: ".") {
                        let ext = String(lower[lower.index(after: split)...])
                        if privateTypes.contains(ext) { return false }
                        if ext == "db" && !(rule == "**/Library/" && lower == "shadercache.db") &&
                            rule != "**/.mypy_cache/" { return false }
                    }
                case DT_LNK:
                    if rule != "**/node_modules/" && rule != "**/.next/" { return false }
                default: return false
                }
            }
            return false
        }
        return visit(open(path, flags))
    }

    private static let privateTypes: Set<String> = ["sqlite","sqlite3","sqlitedb","mdf","ldf","bak","dump",
                                                    "pfx","p12","pem","key","jks","kdbx"]
}
