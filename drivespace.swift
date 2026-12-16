// drivespace - free up disk space used by cloud-storage files on macOS.
//
// Everything under ~/Library/CloudStorage (Google Drive, Proton Drive,
// OneDrive, Dropbox, Box, ...) is managed by macOS's File Provider system.
// A file there is either a placeholder (no bytes on disk) or a downloaded
// copy. This tool finds the downloaded copies and turns them back into
// placeholders - the same thing as Finder's "Remove Download".
//
// SAFETY RULES (read these before changing anything below)
//   1. The only call that changes a file is FileManager.evictUbiquitousItem.
//      It is local-only: it can drop a downloaded copy, never a cloud copy.
//      Nothing here calls unlink/removeItem/rename on a cloud file - doing so
//      WOULD delete it from the cloud.
//   2. A file is only evicted when macOS positively says it is fully uploaded.
//      Anything we cannot check is left alone (fail closed).
//   3. The process switches off "materialize dataless files", so scanning can
//      never trigger a download or a slow cloud folder listing.

import Foundation

let toolVersion = "3.1.0"

// MARK: - Small utilities

let SF_DATALESS_BIT: UInt32 = 0x4000_0000
let outIsTTY = isatty(STDOUT_FILENO) != 0
let errIsTTY = isatty(STDERR_FILENO) != 0
let inIsTTY = isatty(STDIN_FILENO) != 0
let useColor = outIsTTY && ProcessInfo.processInfo.environment["NO_COLOR"] == nil

func paint(_ s: String, _ code: String) -> String { useColor ? "\u{1b}[\(code)m\(s)\u{1b}[0m" : s }
func bold(_ s: String) -> String { paint(s, "1") }
func dim(_ s: String) -> String { paint(s, "2") }
func green(_ s: String) -> String { paint(s, "32") }
func yellow(_ s: String) -> String { paint(s, "33") }
func cyan(_ s: String) -> String { paint(s, "36") }
func red(_ s: String) -> String { paint(s, "31") }

func out(_ s: String = "") { FileHandle.standardOutput.write(Data((s + "\n").utf8)) }
func err(_ s: String) { FileHandle.standardError.write(Data((s + "\n").utf8)) }
func errRaw(_ s: String) { FileHandle.standardError.write(Data(s.utf8)) }
func die(_ s: String, code: Int32 = 1) -> Never { err(s); exit(code) }

/// Sizes the way Finder shows them (1 MB = 1,000,000 bytes).
func human(_ bytes: Int64) -> String {
    let d = Double(bytes)
    if d >= 1e9 { return String(format: "%.2f GB", d / 1e9) }
    if d >= 1e6 { return String(format: "%.1f MB", d / 1e6) }
    if d >= 1e3 { return String(format: "%.0f KB", d / 1e3) }
    return "\(bytes) B"
}
func plural(_ n: Int, _ word: String) -> String { "\(n) \(word)\(n == 1 ? "" : "s")" }
func padLeft(_ s: String, _ w: Int) -> String { s.count >= w ? s : String(repeating: " ", count: w - s.count) + s }
func padRight(_ s: String, _ w: Int) -> String { s.count >= w ? s : s + String(repeating: " ", count: w - s.count) }

func terminalWidth() -> Int {
    var ws = winsize()
    if ioctl(STDOUT_FILENO, TIOCGWINSZ, &ws) == 0, ws.ws_col > 0 { return Int(ws.ws_col) }
    return 100
}
/// Shorten a long path in the middle so the file name stays readable.
func squeeze(_ s: String, _ width: Int) -> String {
    guard outIsTTY, width > 12, s.count > width else { return s }
    let keepTail = (width - 1) * 2 / 3, keepHead = width - 1 - keepTail
    return String(s.prefix(keepHead)) + "…" + String(s.suffix(keepTail))
}

/// One-line progress on stderr, only when a person is watching.
final class Progress {
    private let lock = NSLock()
    private var last = Date.distantPast
    func show(_ text: String, force: Bool = false) {
        guard errIsTTY else { return }
        lock.lock(); defer { lock.unlock() }
        let now = Date()
        guard force || now.timeIntervalSince(last) > 0.08 else { return }
        last = now
        errRaw("\r\u{1b}[K" + dim(text))
    }
    func clear() { if errIsTTY { errRaw("\r\u{1b}[K") } }
}
let progress = Progress()

/// Run `body` over `items` on up to `jobs` threads at once.
func parallel<T>(_ items: [T], jobs: Int, _ body: @escaping (Int, T) -> Void) {
    guard !items.isEmpty else { return }
    let queue = DispatchQueue(label: "drivespace.work", attributes: .concurrent)
    let group = DispatchGroup()
    let slots = DispatchSemaphore(value: max(1, min(jobs, items.count)))
    for (i, item) in items.enumerated() {
        slots.wait()
        queue.async(group: group) { body(i, item); slots.signal() }
    }
    group.wait()
}

// MARK: - File states

enum FileState: Int, CaseIterable {
    case downloaded   // a cached copy; safe to drop
    case keptOffline  // the user asked for it to stay on this Mac
    case notSynced    // not (fully) in the cloud: the copy here may be the only one
    case busy         // being downloaded right now
    case unknown      // could not be checked; treated as untouchable

