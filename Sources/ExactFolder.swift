import Foundation
import Darwin

// Literal paths have their own namespace: a * or # in the filename stays literal.
struct ExactFolder: Equatable {
    static let prefix = "folder "
    let path: String
    var rule: String { Self.prefix + path }

    init(_ raw: String) throws {
        var path = raw
        if path.hasSuffix("/") { path.removeLast() }
        guard path.hasPrefix("/"), !path.hasSuffix(" "),
              path.rangeOfCharacter(from: .controlCharacters) == nil,
              !path.dropFirst().components(separatedBy: "/").contains(where: {
                  $0.isEmpty || $0 == "." || $0 == ".."
              }) else { throw Problem("Укажите полный путь к папке без . и .. или выберите её в Finder.") }
        self.path = path
    }

    static func parse(_ rule: String) -> Self? {
        guard rule.hasPrefix(prefix) else { return nil }
        return try? Self(String(rule.dropFirst(prefix.count)))
    }

    // tmutil also reports exclusions inherited from an ancestor. Only a local
    // Time Machine mark can be explicitly adopted and later removed by this app.
    var hasLocalMark: Bool {
        let key = "com.apple.metadata:com_apple_backup_excludeItem"
        let size = getxattr(path, key, nil, 0, 0, XATTR_NOFOLLOW)
        guard size > 0, size < 4096 else { return false }
        var data = Data(count: size)
        let count = data.withUnsafeMutableBytes { getxattr(path, key, $0.baseAddress, size, 0, XATTR_NOFOLLOW) }
        guard count == size else { return false }
        let value = try? PropertyListSerialization.propertyList(from: data, format: nil)
        return value as? String == "com.apple.backupd"
    }

    func setExcluded(_ enabled: Bool) throws {
        if enabled == hasLocalMark { return }
        _ = try command("/usr/bin/tmutil", [enabled ? "addexclusion" : "removeexclusion", path])
        guard hasLocalMark == enabled else { throw Problem("Не удалось изменить исключение для \(path)") }
    }
}

struct FolderPlan: Equatable {
    enum Action { case exclude, adopt, keep }
    let folder: ExactFolder
    let record: Record
    let action: Action
    let source: String
}

extension Engine {
    func planFolder(_ raw: String) throws -> FolderPlan {
        let folder = try ExactFolder(raw)
        let path = folder.path
        guard let item = identity(path, folder.rule) else {
            throw Problem("Выберите доступную папку, а не файл, ссылку или корень диска.")
        }
        let file = try ruleFile()
        let managed = try records()
        let parent = (path as NSString).deletingLastPathComponent
        let flags = try excluded([path, parent])
        let action: FolderPlan.Action
        if flags.contains(path) {
            guard folder.hasLocalMark else {
                throw Problem(flags.contains(parent) ?
                    "Папка уже исключена вместе с родительским каталогом. Его правило останется без изменений." :
                    "Этим исключением управляет macOS. Локальной отметки на папке нет.")
            }
            if var current = managed[path] {
                current.rule = folder.rule
                action = item.matches(current) ? .keep : .adopt
            } else { action = .adopt }
        } else {
            guard !folder.hasLocalMark else { throw Problem("Не удалось проверить отметку Time Machine.") }
            action = .exclude
        }
        if file.active.contains(folder.rule), action == .keep, managed[path]?.rule == folder.rule {
            throw Problem("Эта папка уже добавлена в «Правила».")
        }
        return FolderPlan(folder: folder, record: item, action: action, source: file.source)
    }

    func confirmFolder(_ plan: FolderPlan) throws {
        try locked {
            let folder = plan.folder
            guard try planFolder(folder.path) == plan else {
                throw Problem("Папка или правила изменились. Проверьте путь ещё раз.")
            }
            let file = try ruleFile()
            let next = try file.changing(folder.rule, enabled: true)
            let previous = try records()
            var updated = previous
            updated[folder.path] = plan.record
            guard plan.record.matches(identity(folder.path, folder.rule)) else {
                throw Problem("Папку заменили. Выберите её ещё раз.")
            }
            try save(updated)
            do {
                if plan.action == .exclude { try folder.setExcluded(true) }
                guard try excluded([folder.path]).contains(folder.path), folder.hasLocalMark,
                      plan.record.matches(identity(folder.path, folder.rule)) else {
                    throw Problem("Time Machine не подтвердила исключение.")
                }
                try writeRules(next, expected: plan.source)
            } catch {
                if plan.action == .exclude, plan.record.matches(identity(folder.path, folder.rule)), folder.hasLocalMark {
                    try folder.setExcluded(false)
                }
                try save(previous)
                throw Problem("Папка не добавлена. Проверьте права доступа. \(error.localizedDescription)")
            }
            try? note("folder \(plan.action) \(folder.path)")
        }
    }
}
