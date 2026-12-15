# drivespace

macOS CLI (one Swift file, `drivespace.swift`) that shows and frees the disk
space taken by downloaded cloud files under ~/Library/CloudStorage.

## Working here
- Tasks live in `TODO.md`. Start there, and update it when a task is done.
- Build and install: `./build.sh` (swiftc → ~/.local/bin/drivespace).
- Read-only checks are always fine: `drivespace status|list|offline`,
  `drivespace free ... --dry-run`. Never run a real `free` on someone's files
  just to test, except on files the owner agreed to. A file freed from an
  automated shell cannot be re-downloaded from it (EDEADLK); only opening it
  in Finder or an app brings it back.

## Safety rules (never weaken)
1. The only call that changes a file is `evictUbiquitousItem`. Never
   unlink/remove/rename anything under ~/Library/CloudStorage: that deletes
   it from the cloud.
2. Free a file only when the provider positively says it is uploaded and not
   kept offline; anything unclear is left alone (fail closed).
3. Scanning must never trigger downloads (dataless materialization is off).
- Neither Google nor Proton sets macOS's `isKeepDownloaded`; their pins are
  `ACTION_UNPIN = 1` (Google) and `keep_downloaded` /
  `inherit_keep_downloaded` (Proton). Both providers also refuse to evict
  a pinned file themselves (Proton tested 2026-12-16), so that refusal is a
  second guard behind our check, never a replacement for it.

## Shell
- Keep the session's working directory at the repo root: run `cd`s inside
  a subshell `( cd … && … )`.
