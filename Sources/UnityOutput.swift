import Foundation
import Darwin

// Only direct products and one level of known staging directories. Never
// exclude Builds itself: it often also holds notes, QA captures and Xcode exports.
enum UnityOutput {
    static let rule = "**/Builds/{Unity}/"

    static func archive(_ path: String) -> Bool {
        path.hasSuffix(".apk") || path.hasSuffix(".zip")
    }

    private static func staging(_ name: String) -> Bool {
        ["Android", "QA", "iOS-sim-app", "macOS"].contains(name) ||
            name.range(of: #"^[0-9]+(\.[0-9]+){1,3}$"#, options: .regularExpression) != nil
    }

    static func matches(_ path: String) -> Bool {
        let parent = (path as NSString).deletingLastPathComponent as NSString
        let direct = parent.lastPathComponent == "Builds"
        guard direct || (staging(parent.lastPathComponent) &&
            (parent.deletingLastPathComponent as NSString).lastPathComponent == "Builds") else { return false }
        return archive(path) || path.hasSuffix(".app") ||
            (direct && (path.hasSuffix("/WebGL") || path.hasSuffix("/iOS-sim-dd")))
    }

    private static func directory(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0 && info.st_mode & S_IFMT == S_IFDIR
    }

    private static func files(_ path: String) -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []
    }

    private static func file(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0 && info.st_mode & S_IFMT == S_IFREG
    }

    private static func project(_ path: String) -> Bool {
        directory(path + "/Assets") && directory(path + "/ProjectSettings") &&
            file(path + "/ProjectSettings/ProjectVersion.txt")
    }

    static func candidates(_ builds: String) -> [String] {
        let base = (builds as NSString).deletingLastPathComponent
        guard project(base) || files(base).contains(where: {
            let child = base + "/" + $0
            return !$0.hasPrefix(".") && directory(child) && project(child)
        }) else { return [] }
        var result = [String]()
        for name in files(builds) {
            let path = builds + "/" + name
            if matches(path) { result.append(path) }
            else if staging(name), directory(path), !files(path).contains(".git") {
                result += files(path).map { path + "/" + $0 }.filter(matches)
            }
        }
        return result
    }

    private static func macApp(_ has: (String) -> Bool) -> Bool {
        has("Contents/Info.plist") && has("Contents/Frameworks/UnityPlayer.dylib") &&
            has("Contents/Resources/Data/boot.config") &&
            (has("Contents/Resources/Data/data.unity3d") || has("Contents/Resources/Data/globalgamemanagers"))
    }

    // Inspect the archive directory only. Never unpack or execute its contents.
    private static func packed(_ path: String) -> Bool {
        guard file(path), let data = try? command("/usr/bin/unzip", ["-Z1", path], timeout: 10),
              let listing = String(data: data, encoding: .utf8) else { return false }
        let entries = Set(listing.split(separator: "\n").map(String.init))
        guard entries.allSatisfy({ entry in
            !entry.hasPrefix("/") && !entry.split(separator: "/").contains {
                $0 == ".." || FolderMask.protected(String($0)) ||
                    ["pem","key","pfx","p12","jks","keystore","kdbx","bak"].contains(($0 as NSString).pathExtension.lowercased())
            }
        }) else { return false }
        if path.hasSuffix(".apk") {
            return entries.contains("AndroidManifest.xml") && entries.contains("assets/bin/Data/boot.config") &&
                entries.contains { $0.hasPrefix("lib/") && $0.hasSuffix("/libunity.so") } &&
                (entries.contains("assets/bin/Data/globalgamemanagers") || entries.contains("assets/bin/Data/data.unity3d"))
        }
        guard let app = entries.compactMap({ $0.split(separator: "/").first }).first(where: { $0.hasSuffix(".app") })
        else { return false }
        let prefix = String(app) + "/"
        return entries.allSatisfy { $0.hasPrefix(prefix) || $0 == "__MACOSX/" || $0.hasPrefix("__MACOSX/" + prefix) } &&
            macApp { entries.contains(prefix + $0) }
    }

    static func recognized(_ path: String) -> Bool {
        guard matches(path) else { return false }
        if archive(path) { return packed(path) }
        guard directory(path) else { return false }
        func has(_ relative: String) -> Bool { file(path + "/" + relative) }
        if path.hasSuffix(".app") {
            return macApp(has) || (has("Info.plist") && has("Data/globalgamemanagers") &&
                has("Data/boot.config") && has("Frameworks/UnityFramework.framework/UnityFramework"))
        }
        let contents = Set(files(path)).subtracting([".DS_Store"])
        if path.hasSuffix("/WebGL") {
            let outputs = ["wasm","loader.js","framework.js","data"].map { "WebGL." + $0 }
            return contents == ["index.html","Build"] && has("index.html") && directory(path + "/Build")
                && Set(files(path + "/Build")) == Set(outputs) && outputs.allSatisfy { has("Build/" + $0) }
        }
        return contents.isSubset(of: ["info.plist","Build","Logs","SDKStatCaches.noindex",
            "SDKExplicitPrecompiledModules","ModuleCache.noindex","CompilationCache.noindex"]) &&
            has("info.plist") && has("Build/Intermediates.noindex/XCBuildData/build.db") &&
            ["Release","Debug"].contains { has("Build/Products/" + $0 + "-iphonesimulator/UnityFramework.framework/UnityFramework") }
    }
}
