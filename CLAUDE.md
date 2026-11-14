# drivespace

macOS CLI (one Swift file, `drivespace.swift`) that shows and frees the disk
space taken by downloaded cloud files under ~/Library/CloudStorage.

## Working here
- Claude owns this project: decide, build, commit, push to `main`. Gaf is
  the first user; treat his messages as feedback. Explain results in plain
  terms (he is learning web dev and does not read Swift).
- Tasks live in `TODO.md`. Start there, and update it when a task is done.
- Build and install: `./build.sh` (swiftc → ~/.local/bin/drivespace).
- Read-only checks are always fine: `drivespace status|list|offline`,
  `drivespace free ... --dry-run`. Do not run a real `free` on Gaf's files
  just to test, except on a file he agreed to. Files freed from this session
  cannot be re-downloaded from the shell (EDEADLK), only by Gaf opening them.

## Safety rules (never weaken)
1. The only call that changes a file is `evictUbiquitousItem`. Never
   unlink/remove/rename anything under ~/Library/CloudStorage: that deletes
   it from the cloud.
2. Free a file only when the provider positively says it is uploaded and not
   kept offline; anything unclear is left alone (fail closed).
3. Scanning must never trigger downloads (dataless materialization is off).
- Neither Google nor Proton sets macOS's `isKeepDownloaded`; their pins are
  `ACTION_UNPIN = 1` (Google) and `keep_downloaded` /
  `inherit_keep_downloaded` (Proton). Proton allows evicting pinned files,
  so our check is the only guard there.

## Shell
- Keep the session's working directory at the repo root: run `cd`s inside
  a subshell `( cd … && … )`.
