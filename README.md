# drivecache

Get disk space back from Google Drive, Proton Drive and the other cloud
folders under `~/Library/CloudStorage` on macOS.

Files there are placeholders until you open one — then the whole file
downloads and sits on disk until macOS decides to clear it, on its own
schedule. Finder's "Remove Download" fixes that one selection at a time.
`drivecache` does it for a whole account.

**Nothing is ever deleted.** A freed file stays in the cloud and downloads
again the next time you open it.

## Use it

```sh
drivecache
```

That's it: it scans your accounts, shows what each is using, and walks you
through freeing space with the arrow keys.

For scripts, or if you prefer typing:

```sh
drivecache status                     # how much each account is using, by state
drivecache list  example@gmail.com    # which files, biggest first
drivecache free  example@gmail.com    # free that account's downloads
drivecache free  --all                # ...every account
drivecache free  --all --dry-run      # show what would be freed, change nothing
drivecache states                     # what the states below mean
```

The account is any part of its name, so `example` works too. `free` wants an
account or an explicit `--all`. (`purge` still works as an alias for `free`.)

## The states a cloud file can be in

| State | What it means | What `free` does |
| --- | --- | --- |
| **online-only** | In the cloud; a placeholder that takes no space. | Nothing to do — not listed. |
| **downloaded** | A full copy is on this Mac because something opened it. | Turns it back into online-only. |
| **kept offline** | Downloaded, and you asked for it to stay: Google Drive's "Make available offline", Finder / Proton Drive's "Keep Downloaded" — on the file or a folder above it. | Left alone. |
| **not synced** | The cloud doesn't have this version yet (uploading, offline, or never uploaded). This copy may be the only one. | Left alone. |
| **downloading** / **unknown** | Mid-download, or macOS wouldn't say. | Left alone. |

### Google Drive: streaming vs. mirroring

Google Drive's default **Stream files** mode works as above. In **Mirror
files** mode every file is an ordinary local file, all the time, by design —
there is nothing to free. `drivecache` reports a mirrored drive and never
touches it; switch it to streaming in Google Drive's settings to save space.

## Why it is safe

- The only thing that changes a file is macOS's own "evict" call, which can
  drop a local copy and nothing else. The tool contains no delete.
- A file is only freed when macOS confirms it is fully uploaded, and that is
  checked again the instant before freeing, in case you just edited it.
- Anything that cannot be checked is left alone.
- Scanning cannot trigger downloads: the process turns that ability off for
  itself, and it skips online-only folders instead of listing them.
- If the cloud app refuses to release a file, you are told, and nothing happens.

## Providers

Anything under `~/Library/CloudStorage` uses the same macOS system (File
Provider), so the upload/download checks apply to all of them. Tested on
Google Drive (streaming) and Proton Drive. The "kept offline" marker is
provider-specific and is recognised for Finder, Google Drive and Proton
Drive; on other providers (OneDrive, Dropbox, Box…) a file pinned in the
provider's own menu may be freed and then simply downloaded again by the app.

iCloud Drive is not covered — it lives in `~/Library/Mobile Documents`. Use
[icloud-tools](https://github.com/icanhasjonas/icloud-tools) for that.

## Install

```sh
./build.sh
```

Installs `drivecache` to `~/.local/bin`. Needs the Swift compiler (Xcode or
the Command Line Tools). Uninstall: `rm ~/.local/bin/drivecache`

## License

MIT.
