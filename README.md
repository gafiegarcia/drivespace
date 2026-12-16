# drivespace

Monitor, list, and free up the disk space taken by downloaded files from
Google Drive for desktop and Proton Drive on macOS. (Other cloud providers,
such as Dropbox or OneDrive, are not tested yet — see
[what is tested](#what-is-tested-and-what-is-experimental).)

Files there are placeholders until you open one — then the whole file
downloads and sits on disk until macOS decides to clear it, on its own
schedule. Finder's "Remove Download" fixes that one selection at a time.
`drivespace` does it for a whole account.

**Nothing is ever deleted.** A freed file stays in the cloud and downloads
again the next time you open it.

## Install

With [Homebrew](https://brew.sh):

```sh
brew tap gafiegarcia/drivespace https://github.com/gafiegarcia/drivespace
brew install gafiegarcia/drivespace/drivespace
```

Homebrew builds it from this repo's latest release, in a few seconds. Update
with `brew upgrade drivespace`; uninstall with `brew uninstall drivespace`.
The recipe it follows is [Formula/drivespace.rb](Formula/drivespace.rb).

<details>
<summary>Or build it yourself, without Homebrew</summary>

Needs Apple's free Command Line Tools (they include `git` and the Swift
compiler). In Terminal:

```sh
xcode-select --install    # skip if you already have them
git clone https://github.com/gafiegarcia/drivespace.git
cd drivespace
./build.sh
```

This puts the `drivespace` command in `~/.local/bin`. If that folder is not
on your PATH yet, `build.sh` prints the one line to add. Update with
`git pull && ./build.sh` inside the `drivespace` folder; uninstall with
`rm ~/.local/bin/drivespace`.

</details>

Releases and what changed in each: [CHANGELOG.md](CHANGELOG.md).

## Use it

```sh
drivespace
```

That's it: it scans your accounts, shows what each is using, and walks you
through freeing space with the arrow keys.

For scripts, or if you prefer typing:

```sh
drivespace status                     # how much each account is using, by state
drivespace list  example@gmail.com    # which files, biggest first
drivespace offline                    # what you chose to keep offline, by folder
drivespace free  example@gmail.com    # free that account's downloads
drivespace free  --all                # ...every account
drivespace free  --all --dry-run      # show what would be freed, change nothing
drivespace free  --all --trash        # only files you already deleted
drivespace states                     # what the states below mean
```

The account is any part of its name, so `example` works too. `free` wants an
account or an explicit `--all`, and if your word matches more than one account
(`gmail` matches every Gmail address) it lists them and asks first. To free every match on purpose, without the
question, add `--all-matches`. One match never asks. (`purge` still works as an alias for `free`.)

## Finding what you kept offline

Files you marked "Make available offline" (Google Drive) or "Make Available
Offline" (Proton Drive) are never freed. `drivespace offline` lists them,
rolled up to the folder where the setting was switched on, biggest first — so
you can find a forgotten pin deep in a big Drive. drivespace cannot switch
the setting off (macOS gives outside tools no way to); do that in Finder's
right-click menu — "Make available online only" in Google Drive, "Online
Only (Free Up Space)" in Proton Drive — then run `drivespace free`.

The two apps differ here. Google Drive refuses to free a pinned file even if
asked (Finder's own "Remove Download" fails on one). Proton Drive hides
Finder's row and offers its own "Online Only (Free Up Space)" instead, which
is also how you un-pin there; asked by another program, it refuses to free a
pinned file too. drivespace checks the pin itself before asking, so the
apps' refusal is a second safety net, not the only one.

## The states a cloud file can be in

| State | What it means | What `free` does |
| --- | --- | --- |
| **online-only** | In the cloud; a placeholder that takes no space. | Nothing to do — not listed. |
| **downloaded** | A full copy is on this Mac because something opened it. | Turns it back into online-only. |
| **kept offline** | Downloaded, and you asked for it to stay: "Make available offline" in Google Drive or Proton Drive, on the file or a folder above it. | Left alone. |
| **not synced** | The cloud doesn't have this version yet (uploading, offline, or never uploaded). This copy may be the only one. | Left alone. |
| **downloading** / **unknown** | Mid-download, or macOS wouldn't say. | Left alone. |

Each of these can also be **in trash**: a file you deleted from a cloud
folder goes to that account's own trash (the one on the provider's website),
not your Mac's. Finder hides that folder and shows its files inside the
Dock's Trash instead. Its downloaded copy still takes space until freed;
freeing it leaves it in the cloud's trash, still restorable. Note that
emptying the Trash in Finder deletes these from the cloud for good.

### Google Drive: streaming vs. mirroring

drivespace is for **streamed** files: Google Drive's default "Stream files"
mode, plus shared drives and "Other computers", which Google always streams.
If you chose **Mirror files**, your My Drive is meant to stay on this Mac in
full — that is the point of mirroring — so there is nothing for drivespace
to free there. It mentions a mirrored folder and leaves it alone; switching
it to "Stream files" in Google Drive's settings is how to save that space.

## Why it is safe

- The only thing that changes a file is macOS's own "evict" call, which can
  drop a local copy and nothing else. The tool contains no delete.
- A file is only freed when macOS confirms it is fully uploaded, and that is
  checked again the instant before freeing, in case you just edited it.
- Anything that cannot be checked is left alone.
- Scanning cannot trigger downloads: the process turns that ability off for
  itself, and it skips online-only folders instead of listing them.
- If the cloud app refuses to release a file, you are told, and nothing happens.

## What is tested, and what is experimental

Checked on macOS 27.2. "Verified" means it was run against real files here.

| Service | Scan + states | `free` | "Kept offline" detection | Status |
| --- | --- | --- | --- | --- |
| Google Drive — Stream files | verified | verified | verified on a pinned file and a pinned folder | **Stable** |
| Proton Drive | verified | verified | verified on a pinned file and a pinned folder | **Stable** |
| Google Drive — Mirror files (My Drive) | — | — | — | **Out of scope**: kept local by your choice; reported and left alone |
| OneDrive, Dropbox, Box, others | untested | untested | not recognised | **Experimental** |

What "experimental" can and cannot go wrong: every service under
`~/Library/CloudStorage` goes through the same macOS system (File Provider),
and the only change drivespace makes is macOS's local-only "remove download",
gated on macOS confirming the file is uploaded. So the worst case on an
untested service is a file you wanted kept offline being freed and
downloading again — not a lost file.

iCloud Drive is not covered — it lives in `~/Library/Mobile Documents`. Use
[icloud-tools](https://github.com/icanhasjonas/icloud-tools) for that.

## Similar tools

As of November 2026, nothing else we found is free, open source, aware of
each provider's "keep offline" setting, and covers Proton Drive.

| Tool | What it is | Notes |
| --- | --- | --- |
| Finder's "Remove Download" | Built into macOS | A selection at a time; no overview of what is using space. |
| [CleanMyMac Cloud Cleanup](https://macpaw.com/support/cleanmymac/knowledgebase/cloud-cleanup) | Part of a paid subscription | "Unsync" removes local copies; iCloud, Google Drive, OneDrive, Dropbox. |
| [DaisyDisk](https://daisydiskapp.com) | Paid disk analyzer | Shows what uses space; not a bulk free-up tool. |
| [icloud-tools](https://github.com/icanhasjonas/icloud-tools) | Open-source CLI | iCloud Drive only — use it alongside drivespace. |

Details for the paid apps come from their makers' pages; how they treat
files you kept offline is not documented there.

## Formerly drivecache

Until version 3.0 this tool was called `drivecache`. `./build.sh` removes the
old command when it installs the new one.

## License

MIT.
