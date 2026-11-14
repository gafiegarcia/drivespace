# Provider samples

Real `fileproviderctl evaluate` output captured on macOS 27.2 (2026-11-14),
with file names, item IDs, versions and dates replaced. These are what the
safety tests check drivespace's state detection against.

| Sample | What it is | drivespace must say |
| --- | --- | --- |
| google-downloaded | ordinary downloaded file | downloaded |
| google-pinned-file | "Make available offline" on the file | kept offline |
| google-pinned-folder | the pinned folder itself | kept offline |
| google-inside-pinned-folder | file inside a pinned folder | kept offline |
| google-gdoc-inside-trashed-folder | `.gdoc` link file in a trashed folder (Google marks only the folder trashed) | not downloaded / nothing to free |
| proton-pinned-file | "Make Available Offline" on the file (`keep_downloaded`) | kept offline |
| proton-pinned-folder | the pinned folder itself | kept offline |
| proton-inside-pinned-folder | file inside a pinned folder (`inherit_keep_downloaded`) | kept offline |
| proton-not-uploaded | a file Proton never uploads (`isUploaded = 0`) | not synced - must never be freed |

Note that `isKeepDownloaded` is 0 in every sample: neither provider uses
macOS's own flag, which is why drivespace reads the provider-specific keys.
