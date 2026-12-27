import SwiftUI
import AppKit

struct FolderRequest: Identifiable {
    let id = UUID()
    var path = ""
}

struct FolderEditor: View {
    let request: FolderRequest
    let completed: (FolderPlan) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var input = ""
    @State private var plan: FolderPlan?
    @State private var busy = false
    @State private var problem: String?
    @FocusState private var focused: Bool

    private func browse() {
        let picker = NSOpenPanel()
        picker.canChooseFiles = false
        picker.canChooseDirectories = true
        picker.allowsMultipleSelection = false
        picker.treatsFilePackagesAsDirectories = true
        picker.canCreateDirectories = false
        picker.prompt = "Выбрать"
        picker.message = "Выберите папку для исключения из Time Machine"
        if picker.runModal() == .OK, let url = picker.url {
            input = url.path
            check()
        }
    }

    private func check() {
        guard !busy, !input.isEmpty else { return }
        busy = true
        plan = nil
        problem = nil
        let path = input.hasPrefix("~/") ? (input as NSString).expandingTildeInPath : input
        Task {
            defer { busy = false }
            do {
                plan = try await Task.detached(priority: .userInitiated) {
                    try Engine().planFolder(path)
                }.value
            } catch { problem = error.localizedDescription }
        }
    }

    private func submit(_ selection: FolderPlan) {
        busy = true
        Task {
            defer { busy = false }
            do {
                try await Task.detached(priority: .userInitiated) {
                    try Engine().confirmFolder(selection)
                }.value
                dismiss()
                completed(selection)
            } catch {
                plan = nil
                problem = error.localizedDescription
            }
        }
    }

    private var action: String {
        switch plan?.action {
        case .adopt: return "Взять под управление"
        case .keep: return "Включить правило"
        case .exclude: return "Исключить папку"
        case nil: return "Проверить путь"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("Исключить папку", systemImage: "folder.badge.minus").font(.title2.bold())
            if request.path.isEmpty {
                HStack {
                    TextField("Полный путь к папке", text: Binding(get: { input }, set: {
                        input = $0
                        plan = nil
                        problem = nil
                    }))
                    .focused($focused)
                    .textFieldStyle(.roundedBorder)
                    .autocorrectionDisabled()
                    Button("Выбрать…", action: browse)
                }.controlSize(.large).disabled(busy)
            }
            if let plan {
                Text(plan.folder.path).font(.system(.body, design: .monospaced))
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                if plan.action == .adopt {
                    Label("Папка уже исключена из Time Machine", systemImage: "checkmark.circle")
                        .foregroundStyle(.teal)
                    Text("TMIgnore сохранит текущую отметку. При отключении правила вы сможете вернуть папку в резервное копирование.")
                } else if plan.action == .keep {
                    Text("Папка уже под управлением TMIgnore. Отдельное правило сохранит исключение независимо от масок.")
                } else {
                    Text("После подтверждения вся папка, включая вложенные файлы и настройки, перестанет попадать в будущие копии Time Machine.")
                }
                Text("Ежедневная проверка повторно исключит папку, если она появится заново по этому пути.")
                    .foregroundStyle(.secondary)
            } else if let problem {
                Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            } else {
                Text("Выберите папку или вставьте её путь. Символы * и ? считаются частью имени.").foregroundStyle(.secondary)
            }
            Divider()
            HStack {
                if busy { ProgressView().controlSize(.small) }
                Spacer()
                Button("Отмена") { dismiss() }.keyboardShortcut(.cancelAction).disabled(busy && plan != nil)
                Button(action) {
                    if let plan { submit(plan) } else { check() }
                }.buttonStyle(.borderedProminent).disabled(input.isEmpty || busy)
            }
        }
        .padding(24).frame(width: 550)
        .fixedSize(horizontal: false, vertical: true)
        .interactiveDismissDisabled(busy && plan != nil)
        .onAppear {
            input = request.path
            if !input.isEmpty { check() } else { focused = true }
        }
    }
}
