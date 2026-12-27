import Foundation
import Darwin

enum DotNet {
    static let rule = "**/bin/{Debug,Release}/"
    static let title = ".NET · bin/Debug и bin/Release"
    static let configurations = ["Debug", "Release"]

    static func project(_ name: String) -> Bool {
        [".csproj", ".fsproj", ".vbproj"].contains { name.lowercased().hasSuffix($0) }
    }

    static func safe(_ path: String) -> Bool {
        let config = (path as NSString).lastPathComponent
        let bin = (path as NSString).deletingLastPathComponent
        let base = (bin as NSString).deletingLastPathComponent
        let fm = FileManager.default
        guard configurations.contains(config), bin == base + "/bin",
              let names = try? fm.contentsOfDirectory(atPath: base) else { return false }
        let manifests = Set(names.filter { name in
            var info = stat()
            return project(name) && lstat(base + "/" + name, &info) == 0 && info.st_mode & S_IFMT == S_IFREG
        }.map { $0 + ".FileListAbsolute.txt" })
        guard !manifests.isEmpty else { return false }
        var entries = Set<String>()
        func collect(_ dir: String, depth: Int) {
            var info = stat()
            guard !Task.isCancelled, lstat(dir, &info) == 0, info.st_mode & S_IFMT == S_IFDIR,
                  let files = try? fm.contentsOfDirectory(atPath: dir) else { return }
            for file in files {
                let item = dir + "/" + file
                if manifests.contains(file) {
                    guard lstat(item, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
                          info.st_size < 8 * 1024 * 1024,
                          let text = try? String(contentsOfFile: item, encoding: .utf8) else { continue }
                    for line in text.split(whereSeparator: \.isNewline) where line.hasPrefix(path + "/") {
                        entries.insert(String(line))
                    }
                } else if depth > 0 { collect(item, depth: depth - 1) }
            }
        }
        var obj = stat()
        guard lstat(base + "/obj", &obj) == 0, obj.st_mode & S_IFMT == S_IFDIR else { return false }
        collect(base + "/obj/" + config, depth: 2)
        guard !entries.isEmpty else { return false }
        var hasAssembly = false
        func verify(_ dir: String) -> Bool {
            guard !Task.isCancelled, let files = try? fm.contentsOfDirectory(atPath: dir) else { return false }
            for file in files {
                let item = dir + "/" + file
                let name = file.lowercased()
                var info = stat()
                guard !FolderMask.protected(name), !sensitive.contains(name), lstat(item, &info) == 0,
                      info.st_dev == obj.st_dev else { return false }
                switch info.st_mode & S_IFMT {
                case S_IFDIR:
                    guard verify(item) else { return false }
                case S_IFREG:
                    guard !extensions.contains((name as NSString).pathExtension), entries.contains(item) else { return false }
                    if name.hasSuffix(".dll") || name.hasSuffix(".exe") { hasAssembly = true }
                default: return false
                }
            }
            return true
        }
        return verify(path) && hasAssembly
    }

    private static let sensitive: Set<String> = ["logs","uploads","backups","userdata","userfiles","secrets.json","appsettings.local.json"]
    private static let extensions: Set<String> = ["db","sqlite","sqlite3","sqlitedb","mdf","ldf","log","bak","dump","pfx","p12","pem","key","jks","kdbx"]
}
