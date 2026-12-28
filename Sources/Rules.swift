import Foundation
import Darwin

struct FolderMask {
    let name: String
    private let parts: [String]
    private let scope: String?

    init(_ raw: String) throws {
        var s = raw.trimmingCharacters(in: .whitespaces)
        if s.hasSuffix("/") { s.removeLast() }
        guard !s.isEmpty, s.utf8.count <= 512,
              s.rangeOfCharacter(from: .controlCharacters) == nil,
              !s.contains(where: { "[]{}\\!#".contains($0) }) else {
            throw Problem("Введите одну маску папки. Поддерживаются *, ? и **.")
        }
        let root = ["~/projects/", "~/.codex/worktrees/"].first { s.hasPrefix($0) }
        if let root { s.removeFirst(root.count) }
        else if !s.hasPrefix("**/") && s != "**" { s = "**/" + s }
        let pieces = s.components(separatedBy: "/")
        guard pieces.count <= 32, !pieces.contains(where: {
            $0.isEmpty || $0 == "." || $0 == ".." || $0.hasPrefix("~") ||
            ($0 != "**" && $0.contains("**")) || Self.protected($0)
        }) else { throw Problem("Используйте относительную маску внутри проектов без .., .git и .env.") }
        guard let last = pieces.last, last.contains(where: { $0.isLetter || $0.isNumber }),
              root == nil || pieces.count >= 2 else {
            throw Problem("Уточните имя папки. Нельзя исключить всё содержимое или корень проекта.")
        }
        scope = root
        parts = pieces
        name = (root ?? "") + s + "/"
    }

    static func protected(_ name: String) -> Bool {
        let n = name.lowercased()
        return [".git", ".env", ".ssh", ".gnupg", ".hg", ".svn"].contains(n) || n.hasPrefix(".env.")
    }

    // A named component lets a mask opt in to an otherwise pruned tree, e.g. **/build/tmp/.
    func enters(_ directory: String) -> Bool { parts.dropLast().contains(directory) }

    // Stop before opening unrelated directories during a scoped preview.
    func mayContainMatch(_ relative: String, root: String) -> Bool {
        guard let scope else { return true }
        guard scope == root else { return false }
        let prefix = relative.isEmpty ? [] : relative.components(separatedBy: "/")
        for (i, name) in prefix.enumerated() {
            if i >= parts.count { return false }
            if parts[i] == "**" { return true }
            if fnmatch(parts[i], name, 0) != 0 { return false }
        }
        return prefix.count < parts.count
    }

    func matches(_ relative: String, root: String) -> Bool {
        if let scope, root != scope { return false }
        // Match whole path components. ** consumes zero or more directories.
        let path = relative.components(separatedBy: "/")
        guard path.count > 1, let last = path.last, !Self.protected(last),
              fnmatch(parts.last!, last, 0) == 0 else { return false }
        if parts.count == 2 && parts.first == "**" { return true }
        var reachable = Set([0])
        for part in parts {
            guard let start = reachable.min() else { return false }
            if part == "**" { reachable = Set(start...path.count) }
            else {
                reachable = Set(reachable.compactMap { i in
                    i < path.count && fnmatch(part, path[i], 0) == 0 ? i + 1 : nil
                })
            }
        }
        return reachable.contains(path.count)
    }
}

struct RuleFile {
    let source: String
    private(set) var folders: [String] = []
    private(set) var custom: [String] = []
    private(set) var active = Set<String>()
    private var indices = [String: [Int]]()
    var all: [String] { folders + custom + Engine.rules }

