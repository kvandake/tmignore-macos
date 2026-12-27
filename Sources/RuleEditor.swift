import SwiftUI

struct MaskSheet: View {
    let existing: [String]
    var projectRule: String? = nil
    let add: (String, Inventory) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var input = ""
    @State private var report: ResultSet?
    @State private var problem: String?
    @State private var scan: Task<Void, Never>?
    @FocusState private var focused: Bool

    private func preview() {
        do {
            let rule = try projectRule ?? FolderMask(input).name
            guard projectRule != nil || !existing.contains(rule) else {
                throw Problem("Такая маска уже есть. Найдите её в списке правил.")
            }
            problem = nil
            report = nil
            scan = Task {
                let worker = Task.detached(priority: .userInitiated) {
                    try ProjectRule.titles[rule] != nil ? Engine().previewProject(rule) : Engine().previewMask(rule)
                }
                await withTaskCancellationHandler {
                    do {
                        let found = try await worker.value
                        guard !Task.isCancelled else { return }
                        report = found
                    } catch {
                        guard !Task.isCancelled else { return }
                        problem = error.localizedDescription
                    }
                    scan = nil
                } onCancel: { worker.cancel() }
            }
        } catch { problem = error.localizedDescription }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(projectRule.flatMap { ProjectRule.titles[$0] } ?? "Новая маска", systemImage: "folder.badge.plus").font(.title2.bold())
            Text("Поиск папок в ~/projects и ~/.codex/worktrees").foregroundStyle(.secondary)
            if let projectRule {
                Text(ProjectRule.hint(projectRule) + " Учитываем только игнорируемые Git папки без отслеживаемых файлов. Если проверка перестанет проходить, при следующем применении снимем отметку этого правила.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if problem != nil { Button("Повторить проверку", action: preview) }
            } else {
                HStack {
                    TextField("Например, **/cache-*/", text: $input)
                        .focused($focused).font(.system(.body, design: .monospaced))
                        .textFieldStyle(.roundedBorder).onSubmit { if scan == nil { preview() } }
                        .onChange(of: input) {
                            scan?.cancel()
                            scan = nil
                            report = nil
                            problem = nil
                        }
                    Button("Найти папки", action: preview).disabled(input.isEmpty || scan != nil)
                }.controlSize(.large)
                Text("В имени папки * заменяет любое число символов, ? — один. Две звёздочки ** обозначают любое число уровней вложенности.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if let report {
                Text("Совпадений: \(report.checked)  ·  Новых: \(report.candidates.count)  ·  Предупреждений: \(report.warnings)")
                    .font(.headline)
                if report.checked == 0 {
                    Text("Совпадений пока нет. Правило будет действовать и для новых папок.")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List(report.managed.keys.sorted(), id: \.self) { path in
                        HStack {
                            Text((path as NSString).abbreviatingWithTildeInPath)
                                .lineLimit(1).truncationMode(.middle).help(path)
                            Spacer()
                            if report.candidates[path] == nil { Text("Уже исключена").foregroundStyle(.secondary) }
                        }
                    }.clipShape(RoundedRectangle(cornerRadius: 10))
                }
            } else {
                VStack(spacing: 10) {
                    if scan != nil {
                        ProgressView().controlSize(.small)
                        Text("Ищем папки и проверяем защиту файлов…")
                    } else if let problem {
                        Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                    } else {
                        Image(systemName: "folder.badge.magnifyingglass").font(.largeTitle).foregroundStyle(.teal)
                        Text("Проверьте совпадения перед добавлением")
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Divider()
            Text("Ежедневная проверка исключит подходящие папки из будущих копий Time Machine. Для ручного запуска откройте «Новые».")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Отмена") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(projectRule != nil ? "Включить правило" : "Добавить и включить") {
                    if let report, let rule = projectRule ?? (try? FolderMask(input).name) {
                        dismiss()
                        add(rule, report.candidates)
                    }
                }.buttonStyle(.borderedProminent).disabled(report == nil)
            }
        }
        .padding(24).frame(width: 570, height: 465)
        .onAppear { if projectRule != nil { preview() } else { focused = true } }
        .onDisappear { scan?.cancel() }
    }
}

struct RuleList: View {
    let file: RuleFile
    let inventory: Inventory
    let busy: Bool
    let change: (String, Bool?, Bool, Inventory) -> Void
    @State private var query = ""
    @State private var adding = false
    @State private var previewRule: PreviewRule?
    struct PreviewRule: Identifiable { let id: String }
    @State private var action: RuleAction?

    struct RuleAction: Identifiable {
        let id: String
        let remove: Bool
        let count: Int
    }

    private func row(_ rule: String, count: Int) -> some View {
        let folder = ExactFolder.parse(rule)
        let title = ProjectRule.titles[rule] ?? folder?.path ?? rule
        let enabled = file.active.contains(rule)
        let custom = !Engine.rules.contains(rule)
        return HStack(spacing: 10) {
            Image(systemName: folder != nil ? "folder.fill" : (custom ? "wand.and.stars" : "folder"))
                .foregroundStyle(enabled ? Color.teal : Color.secondary).frame(width: 20)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(.body, design: .monospaced)).lineLimit(1)
                    .truncationMode(.middle).help(title).foregroundStyle(enabled ? .primary : .secondary)
                if ProjectRule.titles[rule] != nil {
                    Text(ProjectRule.hint(rule))
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer()
            Text("\(count)").monospacedDigit().foregroundStyle(.secondary).help("Папок в реестре")
            if custom || (!enabled && count > 0) {
                Menu {
                    if !enabled && count > 0 {
                        Button("Вернуть папки в копирование") {
                            action = RuleAction(id: rule, remove: false, count: count)
                        }
                    }
                    if custom {
                        Button(folder == nil ? "Удалить маску" : "Удалить правило папки", role: .destructive) {
                            action = RuleAction(id: rule, remove: true, count: count)
                        }
                    }
                } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 24).help("Действия с правилом")
            } else { Color.clear.frame(width: 24, height: 1) }
            Toggle(title, isOn: Binding(get: { enabled }, set: { value in
                if value && ProjectRule.titles[rule] != nil { previewRule = PreviewRule(id: rule) }
                else if !value && count > 0 { action = RuleAction(id: rule, remove: false, count: count) }
                else { change(rule, value, false, [:]) }
            })).labelsHidden().toggleStyle(.switch).controlSize(.small)
        }.padding(.vertical, 4)
    }

    var body: some View {
        let counts = inventory.values.reduce(into: [String:Int]()) { $0[$1.rule, default: 0] += 1 }
        VStack(spacing: 0) {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Найти правило", text: $query).textFieldStyle(.plain)
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain)
                }
                Button { adding = true } label: { Label("Добавить маску", systemImage: "plus") }
                    .disabled(busy)
            }.padding(.horizontal, 14).padding(.vertical, 10)
            Divider()
            let visible = file.all.filter { query.isEmpty || $0.localizedCaseInsensitiveContains(query) ||
                (ProjectRule.titles[$0]?.localizedCaseInsensitiveContains(query) == true) }
            if visible.isEmpty {
                Text("Нет таких правил").foregroundStyle(.secondary).frame(maxHeight: .infinity)
            } else {
                List {
                    ForEach(["Выбранные папки", "Мои маски", "В проектах", "В домашней папке"], id: \.self) { section in
                        let rows = visible.filter {
                            let group = file.folders.contains($0) ? "Выбранные папки" : !Engine.rules.contains($0) ? "Мои маски" :
                                ($0.hasPrefix("**/") ? "В проектах" : "В домашней папке")
                            return group == section
                        }
                        if !rows.isEmpty {
                            Section(section) {
                                ForEach(rows, id: \.self) { rule in row(rule, count: counts[rule] ?? 0) }
                            }
                        }
                    }
                }.listStyle(.plain).disabled(busy)
            }
        }
        .sheet(item: $previewRule) { selection in
            MaskSheet(existing: file.all, projectRule: selection.id) { rule, candidates in
                change(rule, true, false, candidates)
            }
        }
        .sheet(isPresented: $adding) {
            MaskSheet(existing: file.all) { rule, candidates in
                query = ""
                change(rule, true, false, candidates)
            }
        }
        .confirmationDialog(action?.remove == true ? "Удалить правило?" : "Исключения Time Machine",
                            isPresented: Binding(get: { action != nil }, set: { if !$0 { action = nil } }),
                            titleVisibility: .visible, presenting: action) { choice in
            if choice.remove {
                Button("Удалить правило", role: .destructive) { change(choice.id, nil, true, [:]) }
            } else {
                if file.active.contains(choice.id) {
                    Button("Выключить и оставить исключения") { change(choice.id, false, false, [:]) }
                }
                Button(file.active.contains(choice.id) ? "Выключить и вернуть папки в копирование" : "Вернуть папки в копирование") {
                    change(choice.id, false, true, [:])
                }
            }
            Button("Отмена", role: .cancel) {}
        } message: { choice in
            Text("\(ProjectRule.titles[choice.id] ?? ExactFolder.parse(choice.id)?.path ?? choice.id)\nПапок в реестре: \(choice.count). \(choice.remove ? "Исключения этого правила будут сняты. " : "")Папки под другими активными правилами останутся исключёнными.")
        }
    }
}
