import SwiftUI
import AppKit
import ServiceManagement

struct TMIgnoreApp: App {
    var body: some Scene {
        Window("TMIgnore", id: "dashboard") {
            Dashboard().tint(.teal)
        }
        .defaultSize(width: 770, height: 565)
        .windowToolbarStyle(.unifiedCompact)
    }
}

struct Dashboard: View {
    @State private var inventory = Inventory()
    @State private var pendingReturns = Inventory()
    @State private var candidates = Inventory()
    @State private var file: RuleFile?
    @State private var tab = 0
    @State private var search = ""
    @State private var busy = false
    @State private var status = ""
    @State private var history = ""
    @State private var daily: DailyCheck.State = .unavailable
    @State private var dailyTime = DailyTime.noon
    @State private var editTime = false
    @State private var confirmDaily = false
    @State private var dailyIssue: String?
    @State private var issue: String?
    @State private var confirm = false
    @State private var folderRequest: FolderRequest?
    private let engine = Engine()

    private func reload() {
        do {
            if file == nil {
                try engine.prepareFirstLaunch(template: Bundle.main.url(forResource: "Default", withExtension: "tmignore"))
            }
            inventory = try engine.records()
            let latest = try engine.ruleFile()
            if file?.source != latest.source {
                candidates = [:]
                pendingReturns = [:]
                if tab == 4 { tab = 0 }
            }
            file = latest
            let log = (try? String(contentsOfFile: engine.log, encoding: .utf8)) ?? ""
            let lines = log.split(separator:"\n")
            history = lines.suffix(160).reversed().joined(separator:"\n")
            if (status.isEmpty || status.hasPrefix("Последний запуск")), let line = lines.last(where: { $0.contains("mode=apply ") }) {
                status = "Последний запуск  " + line.prefix(19).replacingOccurrences(of:"T",with:" ")
            }
        } catch { issue = error.localizedDescription }
        refreshDaily()
    }

    private func refreshDaily() {
        do {
            let schedule = try DailyCheck().schedule()
            daily = schedule.state
            dailyTime = schedule.time
            dailyIssue = daily == .unavailable ? "Задача не найдена. Проверьте установку приложения." : nil
            if daily != .needsApproval && status == Self.approvalHint { status = "" }
        } catch {
            daily = .unavailable
            dailyIssue = error.localizedDescription
        }
    }

    private static let approvalHint = "Разрешите фоновую работу TMIgnore в Системных настройках."

    private func changeDaily(_ enabled: Bool, time: DailyTime? = nil) {
        guard !busy else { return }
        let selected = time ?? dailyTime
        busy = true
        Task {
            defer { busy = false }
            do {
                try await Task.detached { try DailyCheck().update(enabled: enabled, time: selected) }.value
                status = enabled ? "Ежедневная проверка в \(selected.text)" :
                    (time == nil ? "Ежедневная проверка выключена" : "Время сохранено. Проверка выключена.")
            } catch { issue = error.localizedDescription }
            refreshDaily()
            if daily == .needsApproval { status = Self.approvalHint }
        }
    }

    private var dailySwitch: some View {
        HStack(spacing: 6) {
            Toggle("Ежедневно", isOn: Binding(get: { daily.isOn }, set: { enabled in
                if enabled { confirmDaily = true } else { changeDaily(false) }
            }))
            .toggleStyle(.switch).controlSize(.small)
            .disabled(busy || daily == .unavailable || (file == nil && !daily.isOn))
            .help("Проверять папки и применять активные правила, даже когда окно закрыто")
            .alert("Включить ежедневную проверку?", isPresented: $confirmDaily) {
                Button("Включить") { changeDaily(true) }
                Button("Отмена", role: .cancel) {}
            } message: {
                Text("Каждый день в \(dailyTime.text) по времени Mac TMIgnore будет автоматически применять активные правила без подтверждения. Новые совпадения будут исключены из резервных копий. Папки, которые перестали соответствовать правилам проектов, вернутся в копирование.")
            }
            Button { editTime = true } label: {
                HStack(spacing: 4) {
                    Image(systemName: "clock")
                    Text(dailyTime.text).monospacedDigit()
                    Image(systemName: "chevron.down").font(.caption2)
                }
            }
            .accessibilityLabel("Время проверки, \(dailyTime.text)")
            .controlSize(.small)
            .help("Изменить время ежедневной проверки")
            .disabled(busy || daily == .unavailable || daily == .needsApproval)
            .popover(isPresented: $editTime, arrowEdge: .bottom) {
                ScheduleEditor(time: dailyTime, enabled: daily.isOn) { selected in
                    changeDaily(daily.isOn, time: selected)
                }
            }
            if daily == .needsApproval {
                Button("Разрешить…") { SMAppService.openSystemSettingsLoginItems() }
                    .buttonStyle(.link).help("Открыть настройки фоновой работы")
            } else if let dailyIssue {
                Button { issue = dailyIssue } label: { Image(systemName: "exclamationmark.triangle") }
                    .buttonStyle(.borderless).help(dailyIssue)
            }
        }
    }

