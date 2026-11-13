# drivecache

Free up disk space taken by Google Drive and other providers under
`~/Library/CloudStorage` on macOS.

Files there are placeholders until you open one — then the full file downloads
and sits on disk until macOS decides to evict it, on its own schedule. Google's
"Available offline" toggle only releases files you explicitly pinned, and
Finder's "Remove Download" works one selection at a time. `drivecache` applies
it across a whole account.

```sh
drivecache accounts                    # list your accounts
drivecache status                      # how much disk each one is using
drivecache list  example@gmail.com     # which files are using it
drivecache purge example@gmail.com     # drop them
drivecache purge --all                 # ...for every account at once
```

The account argument is any part of an account name, so `example` works too.
`accounts`, `status` and `list` cover every account when you leave it out;
`purge` does not — it wants an account or an explicit `--all`, so you cannot
wipe every download by typing one word too few.

`drivecache --help` lists the commands, and each command explains its own
options: `drivecache list --help`, `drivecache purge --help`, and so on.

Files stay in the cloud and re-download on next open. `purge` skips anything
pinned as "Available offline" or not yet fully uploaded.

## iCloud Drive

Not covered — iCloud lives in `~/Library/Mobile Documents`, not `CloudStorage`.
Use [icloud-tools](https://github.com/icanhasjonas/icloud-tools) for that; it
does more (pin/unpin, download, `mv`/`cp`) and is on Homebrew.

## Build

```sh
./build.sh
```

Installs `drivecache` to `~/.local/bin` and `fp-evict` to `~/.local/libexec`.
Needs the Swift compiler (Xcode or Command Line Tools).

Uninstall: `rm ~/.local/bin/drivecache ~/.local/libexec/fp-evict`

## License

MIT.