    var label: String {
        switch self {
        case .downloaded: return "downloaded"
        case .keptOffline: return "kept offline"
        case .notSynced: return "not synced"
        case .busy: return "downloading"
        case .unknown: return "unknown"
        }
    }
    var summary: String {
        switch self {
        case .downloaded: return "can be freed"
        case .keptOffline: return "kept offline on purpose"
        case .notSynced: return "not in the cloud yet"
        case .busy: return "downloading right now"
        case .unknown: return "could not be checked"
        }
    }
    func tint(_ s: String) -> String {
        switch self {
        case .downloaded: return green(s)
        case .keptOffline: return cyan(s)
        case .notSynced: return yellow(s)
        case .busy, .unknown: return dim(s)
        }
    }
}

let statesText = """
THE STATES A CLOUD FILE CAN BE IN

  online-only    Lives in the cloud. What you see in Finder is a placeholder
                 (cloud icon) that takes no space. Opening it downloads it.
                 drivespace does not list these: there is nothing to free.

  downloaded     A full copy is on this Mac because you (or an app) opened it.
                 It behaves like a normal file. macOS may remove the copy on
                 its own when the disk gets full, but not on any schedule.
                 -> This is what `drivespace free` turns back into online-only.

  kept offline   Downloaded, and you asked for it to stay: "Make available
                 offline" in Google Drive or Proton Drive (or "Keep
                 Downloaded" in other apps), on the file or a folder above it.
                 -> Always left alone. Turn the setting off first to free it.

  not synced     The cloud does not have this version yet: still uploading,
                 waiting for a connection, or a file the provider never
                 uploads. The copy on this Mac may be the only one.
                 -> Always left alone.

  downloading    A download is in progress right now.   -> Left alone.
  unknown        macOS would not say what state it is in. -> Left alone.

IN TRASH
  A file you deleted from a cloud folder goes to that account's own trash
  (the same trash as on the provider's website), not your Mac's. Finder
  shows it inside the Dock's Trash, mixed with your Mac's trashed files.
  "Put Back" restores it; emptying the Trash deletes it from the cloud for
  good. Its downloaded copy still uses space here until it is freed -
  freeing it keeps it in the cloud's trash, restorable as before.

MIRRORED GOOGLE DRIVE
  Google Drive's "Mirror files" mode keeps all of My Drive on this Mac on
  purpose, so there is nothing to free there; drivespace mentions it and
  leaves it alone. Switch to "Stream files" in Google Drive's settings to
  save that space. Shared drives are always streamed, and are covered.

Freeing a file never deletes it. It stays in the cloud and downloads again
the next time you open it.
"""

struct Entry {
    let path: String
    let bytes: Int64
    var state: FileState
    var inTrash = false   // already deleted, waiting in the provider's trash
}

final class Account {
    let dir: String
    let provider: String
    let name: String
    var entries: [Entry] = []
    var unreadable = 0          // folders we could not look inside
    var mirrorTarget: String?   // set when this is a mirrored (non-streaming) drive

    init(dir: String) {
        self.dir = dir
        let base = (dir as NSString).lastPathComponent
        // "GoogleDrive-me@gmail.com" / "ProtonDrive-me@proton.me-folder" / "Dropbox"
        let parts = base.split(separator: "-", maxSplits: 1).map(String.init)
        let rawProvider = parts.first ?? base
        var spaced = ""
        for (i, ch) in rawProvider.enumerated() {
            if i > 0, ch.isUppercase, let prev = spaced.last, prev.isLowercase { spaced.append(" ") }
            spaced.append(ch)
        }
        provider = spaced
        var acct = parts.count > 1 ? parts[1] : ""
        if acct.hasSuffix("-folder") { acct.removeLast("-folder".count) }
        name = acct.isEmpty ? spaced : acct
    }
    var title: String { name == provider ? provider : "\(provider) · \(name)" }
    func total(_ s: FileState) -> (bytes: Int64, count: Int) {
        var b: Int64 = 0, c = 0
        for e in entries where e.state == s { b += e.bytes; c += 1 }
        return (b, c)
    }
    func relative(_ path: String) -> String {
        let rel = path.hasPrefix(dir + "/") ? String(path.dropFirst(dir.count + 1)) : path
        return String(rel.map { $0.isNewline || $0 == "\t" ? " " : $0 })
    }
}

// MARK: - Scanning

func hasXattr(_ path: String, prefix: String) -> Bool {
    let size = listxattr(path, nil, 0, XATTR_NOFOLLOW)
    guard size > 0 else { return false }
    var buf = [CChar](repeating: 0, count: size)
    let got = listxattr(path, &buf, size, XATTR_NOFOLLOW)
    guard got > 0 else { return false }
    let names = buf.prefix(got).split(separator: 0).map { String(cString: Array($0) + [0]) }
    return names.contains { $0.hasPrefix(prefix) }
}

