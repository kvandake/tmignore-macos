# TMIgnore

[Русский](README.ru.md) · [MIT](LICENSE) · macOS 14+

Keep generated dependencies and build caches out of future Time Machine backups. TMIgnore is a native SwiftUI app with a CLI and an optional daily launch agent. The current app interface is in Russian.

## Quick start

Build on a Mac with Xcode and the command-line tools installed.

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

## Apply, automate and undo

```sh
~/.local/bin/tmignore --apply
```

To enable the optional daily check at noon in your login session, load the installed agent once.

```sh
launchctl bootstrap "gui/$(id -u)" "$HOME/Library/LaunchAgents/dev.puskai.tmignore.plist"
```

Disable a rule in the app or comment it out in `~/.tmignore`, then use `~/.local/bin/tmignore --restore-disabled`. To stop automation and remove all marks managed by this installation, unload the agent if loaded and run `~/.local/bin/tmignore --undo`. Keep the registry at `~/.local/state/tmignore/managed.json` for rollback. Existing backups and files on the Mac are never deleted.

## Tests

Run `./test.sh` from a checkout included in Time Machine. The suite creates an isolated project, exercises real exclusion and restore operations on test folders, and removes the fixture on success. No changes are made to your active rules.
