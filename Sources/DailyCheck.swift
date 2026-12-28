import Foundation
import ServiceManagement

struct DailyTime: Equatable {
    let hour: Int
    let minute: Int
    static let noon = DailyTime(hour: 12, minute: 0)!

    init?(hour: Int, minute: Int) {
        guard (0..<24).contains(hour), (0..<60).contains(minute) else { return nil }
        self.hour = hour
        self.minute = minute
    }

    var interval: [String: Int] { ["Hour": hour, "Minute": minute] }
    var text: String { String(format: "%02d:%02d", hour, minute) }

    // Only the preference for a disabled schedule lives in defaults. When enabled
    // the launch agent's interval is authoritative, including after an upgrade.
    static func preferred(in defaults: UserDefaults = .standard) -> Self {
        guard let minutes = defaults.object(forKey: "dailyMinutes") as? Int else { return .noon }
        return Self(hour: minutes / 60, minute: minutes % 60) ?? .noon
    }
    func remember(in defaults: UserDefaults = .standard) {
        defaults.set(hour * 60 + minute, forKey: "dailyMinutes")
    }
}

struct DailyCheck {
    enum State: Equatable {
        case off, enabled, needsApproval, unavailable
        var isOn: Bool { self == .enabled || self == .needsApproval }
    }

    static let plist = "dev.puskai.tmignore.daily.plist"
    private let service = SMAppService.agent(plistName: plist)
    private let agent = UserAgent(home: FileManager.default.homeDirectoryForCurrentUser.path)

    func schedule() throws -> (state: State, time: DailyTime) {
        if let job = try agent.read() {
            if SMAppService.statusForLegacyPlist(at: agent.url) == .requiresApproval {
                return (.needsApproval, job.time)
            }
            if try agent.loaded(job) { return (.enabled, job.time) }
        }
        switch service.status {
        case .enabled: return (.enabled, .noon)
        case .requiresApproval: return (.needsApproval, .noon)
        case .notRegistered: return (.off, .preferred())
        case .notFound:
            let path = Bundle.main.bundleURL.appendingPathComponent("Contents/Library/LaunchAgents/" + Self.plist)
            return (FileManager.default.fileExists(atPath: path.path) ? .off : .unavailable, .preferred())
        default: return (.unavailable, .preferred())
        }
    }

    func update(enabled: Bool, time: DailyTime) throws {
        let engine = Engine()
        try engine.locked {
            let current = try schedule()
            guard current.state != .unavailable else { throw Problem("Не удалось найти встроенную задачу TMIgnore.") }
            if !enabled && !current.state.isOn {
                time.remember()
                return
            }
            if enabled && current.state.isOn && time == current.time { return }
            if enabled {
                let path = Bundle.main.bundleURL.path
                guard !path.hasPrefix("/Volumes/"), !path.contains("/AppTranslocation/") else {
                    throw Problem("Перенесите TMIgnore в «Программы» и откройте приложение оттуда.")
                }
                _ = try engine.ruleFile()
            }
            let old = try agent.read()
            let loaded = try agent.loaded(old)
            let bundled = service.status == .enabled || service.status == .requiresApproval
            guard !(loaded && bundled) else { throw Problem("Обнаружены две задачи TMIgnore. Проверьте объекты входа.") }
            if enabled && current.state == .needsApproval {
                throw Problem("Сначала разрешите фоновую работу TMIgnore в Системных настройках.")
            }
            // The signed bundle always describes noon. A custom StartCalendarInterval
            // has to live outside it. Switch jobs only on explicit edits.
            let backup = try old.map { try agent.retire($0, loaded: loaded) }
            var removedBundle = false
            var installedBundle = false
            var installedJob: UserAgent.Job?
            do {
                if bundled {
                    try service.unregister()
                    removedBundle = true
                }
                if enabled {
                    if time == .noon {
                        try service.register()
                        installedBundle = true
                    } else {
                        installedJob = try agent.install(time)
                    }
                }
                let actual = try schedule()
                guard actual.state.isOn == enabled && (!enabled || actual.time == time) else {
                    throw Problem("macOS не подтвердила изменение расписания.")
                }
                time.remember()
                // Preserve the original installer plist, but discard transient
                // rollback copies of time edits after successful verification.
                if let backup, let old, old.customTime { try? FileManager.default.removeItem(at: backup) }
            } catch {
                do {
                    if installedBundle { try service.unregister() }
                    if let job = installedJob { _ = try agent.retire(job, loaded: agent.loaded(job)) }
                    if let backup { try agent.restore(backup, loaded: loaded) }
                    if removedBundle { try service.register() }
                } catch {
                    throw Problem("Не удалось восстановить расписание. Проверьте объекты входа в Системных настройках.")
                }
                throw error
            }
        }
    }
}

