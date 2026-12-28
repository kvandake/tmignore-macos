import Foundation

umask(0o077)
let args = CommandLine.arguments.dropFirst().filter { !$0.hasPrefix("-psn_") }
if let flag = args.first, flag.hasPrefix("--") {
    if flag == "--help" {
        print("TMIgnore [--preview | --preview-returns | --preview-dotnet | --preview-rule RULE | --apply | --restore-disabled | --undo | --add-folder PATH | --adopt-folder PATH]")
        exit(0)
    }
    do {
        if flag == "--add-folder" || flag == "--adopt-folder" {
            guard args.count == 2, let path = args.last else { exit(64) }
            let engine = Engine()
            let plan = try engine.planFolder(path)
            guard (flag == "--adopt-folder") == (plan.action == .adopt) else {
                throw Problem(plan.action == .adopt ? "Подтвердите перенос через --adopt-folder." : "Нет внешней отметки для переноса.")
            }
            try engine.confirmFolder(plan)
            print("Time Machine: \(plan.action) \(plan.folder.path)")
            exit(0)
        }
        guard args.count == (flag == "--preview-rule" ? 2 : 1) else { exit(64) }
        let result: ResultSet
        let preview = flag == "--preview-dotnet" || flag == "--preview-rule"
        if preview { result = try Engine().previewProject(flag == "--preview-dotnet" ? DotNet.rule : args.last!) }
        else if flag == "--preview-returns" { result = try Engine().run(.preview) }
        else if let mode = Mode(rawValue: flag) { result = try Engine().run(mode) }
        else { exit(64) }
        if preview {
            print("eligible=\(result.checked) pending=\(result.candidates.count) warnings=\(result.warnings)")
        } else { print(result.message) }
        let paths = flag == "--preview-returns" ? result.pendingReturns : result.candidates
        for path in paths.keys.sorted() { print(path) }
    } catch {
        FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
        exit(1)
    }
} else {
    #if !CLI_ONLY
    TMIgnoreApp.main()
    #endif
}
