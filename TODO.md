# drivespace — task list

Maintained by Claude (the project's owner); Gaf is the first user and gives
feedback. Pick the top unblocked task, do it, move it to Done with the date
and commit hash. Keep entries self-contained: a fresh session should be able
to start from here.

## Now

### T1 — Automatic safety tests
Why: the "is this safe to free?" logic is what protects user data, and is
only checked by hand today. Do this before T2/T3, which touch the same code.
- Split the pure decision logic out of `providerState` / `quickState`
  (parsing provider text → `FileState`) so it can run without real files.
- Test against every sample in `Tests/fixtures/` (see its README for the
  expected answers), plus hand-made cases: `isUploading = 1`,
  `isDownloading = 1`, empty/garbled output → unknown (fail closed).
- Also test `offlineRoots` roll-up and `Account` name parsing.
- Decide the harness: SwiftPM package with XCTest (Xcode is installed) vs. a
  hidden `--self-test` flag. Prefer SwiftPM if `build.sh` stays one command.
- Done when: `./test.sh` (or `swift test`) passes, and deliberately breaking a
  check (e.g. ignoring `inherit_keep_downloaded`) makes it fail.

## Next

### T2 — Free one folder
`drivespace free "My Drive/Projects/2026/Juli"` (or a full path, or a path
dragged in from Finder). Gaf thinks in project folders, not accounts.
- Resolve relative to each account and to ~/Library/CloudStorage; refuse
  paths outside CloudStorage with a clear message.
- Guided mode: "Free a folder…" asks for a path (drag-and-drop works in
  Terminal).

### T3 — Free only files not opened recently
`drivespace free tester --unused 30d`. Keeps this week's editing footage on
disk. macOS records last use (`lastUsedDate` in provider output,
`com.apple.lastuseddate#PS` xattr); pick the one that is reliable for both
providers and test it.
- Guided mode: "Only files I haven't opened in a month".
- `list` could show "last opened" so the choice is visible.

## Later

### T4 — Easier install (blocked: Gaf's decision)
Homebrew tap (`brew install gafiegarcia/tap/drivespace`) needs the repo to
be public. Ask before doing anything.

### T5 — Scale check
Every downloaded file that passes the quick check costs one
`fileproviderctl` call (~20 ms, 16 at a time). Fine at hundreds; measure at
10,000 downloaded files and batch or cache if needed.

### T6 — Releases
Tag versions, keep a short CHANGELOG, so Gaf can see what changed.

## Not doing (and why)
- Testing Google "Mirror files": out of scope (mirrored My Drive is local by
  the user's choice), and testing it would download a whole drive.
- Freeing on a schedule: only after T1–T3 are solid; a tool that frees on
  its own needs the safety tests first.
- iCloud Drive: icloud-tools already covers it well.

## Done
- 2026-11-14 — Rename to drivespace 3.0 (4265714)
- 2026-11-14 — Verified kept-offline detection for Google and Proton, files
  and folders; Proton `free` verified; samples saved to Tests/fixtures
