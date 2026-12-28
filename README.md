# TMIgnore

[Русский](README.ru.md) · [MIT](LICENSE) · macOS 14+

**TMIgnore helps developers keep Time Machine backups smaller by skipping files they can recreate.**

**[Download TMIgnore for macOS](https://github.com/kvandake/tmignore-macos/releases/download/v1.4.5/TMIgnore-1.4.5-universal.dmg)** · Apple Silicon & Intel · [Release notes and SHA-256](https://github.com/kvandake/tmignore-macos/releases/tag/v1.4.5)

Open the signed, Apple-notarized DMG and drag **TMIgnore** to **Applications**. Launch the app and click **Проверить** (Preview). Review all matches before clicking **Добавить исключения** (Add exclusions). The interface is in Russian.

![TMIgnore preview showing nine folders from sample projects and developer caches](docs/screenshots/preview.png)

## Why use TMIgnore?

Installing dependencies or building a project can change thousands of files. Git may ignore them, but `.gitignore` doesn't tell Time Machine what to skip. TMIgnore finds installed dependencies, caches and build outputs across your projects so you can exclude them without adding each folder by hand.

For example, here's what the built-in rules do in a typical Next.js project after you review and apply the exclusions.

```text
my-app/
├── src/                ✓ Keep your source code
├── package.json        ✓ Keep the dependency list
├── package-lock.json   ✓ Keep the exact versions
├── node_modules/       − Skip installed packages
└── .next/              − Skip generated build files
```

You can preview matches, add your own rules or folders, and undo exclusions later. An optional daily scan applies your rules to new projects and recreated folders.

**Only future backups change.** TMIgnore never deletes files from your Mac or existing backups. Check the preview for anything you can't recreate before you apply it.

## Schedule a daily check

Starting with 1.4.5, click the time next to **Ежедневно** (Daily), choose the hour and minute, then click **Сохранить** (Save). The default is 12:00 in your Mac’s time zone. Saving a time while the switch is off keeps it off.

Turn on **Ежедневно** and confirm with **Включить**. If macOS requests approval, click **Разрешить…** and allow TMIgnore in System Settings.

At the selected time, TMIgnore **automatically applies** all enabled rules while you're logged in, even with the window closed. It excludes new matches and removes its own marks from folders that no longer pass active project checks. Review your rules before enabling this. Switching it off stops future runs and keeps current exclusions.

On a fresh install the switch is off. An existing TMIgnore schedule stays active. If you installed an earlier version in `~/Applications`, replace it there so the existing task keeps using the right copy.

## Choose your rules

Open **Правила** (Rules) to toggle built-in checks or add a custom pattern. The app creates `~/.tmignore` on first launch and preserves existing settings.

![TMIgnore rules for Node.js, Next.js, Turborepo and other tools in dark mode](docs/screenshots/rules.png)

For the CLI examples below, use `/Applications/TMIgnore.app/Contents/MacOS/TMIgnore` in place of `~/.local/bin/tmignore` after opening the app once. The source installer adds the CLI shortcut.

## Build from source (optional)

Build on a Mac with Xcode and the command-line tools installed. Use `./build.sh --universal` for both architectures.

```sh
git clone https://github.com/kvandake/tmignore-macos.git
cd tmignore-macos
./build.sh
./install.sh
```

The installer places the app in `~/Applications`, links the CLI to `~/.local/bin/tmignore` and uses the [template](.tmignore) only if you have no existing configuration. It stops if an existing installation is detected. Local builds use ad hoc signing by default.

Start with a preview. Review the entire list before applying exclusions. The CLI scans again and applies all matching enabled rules, including new matches. The app checks the identities of previewed folders before applying them. The preview reports upcoming removals as `pendingReturn`. Use `--preview-returns` to list those paths without changing any exclusions.

```sh
~/.local/bin/tmignore --preview
~/.local/bin/tmignore --preview-returns
~/.local/bin/tmignore --preview-rule '**/node_modules/'
~/.local/bin/tmignore --preview-rule '**/target/'
~/.local/bin/tmignore --preview-dotnet
```

## How rules work

The 19 built-in project rules scan Git repositories under `~/projects` and `~/.codex/worktrees`. Each path must be ignored by Git and contain no tracked files. The scanner checks for nested repositories, environment files and common signs of local data. It does not execute build tools.

| Stack | What qualifies |
| --- | --- |
| Node.js | Package manifest, npm, pnpm or Yarn installation metadata and dependency layout. Link-only workspaces may use pnpm metadata from the same repository. Symlinks are never followed. SDK uploads modules require a package manifest and a recognized source layout. |
| Web | Recognizable outputs for Next.js, Nuxt, SvelteKit, Turbo, Angular and Parcel, plus versioned pnpm stores. |
| Rust | Cargo manifest, cache tag signature and standard debug or release output layout. Unrecognized top-level entries skip the entire target. |
| .NET | NuGet restore artifacts in obj. Opt-in Debug and Release folders also require matching MSBuild output lists for every file. |
| Python | Bytecode-only directories or tagged pytest, mypy and Ruff caches. |
| Android and Unity | Gradle and Unity project markers plus generated data. |

The opt-in `**/Builds/{Unity}/` rule checks individual APKs, macOS app archives, Unity app bundles, WebGL outputs and simulator build caches. It inspects archive listings without extracting them. The parent Builds directory, Xcode project exports and QA captures stay in backups. Keep unique files outside generated outputs.

Home-directory rules, custom masks and explicitly selected folders have different safeguards. Exact folders are excluded as a whole, even outside projects. Never store irreplaceable files in an excluded folder. These checks use names and metadata and cannot detect modifications to a known output file. On the next apply, TMIgnore removes its own marks from folders that no longer qualify under active project rules, including marks from earlier versions. Until then, new files there may remain unprotected.

## Apply and undo from the terminal

```sh
~/.local/bin/tmignore --apply
```

Disable a rule in the app or comment it out in `~/.tmignore`, then use `~/.local/bin/tmignore --restore-disabled`. To stop automation and remove all marks managed by this installation, turn off the daily switch and run `~/.local/bin/tmignore --undo`. Keep the registry at `~/.local/state/tmignore/managed.json` for rollback. Existing backups and files on the Mac are never deleted.

## Tests

Run `./test.sh` from a checkout included in Time Machine. The suite creates an isolated project, exercises real exclusion and restore operations on test folders, and removes the fixture on success. No changes are made to your active rules.
