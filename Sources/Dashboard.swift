import SwiftUI
import AppKit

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
    @State private var schedule = ""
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
            let agent = "gui/\(getuid())/dev.puskai.tmignore"
            if let data = try? command("/bin/launchctl", ["print",agent], timeout: 3),
               String(decoding: data, as: UTF8.self).contains("/TMIgnore.app/Contents/MacOS/TMIgnore") {
                schedule = "Ежедневно в 12:00"
            } else { schedule = "Автозапуск не подключён" }
        } catch { issue = error.localizedDescription }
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
                    Label(schedule,systemImage:"clock").foregroundStyle(.secondary)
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