/// Every file under `root` that really occupies disk blocks.
/// Placeholders report their full size but allocate nothing, so st_blocks is
/// the honest number. Online-only folders are skipped whole: nothing inside
/// one can be downloaded, and listing it would make the provider fetch it.
func walk(_ root: String) -> (files: [(path: String, bytes: Int64, localOnly: Bool, inTrash: Bool)], unreadable: Int) {
    var files: [(String, Int64, Bool, Bool)] = []
    var unreadable = 0
    guard let cRoot = strdup(root) else { return ([], 1) }
    defer { free(cRoot) }
    var argv: [UnsafeMutablePointer<CChar>?] = [cRoot, nil]
    guard let fts = fts_open(&argv, FTS_PHYSICAL | FTS_NOCHDIR, nil) else { return ([], 1) }
    defer { fts_close(fts) }
    var localTrash: String? = nil   // a trash the provider does not sync: local files only
    var trash: String? = nil        // the account's trash (Finder shows it inside the Dock's Trash)
    while let ent = fts_read(fts) {
        let info = Int32(ent.pointee.fts_info)
        switch info {
        case FTS_D:
            guard let st = ent.pointee.fts_statp else { continue }
            if st.pointee.st_flags & SF_DATALESS_BIT != 0 { fts_set(fts, ent, FTS_SKIP); continue }
            if ent.pointee.fts_level == 1 {
                let p = String(cString: ent.pointee.fts_path)
                if p.hasSuffix("/.Trash"), hasXattr(p, prefix: "com.apple.fileprovider.trash") { trash = p + "/" }
                if p.hasSuffix("/.Trash"), hasXattr(p, prefix: "com.apple.fileprovider.unsynced-trash") { localTrash = p + "/" }
            }
        case FTS_F:
            guard let st = ent.pointee.fts_statp else { continue }
            if st.pointee.st_blocks <= 0 || st.pointee.st_flags & SF_DATALESS_BIT != 0 { continue }
            let p = String(cString: ent.pointee.fts_path)
            if p.hasSuffix("/.DS_Store") { continue }
            let local = localTrash.map { p.hasPrefix($0) } ?? false
            let trashed = trash.map { p.hasPrefix($0) } ?? false
            files.append((p, Int64(st.pointee.st_blocks) * 512, local, trashed))
        case FTS_DNR, FTS_ERR, FTS_NS:
            unreadable += 1
        default:
            break
        }
    }
    return (files, unreadable)
}

/// What macOS itself knows about a file, without leaving this process.
/// Returns nil when the file passed every check and only the "kept offline"
/// question is still open.
func quickState(_ path: String) -> FileState? {
    let keys: Set<URLResourceKey> = [.isUbiquitousItemKey, .ubiquitousItemIsUploadedKey,
                                     .ubiquitousItemIsUploadingKey, .ubiquitousItemIsDownloadingKey]
    guard let v = try? URL(fileURLWithPath: path).resourceValues(forKeys: keys) else { return .unknown }
    if v.isUbiquitousItem != true { return .notSynced }       // an ordinary local file
    if v.ubiquitousItemIsUploading == true { return .notSynced }
    if v.ubiquitousItemIsUploaded != true { return .notSynced }
    if v.ubiquitousItemIsDownloading == true { return .busy }
    if hasXattr(path, prefix: "com.apple.fileprovider.pinned") { return .keptOffline }
    return nil
}

/// Ask fileproviderd for the provider's own view of the file. This is the only
/// place a provider's private "keep offline" marker is visible:
///   macOS / Finder  isKeepDownloaded = 1
///   Google Drive    ACTION_UNPIN = 1   (the menu offers "remove offline access").
///                   Seen on macOS 27.2: a Google-pinned file still reports
///                   isKeepDownloaded = 0, so this marker is the only signal.
///   Proton Drive    keep_downloaded = 1 / inherit_keep_downloaded = 1
///                   (seen on macOS 27.2 with isKeepDownloaded = 0, like Google.
///                   Proton's own "Online Only" menu item un-pins and frees in
///                   one step, but asked from outside it refuses to evict a
///                   pinned file, like Google: tested 2026-12-16.)
let pinMarkers = ["isKeepDownloaded = 1;", "ACTION_UNPIN\" = 1;", "ACTION_UNPIN = 1;",
                  "keep_downloaded\" = 1;", "keep_downloaded = 1;"]   // also matches inherit_keep_downloaded

/// The provider's description of one file or folder, or nil if it would not say.
func evaluate(_ path: String) -> String? {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/fileproviderctl")
    p.arguments = ["evaluate", path]
    let pipe = Pipe()
    p.standardOutput = pipe
    p.standardError = FileHandle.nullDevice
    p.standardInput = FileHandle.nullDevice
    do { try p.run() } catch { return nil }
    let killer = DispatchWorkItem { if p.isRunning { p.terminate() } }
    DispatchQueue.global().asyncAfter(deadline: .now() + 15, execute: killer)
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    killer.cancel()
    guard p.terminationStatus == 0, var text = String(data: data, encoding: .utf8) else { return nil }
    if let r = text.range(of: "\nActions:") { text = String(text[..<r.lowerBound]) }
    return text
}

func providerState(_ path: String) -> FileState {
    guard let text = evaluate(path) else { return .unknown }
    func has(_ s: String) -> Bool { text.contains(s) }
    if has("isUploaded = 0;") || has("isUploading = 1;") { return .notSynced }
    guard has("isUploaded = 1;") else { return .unknown }
    if has("isDownloading = 1;") { return .busy }
    if pinMarkers.contains(where: has) { return .keptOffline }
    return .downloaded
}

