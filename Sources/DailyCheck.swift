import Foundation
import ServiceManagement

struct DailyCheck {
    enum State: Equatable {
        case off, enabled, needsApproval, unavailable
        var isOn: Bool { self == .enabled || self == .needsApproval }
    }

    static let plist = "dev.puskai.tmignore.daily.plist"
    private let service = SMAppService.agent(plistName: plist)
    private let legacy = LegacyAgent(home: FileManager.default.homeDirectoryForCurrentUser.path)

    func state() throws -> State {
        if try legacy.installed() {
            if SMAppService.statusForLegacyPlist(at: legacy.url) == .requiresApproval { return .needsApproval }
            if try legacy.loaded() { return .enabled }
        }
        switch service.status {
        case .enabled: return .enabled
        case .requiresApproval: return .needsApproval
        case .notRegistered: return .off
        case .notFound:
            let agent = Bundle.main.bundleURL.appendingPathComponent("Contents/Library/LaunchAgents/" + Self.plist)
            return FileManager.default.fileExists(atPath: agent.path) ? .off : .unavailable
        default: return .unavailable
        }
    }

    func setEnabled(_ enabled: Bool) throws {
        let engine = Engine()
        try engine.locked {
            let current = try state()
            guard current != .unavailable else { throw Problem("Не удалось найти встроенную задачу TMIgnore.") }
            guard current.isOn != enabled else { return }
            if enabled {
                let path = Bundle.main.bundleURL.path
                guard !path.hasPrefix("/Volumes/"), !path.contains("/AppTranslocation/") else {
                    throw Problem("Перенесите TMIgnore в «Программы» и откройте приложение оттуда.")
                }
                _ = try engine.ruleFile()
            }
            // Never install a second job alongside a manually bootstrapped one.
            if enabled {
                guard try !legacy.loaded() else { throw Problem("Предыдущая задача уже запущена.") }
                // A dormant legacy plist would otherwise load again at the next login.
                let saved = try legacy.installed() ? legacy.archive() : nil
                do { try service.register() }
                catch {
                    if let saved { try FileManager.default.moveItem(at: saved, to: legacy.url) }
                    throw error
                }
            } else {
                if try legacy.installed() { try legacy.retire() }
                if service.status == .enabled || service.status == .requiresApproval {
                    try service.unregister()
                }
            }
            guard try state().isOn == enabled else {
                throw Problem("macOS не подтвердила изменение расписания. Проверьте раздел «Объекты входа» в Системных настройках.")
            }
        }
    }
}

// Older installers placed a plist in ~/Library/LaunchAgents. Keep it working
// until the user explicitly changes the schedule. Never edit custom jobs.
struct LegacyAgent {
    let home: String
    let label = "dev.puskai.tmignore"
    var url: URL { URL(fileURLWithPath: home + "/Library/LaunchAgents/" + label + ".plist") }
    private var executable: String { home + "/Applications/TMIgnore.app/Contents/MacOS/TMIgnore" }
    private var domain: String { "gui/\(getuid())" }
    private var conflict: Problem { Problem("Найдено нестандартное расписание TMIgnore. Оно оставлено без изменений.") }

    func installed() throws -> Bool {
        var info = stat()
        if lstat(url.path, &info) == -1 && errno == ENOENT { return false }
        guard info.st_uid == getuid(), info.st_mode & S_IFMT == S_IFREG,
              let data = try? Data(contentsOf: url),
              let job = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              job["Label"] as? String == label,
              job["ProgramArguments"] as? [String] == [executable, "--apply"],
              job["StartCalendarInterval"] as? [String: Int] == ["Hour": 12, "Minute": 0],
              Set(job.keys).isSubset(of: ["Label", "ProgramArguments", "StartCalendarInterval",
                  "AssociatedBundleIdentifiers", "ProcessType", "LowPriorityIO", "StandardErrorPath"])
        else { throw conflict }
        return true
    }

    func loaded() throws -> Bool {
        // launchctl returns 113 for a missing service. Other failures must not look like "off".
        let data = try command("/bin/launchctl", ["print", domain + "/" + label], timeout: 3, emptyOnExit: 113)
        if data.isEmpty { return false }
        let lines = String(decoding: data, as: UTF8.self).split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        guard lines.contains("path = " + url.path), lines.contains("program = " + executable),
              lines.contains("--apply") else { throw conflict }
        return true
    }

    func archive() throws -> URL {
        let backup = URL(fileURLWithPath: home + "/.local/state/tmignore/legacy-" + UUID().uuidString + ".plist")
        try FileManager.default.moveItem(at: url, to: backup)
        return backup
    }

    func retire() throws {
        let running = try loaded()
        let backup = try archive()
        if running {
            do {
                _ = try command("/bin/launchctl", ["bootout", domain + "/" + label], timeout: 10)
            } catch {
                try FileManager.default.moveItem(at: backup, to: url)
                throw error
            }
        }
    }
}