struct UserAgent {
    struct Job {
        let time: DailyTime
        let program: String
        let data: Data
        let customTime: Bool
    }

    let home: String
    let label = "dev.puskai.tmignore"
    var url: URL { URL(fileURLWithPath: home + "/Library/LaunchAgents/" + label + ".plist") }
    private var domain: String { "gui/\(getuid())" }
    private var conflict: Problem { Problem("Найдено нестандартное расписание TMIgnore. Оно оставлено без изменений.") }

    func definition(time: DailyTime, program: String) -> [String: Any] {
        ["Label": label, "Program": program, "ProgramArguments": [program, "--apply"],
         "AssociatedBundleIdentifiers": "dev.puskai.tmignore", "ProcessType": "Background",
         "LowPriorityIO": true, "StartCalendarInterval": time.interval]
    }

    func read() throws -> Job? {
        var info = stat()
        if lstat(url.path, &info) == -1 && errno == ENOENT { return nil }
        guard info.st_uid == getuid(), info.st_mode & S_IFMT == S_IFREG,
              let data = try? Data(contentsOf: url),
              let job = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              job["Label"] as? String == label,
              let args = job["ProgramArguments"] as? [String], args.count == 2, args[1] == "--apply",
              let interval = job["StartCalendarInterval"] as? [String: Int],
              let h = interval["Hour"], let m = interval["Minute"],
              let time = DailyTime(hour: h, minute: m), interval == time.interval
        else { throw conflict }
        let program = args[0]
        if job["Program"] == nil {
            // Accept only the original installer's noon job, never a hand-edited schedule.
            guard program == home + "/Applications/TMIgnore.app/Contents/MacOS/TMIgnore", time == .noon,
                  Set(job.keys).isSubset(of: ["Label", "ProgramArguments", "StartCalendarInterval",
                     "AssociatedBundleIdentifiers", "ProcessType", "LowPriorityIO", "StandardErrorPath"])
            else { throw conflict }
        } else {
            guard program == Bundle.main.executableURL?.path,
                  NSDictionary(dictionary: job).isEqual(to: definition(time: time, program: program))
            else { throw conflict }
        }
        return Job(time: time, program: program, data: data, customTime: job["Program"] != nil)
    }

    func loaded(_ job: Job?) throws -> Bool {
        let data = try command("/bin/launchctl", ["print", domain + "/" + label], timeout: 3, emptyOnExit: 113)
        if data.isEmpty { return false }
        let lines = String(decoding: data, as: UTF8.self).split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        guard let job, lines.contains("path = " + url.path), lines.contains("program = " + job.program),
              lines.contains("--apply") else { throw conflict }
        return true
    }

    private func bootstrap() throws {
        _ = try command("/bin/launchctl", ["bootstrap", domain, url.path], timeout: 10)
    }

    func install(_ time: DailyTime) throws -> Job {
        guard let program = Bundle.main.executableURL?.path else { throw conflict }
        let data = try PropertyListSerialization.data(fromPropertyList: definition(time: time, program: program),
                                                      format: .xml, options: 0)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .withoutOverwriting)
        let job = Job(time: time, program: program, data: data, customTime: true)
        do {
            try bootstrap()
        } catch {
            if try loaded(job) { return job }
            if try read()?.data == data { try FileManager.default.removeItem(at: url) }
            throw error
        }
        return job
    }

    func retire(_ job: Job, loaded: Bool) throws -> URL {
        guard try read()?.data == job.data else { throw conflict }
        let backup = URL(fileURLWithPath: home + "/.local/state/tmignore/legacy-" + UUID().uuidString + ".plist")
        try FileManager.default.moveItem(at: url, to: backup)
        if loaded {
            do {
                _ = try command("/bin/launchctl", ["bootout", domain + "/" + label], timeout: 10)
            } catch {
                try FileManager.default.moveItem(at: backup, to: url)
                throw error
            }
        }
        return backup
    }

    func restore(_ backup: URL, loaded: Bool) throws {
        try FileManager.default.moveItem(at: backup, to: url)
        if loaded { try bootstrap() }
    }
}