/// Where the "keep offline" setting was most likely switched on: for each
/// kept-offline file, the highest folder above it that is itself kept offline
/// (or the file, when no folder is). That is the item to un-tick in Finder.
func offlineRoots(_ a: Account) -> [(path: String, bytes: Int64, files: Int, isFolder: Bool)] {
    let kept = a.entries.filter { $0.state == .keptOffline }
    guard !kept.isEmpty else { return [] }
    var pinned: [String: Bool] = [:]          // folder -> is it kept offline?
    let lock = NSLock()
    func ancestors(_ path: String) -> [String] {   // nearest first, account folder excluded
        var out: [String] = [], d = (path as NSString).deletingLastPathComponent
        while d.count > a.dir.count, d.hasPrefix(a.dir + "/") { out.append(d); d = (d as NSString).deletingLastPathComponent }
        return out
    }
    // Climb level by level, asking only about folders whose child was kept offline.
    var frontier = Set(kept.compactMap { ancestors($0.path).first })
    while !frontier.isEmpty {
        let ask = Array(frontier.filter { pinned[$0] == nil })
        parallel(ask, jobs: 16) { _, d in
            let yes = evaluate(d).map { t in pinMarkers.contains { t.contains($0) } } ?? false
            lock.lock(); pinned[d] = yes; lock.unlock()
        }
        frontier = Set(ask.filter { pinned[$0] == true }.compactMap { ancestors($0 + "/x").dropFirst().first })
    }
    var roots: [String: (Int64, Int, Bool)] = [:]
    for e in kept {
        var root = e.path, isFolder = false
        for d in ancestors(e.path) { if pinned[d] == true { root = d; isFolder = true } else { break } }
        let cur = roots[root] ?? (0, 0, isFolder)
        roots[root] = (cur.0 + e.bytes, cur.1 + 1, isFolder)
    }
    return roots.map { ($0.key, $0.value.0, $0.value.1, $0.value.2) }.sorted { $0.1 > $1.1 }
}

func printOffline(_ a: Account) {
    let roots = offlineRoots(a)
    let total = a.total(.keptOffline)
    out(bold(a.title) + dim("  —  \(human(total.bytes)) kept offline in \(plural(total.count, "file"))"))
    if roots.isEmpty { out("  " + dim("nothing is kept offline")); out(); return }
    let room = terminalWidth() - 34
    for r in roots {
        let kind = r.isFolder ? "folder, \(plural(r.files, "file"))" : "file"
        out("  " + cyan(padLeft(human(r.bytes), 10)) + "  " + squeeze(a.relative(r.path) + (r.isFolder ? "/" : ""), room) + dim("  (\(kind))"))
    }
    out()
}

let offlineHint = """
To free these, switch the setting off yourself - drivespace cannot do it for you:
  Google Drive   right-click the item in Finder > "Make available online only"
  Proton Drive   right-click the item in Finder > "Online Only (Free Up Space)"
  Other apps     switch off "Keep Downloaded" / "Available offline"
Then run `drivespace free`.
"""

let cloudStorage = NSHomeDirectory() + "/Library/CloudStorage"

func discoverAccounts() -> [Account] {
    let fm = FileManager.default
    guard let names = try? fm.contentsOfDirectory(atPath: cloudStorage) else { return [] }
    var accounts: [Account] = []
    for n in names.sorted() where !n.hasPrefix(".") {
        let path = cloudStorage + "/" + n
        var st = stat()
        guard lstat(path, &st) == 0 else { continue }
        let kind = st.st_mode & S_IFMT
        if kind == S_IFDIR {
            accounts.append(Account(dir: path))
        } else if kind == S_IFLNK, let target = try? fm.destinationOfSymbolicLink(atPath: path) {
            let a = Account(dir: path); a.mirrorTarget = target; accounts.append(a)
        }
    }
    return accounts
}

/// Google Drive in "Mirror files" mode keeps My Drive as a plain local folder
/// outside CloudStorage. Its settings folder holds a `my-drive` link per
/// account that says where; a target outside CloudStorage means mirrored.
func mirroredGoogleFolders() -> [String] {
    let base = NSHomeDirectory() + "/Library/Application Support/Google/DriveFS"
    let fm = FileManager.default
    guard let ids = try? fm.contentsOfDirectory(atPath: base) else { return [] }
    var found: [String] = []
    for id in ids where id.allSatisfy({ $0.isNumber }) {
        guard let target = try? fm.destinationOfSymbolicLink(atPath: base + "/" + id + "/my-drive") else { continue }
        if !target.hasPrefix(cloudStorage + "/") { found.append(target) }
    }
    return found.sorted()
}

func scan(_ accounts: [Account], checkJobs: Int = 16) {
    let live = accounts.filter { $0.mirrorTarget == nil }
    progress.show("Looking through your cloud folders…", force: true)
    parallel(live, jobs: 8) { _, a in
        let r = walk(a.dir)
        a.unreadable = r.unreadable
        a.entries = r.files.map { Entry(path: $0.path, bytes: $0.bytes, state: $0.localOnly ? .notSynced : .unknown, inTrash: $0.inTrash) }
        // Top-level symlinks inside an account (a mirrored "My Drive") are not followed.
        if let kids = try? FileManager.default.contentsOfDirectory(atPath: a.dir) {
            for k in kids {
                if let t = try? FileManager.default.destinationOfSymbolicLink(atPath: a.dir + "/" + k) { a.mirrorTarget = t }
            }
        }
    }
    // Classify. The in-process check is ~3ms; only survivors need fileproviderctl.
    var jobs: [(Account, Int)] = []
    for a in live { for i in a.entries.indices where a.entries[i].state == .unknown { jobs.append((a, i)) } }
    let lock = NSLock()
    var done = 0
    parallel(jobs, jobs: checkJobs) { _, job in
        let (a, i) = job
        let path = a.entries[i].path
        let state = quickState(path) ?? providerState(path)
        lock.lock()
        a.entries[i].state = state
        done += 1
        let d = done
        lock.unlock()
        progress.show("Checking downloaded files… \(d)/\(jobs.count)")
    }
    for a in live { a.entries.sort { $0.bytes > $1.bytes } }
    progress.clear()
}

