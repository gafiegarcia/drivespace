# Changelog

## 3.1.0 — 2026-12-16

- After a guided free, drivespace says what is still on disk and why (for
  example, files you kept offline on purpose).
- The account picker says "nothing to free (14.2 MB kept offline)" instead
  of "0 B can be freed".
- Proton Drive, like Google Drive, refuses to free a file you kept offline;
  the docs now say so. drivespace still checks this itself first.
- `build.sh` explains what to do when the Command Line Tools are missing or
  `~/.local/bin` is not on your PATH.

## 3.0 — 2026-11-14

- Renamed from `drivecache` to `drivespace`. `build.sh` removes the old
  command.
- Google Drive and Proton Drive verified: scanning, freeing, and detecting
  files and folders you kept offline.
- `drivespace offline` lists what you kept offline, by folder.
- Downloads already in the cloud's trash are labelled, and
  `free --trash` frees only those.
- `free` asks before acting on several accounts matched by one word
  (`--all-matches` skips the question).