    init(_ text: String) throws {
        source = text
        for (i, line) in text.components(separatedBy: "\n").enumerated() {
            var s = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if s.isEmpty { continue }
            let disabled = s.hasPrefix("#")
            if disabled {
                s = s.dropFirst().trimmingCharacters(in: .whitespaces)
                if !s.hasPrefix("**/") && !s.hasPrefix("~/") && !s.hasPrefix(ExactFolder.prefix) { continue }
            }
            if s.hasPrefix(ExactFolder.prefix) {
                guard let folder = ExactFolder.parse(s) else {
                    if disabled { continue }
                    throw Problem("Некорректная папка в строке \(i+1) файла ~/.tmignore")
                }
                if !folders.contains(folder.rule) { folders.append(folder.rule) }
                indices[folder.rule, default: []].append(i)
                if !disabled { active.insert(folder.rule) }
                continue
            }
            if !s.hasSuffix("/") { s.append("/") }
            if !Engine.rules.contains(s) {
                guard let mask = try? FolderMask(s) else {
                    if disabled { continue }
                    throw Problem("Неизвестное правило ~/.tmignore в строке \(i+1)")
                }
                s = mask.name
                if !Engine.rules.contains(s), !custom.contains(s) { custom.append(s) }
            }
            indices[s, default: []].append(i)
            if !disabled { active.insert(s) }
        }
    }

    func changing(_ rule: String, enabled: Bool?) throws -> String {
        if rule.hasPrefix(ExactFolder.prefix) {
            guard ExactFolder.parse(rule)?.rule == rule else { throw Problem("Некорректный путь") }
        } else if !Engine.rules.contains(rule) {
            guard try FolderMask(rule).name == rule else { throw Problem("Некорректная маска") }
        } else if enabled == nil {
            throw Problem("Встроенную маску можно только выключить.")
        }
        var lines = source.components(separatedBy: "\n")
        let positions = indices[rule] ?? []
        let replacement = enabled.map { ($0 ? "" : "# ") + rule }
        for i in positions.reversed() {
            if let replacement, i == positions.first { lines[i] = replacement }
            else { lines.remove(at: i) }
        }
        if positions.isEmpty, let replacement {
            if lines.last == "" { lines.removeLast() }
            lines.append(contentsOf: [replacement, ""])
        }
        return lines.joined(separator: "\n")
    }
}

extension Engine {
    // A drag-and-drop install has no install.sh. Only the GUI seeds a new profile.
    func prepareFirstLaunch(template: URL?) throws {
        var info = stat()
        guard lstat(config, &info) == -1, errno == ENOENT else { return }
        guard let template else { throw Problem("В приложении нет шаблона правил.") }
        let defaults = try String(contentsOf: template, encoding: .utf8)
        _ = try RuleFile(defaults)
        try Data(defaults.utf8).write(to: URL(fileURLWithPath: config), options: .withoutOverwriting)
    }

    func ruleFile() throws -> RuleFile {
        var info = stat()
        guard lstat(config, &info) == 0, info.st_uid == getuid(), info.st_mode & S_IFMT == S_IFREG
        else { throw Problem("Проверьте файл ~/.tmignore и его владельца.") }
        return try RuleFile(String(contentsOfFile: config, encoding: .utf8))
    }

    func writeRules(_ text: String, expected: String) throws {
        guard try ruleFile().source == expected else {
            throw Problem("Настройки изменились. Обновите список правил.")
        }
        try Data(text.utf8).write(to: URL(fileURLWithPath: config), options: .atomic)
    }

    func changeRule(_ name: String, enabled: Bool?, expected: String, restore: Bool = false) throws -> Int {
        try locked {
            let current = try ruleFile()
            guard current.source == expected else {
                throw Problem("Файл ~/.tmignore изменился. Проверьте обновлённый список и повторите действие.")
            }
            let newText = try current.changing(name, enabled: enabled)
            if ExactFolder.parse(name) != nil && enabled == true {
                throw Problem("Подтвердите выбранную папку.")
            }
            try writeRules(newText, expected: expected)
            if restore && enabled != true {
                do { return try perform(.restore, approved: nil, only: name).changes }
                catch {
                    if ExactFolder.parse(name) != nil { try writeRules(expected, expected: newText) }
                    throw error
                }
            }
            return 0
        }
    }
}