// MARK: - Freeing

struct FreeResult { var freed: Int64 = 0; var ok = 0; var changed = 0; var failures: [String] = [] }

/// Turn downloaded files back into placeholders. Each file is re-checked the
/// moment before it is evicted, in case it was edited since the scan.
func free(_ entries: [Entry], jobs: Int) -> FreeResult {
    var result = FreeResult()
    let lock = NSLock()
    let total = entries.count
    var done = 0
    parallel(entries, jobs: jobs) { _, e in
        var freed: Int64 = 0, failure: String? = nil, changed = false
        precondition(e.state == .downloaded)
        if let s = quickState(e.path), s != .downloaded {
            changed = true
        } else {
            var before = stat(), after = stat()
            _ = lstat(e.path, &before)
            do {
                try FileManager().evictUbiquitousItem(at: URL(fileURLWithPath: e.path))
                _ = lstat(e.path, &after)
                freed = max(0, Int64(before.st_blocks - after.st_blocks) * 512)
            } catch {
                // The provider's own reason is nested inside a vague Cocoa error.
                let ns = error as NSError
                let why = (ns.userInfo[NSUnderlyingErrorKey] as? NSError)?.localizedDescription ?? ns.localizedDescription
                // Google Drive and Proton Drive refuse to evict a pinned file. If that is why,
                // it was kept offline after all: report it as such, not as an error.
                if providerState(e.path) == .keptOffline { changed = true }
                else { failure = "\(e.path): \(why)" }
            }
        }
        lock.lock()
        if changed { result.changed += 1 }
        else if let f = failure { result.failures.append(f) }
        else { result.ok += 1; result.freed += freed }
        done += 1
        let d = done, f = result.freed
        lock.unlock()
        progress.show("Freeing space… \(d)/\(total)  (\(human(f)) so far)")
    }
    progress.clear()
    return result
}

func report(_ r: FreeResult) {
    if r.ok > 0 {
        out(green("✓ ") + bold("Freed \(human(r.freed))") + " from \(plural(r.ok, "file")). \(r.ok == 1 ? "It is" : "They are") still in the cloud.")
    } else {
        out(yellow("Nothing was freed."))
    }
    if r.changed > 0 { out(yellow("  \(plural(r.changed, "file")) turned out to be kept offline or changed while I was working, and \(r.changed == 1 ? "was" : "were") left alone.")) }
    if !r.failures.isEmpty {
        out(red("  \(plural(r.failures.count, "file")) could not be freed (the cloud app refused; nothing was harmed):"))
        for f in r.failures.prefix(5) { out("    " + f) }
        if r.failures.count > 5 { out("    … and \(r.failures.count - 5) more") }
    }
}

/// After a free: what this account still keeps on disk, and why, so nobody
/// has to run "Free up space" again to find out. Nil when nothing is left.
func stillOnDisk(_ a: Account) -> String? {
    let parts = FileState.allCases.compactMap { s -> String? in
        let t = a.total(s)
        return t.count > 0 ? "\(human(t.bytes)) \(s == .downloaded ? "could still be freed" : s.summary)" : nil
    }
    guard !parts.isEmpty else { return nil }
    var line = "Still on this Mac in \(a.title): " + parts.joined(separator: ", ") + "."
    if a.total(.keptOffline).count > 0 { line += dim(" Choose “See what is kept offline on purpose” to see it.") }
    return line
}

// MARK: - Printing

func printOverview(_ accounts: [Account]) {
    for a in accounts {
        out(bold(a.title))
        if let t = a.mirrorTarget, a.entries.isEmpty {
            out("  " + dim("mirrored to \(t) — every file is kept on this Mac by design; nothing to free"))
            out(); continue
        }
        var any = false
        for s in FileState.allCases {
            let t = a.total(s)
            guard t.count > 0 else { continue }
            any = true
            out("  " + s.tint(padLeft(human(t.bytes), 10)) + "  " + padRight(s.summary, 24) + dim(plural(t.count, "file")))
            if s == .downloaded {
                let tr = a.entries.filter { $0.state == .downloaded && $0.inTrash }
                if !tr.isEmpty {
                    out(dim("  " + padLeft(human(tr.reduce(0) { $0 + $1.bytes }), 10) + "    of which already deleted (in the trash)"))
                }
            }
        }
        if !any { out("  " + dim("nothing downloaded — it is all online-only")) }
        if a.unreadable > 0 { out("  " + dim("(\(plural(a.unreadable, "folder")) could not be read and \(a.unreadable == 1 ? "was" : "were") skipped)")) }
        out()
    }
    for m in mirroredGoogleFolders() {
        out(bold("Google Drive · mirrored folder"))
        out("  " + dim("\(m) — every file is kept on this Mac by design; nothing to free"))
        out()
    }
}

func printList(_ a: Account, limit: Int?) {
    let onDisk = a.entries.reduce(Int64(0)) { $0 + $1.bytes }
    out(bold(a.title) + dim("  —  \(human(onDisk)) on this Mac in \(plural(a.entries.count, "file"))"))
    if a.entries.isEmpty { out("  " + dim("nothing downloaded")); out(); return }
    let shown = limit.map { min($0, a.entries.count) } ?? a.entries.count
    let room = terminalWidth() - 30
    for e in a.entries.prefix(shown) {
        let tag = e.inTrash ? "  · in trash" : ""
        out("  " + padLeft(human(e.bytes), 10) + "  " + e.state.tint(padRight(e.state.label, 13)) + " " + squeeze(a.relative(e.path), room - tag.count) + dim(tag))
    }
    if shown < a.entries.count { out(dim("  … and \(plural(a.entries.count - shown, "smaller file"))  (--all shows every one)")) }
    out()
}