    private func updateRule(_ name: String, _ enabled: Bool?, _ restore: Bool, _ newPaths: Inventory) {
        guard let source = file?.source, !busy else { return }
        if enabled == true, let folder = ExactFolder.parse(name) {
            folderRequest = FolderRequest(path: folder.path)
            return
        }
        busy = true
        status = restore ? "Возвращаем папки в копирование…" : "Сохраняем правило…"
        Task {
            defer { busy = false }
            do {
                let restored = try await Task.detached(priority: .userInitiated) {
                    try Engine().changeRule(name, enabled: enabled, expected: source, restore: restore)
                }.value
                reload()
                candidates = newPaths
                search = ""
                if restore { status = "Правило обновлено · Снято исключений: \(restored)" }
                else if !newPaths.isEmpty { status = "Маска включена · Новых папок: \(newPaths.count)" }
                else { status = enabled == true ? "Правило включено" : "Правило выключено" }
            } catch {
                reload()
                status = "Проверьте состояние правила"
                issue = error.localizedDescription
            }
        }
    }

    private func run(_ mode: Mode) {
        busy = true
        let approved = mode == .apply ? candidates : nil
        status = mode == .preview ? "Проверяем папки…" : "Обновляем исключения…"
        Task {
            defer { busy = false }
            do {
                let report = try await Task.detached(priority: .utility) {
                    try Engine().run(mode, approved: approved)
                }.value
                candidates = report.candidates
                pendingReturns = report.pendingReturns
                if tab == 4 && pendingReturns.isEmpty { tab = 0 }
                if mode == .preview {
                    status = "Проверено папок: \(report.checked) · Новых: \(candidates.count)"
                    if !pendingReturns.isEmpty {
                        status += " · К возврату: \(pendingReturns.count)"
                        tab = 4
                        search = ""
                    } else if !candidates.isEmpty { tab = 1 }
                } else {
                    status = "Добавлено исключений: \(report.changes)"
                    if report.returned > 0 { status += " · Возвращено в копирование: \(report.returned)" }
                    tab = 0
                }
                if report.warnings > 0 { status += " · Предупреждений: \(report.warnings)" }
                reload()
            } catch {
                status = "Проверка прервана"
                issue = error.localizedDescription
                reload()
            }
        }
    }

