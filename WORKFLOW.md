# Codex Workflow

## Branches

- Keep `main` as the stable branch.
- Start each task on its own branch.
- Use the naming pattern `codex/<task-name>`.

Current working branch:

- `codex/editor-ui-perf-audit`

Recommended workflow:

1. Start a new Codex thread for one clear task.
2. Create a matching branch.
3. Do the work only on that branch.
4. Test it.
5. Commit it.
6. Merge it back into `main` when it is stable.

Example branch names:

- `codex/editor-performance`
- `codex/editor-ui-cleanup`
- `codex/ios-reader-layout`
- `codex/release-packaging`

## Thread Structure

Use one thread per goal.

Recommended thread list:

1. `Editor Performance`
   Use for lag, typing slowness, crashes, save issues, undo/redo, and responsiveness.
2. `Editor UI`
   Use for toolbar layout, spacing, typography, panel cleanup, and visual polish.
3. `Editor Authoring Flow`
   Use for code versions, code sections, chapters, chapter sections, titles, text blocks, and editor behavior.
4. `Editor Formatting`
   Use for bold, italic, title targeting, search actions, tables, images, and formatting commands.
5. `iOS App Reader`
   Use for anything that should appear in the iOS app, including hierarchy, indentation, and reading layout.
6. `Packaging And Install`
   Use for app bundling, reinstalling, icons, launch behavior, and standalone app setup.
7. `Git And Backup`
   Use for GitHub, commits, pushes, backups, repo setup, and recovery strategy.

## When To Start A New Thread

Start a new thread when:

- the goal changes
- the current thread gets very long
- you switch from bug fixing to UI work
- you switch from editor work to iOS work
- you want a clean context for a risky change

## Rule Of Thumb

- New task: new thread
- New task: new branch
- Stable code: merge to `main`

## Storage-safe iOS workflow

- Use `./Tools/permitext_xcode.sh` for routine simulator builds and tests.
- Keep DerivedData outside this iCloud-synced checkout. Never add a new
  `.DerivedData-*` folder under the repository.
- Keep Permitext unit tests nonparallel. The shared scheme and wrapper both
  enforce this so XCTest does not leave multi-gigabyte simulator clones.
- Use the physical iPhone only for behavior that requires a device. Routine
  contract and unit tests belong on the simulator.
- Run `./Tools/permitext_storage_guard.sh --audit` to inspect storage. Its
  `--clean` mode is fail-closed and removes only validated, reproducible caches
  while Xcode and device operations are idle. It never removes archives,
  simulator runtimes, DeviceSupport, source, Git data, or Permitext app data.
  Stale project-local DerivedData is removed only after its structure is
  validated and no process has a file open inside it.
- Create one archive per build and reuse it for upload retries. After the newer
  build is confirmed live and working, remove that local archive and older
  superseded archives.

### Shared storage guard

The daily local Codex automation runs a private installed copy, independent of
Git checkouts. After testing a guard upgrade, refresh the copy with
`install -m 700 Tools/storage_guard.py "$HOME/.local/share/project-storage/guard.py"`.
For every Per Codes iPhone install use
`./Tools/permitext_xcode.sh install-physical <device-identifier> <expected-build>`
after building once. This reuses the signed Release, checks its version on the
phone and verifies launch before automatically running `--after-install --permitext`.
If the phone is locked, unlock and verify the installed version and running app
before retrying cleanup directly. Keep the Release product and all symbols.
Use plain `--after-install` for other projects.
The guard checks disposable scratch daily, idle debug output and oversized
caches weekly, and writes a monthly inventory to
`~/.local/share/project-storage/review.json`. Below 60 GB it checks caches
more aggressively. Below 45 GB it alerts, with urgent status below 30 GB.
Never put evidence into disposable scratch. Archive removal requires review.