// MARK: - Interactive mode

enum Key { case up, down, enter, quit, digit(Int), other }

enum Term {
    static var original = termios()
    static var isRaw = false
    static func raw() {
        guard !isRaw, tcgetattr(STDIN_FILENO, &original) == 0 else { return }
        var t = original
        t.c_lflag &= ~tcflag_t(ICANON | ECHO)
        withUnsafeMutablePointer(to: &t.c_cc) {
            $0.withMemoryRebound(to: cc_t.self, capacity: Int(NCCS)) { cc in cc[Int(VMIN)] = 1; cc[Int(VTIME)] = 0 }
        }
        tcsetattr(STDIN_FILENO, TCSANOW, &t)
        isRaw = true
        FileHandle.standardOutput.write(Data("\u{1b}[?25l".utf8))
    }
    static func restore() {
        guard isRaw else { return }
        tcsetattr(STDIN_FILENO, TCSANOW, &original)
        isRaw = false
        _ = "\u{1b}[?25h".withCString { write(STDOUT_FILENO, $0, 6) }
    }
    static func readByte(timeoutMs: Int32 = -1) -> UInt8? {
        var fds = pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0)
        if timeoutMs >= 0, poll(&fds, 1, timeoutMs) <= 0 { return nil }
        var b: UInt8 = 0
        return read(STDIN_FILENO, &b, 1) == 1 ? b : nil
    }
    static func key() -> Key {
        guard let b = readByte() else { return .quit }   // end of input
        switch b {
        case 0x1b:
            guard let b2 = readByte(timeoutMs: 40) else { return .quit }   // a bare Esc
            guard b2 == UInt8(ascii: "[") || b2 == UInt8(ascii: "O"), let b3 = readByte(timeoutMs: 40) else { return .other }
            if b3 == UInt8(ascii: "A") { return .up }
            if b3 == UInt8(ascii: "B") { return .down }
            return .other
        case 0x0a, 0x0d: return .enter
        case UInt8(ascii: "k"): return .up
        case UInt8(ascii: "j"): return .down
        case UInt8(ascii: "q"), 0x04: return .quit
        case UInt8(ascii: "1")...UInt8(ascii: "9"): return .digit(Int(b - UInt8(ascii: "0")))
        default: return .other
        }
    }
}

/// Arrow-key menu. Returns the chosen index, or nil for "go back / quit".
func choose(_ question: String, _ options: [(label: String, hint: String)]) -> Int? {
    var sel = 0
    let width = (options.map { $0.label.count }.max() ?? 0) + 3
    func draw(first: Bool) {
        var s = first ? "" : "\u{1b}[\(options.count + 2)A\r\u{1b}[J"
        s += bold(question) + "\n"
        for (i, o) in options.enumerated() {
            let line = padRight("\(i + 1). \(o.label)", width + 3)
            s += (i == sel ? cyan("❯ " + bold(line)) : "  " + line) + dim(o.hint) + "\n"
        }
        s += dim("  ↑ ↓ to move · Enter to choose · q to go back") + "\n"
        FileHandle.standardOutput.write(Data(s.utf8))
    }
    Term.raw()
    defer { Term.restore() }
    draw(first: true)
    var picked: Int? = nil
    loop: while true {
        switch Term.key() {
        case .up: sel = (sel - 1 + options.count) % options.count
        case .down: sel = (sel + 1) % options.count
        case .digit(let n) where n <= options.count: picked = n - 1; break loop
        case .enter: picked = sel; break loop
        case .quit: break loop
        default: continue
        }
        draw(first: false)
    }
    // Collapse the menu to one line recording the answer.
    let answer = picked.map { options[$0].label } ?? "back"
    FileHandle.standardOutput.write(Data("\u{1b}[\(options.count + 2)A\r\u{1b}[J\(dim(question)) \(cyan(answer))\n\n".utf8))
    return picked
}

func pickAccount(_ accounts: [Account], verb: String, allLabel: String?) -> [Account]? {
    let usable = accounts.filter { !$0.entries.isEmpty }
    if usable.isEmpty { return [] }
    if usable.count == 1 { return usable }
    var opts = usable.map { a -> (label: String, hint: String) in
        let free = a.total(.downloaded).bytes, kept = a.total(.keptOffline).bytes
        if free > 0 { return (a.title, "\(human(free)) can be freed") }
        return (a.title, kept > 0 ? "nothing to free (\(human(kept)) kept offline)" : "nothing to free")
    }
    if let allLabel { opts.append((label: allLabel, hint: "")) }
    guard let i = choose("Which account do you want to \(verb)?", opts) else { return nil }
    return i < usable.count ? [usable[i]] : usable
}

