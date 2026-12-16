# drivespace — task list

Pick the top unblocked task, do it, and move it to Done with the date and
commit hash. Keep entries self-contained: someone starting fresh should be
able to pick up from here.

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
dragged in from Finder). People think in project folders, not accounts.
- Resolve relative to each account and to ~/Library/CloudStorage; refuse
  paths outside CloudStorage with a clear message.
- Guided mode: "Free a folder…" asks for a path (drag-and-drop works in
  Terminal).

### T3 — Free only files not opened recently
`drivespace free ACCOUNT --unused 30d`. Keeps recently used files on
disk (e.g. footage being edited this week). macOS records last use (`lastUsedDate` in provider output,
`com.apple.lastuseddate#PS` xattr); pick the one that is reliable for both
providers and test it.
- Guided mode: "Only files I haven't opened in a month".
- `list` could show "last opened" so the choice is visible.

## Later

### T5 — Scale check
Every downloaded file that passes the quick check costs one
`fileproviderctl` call (~20 ms, 16 at a time). Fine at hundreds; measure at
10,000 downloaded files and batch or cache if needed.

### T7 — Space by folder
`drivespace status --folders` (or in `list`): the biggest folders by
downloaded size, so people see which project is using space before freeing.
Pairs with T2.

### T8 — Look at NSFileProviderManager eviction
An open-source Mac cleaner (shinyMac, "Cloud Cleanup" pull request) reportedly
asks NSFileProviderManager to evict first and falls back to
evictUbiquitousItem. Check whether that works from a plain CLI and gives
clearer refusals; adopt only if it keeps the safety rules intact.

### T9 — Free a file once it is closed (idea from molt, iCloud-only)
An opt-in mode that frees a downloaded file some time after it is closed.
Only after T1–T3; same caution as scheduled freeing.

## Not doing (and why)
- Testing Google "Mirror files": out of scope (mirrored My Drive is local by
  the user's choice), and testing it would download a whole drive.
- Freeing on a schedule: only after T1–T3 are solid; a tool that frees on
  its own needs the safety tests first.
- iCloud Drive: icloud-tools already covers it well.
- npm / npx (decided 2026-12-16): drivespace is a native macOS program, not
  JavaScript. Shipping it on npm means bundling a prebuilt binary or
  compiling at install, and asks Mac users without Node to install it. An
  unknown npm package is no more trustworthy than an unknown tap.

## Done
- 2026-12-16 — T4: Homebrew tap in its own repo,
  github.com/gafiegarcia/homebrew-drivespace (like homebrew-scriber), so the
  install is one line: `brew install gafiegarcia/drivespace/drivespace`. Gaf
  first wanted it inside this repo, but that needs an extra `brew tap <url>`
  line, which he rejected. Each release: update `url` and `sha256` in that
  repo's Formula/drivespace.rb after tagging. Later, homebrew-core: self-submission needs 90 forks, 90 watchers
  or 225 stars (docs.brew.sh/Package-Acceptance-Policy).
- 2026-12-16 — T6: first release v3.1.0 with CHANGELOG.md; install steps in
  README made step-by-step; build.sh checks Command Line Tools and PATH.
  For each release: bump `toolVersion`, add a CHANGELOG entry, tag vX.Y.Z,
  `gh release create` with that entry as notes (source only, no binaries),
  then update the Homebrew formula (see T4).
- 2026-12-16 — T10: after a guided free, say what is still on disk and why
- 2026-12-16 — Tested: Proton refuses to evict a pinned file when asked from
  outside (like Google); docs corrected. Free menu explains "nothing to free".
- 2026-11-14 — Rename to drivespace 3.0 (4265714)
- 2026-11-14 — Verified kept-offline detection for Google and Proton, files
  and folders; Proton `free` verified; samples saved to Tests/fixtures