    private func folders(_ items: Inventory) -> some View {
        let paths = items.keys.filter { search.isEmpty || $0.localizedCaseInsensitiveContains(search) }.sorted()
        return VStack(spacing: 0) {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Поиск по пути", text: $search).textFieldStyle(.plain)
                if !search.isEmpty {
                    Button { search = "" } label: { Image(systemName:"xmark.circle.fill") }.buttonStyle(.plain)
                }
                Text("\(paths.count)").monospacedDigit().foregroundStyle(.secondary)
            }.padding(.horizontal,14).padding(.vertical,10)
            Divider()
            if paths.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: search.isEmpty ? "folder.badge.checkmark" : "magnifyingglass")
                        .font(.largeTitle).foregroundStyle(.teal)
                    Text(search.isEmpty ? (tab == 1 ? "Нет новых папок" : "Реестр пуст") : "Папки не найдены")
                    if tab == 1 && search.isEmpty { Text("Нажмите «Проверить», чтобы найти новые папки.").foregroundStyle(.secondary) }
                }.frame(maxWidth:.infinity, maxHeight:.infinity)
            } else {
                List(paths, id: \.self) { path in
                    HStack(spacing: 10) {
                        Image(systemName: "folder.fill").foregroundStyle(.teal)
                        Text((path as NSString).abbreviatingWithTildeInPath)
                            .lineLimit(1).truncationMode(.middle).help(path)
                        Spacer()
                        Button { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath:path)]) }
                        label: { Image(systemName:"arrow.up.forward.square") }
                        .buttonStyle(.borderless).help("Показать в Finder")
                    }.padding(.vertical,4)
                }.listStyle(.plain)
            }
        }
    }

    var body: some View {
        VStack(spacing: 18) {
            HStack(spacing: 12) {
                Image(nsImage: NSApplication.shared.applicationIconImage).resizable().frame(width:74,height:74)
                VStack(alignment:.leading,spacing:6) {
                    Text("Исключения Time Machine").font(.title2.bold())
                    dailySwitch
                }
                Spacer()
                if busy { ProgressView().controlSize(.small) }
                Button { folderRequest = FolderRequest() } label: {
                    Label("Добавить папку", systemImage: "folder.badge.plus")
                }.controlSize(.large).disabled(busy || file == nil)
                Button { run(.preview) } label: { Label("Проверить", systemImage:"arrow.clockwise") }
                    .controlSize(.large).buttonStyle(.borderedProminent).disabled(busy)
            }
            Picker("Раздел", selection:$tab) {
                Text("Папки · \(inventory.count)").tag(0)
                Text("Новые · \(candidates.count)").tag(1)
                if !pendingReturns.isEmpty {
                    Text("К возврату · \(pendingReturns.count)").tag(4)
                }
                Text("Правила · \(file?.active.count ?? 0)").tag(2)
                Text("Журнал").tag(3)
            }.pickerStyle(.segmented).labelsHidden()
            Group {
                switch tab {
                case 0: folders(inventory)
                case 1: folders(candidates)
                case 4:
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Эти папки больше не проходят проверку. При следующем применении правил TMIgnore снимет с них свои исключения.")
                            .font(.callout).padding()
                        folders(pendingReturns)
                    }
                case 2:
                    if let file {
                        RuleList(file: file, inventory: inventory, busy: busy, change: updateRule)
                    } else { Text("Проверьте файл ~/.tmignore") }
                default:
                    ScrollView {
                        Text(history.isEmpty ? "Журнал пока пуст" : history)
                            .font(.system(.caption,design:.monospaced)).textSelection(.enabled)
                            .frame(maxWidth:.infinity,alignment:.leading).padding()
                    }
                }
            }.frame(maxWidth:.infinity,maxHeight:.infinity)
            .background(.background, in: RoundedRectangle(cornerRadius:12))
            .clipShape(RoundedRectangle(cornerRadius:12))
            .overlay(RoundedRectangle(cornerRadius:12).stroke(.quaternary))
            HStack {
                Text(status).foregroundStyle(.secondary).font(.callout)
                Spacer()
                if tab == 1 && !candidates.isEmpty {
                    Button("Добавить исключения") { confirm = true }.disabled(busy)
                } else {
                    Button(tab == 3 ? "Открыть журнал" : "Открыть .tmignore") {
                        let file = URL(fileURLWithPath:tab == 3 ? engine.log : engine.config)
                        NSWorkspace.shared.open([file],withApplicationAt:URL(fileURLWithPath:"/System/Applications/TextEdit.app"),
                                                configuration:NSWorkspace.OpenConfiguration())
                    }
                }
            }
        }
        .padding(22).frame(minWidth:710,minHeight:440)
        .sheet(item: $folderRequest) { request in
            FolderEditor(request: request) { plan in
                reload()
                search = ""
                tab = 2
                status = plan.action == .adopt ? "Исключение перенесено в TMIgnore" : "Папка исключена из Time Machine"
            }
        }
        .onAppear { reload() }
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.didBecomeActiveNotification)) { _ in
            if !busy { reload() }
        }
        .confirmationDialog("Исключить из будущих копий Time Machine все новые папки (\(candidates.count))?",
                            isPresented:$confirm, titleVisibility:.visible) {
            Button("Исключить") { run(.apply) }
        } message: {
            Text("TMIgnore также снимет свои исключения с папок, которые не пройдут повторную проверку.")
        }
        .alert("TMIgnore",isPresented:Binding(get:{ issue != nil },set:{ if !$0 { issue = nil } })) {
            Button("OK") { issue = nil }
        } message: { Text(issue ?? "") }
    }
}

private struct ScheduleEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var hour: Int
    @State private var minute: Int
    let time: DailyTime
    let enabled: Bool
    let save: (DailyTime) -> Void

    init(time: DailyTime, enabled: Bool, save: @escaping (DailyTime) -> Void) {
        self.time = time
        self.enabled = enabled
        self.save = save
        _hour = State(initialValue: time.hour)
        _minute = State(initialValue: time.minute)
    }

    private var zone: String {
        let local = TimeZone.autoupdatingCurrent
        let offset = local.secondsFromGMT() / 60
        let sign = offset < 0 ? "−" : "+"
        return "\(local.identifier) · UTC\(sign)\(String(format: "%02d:%02d", abs(offset) / 60, abs(offset) % 60))"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Время ежедневной проверки").font(.headline)
            HStack(spacing: 6) {
                Picker("Часы", selection: $hour) {
                    ForEach(0..<24) { Text(String(format: "%02d", $0)).tag($0) }
                }
                Text(":").font(.title3)
                Picker("Минуты", selection: $minute) {
                    ForEach(0..<60) { Text(String(format: "%02d", $0)).tag($0) }
                }
                Spacer()
                Text("По времени Mac").foregroundStyle(.secondary)
            }
            .labelsHidden().monospacedDigit().controlSize(.large).fixedSize(horizontal: false, vertical: true)
            Label(zone, systemImage: "globe").font(.callout).foregroundStyle(.secondary)
            if !enabled {
                Text("Расписание останется выключенным.").font(.callout).foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button("Отмена") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Сохранить") {
                    guard let selected = DailyTime(hour: hour, minute: minute) else { return }
                    dismiss()
                    save(selected)
                }
                .keyboardShortcut(.defaultAction)
                .disabled(hour == time.hour && minute == time.minute)
            }
        }.padding(18).frame(width: 310)
    }
}