func interactive() {
    out(bold("drivespace") + dim("  —  see and free up space used by downloaded cloud files"))
    out(dim("Nothing is ever deleted: freed files stay in the cloud and download again when opened."))
    out()
    var accounts = discoverAccounts()
    if accounts.isEmpty { out("No cloud accounts found in ~/Library/CloudStorage."); return }
    scan(accounts)
    printOverview(accounts)
    while true {
        let freeable = accounts.reduce(Int64(0)) { $0 + $1.total(.downloaded).bytes }
        let menu: [(label: String, hint: String)] = [
            ("Free up space", freeable > 0 ? "up to \(human(freeable))" : "nothing to free right now"),
            ("See which files are taking space", ""),
            ("See what is kept offline on purpose", "and where to switch it off"),
            ("Explain the words used here", "downloaded, kept offline, …"),
            ("Check again", "re-scan your accounts"),
            ("Quit", ""),
        ]
        guard let choice = choose("What would you like to do?", menu) else { return }
        switch choice {
        case 0:
            guard let picked = pickAccount(accounts, verb: "free up", allLabel: "All of them") else { continue }
            var todo = picked.flatMap { a in a.entries.filter { $0.state == .downloaded } }
            if todo.isEmpty { out("Nothing to free there. Anything still on disk is kept offline or not synced yet.\n"); continue }
            let trashed = todo.filter { $0.inTrash }
            if !trashed.isEmpty && trashed.count < todo.count {
                let all = todo.reduce(Int64(0)) { $0 + $1.bytes }, tb = trashed.reduce(Int64(0)) { $0 + $1.bytes }
                guard let which = choose("Which files?", [
                    ("Everything that can be freed", "\(human(all)), \(plural(todo.count, "file"))"),
                    ("Only files I already deleted", "\(human(tb)), \(plural(trashed.count, "file")) in the trash"),
                ]) else { continue }
                if which == 1 { todo = trashed }
            }
            let bytes = todo.reduce(Int64(0)) { $0 + $1.bytes }
            let held = picked.reduce(0) { $0 + $1.entries.filter { $0.state != .downloaded }.count }
            out("This removes the downloaded copy of \(bold(plural(todo.count, "file"))) (\(bold(human(bytes)))).")
            out("They stay in the cloud and download again when you open them.")
            if held > 0 { out(dim("\(plural(held, "file")) kept offline or not synced yet will be left alone.")) }
            out()
            let go = choose("Go ahead?", [("Yes, free \(human(bytes))", ""), ("Show me the files first", ""), ("No, go back", "")])
            if go == 1 {
                let chosen = Set(todo.map { $0.path })
                let room = terminalWidth() - 16
                for e in todo.prefix(40) { out("  " + padLeft(human(e.bytes), 10) + "  " + squeeze(picked.first { e.path.hasPrefix($0.dir + "/") }?.relative(e.path) ?? e.path, room)) }
                if chosen.count > 40 { out(dim("  … and \(plural(chosen.count - 40, "smaller file"))")) }
                out()
                guard choose("Free these now?", [("Yes, free \(human(bytes))", ""), ("No, go back", "")]) == 0 else { continue }
            } else if go != 0 { continue }
            report(free(todo, jobs: 32))
            out()
            scan(accounts)
            for a in picked { if let line = stillOnDisk(a) { out(line) } }
            if picked.contains(where: { stillOnDisk($0) != nil }) { out() }
        case 1:
            guard let picked = pickAccount(accounts, verb: "look at", allLabel: "All of them") else { continue }
            if picked.isEmpty { out("Nothing is downloaded on any account.\n") }
            for a in picked { printList(a, limit: 25) }
        case 2:
            let withKept = accounts.filter { $0.total(.keptOffline).count > 0 }
            if withKept.isEmpty { out("Nothing is kept offline on purpose right now.\n"); continue }
            for a in withKept { printOffline(a) }
            out(dim(offlineHint)); out()
        case 3:
            out(statesText); out()
        case 4:
            accounts = discoverAccounts()
            scan(accounts)
            printOverview(accounts)
        default:
            return
        }
    }
}

// MARK: - Command line

let helpText = """
drivespace \(toolVersion) - monitor, list, and free up the disk space taken by
downloaded files from Google Drive for desktop and Proton Drive (macOS)

  Cloud files download in full when opened, then sit on disk. This turns
  them back into online-only placeholders. Nothing is deleted from the cloud.
  Other providers in ~/Library/CloudStorage (Dropbox, OneDrive, …) should
  work the same way but are not tested yet.

THE EASY WAY
  drivespace                     Guided mode: look around and free space with
                                 the arrow keys. Start here.

COMMANDS
  drivespace status [ACCOUNT]    How much each account is using, by state
  drivespace list   [ACCOUNT]    Which files, biggest first, with their state
  drivespace offline [ACCOUNT]   What you chose to keep offline, by folder
  drivespace free    ACCOUNT     Free the downloaded files of one account
  drivespace free   --all        ...of every account
  drivespace accounts            List your accounts
  drivespace states              What "downloaded", "kept offline" etc. mean

ACCOUNT
  Any part of an account name: `example` matches example@gmail.com.

OPTIONS
  -a, --all            list: show every file (default: the 40 biggest)
                       free: every account
  -y, --all-matches    free: ACCOUNT may match several accounts; free them
                       all without asking (one match never asks)
  -n, --dry-run        free: show what would be freed, change nothing
  -t, --trash          free: only files you already deleted (in the trash)
  -j, --jobs N         free: how many files to work on at once (default 32)
  -h, --help           this help
      --version        print the version

SAFETY
  free only touches files macOS confirms are fully uploaded. Files kept
  offline on purpose, still syncing, or impossible to check are left alone.
  (`purge` still works as another name for `free`.)

  iCloud Drive is not covered; it lives elsewhere on disk.
"""

