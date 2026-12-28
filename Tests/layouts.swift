import Foundation

@main struct LayoutTests {
    static func main() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
        defer { try? fm.removeItem(atPath: root) }
        func folder(_ path: String) throws {
            try fm.createDirectory(atPath: root + path, withIntermediateDirectories: true)
        }
        func write(_ path: String, _ text: String = "") throws {
            try folder((path as NSString).deletingLastPathComponent)
            try Data(text.utf8).write(to: URL(fileURLWithPath: root + path))
        }
        var failed = [String]()
        func expect(_ path: String, _ allowed: Bool, _ why: String) {
            let rule = "**/" + (path as NSString).lastPathComponent + "/"
            if ProjectRule.safe(root + path, rule: rule) != allowed { failed.append(why) }
        }

        try folder("/.git")
        try write("/package.json", "{}")
        try write("/pnpm-workspace.yaml")
        try write("/pnpm-lock.yaml")
        try folder("/node_modules/.pnpm")
        let child = "/packages/app/node_modules"
        try write("/packages/app/package.json", "{}")
        try folder(child + "/@scope")
        try fm.createSymbolicLink(atPath: root + child + "/@scope/pkg", withDestinationPath: "../../../../node_modules/.pnpm/pkg")
        expect(child, false, "missing installation metadata")
        try write("/node_modules/.modules.yaml")
        expect(child, true, "pnpm workspace links")
        try folder("/packages/.git")
        expect(child, false, "nested repository cannot borrow parent metadata")
        try fm.removeItem(atPath: root + "/packages/.git")
        try write(child + "/manual/package.json")
        expect(child, false, "workspace without local metadata must contain links, not copied packages")
        try write("/.turbo/turbo-test.log")
        expect("/.turbo", true, "Turbo test output")
        try write("/.turbo/notes.md")
        expect("/.turbo", false, "unknown file next to test output")
        try write("/.next/types/routes.d.ts")
        try write("/.next/types/validator.ts")
        expect("/.next", true, "Next.js type generation")
        try write("/.next/qa/check.cjs")
        expect("/.next", false, "custom script next to generated types")
        let modules = "/node_modules"
        try write(modules + "/.tmp/tsconfig.app.tsbuildinfo")
        expect(modules, true, "TypeScript incremental metadata")
        try write(modules + "/.tmp/draft.tsx")
        expect(modules, false, "handwritten file inside .tmp")
        try fm.removeItem(atPath: root + modules + "/.tmp/draft.tsx")
        try write(modules + "/.package-map.json", "{}")
        try write(modules + "/.vitest-cache/CACHEDIR.TAG", "Signature: 8a477f597d28d172789f06886806bc55")
        expect(modules, true, "pnpm map and tagged Vitest cache")
        try write(modules + "/.ignored/@scope/pkg/package.json", "{}")
        try write(modules + "/@scope/.DS_Store")
        try write(modules + "/.DS_Store")
        expect(modules, true, "pnpm relocated dependencies and Finder metadata")
        try write(modules + "/.ignored/notes.md")
        expect(modules, false, "unexpected file in relocated dependencies")
        try fm.removeItem(atPath: root + modules + "/.ignored/notes.md")
        let pkg = modules + "/.pnpm/sdk@1/node_modules/sdk"
        let uploads = pkg + "/resources/uploads"
        try write(uploads + "/index.js")
        try write(uploads + "/parts.d.ts")
        expect(modules, false, "no package manifest for uploads")
        try write(pkg + "/package.json", "{}")
        expect(modules, true, "SDK uploads module")
        try write(uploads + "/photo.png")
        expect(modules, false, "uploaded file alongside SDK")
        try fm.removeItem(atPath: root + uploads + "/photo.png")
        try write(uploads + "/.env.local")
        expect(modules, false, "private file inside SDK")
        try fm.removeItem(atPath: root + uploads + "/.env.local")
        try write(uploads + "/nested/index.js")
        expect(modules, false, "unexpected subdirectory inside SDK")
        try fm.removeItem(atPath: root + uploads + "/nested")
        try write("/node_modules/.tmp-deleted-task5/draft.tsx")
        expect("/node_modules", false, "loose source backup")
        try folder("/game/Assets")
        try write("/game/ProjectSettings/ProjectVersion.txt")
        let library = "/game/Library"
        try write(library + "/ArtifactDB")
        try write(library + "/SourceAssetDB")
        try write(library + "/DataStore/uds.db")
        try write(library + "/ShaderCache.db")
        expect(library, true, "Unity DataStore cache")
        try write(library + "/DataStore/player.db")
        expect(library, false, "another database alongside Unity cache")
        try fm.removeItem(atPath: root + library + "/DataStore/player.db")
        try write(library + "/other/DataStore/uds.db")
        expect(library, false, "nested database with same basename")
        try fm.removeItem(atPath: root + library + "/other")
        try write(library + "/other/ShaderCache.db")
        expect(library, false, "nested shader database outside Unity cache")
        try fm.removeItem(atPath: root + library + "/other")
        try write(library + "/.env")
        expect(library, false, "Unity cache containing secrets")
        if !failed.isEmpty {
            print("FAIL", failed)
            exit(1)
        }
        print("PASS — generated layouts and unexpected files")
    }
}