func main() {
    signal(SIGINT) { _ in Term.restore(); _ = "\n".withCString { write(STDOUT_FILENO, $0, 1) }; _exit(130) }
    // Rule 3: this process must never cause a download.
    _ = setiopolicy_np(3 /* IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES */, 0 /* process */, 1 /* off */)

    var cmd = "", pattern = "", all = false, dryRun = false, trashOnly = false, yes = false, jobs = 32
    var args = Array(CommandLine.arguments.dropFirst())
    while !args.isEmpty {
        let a = args.removeFirst()
        switch a {
        case "-h", "--help", "help": out(helpText); return
        case "--version": out("drivespace \(toolVersion)"); return
        case "-a", "--all": all = true
        case "-n", "--dry-run": dryRun = true
        case "-t", "--trash": trashOnly = true
        case "--all-matches", "-y", "--yes": yes = true   // -y/--yes kept as short aliases
        case "-j", "--jobs":
            guard let v = args.first, let n = Int(v), n > 0 else { die("--jobs needs a positive number", code: 2) }
            jobs = min(n, 64); args.removeFirst()
        default:
            if a.hasPrefix("-") { die("unknown option: \(a)  (try: drivespace --help)", code: 2) }
            if cmd.isEmpty { cmd = a } else if pattern.isEmpty { pattern = a } else { die("too many arguments: \(a)  (try: drivespace --help)", code: 2) }
        }
    }
    if cmd == "purge" { cmd = "free" }

    if cmd.isEmpty {
        if inIsTTY && outIsTTY { interactive() } else { out(helpText) }
        return
    }
    guard ["accounts", "status", "list", "offline", "free", "states"].contains(cmd) else {
        die("unknown command: \(cmd)  (try: drivespace --help)", code: 2)
    }
    if cmd == "states" { out(statesText); return }
    if dryRun && cmd != "free" { die("--dry-run only applies to free", code: 2) }
    if trashOnly && cmd != "free" { die("--trash only applies to free", code: 2) }
    if yes && cmd != "free" { die("--all-matches only applies to free", code: 2) }
    if yes && all { die("--all already means every account; --all-matches is for a partial name", code: 2) }
    if all && !["list", "free"].contains(cmd) { die("drivespace \(cmd) has no --all option", code: 2) }
    if cmd == "free" {
        if !pattern.isEmpty && all { die("free takes an account or --all, not both", code: 2) }
        if pattern.isEmpty && !all {
            die("""
                drivespace free needs to know what to free.

                  drivespace free ACCOUNT     one account, e.g. example@gmail.com
                  drivespace free --all       every account at once
                  drivespace                  guided mode

                Run `drivespace accounts` to see your accounts.
                """, code: 2)
        }
    }

    let everyone = discoverAccounts()
    if everyone.isEmpty { die("no cloud accounts found under \(cloudStorage)") }
    let accounts = pattern.isEmpty ? everyone : everyone.filter {
        ($0.dir as NSString).lastPathComponent.lowercased().contains(pattern.lowercased())
    }
    if accounts.isEmpty {
        err("no account matches \"\(pattern)\". Your accounts are:")
        for a in everyone { err("  \(a.name)") }
        exit(1)
    }

    switch cmd {
    case "accounts":
        for a in everyone {
            out(padRight(a.name, 36) + a.provider + (a.mirrorTarget.map { "  (mirrored to \($0))" } ?? ""))
        }
    case "status":
        scan(accounts)
        printOverview(accounts)
    case "list":
        scan(accounts)
        for a in accounts { printList(a, limit: all ? nil : 40) }
    case "offline":
        scan(accounts)
        for a in accounts where a.mirrorTarget == nil || !a.entries.isEmpty { printOffline(a) }
        if accounts.contains(where: { $0.total(.keptOffline).count > 0 }) { out(offlineHint) }
    case "free":
        scan(accounts)
        let todo = accounts.flatMap { a in a.entries.filter { $0.state == .downloaded && (!trashOnly || $0.inTrash) } }
        let held = accounts.reduce(0) { $0 + $1.entries.filter { $0.state != .downloaded }.count }
        let bytes = todo.reduce(Int64(0)) { $0 + $1.bytes }
        if todo.isEmpty {
            out("Nothing to free." + (held > 0 ? " (\(plural(held, "file")) on disk kept offline or not synced yet — left alone.)" : ""))
            return
        }
        // A partial name can match more than one account ("gmail" matches every
        // Gmail address). Say which, and do not go ahead on a guess.
        if !pattern.isEmpty && accounts.count > 1 {
            out("\"\(pattern)\" matches \(accounts.count) accounts:")
            for a in accounts {
                let n = todo.filter { $0.path.hasPrefix(a.dir + "/") }
                out("  " + padRight(a.title, 48) + dim("\(human(n.reduce(0) { $0 + $1.bytes })) to free"))
            }
            out()
            if !dryRun && !yes {
                guard inIsTTY && outIsTTY else {
                    die("Not freeing: use one account's full name, --all, or add --all-matches to free every match.", code: 2)
                }
                guard choose("Free all \(accounts.count) accounts?", [("Yes, free \(human(bytes))", ""), ("No, cancel", "")]) == 0 else {
                    out("Nothing was changed."); return
                }
            }
        }
        if dryRun {
            for e in todo { out(padLeft(human(e.bytes), 10) + "  " + e.path) }
            out("Would free \(human(bytes)) from \(plural(todo.count, "file")). Nothing was changed.")
            return
        }
        let r = free(todo, jobs: jobs)
        report(r)
        if held > 0 { out(dim("  \(plural(held, "file")) kept offline or not synced yet left alone.")) }
        if !r.failures.isEmpty { exit(1) }
    default:
        break
    }
}

main()
